# G04Passwort über die eigene Synology synchronisieren

Mit dieser Anleitung gleichen zwei oder mehr Geräte (z. B. zwei iPhones mit der
Web-App) ihren Tresor über deine Synology ab – zu Hause und unterwegs.

**Sicherheit in Kürze**

- Auf der Synology liegen nur Daten, die schon auf dem Handy mit AES-256-GCM
  verschlüsselt wurden. Ohne dein Master-Passwort kann niemand etwas damit
  anfangen – auch nicht die Synology.
- Die Web-App läuft auf `https://paulfv.github.io`. Browser erlauben ihr nur den
  Zugriff auf Server, die das ausdrücklich freigeben (CORS). Der WebDAV-Dienst
  aus dem Synology-Paketzentrum kann das nicht. Deshalb läuft ein kleiner,
  fertiger WebDAV-Server ([hacdias/webdav](https://github.com/hacdias/webdav))
  als Container, der nur Anfragen von der G04Passwort-App annimmt.
- Von außen erreichbar ist nur dieser Sync-Dienst über HTTPS (Port 443 oder, wenn
  der belegt ist, z. B. 7443) – nicht die DSM-Oberfläche.

Getestet für DSM 7.2 (z. B. DS916+). Benötigt das Paket **Container Manager**.

---

## Schritt 1 – Adresse für unterwegs (DDNS)

1. **Systemsteuerung → Externer Zugriff → DDNS → Hinzufügen**
2. Dienstanbieter **Synology**, Hostname z. B. `paul-g04` → ergibt
   `paul-g04.synology.me`.
3. „Zertifikat von Let's Encrypt erhalten“ anhaken (falls angeboten) → **OK**.

Falls kein Zertifikat erstellt wurde: **Systemsteuerung → Sicherheit →
Zertifikat → Hinzufügen → Neues Zertifikat → Von Let's Encrypt** mit dem
Domainnamen `paul-g04.synology.me`. Meldet DSM, dass Port 80 erreichbar sein
muss, gib ihn in der FritzBox frei (Schritt 4). **Lass ihn offen**: Let's Encrypt
erneuert das Zertifikat etwa alle 60 Tage über Port 80.

> **Alternative: MyFRITZ-Adresse.** Hast du eine FritzBox, kannst du statt der
> Synology-DDNS den MyFRITZ-Namen (`<kennung>.myfritz.net`, FritzBox →
> Internet → MyFRITZ-Konto) verwenden und dafür ein Let's-Encrypt-Zertifikat
> erstellen. Das ist nötig, wenn die Synology-DDNS eine andere (veraltete)
> IP meldet als die FritzBox. Das ist z. B. der Fall, wenn im Netz noch ein
> zweiter Router eines anderen Anbieters hängt. Pro Synology ist nur ein
> DDNS-Hostname möglich. Ein zweiter Name geht nicht.
> Das DDNS-Standardzertifikat bleibt unverändert; das neue Zertifikat weist
> du nur der Reverse-Proxy-Regel zu (Schritt 3).

## Schritt 2 – Sync-Server als Container

1. In der App: **Mehr → Cloud Sync**. Schalte dort den Schalter **„Ich bin der
   Besitzer der Synology“** ein (nur du, die anderen brauchen ihn nicht) und
   öffne **Synology / WebDAV**.
2. Im Bildschirm „Synology verbinden“ erscheint der Bereich **„2. Nur für den
   Besitzer der Synology“**. Klapp ihn auf, lass den Benutzernamen (`g04sync`)
   stehen und tippe **„Sicheres Passwort erzeugen“** (oder nimm ein eigenes mit
   mindestens 12 Zeichen). Das ist das *Server*-Passwort,
   nicht dein Master-Passwort. Notiere es – das zweite Handy braucht es.
3. **„Projekt für die Synology anzeigen“ → Kopieren.**
4. Auf der Synology: **Paketzentrum → Container Manager** installieren.
5. **Container Manager → Projekt → Erstellen**
   - Projektname: `g04sync`
   - Pfad: z. B. `/docker/g04sync` (Ordner anlegen lassen)
   - Quelle: **„docker-compose.yml erstellen“** → kopierten Text einfügen
   - **Weiter** → **Fertig**. Das Image wird geladen und der Container startet.

Der Container lauscht nur auf der Synology selbst (`127.0.0.1:6065`). Die Daten
liegen im Docker-Volume `g04sync-data`.

<details>
<summary>So sieht das erzeugte Projekt aus</summary>

```yaml
services:
  g04sync:
    image: ghcr.io/hacdias/webdav:v6
    container_name: g04sync
    restart: unless-stopped
    ports:
      - "127.0.0.1:6065:6065"
    volumes:
      - g04sync-data:/data
    environment:
      SYNC_USER: 'g04sync'
      SYNC_PASSWORD: '<dein Server-Passwort>'
      SYNC_ORIGIN: 'https://paulfv.github.io'
    entrypoint:
      - /bin/sh
      - -c
      - |
        set -e
        HASH="$$(printf '%s\n' "$$SYNC_PASSWORD" | webdav bcrypt)"
        CFG=/tmp/webdav.yml
        touch "$$CFG" 2>/dev/null || CFG=/data/.webdav.yml
        cat > "$$CFG" <<EOF
        address: 0.0.0.0
        port: 6065
        directory: /data
        behind_proxy: true
        permissions: CRUD
        users:
          - username: "$$SYNC_USER"
            password: "{bcrypt}$$HASH"
        cors:
          enabled: true
          credentials: true
          allowed_origins:
            - "$$SYNC_ORIGIN"
          exposed_headers:
            - ETag
        EOF
        exec webdav -c "$$CFG"

volumes:
  g04sync-data:
```

Das Server-Passwort wird beim Start als bcrypt-Hash in die Konfiguration
geschrieben. Ein `$` im Passwort muss in der Datei als `$$` stehen – die App
erledigt das automatisch.
</details>

### Mehrere Personen (optional)

Jede Person bekommt einen **eigenen Zugang und einen eigenen, getrennten
Tresor** – so vermischen sich die Daten nicht, und jede Person hat ihr eigenes
Master-Passwort. Alles bleibt Ende-zu-Ende verschlüsselt, auch du als Besitzer
der Synology kannst die Tresore der anderen nicht lesen.

1. In der App im Bereich **„2. Nur für den Besitzer der Synology“**
   (aufklappen) unter **Weitere Personen (optional)** auf **Person hinzufügen**
   tippen. Name anpassen; das Server-Passwort wird automatisch erzeugt.
2. **„Projekt für die Synology anzeigen“ → Kopieren** und im Container Manager
   den Inhalt des Projekts `g04sync` ersetzen (Projekt → Aktion → Bearbeiten),
   dann **neu erstellen**.
3. Jeder Person Server-Adresse, Benutzername und Server-Passwort geben. Sie
   trägt das auf ihrem Gerät im Bereich **„1. Dieses Gerät verbinden“** ein
   (jede Person ihren eigenen Benutzernamen) und legt dort ihren eigenen
   Tresor an.

**Einladung statt Abtippen:** Bei jeder Person gibt es **„Einladung kopieren“**.
Wenn dein Gerät schon verbunden ist, erreichst du diesen Bereich über
**Mehr → Cloud Sync → „Weitere Personen einladen“**.
Das kopiert einen Link mit Server-Adresse und Benutzername (nie mit Passwort)
in eine kurze Nachricht. Die Nachricht enthält auch das Server-Passwort, aber
als eigene Zeile und **nicht im Link**, damit es nicht im Browserverlauf
landet. Schick sie der Person (z. B. per WhatsApp). Die Person fügt die **ganze
Nachricht** ein, dann sind Adresse, Benutzername und Passwort ausgefüllt, und
sie tippt nur noch auf „Verbinden“. Danach sollte sie die Nachricht löschen
(das Server-Passwort schützt nur den Zugang zum Server, die Daten bleiben mit
dem Master-Passwort verschlüsselt). Die Person kann den Link

- in der installierten App unter „1. Dieses Gerät verbinden“ ins Feld
  **„Einladungs-Link einfügen“** einfügen (empfohlen auf dem iPhone), oder
- im Browser öffnen: nach dem Entsperren landet sie direkt auf dem
  Verbinden-Bildschirm, Adresse und Name sind ausgefüllt.

Die App verbindet sich nie von allein. Die Person muss das Server-Passwort
eingeben und auf „Verbinden“ tippen. Auf dem iPhone sind die Daten von Safari
und der Home-Bildschirm-App getrennt: Lege den Tresor in der App vom
Home-Bildschirm an und füge den Link dort ein.

Technik: Der Hauptbenutzer (`g04sync`) bleibt im Wurzelordner des Volumes – ein
bestehender Server behält seinen Tresor. Jede weitere Person bekommt den Ordner
`/data/users/<name>`; der Hauptbenutzer hat auf `/users/` keinen Zugriff.
Beim Hinzufügen einer weiteren Person das Projekt immer mit **allen** Personen
neu erzeugen (die App kennt die Passwörter nicht mehr, sie stehen aber in der
bisherigen Projektdatei auf der Synology). Eine Person entfernst du, indem du
sie aus dem Projekt streichst; ihr Ordner bleibt im Volume liegen, bis du ihn
löschst.

## Schritt 3 – HTTPS über den Reverse Proxy

1. **Systemsteuerung → Anmeldeportal → Erweitert → Reverse Proxy → Erstellen**
2. Beschreibung: `G04Passwort Sync`
3. **Quelle:** Protokoll `HTTPS`, Hostname `paul-g04.synology.me`, Port `443`
   (oder `7443`, siehe Schritt 4)
4. **Ziel:** Protokoll `HTTP`, Hostname `localhost`, Port `6065`
5. **Benutzerdefinierte Kopfzeile:** HSTS aus (nicht nötig).
6. Speichern.
7. **Systemsteuerung → Sicherheit → Zertifikat → Einstellungen**: beim Dienst
   `paul-g04.synology.me` (Reverse Proxy) das Let's-Encrypt-Zertifikat wählen.

Test im Browser: `https://paul-g04.synology.me/__webdav__/health` zeigt `OK`
(bei Port 7443: `https://paul-g04.synology.me:7443/__webdav__/health`).

## Schritt 4 – FritzBox: Port freigeben

**Internet → Freigaben → Portfreigaben → Gerät für Freigaben hinzufügen** →
Synology auswählen → **Neue Freigabe → Portfreigabe**: HTTPS, Port 443 an
Port 443 der Synology. Speichern. Zusätzlich HTTP, Port 80 an Port 80 (für die
Zertifikatserneuerung, siehe Schritt 1).

> **Port 443 ist schon belegt?** Hat die FritzBox ihren **eigenen Fernzugriff**
> auf Port 443 eingeschaltet (Internet → Freigaben → FRITZ!Box-Dienste), lässt
> sich die Freigabe für die Synology nicht aktivieren (Fehlercode 1, die Freigabe
> wird nicht grün). Zwei Auswege:
>
> - Den Fernzugriff der FritzBox auf einen anderen Port legen (z. B. 8443) und
>   danach Port 443 für die Synology freigeben.
> - Oder bei der Synology einen anderen Außenport nehmen, z. B. **7443** auf
>   Port 7443 der Synology (IPv4 und IPv6). Dann lautet die Server-Adresse in
>   der App `https://<name>:7443`, und der Reverse-Proxy-Port in Schritt 3 ist
>   ebenfalls 7443.
>
> Die „Selbstständige Portfreigabe“ (UPnP) der Synology besser abschalten.
> Sie öffnet viele zusätzliche Ports (FTP, NFS, VPN …). Das Abschalten ist
> eine Sicherheitsmaßnahme, die du nach dem erfolgreichen Test erledigst.

> Hast du einen Anschluss ohne eigene IPv4-Adresse (DS-Lite, oft bei Kabel/
> Glasfaser), funktioniert die Freigabe nur über IPv6. Dann in DSM bei DDNS
> „IPv6“ aktivieren und in der FritzBox die Freigabe für IPv6 einschalten.

## Schritt 5 – Handys verbinden

**Erstes Handy** (das mit deinen Einträgen):
Mehr → Cloud Sync → Synology / WebDAV → Server-Adresse
`https://paul-g04.synology.me`, Benutzername und Server-Passwort → **Verbinden**.

**Zweites Handy:** Web-App öffnen, eigenen Tresor anlegen (beliebiges
Master-Passwort), dann ebenso verbinden. Die App findet den Tresor auf dem
Server und fragt **einmal nach dem Master-Passwort des ersten Handys**. Danach
sind die Einträge da und alles gleicht sich automatisch ab:

- beim Entsperren, wenige Sekunden nach jeder Änderung, alle 5 Minuten und
  beim Zurückkehren in die App,
- bei Änderungen am selben Eintrag gewinnt die neuere,
- gelöschte Einträge verschwinden auf allen Geräten.

## Fehlersuche

| Meldung | Ursache |
|---|---|
| „Server nicht erreichbar …“ | Adresse falsch, Container läuft nicht, Reverse Proxy/Zertifikat fehlt, Portfreigabe fehlt. Test: `…/__webdav__/health` im Browser. |
| „Benutzername oder Passwort für den Server ist falsch.“ | Server-Zugangsdaten stimmen nicht mit dem Projekt überein. |
| „Das Master-Passwort ist falsch.“ | Beim zweiten Gerät das Master-Passwort des *ersten* Geräts eingeben. Wurde es dort geändert, gilt das neue. Hast du die App gelöscht und neu installiert, ist der lokale Tresor weg; die einzige Kopie liegt dann verschlüsselt auf dem Server und lässt sich nur mit dem Master-Passwort öffnen, das beim ersten Hochladen galt. Das Server-Passwort ist ein anderes und hilft hier nicht. |
| Ladekreis dreht lange | Das Prüfen des Master-Passworts (Argon2/PBKDF2) kann auf dem Handy bis zu 30 Sekunden dauern. |
| „… gehören zu einem anderen Tresor“ | Auf dem Server liegt ein anderer Tresor. Ordner `G04Passwort` im Volume löschen oder Synchronisation neu einrichten. |

## Datenformat (für Interessierte)

`G04Passwort/vault.json` enthält pro Eintrag und Ordner nur die Kennung, den
Änderungszeitpunkt, ein Lösch-Kennzeichen und den mit dem Sync-Schlüssel
verschlüsselten Inhalt. Anhänge liegen verschlüsselt unter
`G04Passwort/files/<id>.bin`. Der zufällige Sync-Schlüssel ist mit dem
Tresor-Schlüssel eines Geräts verschlüsselt, dessen (mit dem Master-Passwort
geschützter) Schlüsselkopf daneben liegt – genau wie bei einem Backup.
