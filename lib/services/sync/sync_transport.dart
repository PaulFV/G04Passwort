import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/l10n/l10n.dart';

/// A file on the sync server.
class RemoteFile {
  const RemoteFile(this.bytes, this.etag);

  final Uint8List bytes;

  /// Version tag of the server, used for `If-Match` (may be missing).
  final String? etag;
}

/// Errors of the cloud sync. [message] is shown in the UI.
class SyncException implements Exception {
  const SyncException(this.messageDe, [this.details]);

  /// German source text (translation key).
  final String messageDe;

  /// Technical details for the log.
  final String? details;

  String get message => tr(messageDe);

  @override
  String toString() => 'SyncException: $messageDe ${details ?? ''}';
}

/// Wrong server user name or password.
class SyncAuthException extends SyncException {
  const SyncAuthException()
    : super('Benutzername oder Passwort für den Server ist falsch.');
}

/// Server not reachable (offline, wrong address, missing CORS setup).
class SyncNetworkException extends SyncException {
  const SyncNetworkException([String? details])
    : super(
        'Server nicht erreichbar. Prüfe Adresse und Internetverbindung '
        'und ob der Sync-Dienst auf der Synology läuft.',
        details,
      );
}

/// The file was changed by another device in the meantime.
class SyncConflictException extends SyncException {
  const SyncConflictException()
    : super('Die Daten wurden gleichzeitig geändert. Bitte erneut versuchen.');
}

/// Minimal file access the sync needs (implemented by WebDAV, faked in
/// tests).
abstract interface class SyncTransport {
  /// Downloads [path] or returns `null` if it does not exist.
  Future<RemoteFile?> get(String path);

  /// Uploads [bytes] to [path].
  ///
  /// With [ifMatch] the upload only succeeds if the file still has that
  /// version; with [ifNoneMatch] only if the file does not exist yet.
  /// Throws [SyncConflictException] otherwise.
  Future<void> put(
    String path,
    Uint8List bytes, {
    String? ifMatch,
    bool ifNoneMatch = false,
  });

  /// Creates the folder [path] if it does not exist.
  Future<void> ensureFolder(String path);
}

/// WebDAV over HTTPS, e.g. the G04Passwort sync container on a Synology.
///
/// Browsers need CORS for this (the web app runs on another domain); the
/// recommended server setup in docs/SYNOLOGY_SYNC.md answers it.
class WebDavTransport implements SyncTransport {
  WebDavTransport({
    required String baseUrl,
    required this.username,
    required this.password,
    http.Client? client,
  }) : baseUri = normalizeUrl(baseUrl),
       _client = client ?? http.Client();

  final Uri baseUri;
  final String username;
  final String password;
  final http.Client _client;

  /// Adds `https://` and a trailing slash: `nas.example.com` →
  /// `https://nas.example.com/`.
  static Uri normalizeUrl(String input) {
    var s = input.trim();
    if (!s.contains('://')) s = 'https://$s';
    if (!s.endsWith('/')) s = '$s/';
    final uri = Uri.parse(s);
    if (uri.host.isEmpty) {
      throw const SyncException('Bitte eine gültige Server-Adresse eingeben.');
    }
    return uri;
  }

  Map<String, String> get _auth => {
    'Authorization':
        'Basic ${base64Encode(utf8.encode('$username:$password'))}',
  };

  Uri _uri(String path, {bool noCache = false}) {
    final uri = baseUri.resolve(path);
    if (!noCache) return uri;
    // Avoids stale copies from the browser cache.
    return uri.replace(
      queryParameters: {'nc': '${DateTime.now().millisecondsSinceEpoch}'},
    );
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, String> headers = const {},
    Uint8List? body,
    bool noCache = false,
  }) async {
    final request = http.Request(method, _uri(path, noCache: noCache))
      ..headers.addAll(_auth)
      ..headers.addAll(headers);
    if (body != null) request.bodyBytes = body;
    try {
      final streamed = await _client
          .send(request)
          .timeout(const Duration(seconds: 60));
      return await http.Response.fromStream(streamed);
    } on SyncException {
      rethrow;
    } on Object catch (e) {
      throw SyncNetworkException('$e');
    }
  }

  void _check(http.Response r) {
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw const SyncAuthException();
    }
    if (r.statusCode == 412) throw const SyncConflictException();
    if (r.statusCode >= 300) {
      throw SyncException(
        'Der Server hat die Anfrage abgelehnt.',
        'HTTP ${r.statusCode}',
      );
    }
  }

  @override
  Future<RemoteFile?> get(String path) async {
    final r = await _send('GET', path, noCache: true);
    if (r.statusCode == 404) return null;
    _check(r);
    return RemoteFile(r.bodyBytes, r.headers['etag']);
  }

  @override
  Future<void> put(
    String path,
    Uint8List bytes, {
    String? ifMatch,
    bool ifNoneMatch = false,
  }) async {
    final r = await _send(
      'PUT',
      path,
      body: bytes,
      headers: {
        'Content-Type': 'application/octet-stream',
        if (ifMatch != null) 'If-Match': ifMatch,
        if (ifNoneMatch) 'If-None-Match': '*',
      },
    );
    _check(r);
  }

  @override
  Future<void> ensureFolder(String path) async {
    final r = await _send('MKCOL', path.endsWith('/') ? path : '$path/');
    // 405: exists already.
    if (r.statusCode == 405 || r.statusCode == 301) return;
    _check(r);
  }
}
