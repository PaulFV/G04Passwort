import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../../core/errors/vault_exceptions.dart';
import '../../database/app_database.dart';
import '../../models/vault_item.dart';
import '../../repositories/auth_repository.dart';
import '../../repositories/vault_repository.dart';
import '../crypto/crypto_service.dart';
import '../crypto/vault_header.dart';
import 'sync_transport.dart';

/// Connection data and keys of the sync, stored per device – encrypted
/// with the vault key, so it is only readable while the vault is unlocked.
class SyncConfig {
  const SyncConfig({
    required this.url,
    required this.username,
    required this.password,
    required this.syncKey,
    required this.deviceId,
    required this.headerSeen,
    this.lastSync,
  });

  factory SyncConfig.fromJson(Map<String, dynamic> j) => SyncConfig(
    url: j['url'] as String,
    username: j['user'] as String,
    password: j['pass'] as String,
    syncKey: base64Decode(j['key'] as String),
    deviceId: j['device'] as String,
    headerSeen: j['headerSeen'] as String? ?? '',
    lastSync: j['last'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(j['last'] as int),
  );

  final String url;
  final String username;
  final String password;

  /// Random 256-bit key shared by all devices of this vault.
  final Uint8List syncKey;

  /// Random id of this device (who wrote the key wrap on the server).
  final String deviceId;

  /// Wrapped vault key of this device at the last sync – a change means
  /// the master password was changed here.
  final String headerSeen;
  final DateTime? lastSync;

  String get host => Uri.tryParse(url)?.host ?? url;

  SyncConfig copyWith({DateTime? lastSync, String? headerSeen}) => SyncConfig(
    url: url,
    username: username,
    password: password,
    syncKey: syncKey,
    deviceId: deviceId,
    headerSeen: headerSeen ?? this.headerSeen,
    lastSync: lastSync ?? this.lastSync,
  );

  Map<String, dynamic> toJson() => {
    'url': url,
    'user': username,
    'pass': password,
    'key': base64Encode(syncKey),
    'device': deviceId,
    'headerSeen': headerSeen,
    if (lastSync != null) 'last': lastSync!.millisecondsSinceEpoch,
  };
}

/// Summary of a sync run.
class SyncResult {
  int downloaded = 0;
  int uploaded = 0;
  int deleted = 0;
  int files = 0;

  bool get changedLocally => downloaded > 0 || deleted > 0;
}

/// The server already holds a vault: its master password is needed once.
class SyncNeedsPasswordException extends SyncException {
  const SyncNeedsPasswordException()
    : super('Auf dem Server liegt bereits ein Tresor.');
}

/// One entry of the server file.
class _Entry {
  _Entry({required this.updated, this.deleted = false, this.payload});

  factory _Entry.fromJson(Map<String, dynamic> j) => _Entry(
    updated: (j['u'] as num).toInt(),
    deleted: j['d'] == true,
    payload: j['p'] as String?,
  );

  final int updated;
  final bool deleted;
  final String? payload;

  Map<String, dynamic> toJson() => {
    'u': updated,
    if (deleted) 'd': true,
    if (payload != null) 'p': payload,
  };
}

/// The server file `G04Passwort/vault.json`.
///
/// ```
/// key    – sync key, wrapped with the vault key of one device; that
///          device's vault header lets other devices unwrap it with the
///          master password (like a backup)
/// check  – known text encrypted with the sync key
/// items, folders – id → change time, deleted flag, encrypted content
/// files  – ids of attachments stored under G04Passwort/files/<id>.bin
/// ```
class _RemoteDoc {
  _RemoteDoc();

  factory _RemoteDoc.parse(Uint8List bytes) {
    final Map<String, dynamic> j;
    try {
      j = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } on Object {
      throw const SyncException(
        'Die Sync-Datei auf dem Server ist beschädigt.',
      );
    }
    if (j['format'] != SyncEngine.format) {
      throw const SyncException(
        'Die Sync-Datei auf dem Server ist beschädigt.',
      );
    }
    Map<String, _Entry> entries(Object? v) => {
      for (final e in (v as Map<String, dynamic>? ?? const {}).entries)
        e.key: _Entry.fromJson(e.value as Map<String, dynamic>),
    };
    return _RemoteDoc()
      ..key = j['key'] as Map<String, dynamic>?
      ..check = j['check'] as String?
      ..items.addAll(entries(j['items']))
      ..folders.addAll(entries(j['folders']))
      ..files.addAll([for (final f in j['files'] as List? ?? []) f as String]);
  }

