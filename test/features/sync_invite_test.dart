import 'package:flutter_test/flutter_test.dart';
import 'package:g04passwort/features/sync/sync_invite.dart';

void main() {
  const server = 'https://sv2jzxy1epmig64x.myfritz.net:7443';

  test('ganze Nachricht liefert auch das Server-Passwort', () {
    final link = const SyncInvite(server: server, user: 'anna').toUri();
    final de = SyncInvite.tryParse(
      'Einladung für anna:\n$link\nServer-Passwort: AbC123xyz789\nLösche sie.',
    );
    expect(de?.password, 'AbC123xyz789');
    final en = SyncInvite.tryParse('$link\nServer password: QwE456\n');
    expect(en?.password, 'QwE456');
    // Der Link allein enthält kein Passwort.
    expect(SyncInvite.tryParse(link.toString())?.password, isNull);
  });

  test('Einladungs-Link enthält Server und Benutzername, kein Passwort', () {
    final link = const SyncInvite(server: server, user: 'anna').toUri();
    expect(link.toString(), startsWith(SyncInvite.appUrl));
    expect(link.queryParameters, {'sync': server, 'user': 'anna'});
    expect(link.toString().toLowerCase(), isNot(contains('password')));
  });

  test('Link wird wieder gelesen (auch inmitten einer Nachricht)', () {
    final link = const SyncInvite(server: server, user: 'ben.k').toUri();
    final text = 'Hallo!\nEinladung zu G04Passwort:\n$link\nBis später';
    final invite = SyncInvite.tryParse(text);
    expect(invite, isNotNull);
    expect(invite!.server, server);
    expect(invite.user, 'ben.k');
    expect(invite.host, 'sv2jzxy1epmig64x.myfritz.net');
  });

  test('ungültige oder unsichere Einladungen werden abgelehnt', () {
    String link(String s, String u) =>
        '${SyncInvite.appUrl}?sync=${Uri.encodeQueryComponent(s)}&user=$u';
    expect(SyncInvite.tryParse(''), isNull);
    expect(SyncInvite.tryParse('https://example.org/'), isNull);
    // Benutzername ungültig
    expect(SyncInvite.tryParse(link(server, '..')), isNull);
    expect(SyncInvite.tryParse(link(server, 'a%20b')), isNull);
    // Nur https
    expect(SyncInvite.tryParse(link('http://nas.local:6065', 'anna')), isNull);
    // Fehlender Benutzer
    expect(
      SyncInvite.tryParse('${SyncInvite.appUrl}?sync=${Uri.encodeQueryComponent(server)}'),
      isNull,
    );
  });
}
