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

  /// Single-quoted YAML string with `$` escaped for Docker Compose.
  static String _yaml(String value) =>
      "'${value.replaceAll("'", "''").replaceAll(r'$', r'$$')}'";

  /// The compose file to paste into Container Manager → Project → Create.
  static String compose({
    required String username,
    required String password,
    String origin = appOrigin,
  }) =>
      '''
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
    entrypoint:
      - /bin/sh
      - -c
      - |
        set -e
        HASH="\$\$(printf '%s\\n' "\$\$SYNC_PASSWORD" | webdav bcrypt)"
        CFG=/tmp/webdav.yml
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
        cors:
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