  Map<String, dynamic>? key;
  String? check;
  final items = <String, _Entry>{};
  final folders = <String, _Entry>{};
  final files = <String>{};

  Uint8List encode() => Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'format': SyncEngine.format,
        'version': SyncEngine.version,
        'updated': DateTime.now().toUtc().toIso8601String(),
        'key': key,
        'check': check,
        'items': {for (final e in items.entries) e.key: e.value.toJson()},
        'folders': {for (final e in folders.entries) e.key: e.value.toJson()},
        'files': files.toList()..sort(),
      }),
    ),
  );
}

/// End-to-end encrypted synchronisation of the vault through a file server
/// (WebDAV, e.g. the user's own Synology).
///
/// Every run: download `vault.json` → merge per item / folder (the newer
/// change wins, deletions travel as tombstones) → upload new attachments →
/// upload `vault.json` with `If-Match`. If two devices write at the same
/// moment, the second gets a conflict and simply runs again. Nothing on
/// the server is readable without the master password.
class SyncEngine {
  SyncEngine({
    required AppDatabase database,
    required CryptoService crypto,
    required AuthRepository auth,
    required VaultRepository vault,
  }) : _db = database,
       _crypto = crypto,
       _auth = auth,
       _vault = vault;

  static const format = 'g04passwort-sync';
  static const version = 1;
  static const folder = 'G04Passwort';
  static const docPath = '$folder/vault.json';
  static const filesFolder = '$folder/files';
  static const _configKey = 'sync_config';
  static const _configAad = 'g04passwort:sync-config:v1';
  static const _peopleKey = 'sync_people';
  static const _peopleAad = 'g04passwort:sync-people:v1';
  static const _keyAad = 'g04passwort:sync-key:v1';
  static const _checkPlain = 'g04passwort:sync-check:v1';

  final AppDatabase _db;
  final CryptoService _crypto;
  final AuthRepository _auth;
  final VaultRepository _vault;

  static String _itemAad(String id) => 'sync-item:$id';
  static String _folderAad(String id) => 'sync-folder:$id';
  static String _fileAad(String id) => 'sync-file:$id';
  static String filePath(String id) => '$filesFolder/$id.bin';

  // ---------------------------------------------------------------------------
  // Local configuration
  // ---------------------------------------------------------------------------

  /// The sync configuration of this device, `null` if not set up.
  Future<SyncConfig?> loadConfig() async {
    final raw = await _db.readMeta(_configKey);
    if (raw == null) return null;
    try {
      return SyncConfig.fromJson(
        await _crypto.decryptJson(raw, _auth.requireKey(), aad: _configAad),
      );
    } on VaultException {
      return null;
    }
  }

  Future<void> _saveConfig(SyncConfig config) async => _db.writeMeta(
    _configKey,
    await _crypto.encryptJson(
      config.toJson(),
      _auth.requireKey(),
      aad: _configAad,
    ),
  );

  /// The additional persons the owner invited (name and server password),
  /// stored encrypted with the vault key so invitations can be copied again.
  Future<List<({String name, String password})>> loadPeople() async {
    final raw = await _db.readMeta(_peopleKey);
    if (raw == null) return const [];
    try {
      final json =
          await _crypto.decryptJson(raw, _auth.requireKey(), aad: _peopleAad);
      return [
        for (final p in (json['people'] as List? ?? const []))
          (
            name: (p as Map)['n'] as String,
            password: p['p'] as String,
          ),
      ];
    } on Object {
      return const [];
    }
  }

  Future<void> savePeople(List<({String name, String password})> people) async {
    if (people.isEmpty) return _db.deleteMeta(_peopleKey);
    await _db.writeMeta(
      _peopleKey,
      await _crypto.encryptJson(
        {
          'people': [
            for (final p in people) {'n': p.name, 'p': p.password},
          ],
        },
        _auth.requireKey(),
        aad: _peopleAad,
      ),
    );
  }

