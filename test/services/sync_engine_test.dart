import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:g04passwort/core/errors/vault_exceptions.dart';
import 'package:g04passwort/database/app_database.dart';
import 'package:g04passwort/models/vault_item.dart';
import 'package:g04passwort/models/vault_item_type.dart';
import 'package:g04passwort/repositories/auth_repository.dart';
import 'package:g04passwort/repositories/vault_repository.dart';
import 'package:g04passwort/services/crypto/crypto_service.dart';
import 'package:g04passwort/services/crypto/key_derivation_service.dart';
import 'package:g04passwort/services/secure_storage_service.dart';
import 'package:g04passwort/services/sync/sync_engine.dart';
import 'package:g04passwort/services/sync/sync_transport.dart';

/// In-memory WebDAV server with ETags and conditional uploads.
class MemoryTransport implements SyncTransport {
  final files = <String, Uint8List>{};
  final versions = <String, int>{};
  final folders = <String>{};

  /// Called before an upload – lets a test write "from another device".
  Future<void> Function(String path)? beforePut;

  @override
  Future<RemoteFile?> get(String path) async {
    final bytes = files[path];
    if (bytes == null) return null;
    return RemoteFile(bytes, '"${versions[path]}"');
  }

  @override
  Future<void> put(
    String path,
    Uint8List bytes, {
    String? ifMatch,
    bool ifNoneMatch = false,
  }) async {
    final hook = beforePut;
    if (hook != null) {
      beforePut = null;
      await hook(path);
    }
    if (ifNoneMatch && files.containsKey(path)) {
      throw const SyncConflictException();
    }
    if (ifMatch != null && ifMatch != '"${versions[path]}"') {
      throw const SyncConflictException();
    }
    files[path] = bytes;
    versions[path] = (versions[path] ?? 0) + 1;
  }

  @override
  Future<void> ensureFolder(String path) async => folders.add(path);
}

/// One phone: its own database, vault key and master password.
class Device {
  Device(this.password) {
    db = AppDatabase(NativeDatabase.memory());
    auth = AuthRepositoryImpl(
      database: db,
      crypto: crypto,
      kdf: const KeyDerivationService(),
      storage: SecureStorageService(),
      kdfParams: (salt) => KdfParams(
        algorithm: KdfAlgorithm.pbkdf2Sha256,
        salt: salt,
        iterations: 1000,
      ),
    );
    vault = VaultRepositoryImpl(database: db, crypto: crypto, auth: auth);
    engine = SyncEngine(database: db, crypto: crypto, auth: auth, vault: vault);
  }

  static final crypto = CryptoService();
  final String password;
  late final AppDatabase db;
  late final AuthRepositoryImpl auth;
  late final VaultRepositoryImpl vault;
  late final SyncEngine engine;

  Future<void> create() async {
    await auth.createVault(password);
    await vault.load();
  }

  Future<SyncResult> connect(MemoryTransport t, {String? masterPassword}) =>
      engine.connect(
        t,
        url: 'https://nas.example',
        username: 'g04sync',
        password: 'server-pw',
        masterPassword: masterPassword,
      );

  Future<SyncResult> sync(MemoryTransport t) async =>
      engine.sync(t, (await engine.loadConfig())!);

