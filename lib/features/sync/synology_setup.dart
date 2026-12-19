/// Server side of the sync on a Synology (or any Docker host).
///
/// The app generates a Docker Compose project for Container Manager. It
/// runs the small WebDAV server `hacdias/webdav`, which answers the CORS
/// requests a browser app needs (Synology's own WebDAV package does not).
/// See docs/SYNOLOGY_SYNC.md for the full guide.
abstract final class SynologySetup {
  /// Origin of the published web app – the only site allowed to connect.
  static const appOrigin = 'https://paulfv.github.io';

  /// Container image (major version pinned).
  static const image = 'ghcr.io/hacdias/webdav:v6';

  /// Local port the container listens on (only reachable on the NAS itself;
  /// the DSM reverse proxy publishes it via HTTPS).
  static const port = 6065;

  /// Allowed characters of the server user name.
  static final validUser = RegExp(r'^[A-Za-z0-9._-]{3,32}$');

  /// Whether [name] is a usable server user name: allowed characters and at
  /// least one letter or digit (so it can never be `.`/`..`-like).
  static bool isValidUser(String name) =>
      validUser.hasMatch(name) && RegExp(r'[A-Za-z0-9]').hasMatch(name);

  /// A server user name derived from the name of the person (lower case,
  /// spaces become dots, other invalid characters are dropped). Empty when
  /// nothing usable remains.
  static String suggestUser(String name) {
    final cleaned = name
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), '.')
        .replaceAll(RegExp(r'[^a-z0-9._-]'), '');
    final cut = cleaned.length > 32 ? cleaned.substring(0, 32) : cleaned;
    return isValidUser(cut) ? cut : '';
  }

  /// Most additional people one server can hold in the generated project.
  static const maxExtraUsers = 8;

  /// Single-quoted YAML string with `$` escaped for Docker Compose.
  static String _yaml(String value) =>
      "'${value.replaceAll("'", "''").replaceAll(r'$', r'$$')}'";

  /// The compose file to paste into Container Manager → Project → Create.
  ///
  /// [username]/[password] is the first (main) user. Its data stays in the
  /// root of the volume – exactly as in projects created by earlier
  /// versions, so an existing server keeps its vault.
  ///
  /// Every entry of [extraUsers] gets its own login and its own folder
  /// (`/data/users/<name>`), so each person has a separate vault. The main
  /// user is denied access to `/users/`, so nobody can see or delete the
  /// data of another person. Without [extraUsers] the result is identical to
  /// the single-user project.
  static String compose({
    required String username,
    required String password,
    List<({String username, String password})> extraUsers = const [],
    String origin = appOrigin,
  }) {
    final extras = checkUsers(username, extraUsers);
    final env = StringBuffer();
    final hashes = StringBuffer();
    final users = StringBuffer();
    for (var i = 0; i < extras.length; i++) {
      final n = i + 1;
      env.write(
        '      SYNC_USER_$n: ${_yaml(extras[i].username)}\n'
        '      SYNC_PASSWORD_$n: ${_yaml(extras[i].password)}\n',
      );
      hashes.write(
        '        mkdir -p "/data/users/\$\$SYNC_USER_$n"\n'
        '        HASH_$n="\$\$(printf \'%s\\n\' "\$\$SYNC_PASSWORD_$n" | webdav bcrypt)"\n',
      );
      users.write(
        '          - username: "\$\$SYNC_USER_$n"\n'
        '            password: "{bcrypt}\$\$HASH_$n"\n'
        '            directory: "/data/users/\$\$SYNC_USER_$n"\n',
      );
    }
    final deny = extras.isEmpty
        ? ''
        : '            rules:\n'
              '              - path: /users/\n'
              '                permissions: none\n';
    return '''
# G04Passwort – Sync-Server (Synology Container Manager > Projekt)
# Speichert nur verschlüsselte Daten. Passwort nicht weitergeben.
services:
  g04sync:
    image: $image
    container_name: g04sync
    restart: unless-stopped
    ports:
      - "127.0.0.1:$port:$port"
    volumes:
      - g04sync-data:/data
    environment:
      SYNC_USER: ${_yaml(username)}
      SYNC_PASSWORD: ${_yaml(password)}
      SYNC_ORIGIN: ${_yaml(origin)}
$env    entrypoint:
      - /bin/sh
      - -c
      - |
        set -e
        HASH="\$\$(printf '%s\\n' "\$\$SYNC_PASSWORD" | webdav bcrypt)"
$hashes        CFG=/tmp/webdav.yml
        touch "\$\$CFG" 2>/dev/null || CFG=/data/.webdav.yml
        cat > "\$\$CFG" <<EOF
        address: 0.0.0.0
        port: $port
        directory: /data
        behind_proxy: true
        permissions: CRUD
        users:
          - username: "\$\$SYNC_USER"
            password: "{bcrypt}\$\$HASH"
$deny$users        cors:
          enabled: true
          credentials: true
          allowed_origins:
            - "\$\$SYNC_ORIGIN"
          exposed_headers:
            - ETag
        EOF
        exec webdav -c "\$\$CFG"

volumes:
  g04sync-data:
''';
  }

  /// Validates the main user and [extraUsers] and returns the extras.
  ///
  /// Throws [ArgumentError] for an invalid name, a duplicate (names are
  /// compared case-insensitively) or too many people.
  static List<({String username, String password})> checkUsers(
    String username,
    List<({String username, String password})> extraUsers,
  ) {
    if (extraUsers.length > maxExtraUsers) {
      throw ArgumentError('Höchstens $maxExtraUsers weitere Benutzer');
    }
    final seen = <String>{};
    for (final name in [username, ...extraUsers.map((u) => u.username)]) {
      if (!isValidUser(name)) {
        throw ArgumentError.value(name, 'username', 'Ungültiger Benutzername');
      }
      if (!seen.add(name.toLowerCase())) {
        throw ArgumentError.value(name, 'username', 'Benutzername doppelt');
      }
    }
    return extraUsers;
  }
}