  /// Stops syncing on this device. The data on the server is kept.
  Future<void> disconnect() => _db.deleteMeta(_configKey);

  // ---------------------------------------------------------------------------
  // Set-up
  // ---------------------------------------------------------------------------

  /// Connects this device to the server and runs the first sync.
  ///
  /// If the server is empty, a new sync key is created. If it already holds
  /// a vault, its [masterPassword] is required once (throws
  /// [SyncNeedsPasswordException] without it, and
  /// [InvalidMasterPasswordException] when it is wrong).
  Future<SyncResult> connect(
    SyncTransport transport, {
    required String url,
    required String username,
    required String password,
    String? masterPassword,
  }) async {
    final header = await _auth.readHeader();
    if (header == null) throw const VaultLockedException();
    await transport.ensureFolder(folder);
    await transport.ensureFolder(filesFolder);
    final remote = await transport.get(docPath);

    final Uint8List syncKey;
    if (remote == null) {
      syncKey = _crypto.randomBytes(CryptoService.keyLength);
    } else {
      final doc = _RemoteDoc.parse(remote.bytes);
      final key = doc.key;
      if (key == null) {
        throw const SyncException(
          'Die Sync-Datei auf dem Server ist beschädigt.',
        );
      }
      if (masterPassword == null) throw const SyncNeedsPasswordException();
      final wrapperKey = await _auth.unwrapKey(
        VaultHeader.fromJson(key['header'] as Map<String, dynamic>),
        masterPassword,
      );
      try {
        syncKey = await _crypto.decrypt(
          base64Decode(key['wrapped'] as String),
          wrapperKey,
          aad: utf8.encode(_keyAad),
        );
      } finally {
        CryptoService.wipe(wrapperKey);
      }
    }

    final config = SyncConfig(
      url: url,
      username: username,
      password: password,
      syncKey: syncKey,
      deviceId: base64UrlEncode(_crypto.randomBytes(12)),
      // A new server file is wrapped with this device's header below; an
      // existing key wrap stays with the device that wrote it.
      headerSeen: remote == null ? '' : header.wrappedVaultKey,
    );
    final result = await sync(transport, config);
    return result;
  }

  // ---------------------------------------------------------------------------
  // Sync
  // ---------------------------------------------------------------------------

