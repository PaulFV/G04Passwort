# Datenschutzerklärung – G04Passwort

G04Passwort ist ein Passwort-Tresor, der deine Daten ausschließlich auf deinem Gerät verschlüsselt speichert. Es gibt kein Konto, keinen Server von G04Passwort, kein Tracking und keine Werbung.

## 1. Verantwortlicher

Verantwortlich für diese App: PaulFV.
Kontakt: über GitHub – https://github.com/PaulFV

## 2. Grundsatz: Deine Daten bleiben bei dir

Alle Einträge (Passwörter, Kreditkarten, Dokumente, Notizen, 2FA-Schlüssel, Ordner, Anhänge) werden lokal auf deinem Gerät gespeichert und mit AES-256-GCM verschlüsselt. Der Schlüssel wird aus deinem Master-Passwort abgeleitet (Argon2id bzw. PBKDF2) und verlässt dein Gerät nie.

PaulFV hat keinen Zugriff auf deine Daten und kann sie weder einsehen noch wiederherstellen. Es werden keine Inhalte an PaulFV oder Dritte übertragen.

## 3. Keine Analyse, kein Tracking, keine Werbung

G04Passwort verwendet keine Analyse- oder Tracking-Dienste, keine Werbe-Netzwerke, keine Crash-Reporting-Dienste und keine Cookies zu Tracking-Zwecken. Schriften und Programmteile sind in der App enthalten und werden nicht von fremden Servern (z. B. Google Fonts) geladen.

## 4. Lokale Speicherung

Android/iOS/Desktop: verschlüsselte SQLite-Datenbank im App-Speicher sowie der Schlüsselbund (Keychain/Keystore) für Einstellungen und – nur wenn du es aktivierst – den Schlüssel für das Entsperren per Biometrie.

Web-App: verschlüsselte Datenbank im Speicher deines Browsers (IndexedDB) und lokaler Browser-Speicher für Einstellungen. Diese Daten werden nur für die Funktion der App benötigt (Art. 6 Abs. 1 lit. b DSGVO bzw. § 25 Abs. 2 Nr. 2 TDDDG) und verlassen den Browser nicht.

## 5. Hosting der Web-App (GitHub Pages)

Die Web-App wird über GitHub Pages bereitgestellt (GitHub Inc., 88 Colin P. Kelly Jr. Street, San Francisco, CA 94107, USA; Tochter der Microsoft Corporation). Beim Aufruf verarbeitet GitHub technisch notwendige Verbindungsdaten wie IP-Adresse, Zeitpunkt und Browser-Informationen in Server-Logs, um die Seite auszuliefern und abzusichern (Art. 6 Abs. 1 lit. f DSGVO). Deine Tresor-Inhalte werden dabei nicht übertragen.

Die Übermittlung in die USA stützt sich auf das EU-US Data Privacy Framework. Details: https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement

Die Android-Test-Version wird über GitHub Releases heruntergeladen; dabei gilt dasselbe.

## 6. Biometrie, Zwischenablage, Bildschirm

Fingerabdruck und Face ID werden vom Betriebssystem geprüft. Die App erhält nur die Information „erfolgreich“ oder „nicht erfolgreich“ – niemals biometrische Daten.

Web-App: Face ID bzw. Fingerabdruck wird über einen Passkey (WebAuthn) genutzt. Der Passkey liegt im Schlüsselbund deines Geräts (z. B. iCloud-Schlüsselbund oder Google Passwortmanager) und kann darüber zwischen deinen eigenen Geräten synchronisiert werden. Er liefert nach erfolgreicher Prüfung nur einen geheimen Wert, mit dem die App den Tresor-Schlüssel lokal verschlüsselt. Es wird nichts an PaulFV oder einen Server übertragen. Den Passkey kannst du jederzeit in den Passwort-Einstellungen deines Geräts löschen.

Kopierte Passwörter werden nach der eingestellten Zeit automatisch aus der Zwischenablage gelöscht. Der Screenshot-Schutz verhindert, dass Inhalte in Bildschirmfotos oder der App-Übersicht erscheinen.

## 7. Dateien, Backup und Import

Backups (.g04vault), CSV-Import und -Export sowie Dokument-Anhänge werden nur auf dein ausdrückliches Kommando lokal gelesen bzw. gespeichert. Ein verschlüsseltes Backup kann nur mit deinem Master-Passwort geöffnet werden. Ein CSV-Export ist unverschlüsselt – bewahre ihn sicher auf und lösche ihn nach Gebrauch.

## 8. Synchronisation über deinen eigenen Server

Nur wenn du sie einrichtest, gleicht die App deinen Tresor über einen von dir angegebenen WebDAV-Server ab, z. B. deine eigene Synology. Übertragen werden ausschließlich auf deinem Gerät verschlüsselte Einträge, Ordner und Anhänge (AES-256-GCM), technische Angaben wie Kennungen und Änderungszeitpunkte sowie der mit deinem Master-Passwort geschützte Schlüssel. Der Server kann die Inhalte nicht lesen.

Die Zugangsdaten zum Server werden verschlüsselt auf deinem Gerät gespeichert. Für den Betrieb des Servers bist du selbst verantwortlich; PaulFV erhält dabei keine Daten. Rechtsgrundlage ist Art. 6 Abs. 1 lit. b DSGVO. Du kannst die Synchronisation jederzeit unter Cloud-Synchronisation beenden und die Daten auf dem Server löschen.

## 9. Geplante Funktionen

Synchronisation über Google Drive, OneDrive oder iCloud sowie eine Leak-Prüfung sind vorbereitet, aber noch nicht aktiv. Sie werden nur nach deiner ausdrücklichen Aktivierung genutzt; dabei würden ausschließlich verschlüsselte Daten übertragen. Diese Erklärung wird vorher entsprechend ergänzt.

## 10. Löschen deiner Daten

Du kannst alle Daten jederzeit selbst löschen: Einstellungen → „Tresor zurücksetzen“, App deinstallieren bzw. in der Web-App die Websitedaten des Browsers löschen.

## 11. Deine Rechte

Du hast nach der DSGVO das Recht auf Auskunft, Berichtigung, Löschung, Einschränkung der Verarbeitung, Datenübertragbarkeit und Widerspruch sowie ein Beschwerderecht bei einer Datenschutz-Aufsichtsbehörde. Da PaulFV keine personenbezogenen Daten von dir speichert, liegen alle Daten ausschließlich in deiner Hand. Für Daten in Server-Logs von GitHub wende dich an GitHub.

*Stand: 19. Dezember 2026*
