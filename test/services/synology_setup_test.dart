import 'package:flutter_test/flutter_test.dart';
import 'package:g04passwort/features/sync/synology_setup.dart';

void main() {
  const main = 'g04sync';
  const pass = 'MainPassword123456';

  group('SynologySetup.compose', () {
    test('Einzelbenutzer: keine Zusatz-Ordner, keine Sperrregel', () {
      final c = SynologySetup.compose(username: main, password: pass);
      expect(c, contains("SYNC_USER: 'g04sync'"));
      expect(c, contains('directory: /data\n'));
      expect(c, isNot(contains('/data/users')));
      expect(c, isNot(contains('rules:')));
      expect(c, isNot(contains('SYNC_USER_1')));
    });

    test('weitere Personen: eigener Ordner und eigenes Passwort', () {
      final c = SynologySetup.compose(
        username: main,
        password: pass,
        extraUsers: [
          (username: 'anna', password: 'AnnaPassword123456'),
          (username: 'ben.k', password: 'BenPassword123456'),
        ],
      );
      expect(c, contains("SYNC_USER_1: 'anna'"));
      expect(c, contains("SYNC_PASSWORD_1: 'AnnaPassword123456'"));
      expect(c, contains("SYNC_USER_2: 'ben.k'"));
      expect(c, contains(r'mkdir -p "/data/users/$$SYNC_USER_1"'));
      expect(c, contains(r'HASH_2="$$(printf'));
      expect(c, contains(r'directory: "/data/users/$$SYNC_USER_1"'));
      expect(c, contains(r'directory: "/data/users/$$SYNC_USER_2"'));
      // Der Hauptbenutzer darf die Ordner der anderen nicht sehen.
      expect(c, contains('- path: /users/\n'));
      expect(c, contains('permissions: none'));
      // Das Passwort des Hauptbenutzers bleibt im Wurzelordner des Volumes.
      expect('directory: /data\n'.allMatches(c), hasLength(1));
    });

    test('Dollarzeichen im Passwort werden für Compose verdoppelt', () {
      final c = SynologySetup.compose(
        username: main,
        password: pass,
        extraUsers: [(username: 'anna', password: r'A$b')],
      );
      expect(c, contains(r"SYNC_PASSWORD_1: 'A$$b'"));
    });

    test('doppelte, ungültige und zu viele Benutzer werden abgelehnt', () {
      expect(
        () => SynologySetup.compose(
          username: main,
          password: pass,
          extraUsers: [(username: 'G04SYNC', password: 'x' * 24)],
        ),
        throwsArgumentError,
      );
      expect(
        () => SynologySetup.compose(
          username: main,
          password: pass,
          extraUsers: [
            (username: 'anna', password: 'x' * 24),
            (username: 'Anna', password: 'y' * 24),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => SynologySetup.compose(
          username: main,
          password: pass,
          extraUsers: [(username: '...', password: 'x' * 24)],
        ),
        throwsArgumentError,
      );
      expect(
        () => SynologySetup.compose(
          username: main,
          password: pass,
          extraUsers: [
            for (var i = 0; i < SynologySetup.maxExtraUsers + 1; i++)
              (username: 'person$i', password: 'x' * 24),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('Benutzername wird aus dem Namen der Person vorgeschlagen', () {
      expect(SynologySetup.suggestUser('Anna'), 'anna');
      expect(SynologySetup.suggestUser('  Anna Maria '), 'anna.maria');
      expect(SynologySetup.suggestUser('Jürgen'), 'jrgen');
      expect(SynologySetup.suggestUser('Jo'), '');
      expect(SynologySetup.suggestUser('日本語'), '');
      expect(SynologySetup.suggestUser('x' * 40), hasLength(32));
    });

    test('Benutzernamen: nur erlaubte Zeichen, mindestens ein Buchstabe', () {
      expect(SynologySetup.isValidUser('anna'), isTrue);
      expect(SynologySetup.isValidUser('a.b-c_1'), isTrue);
      expect(SynologySetup.isValidUser('..'), isFalse);
      expect(SynologySetup.isValidUser('...'), isFalse);
      expect(SynologySetup.isValidUser('ab'), isFalse);
      expect(SynologySetup.isValidUser('anna/../x'), isFalse);
      expect(SynologySetup.isValidUser('anna maria'), isFalse);
    });
  });
}