  /// Runs one synchronisation. Retries automatically when another device
  /// wrote at the same moment.
  Future<SyncResult> sync(SyncTransport transport, SyncConfig config) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _run(transport, config);
      } on SyncConflictException {
        if (attempt >= 3) rethrow;
        await Future<void>.delayed(
          Duration(milliseconds: 300 + Random().nextInt(700)),
        );
      }
    }
  }

  Future<SyncResult> _run(SyncTransport transport, SyncConfig config) async {
    final result = SyncResult();
    final key = config.syncKey;
    final header = await _auth.readHeader();
    if (header == null) throw const VaultLockedException();

    final remote = await transport.get(docPath);
    final doc = remote == null ? _RemoteDoc() : _RemoteDoc.parse(remote.bytes);
    var changed = remote == null;

    // The server must belong to this vault.
    if (doc.check != null) {
      try {
        await _crypto.decryptString(doc.check!, key);
      } on VaultException {
        throw const SyncException(
          'Die Daten auf dem Server gehören zu einem anderen Tresor. '
          'Bitte die Synchronisation neu einrichten.',
        );
      }
    } else {
      doc.check = await _crypto.encryptString(_checkPlain, key);
      changed = true;
    }

    // Key wrap: written by this device when the server is new or when the
    // master password was changed here.
    if (doc.key == null || header.wrappedVaultKey != config.headerSeen) {
      doc.key = {
        'device': config.deviceId,
        'header': header.toJson()..remove('hint'),
        'wrapped': base64Encode(
          await _crypto.encrypt(
            key,
            _auth.requireKey(),
            aad: utf8.encode(_keyAad),
          ),
        ),
      };
      changed = true;
    }

    final tombstones = await _vault.readTombstones();

    // --- Items ---------------------------------------------------------------
    final localItems = {for (final i in _vault.items) i.id: i};
    final toSave = <VaultItem>[];
    for (final id in {
      ...doc.items.keys,
      ...localItems.keys,
      ...tombstones.items.keys,
    }) {
      final r = doc.items[id];
      final l = localItems[id];
      final localTime = l?.updatedAt.millisecondsSinceEpoch ??
          tombstones.items[id] ??
          -1;
      if (r != null && r.updated > localTime) {
        if (r.deleted) {
          if (l != null) {
            await _vault.applyRemoteItemDelete(
              id,
              DateTime.fromMillisecondsSinceEpoch(r.updated),
            );
            result.deleted++;
          }
        } else {
          try {
            toSave.add(
              VaultItem.fromJson(
                await _crypto.decryptJson(r.payload!, key, aad: _itemAad(id)),
              ),
            );
            result.downloaded++;
          } on VaultException {
            // Broken entry: keep the local state.
          }
        }
      } else if (localTime >= 0 && (r == null || r.updated < localTime)) {
        doc.items[id] = l != null
            ? _Entry(
                updated: localTime,
                payload: await _crypto.encryptJson(
                  l.toJson(),
                  key,
                  aad: _itemAad(id),
                ),
              )
            : _Entry(updated: localTime, deleted: true);
        result.uploaded++;
        changed = true;
      }
    }
    if (toSave.isNotEmpty) await _vault.saveAll(toSave);

    // --- Folders -------------------------------------------------------------
    final localFolders = {for (final f in _vault.folders) f.id: f};
    for (final id in {
      ...doc.folders.keys,
      ...localFolders.keys,
      ...tombstones.folders.keys,
    }) {
      final r = doc.folders[id];
      final l = localFolders[id];
      final localTime = l?.updatedAt.millisecondsSinceEpoch ??
          tombstones.folders[id] ??
          -1;
      if (r != null && r.updated > localTime) {
        if (r.deleted) {
          if (l != null) {
            await _vault.applyRemoteFolderDelete(
              id,
              DateTime.fromMillisecondsSinceEpoch(r.updated),
            );
            result.deleted++;
          }
        } else {
          try {
            await _vault.putFolder(
              VaultFolder.fromJson(
                await _crypto.decryptJson(
                  r.payload!,
                  key,
                  aad: _folderAad(id),
                ),
              ),
            );
            result.downloaded++;
          } on VaultException {
            // Broken entry: keep the local state.
          }
        }
      } else if (localTime >= 0 && (r == null || r.updated < localTime)) {
        doc.folders[id] = l != null
            ? _Entry(
                updated: localTime,
                payload: await _crypto.encryptJson(
                  l.toJson(),
                  key,
                  aad: _folderAad(id),
                ),
              )
            : _Entry(updated: localTime, deleted: true);
        result.uploaded++;
        changed = true;
      }
    }

    // --- Attachments (uploaded before vault.json references them) ------------
    for (final item in _vault.items) {
      for (final file in item.document?.attachments ?? const <AttachmentRef>[]) {
        final local = await _vault.hasAttachment(file.id);
        if (local && !doc.files.contains(file.id)) {
          final plain = await _vault.readAttachment(file.id);
          await transport.put(
            filePath(file.id),
            await _crypto.encrypt(
              plain,
              key,
              aad: utf8.encode(_fileAad(file.id)),
            ),
          );
          doc.files.add(file.id);
          result.files++;
          changed = true;
        } else if (!local && doc.files.contains(file.id)) {
          final remoteFile = await transport.get(filePath(file.id));
          if (remoteFile == null) continue;
          try {
            await _vault.putAttachment(
              file.id,
              await _crypto.decrypt(
                remoteFile.bytes,
                key,
                aad: utf8.encode(_fileAad(file.id)),
              ),
            );
            result.files++;
          } on VaultException {
            // Broken file: try again next time.
          }
        }
      }
    }

    if (changed) {
      await transport.put(
        docPath,
        doc.encode(),
        ifMatch: remote?.etag,
        ifNoneMatch: remote == null,
      );
    }
    await _saveConfig(
      config.copyWith(
        lastSync: DateTime.now(),
        headerSeen: header.wrappedVaultKey,
      ),
    );
    return result;
  }
}