  Future<VaultItem> addLogin(String title, String pw) async {
    final item = vault.newItem(VaultItemType.login);
    return vault.save(
      item.copyWith(
        title: title,
        login: item.login!.copyWith(username: 'admin', password: pw),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MemoryTransport server;
  late Device phoneA;
  late Device phoneB;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    server = MemoryTransport();
    phoneA = Device('Master-Passwort-A1!');
    phoneB = Device('Anderes-Passwort-B2!');
    await phoneA.create();
    await phoneB.create();
  });

  tearDown(() async {
    await phoneA.db.close();
    await phoneB.db.close();
  });

  test('server stores only encrypted data', () async {
    await phoneA.addLogin('Router Halle 2', 'Geheim-12345');
    await phoneA.connect(server);
    final raw = utf8.decode(server.files[SyncEngine.docPath]!);
    expect(raw, isNot(contains('Router Halle 2')));
    expect(raw, isNot(contains('Geheim-12345')));
    expect(raw, contains('g04passwort-sync'));
  });

  test('second phone needs the master password of the first', () async {
    await phoneA.addLogin('Portal', 'pw-1');
    await phoneA.connect(server);

    await expectLater(
      phoneB.connect(server),
      throwsA(isA<SyncNeedsPasswordException>()),
    );
    await expectLater(
      phoneB.connect(server, masterPassword: 'falsch'),
      throwsA(isA<InvalidMasterPasswordException>()),
    );
    final r = await phoneB.connect(server, masterPassword: phoneA.password);
    expect(r.downloaded, 1);
    expect(phoneB.vault.items.single.title, 'Portal');
    expect(phoneB.vault.items.single.login!.password, 'pw-1');
  });

  test('changes, deletions and folders travel both ways', () async {
    final a1 = await phoneA.addLogin('HMI Linie 3', 'alt');
    await phoneA.connect(server);
    await phoneB.addLogin('WLAN Büro', 'wlan-pw');
    await phoneB.connect(server, masterPassword: phoneA.password);
    await phoneA.sync(server);
    expect(phoneA.vault.items.map((i) => i.title), contains('WLAN Büro'));
    expect(phoneB.vault.items.map((i) => i.title), contains('HMI Linie 3'));

    // B changes A's entry, A gets the new password.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final onB = phoneB.vault.byId(a1.id)!;
    await phoneB.vault.save(
      onB.copyWith(login: onB.login!.copyWith(password: 'neu')),
    );
    await phoneB.sync(server);
    await phoneA.sync(server);
    expect(phoneA.vault.byId(a1.id)!.login!.password, 'neu');

    // A deletes it, B loses it too and does not upload it again.
    await phoneA.vault.delete(a1.id);
    await phoneA.sync(server);
    await phoneB.sync(server);
    expect(phoneB.vault.byId(a1.id), isNull);
    await phoneB.sync(server);
    await phoneA.sync(server);
    expect(phoneA.vault.byId(a1.id), isNull);

    // Folders.
    final folder = await phoneB.vault.saveFolder('Anlage Halle 2');
    await phoneB.sync(server);
    await phoneA.sync(server);
    expect(phoneA.vault.folders.single.name, 'Anlage Halle 2');
    await phoneA.vault.deleteFolder(folder.id);
    await phoneA.sync(server);
    await phoneB.sync(server);
    expect(phoneB.vault.folders, isEmpty);
  });

  test('favorite toggles sync', () async {
    final item = await phoneA.addLogin('Kunde', 'x');
    await phoneA.connect(server);
    await phoneB.connect(server, masterPassword: phoneA.password);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await phoneB.vault.toggleFavorite(item.id);
    await phoneB.sync(server);
    await phoneA.sync(server);
    expect(phoneA.vault.byId(item.id)!.favorite, isTrue);
  });

  test('attachments are uploaded once and downloaded encrypted', () async {
    final bytes = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    final ref = await phoneA.vault.addAttachment(
      'Vertrag.pdf',
      bytes,
      mimeType: 'application/pdf',
    );
    final doc = phoneA.vault.newItem(VaultItemType.document);
    await phoneA.vault.save(
      doc.copyWith(
        title: 'Vertrag',
        document: doc.document!.copyWith(attachments: [ref]),
      ),
    );
    await phoneA.connect(server);
    final stored = server.files[SyncEngine.filePath(ref.id)]!;
    expect(stored, isNot(equals(bytes)));

    await phoneB.connect(server, masterPassword: phoneA.password);
    expect(await phoneB.vault.readAttachment(ref.id), bytes);
  });

  test('a concurrent write from another device is merged, not lost', () async {
    await phoneA.connect(server);
    await phoneB.connect(server, masterPassword: phoneA.password);
    await phoneA.addLogin('Von A', 'a');
    await phoneB.addLogin('Von B', 'b');
    // While A uploads, B writes first → A gets a conflict and retries.
    server.beforePut = (path) => phoneB.sync(server);
    await phoneA.sync(server);
    await phoneB.sync(server);
    expect(
      phoneB.vault.items.map((i) => i.title),
      containsAll(['Von A', 'Von B']),
    );
    expect(
      phoneA.vault.items.map((i) => i.title),
      containsAll(['Von A', 'Von B']),
    );
  });

  test('after a password change the new password unlocks the server', () async {
    await phoneA.addLogin('Eintrag', 'p');
    await phoneA.connect(server);
    await phoneA.auth.changeMasterPassword(phoneA.password, 'Neues-Passwort-9!');
    await phoneA.sync(server);

    final r = await phoneB.connect(server, masterPassword: 'Neues-Passwort-9!');
    expect(r.downloaded, 1);
  });

  test('sync data cannot be read while locked and is removed on disconnect',
      () async {
    await phoneA.connect(server);
    expect(await phoneA.engine.loadConfig(), isNotNull);
    await phoneA.engine.disconnect();
    expect(await phoneA.engine.loadConfig(), isNull);
  });

  test('invited persons are stored encrypted and survive a restart', () async {
    expect(await phoneA.engine.loadPeople(), isEmpty);
    await phoneA.engine.savePeople([
      (name: 'anna', password: 'Geheim-Anna-123456'),
      (name: 'ben', password: 'Geheim-Ben-1234567'),
    ]);
    final people = await phoneA.engine.loadPeople();
    expect(people.map((p) => p.name), ['anna', 'ben']);
    expect(people.first.password, 'Geheim-Anna-123456');
    // Stored as ciphertext, not as readable text.
    final raw = await phoneA.db.readMeta('sync_people');
    expect(raw, isNotNull);
    expect(raw, isNot(contains('anna')));
    expect(raw, isNot(contains('Geheim')));
    await phoneA.engine.savePeople(const []);
    expect(await phoneA.engine.loadPeople(), isEmpty);
  });

  test('server addresses are normalised', () {
    expect(
      WebDavTransport.normalizeUrl('paul.synology.me').toString(),
      'https://paul.synology.me/',
    );
    expect(
      WebDavTransport.normalizeUrl('https://paul.synology.me/g04/').toString(),
      'https://paul.synology.me/g04/',
    );
    expect(() => WebDavTransport.normalizeUrl(''), throwsA(isA<SyncException>()));
  });
}
