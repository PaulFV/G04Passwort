import 'package:flutter/foundation.dart';

import '../../services/sync/sync_transport.dart';
import 'synology_setup.dart';

/// An invitation to a person's access on the sync server: server address and
/// user name, optionally the server password.
///
/// Link: `https://paulfv.github.io/G04Passwort/?sync=<server>&user=<name>`.
/// The link never contains the password: it is a separate line of the
/// invitation message (`Server-Passwort: …`), so it does not end up in a
/// browser address bar, history or a web server log. Opening the link only
/// pre-fills the form; pasting the whole message also fills in the password.
/// Nothing is connected before the person taps "Verbinden".
@immutable
class SyncInvite {
  const SyncInvite({required this.server, required this.user, this.password});

  /// Address of the web app the link opens.
  static const appUrl = 'https://paulfv.github.io/G04Passwort/';

  /// Server address as the person types it (e.g. `https://name.example:7443`).
  final String server;
  final String user;

  /// Server password from the invitation message (null for a bare link).
  final String? password;

  /// Host name shown to the person so they can recognise the server.
  String get host => WebDavTransport.normalizeUrl(server).host;

  /// The link to send to the person.
  Uri toUri() => Uri.parse(
    appUrl,
  ).replace(queryParameters: {'sync': server, 'user': user});

  /// The first valid invitation link found in [text] (a pasted link or a
  /// whole message that contains one), or null.
  ///
  /// Only `https` servers and valid user names are accepted.
  static SyncInvite? tryParse(String text) {
    for (final match in RegExp(r'https?://[^\s<>"]+').allMatches(text)) {
      final uri = Uri.tryParse(match[0]!);
      final server = uri?.queryParameters['sync'];
      final user = uri?.queryParameters['user'];
      if (server == null || user == null) continue;
      if (!SynologySetup.isValidUser(user)) continue;
      try {
        final target = WebDavTransport.normalizeUrl(server);
        if (target.scheme != 'https') continue;
        return SyncInvite(
          server: server.trim(),
          user: user,
          password: _passwordRe.firstMatch(text)?[1],
        );
      } on Object {
        continue;
      }
    }
    return null;
  }

  static final _passwordRe = RegExp(
    r'(?:Server-Passwort|Server password):\s*(\S+)',
    caseSensitive: false,
  );

  // --- Invitation in the address the web app was opened with ----------------

  static bool? _pending;

  /// True while the app was opened with an invitation link that the setup
  /// screen has not yet taken over. Used to lead the person there after the
  /// first unlock.
  static bool get pending => _pending ??= fromLaunch() != null;

  /// The setup screen has taken over the invitation.
  static void consume() => _pending = false;

  /// The invitation the web app was opened with (web only).
  static SyncInvite? fromLaunch() =>
      kIsWeb ? tryParse(Uri.base.toString()) : null;
}
