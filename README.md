# L-Project installieren

L-Project ist eine Plattform für Projekt- und Portfoliomanagement (klassisch, agil und hybrid):
Aufgaben, Kanban, Gantt, Strukturplan, Anforderungen, RAID, Entscheidungen, Änderungsanträge,
Dokumentation, Ressourcen, Budget, Berichte, Dashboards und Whiteboards.

Dieses Repository enthält nur, was für Installation und Updates nötig ist. Die Anwendung läuft als
Docker-Container; die Images liegen öffentlich unter `ghcr.io/leimi747/l-project-{api,migrate,web}`.
Ein GitHub-Konto oder Token ist nicht nötig.

| Datei                | Zweck                                                                   |
| -------------------- | ----------------------------------------------------------------------- |
| `install.sh`         | Neuinstallation: Dateien laden, `.env` mit Passwörtern anlegen, starten |
| `update.sh`          | Update auf das neueste Release mit Datenbank-Sicherung und Rollback     |
| `update-agent.sh`    | Update-Dienst (systemd) für Updates aus der Oberfläche                  |
| `CHANGELOG.md`       | Änderungen je Version (zeigt die Oberfläche vor einem Update an)        |
| `docker-compose.yml` | Dienste: PostgreSQL, Migrationen, API, Web                              |
| `.env.example`       | Vorlage für die Einstellungen                                           |
| `release.env`        | Image-Tag dieses Release (vom Release-Workflow geschrieben)             |

## Voraussetzungen

- Linux-Server mit **x86_64** (amd64), 2 GB RAM, 10 GB freier Platz
- Docker Engine mit Compose-Plugin ([Anleitung](https://docs.docker.com/engine/install/))
- `curl`, `jq`, `openssl` (Debian/Ubuntu: `sudo apt install curl jq openssl`)
- Für HTTPS: eine Domain und ein Reverse-Proxy, z. B. [Caddy](https://caddyserver.com/docs/install)

## Installation

Als Benutzer, der Docker verwenden darf (Gruppe `docker`):

```bash
sudo mkdir -p /opt/l-project && sudo chown "$USER": /opt/l-project
curl -fsSL https://raw.githubusercontent.com/Leimi747/L-Project-Install/main/install.sh -o install.sh
bash install.sh --url https://projekte.example.com
```

Das Skript

1. lädt Compose-Datei, `update.sh` und `.env.example` des neuesten Release nach `/opt/l-project`,
2. legt `.env` an (zufälliges Datenbank-Passwort, `SETTINGS_SECRET`, `SETUP_TOKEN`; `chmod 600`),
3. lädt die Images und startet alles. Die Datenbank-Migrationen laufen vor dem Start der API.
4. richtet nach Rückfrage (mit `sudo`) den Update-Dienst ein, siehe
   [Updates aus der Oberfläche](#updates-aus-der-oberfläche),
5. zeigt zum Schluss den Link zur Ersteinrichtung: `https://projekte.example.com/setup?token=…`

Optionen: `--dir` (anderer Ordner), `--port` (Standard 8080), `--version 1.4.0`, `--no-start`,
`--no-agent` (ohne Update-Dienst), `--yes`. Alle Optionen: `bash install.sh --help`.

**Nur ausprobieren, ohne Domain:** `bash install.sh --url http://<server-ip>:8080`. Dann ist Port
8080 von außen erreichbar, ohne HTTPS. Für den echten Betrieb neu installieren oder `.env` anpassen
(siehe unten).

### HTTPS mit Caddy

Die Anwendung lauscht nur auf `127.0.0.1:8080`. Caddy übernimmt HTTPS und holt das Zertifikat
automatisch. DNS-Eintrag (A/AAAA) der Domain auf den Server setzen, dann in `/etc/caddy/Caddyfile`:

```
projekte.example.com {
	reverse_proxy 127.0.0.1:8080
}
```

und `sudo systemctl reload caddy`. Mit nginx oder Traefik geht es genauso: alles an
`127.0.0.1:8080` weiterleiten.

### Ersteinrichtung

Den Link aus der Ausgabe von `install.sh` öffnen. Der Assistent fragt nach Organisationsname und
legt den ersten Administrator an. Danach ist er dauerhaft gesperrt. Der Token steht auch als
`SETUP_TOKEN` in `/opt/l-project/.env`.

## Einstellungen (`.env`)

Nach jeder Änderung: `cd /opt/l-project && docker compose up -d`.

| Variable                                           | Bedeutung                                                                                 |
| -------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `PUBLIC_URL`                                       | Adresse der Anwendung (Links, Cookies, Microsoft-Anmeldung)                               |
| `WEB_PORT` / `WEB_BIND`                            | Port und Schnittstelle (Standard `127.0.0.1:8080`)                                        |
| `POSTGRES_*`                                       | Datenbank; das Passwort nach der Installation nicht mehr ändern                           |
| `SETTINGS_SECRET`                                  | Schlüssel für verschlüsselte Einstellungen; nicht mehr ändern                             |
| `MS_TENANT_ID`, `MS_CLIENT_ID`, `MS_CLIENT_SECRET` | Microsoft-Anmeldung (Entra ID). Redirect-URI: `<PUBLIC_URL>/api/auth/microsoft/callback`  |
| `LDAP_*`                                           | LDAP / Active Directory; einfacher in der Oberfläche unter Administration → Konfiguration |
| `SMTP_*`                                           | E-Mail-Benachrichtigungen; ohne `SMTP_HOST` nur in der App                                |

Alle Variablen mit Erklärung stehen in `.env.example`.

## Updates

### Updates aus der Oberfläche

Unter **Konfiguration → System** sehen Administratorinnen und Administratoren, ob es eine neue
Version gibt, was sich ändert, und können mit **Jetzt aktualisieren** das Update starten.
Fortschritt und Ergebnis erscheinen direkt dort.

Die Anwendung selbst darf keine Container steuern. Auf dem Server läuft deshalb ein kleiner Dienst
(`l-project-updater`, systemd), der die Anwendung alle 10 Sekunden nach einem Auftrag fragt und dann
`./update.sh` ausführt, mit Sicherung und automatischem Rollback wie unten beschrieben. Er meldet
sich mit dem Token `UPDATE_AGENT_TOKEN` aus der `.env` an und nimmt nur eine Versionsnummer
entgegen. `install.sh` richtet ihn ein; nachträglich oder auf bestehenden Servern:

```bash
cd /opt/l-project
./update.sh --yes                    # einmal auf 1.7.0 oder neuer
./update.sh --self-update            # neue Fassung des Update-Skripts übernehmen
curl -fsSL https://raw.githubusercontent.com/Leimi747/L-Project-Install/main/update-agent.sh \
  -o update-agent.sh && chmod 755 update-agent.sh
sudo ./update-agent.sh --install     # Token anlegen, API neu starten, Dienst einrichten
```

Der `curl`-Schritt ist nur beim ersten Mal nötig; danach bringt `./update.sh` neue Fassungen mit.

Zustand: `./update-agent.sh --status`, Logs: `journalctl -u l-project-updater -f`. Das Protokoll
jedes Updates liegt zusätzlich unter `backups/ui-update-….log`. Entfernen:
`sudo ./update-agent.sh --uninstall`.

### Updates auf der Kommandozeile

```bash
cd /opt/l-project
./update.sh --check          # nur prüfen; Exit-Code 10 = Update verfügbar
./update.sh                  # Release-Notizen zeigen und nach Rückfrage installieren
./update.sh --yes            # ohne Rückfrage
./update.sh --version 1.4.0  # bestimmte Version
```

Ablauf: neuestes Release prüfen, Compose-Datei und Images laden, prüfen, ob die `.env` zur neuen
Version passt, Datenbank sichern (`backups/update-…/db.dump`), umstellen, Health-Check. Schlägt
etwas fehl, stellt das Skript die vorherige Version samt Datenbank wieder her. Es behält die letzten
10 Sicherungen.

Hat sich das Update-Skript (oder der Update-Dienst) selbst geändert, legt es die neue Fassung als
`update.sh.new` bzw. `update-agent.sh.new` ab, ohne sie auszuführen. Die Oberfläche weist darauf hin. `./update.sh --self-update` zeigt die Änderungen und übernimmt sie nach Rückfrage.
Wer das automatisch will: `AUTO_SELF_UPDATE=1` in `/opt/l-project/update.env`.

Automatisch jede Nacht um 3 Uhr (`crontab -e`):

```
0 3 * * * /opt/l-project/update.sh --yes >> /opt/l-project/backups/cron.log 2>&1
```

## Sicherheit

- `.env` wird mit `chmod 600` angelegt, alle Passwörter und Schlüssel sind zufällig.
- PostgreSQL und API sind nur im internen Docker-Netz erreichbar, das Web standardmäßig nur auf
  `127.0.0.1`.
- Die Container laufen mit `no-new-privileges`; API und Migration als eigener Benutzer ohne
  Linux-Capabilities, das Web nur mit dem Recht, Port 80 zu öffnen.
- `update.sh` prüft die Compose-Datei jedes Release vor der Übernahme: nur die vier bekannten
  Dienste mit ihren Images, keine privilegierten Container, keine Host-Mounts (z. B. Docker-Socket),
  kein Host-Netzwerk. Verstößt ein Release dagegen, bricht es ab, ohne etwas zu ändern.
- Eine neue Fassung von `update.sh` wird nie ungefragt ausgeführt (siehe [Updates](#updates)).
- Die Container bekommen keinen Zugriff auf Docker. Updates aus der Oberfläche laufen über den
  Update-Dienst auf dem Server; die Anwendung kann ihm nur sagen, welche veröffentlichte Version er
  installieren soll. Auslösen dürfen nur Administratoren, jedes Update steht im Audit Log.
- Releases sind nicht kryptografisch signiert. Wer jede Version selbst prüfen will, lässt die
  automatischen Updates weg und schaut sich vor `./update.sh` die Änderungen des Release an.

## Datensicherung

`update.sh` sichert nur vor Updates. Für eine tägliche Sicherung (`crontab -e`):

```
30 2 * * * cd /opt/l-project && docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > backups/daily-$(date +\%u).dump
```

Das hält eine Sicherung pro Wochentag. Zusätzlich `.env` sicher aufbewahren: ohne
`SETTINGS_SECRET` lassen sich verschlüsselte Einstellungen nicht mehr lesen.

**Zurückspielen:**

```bash
cd /opt/l-project
set -a; . ./.env; set +a
docker compose stop web api
docker compose exec -T postgres psql -U "$POSTGRES_USER" -d postgres \
  -c "DROP DATABASE \"$POSTGRES_DB\" WITH (FORCE);" -c "CREATE DATABASE \"$POSTGRES_DB\";"
docker compose exec -T postgres pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner < backups/<datei>.dump
docker compose up -d
```

## Betrieb

- Status: `docker compose ps`
- Logs: `docker compose logs -f api`
- Neu starten: `docker compose restart api web`
- Stoppen: `docker compose down` (Daten bleiben im Volume `l-project_postgres-data`)
- Alles entfernen, **mit allen Daten**: `docker compose down -v`

## Fehlersuche

- **`install.sh`/`update.sh`: „Releases konnten nicht abgefragt werden“**: GitHub erlaubt ohne
  Anmeldung 60 Abfragen pro Stunde und IP. Später erneut versuchen.
- **Anmeldung klappt nicht, Seite lädt neu**: `PUBLIC_URL` beginnt mit `https://`, aufgerufen wird
  aber über `http://`. Dann werden die Cookies nicht gesendet. Über HTTPS aufrufen oder
  `PUBLIC_URL` anpassen.
- **Port 8080 belegt**: `WEB_PORT` in der `.env` ändern, im Reverse-Proxy denselben Port eintragen,
  `docker compose up -d`.
- **Einrichtungs-Link abgelaufen**: Der Assistent ist nur offen, bis der erste Administrator
  angelegt ist. Ohne `SETUP_TOKEN` in der `.env` steht ein zufälliger Token im Log:
  `docker compose logs api | grep Ersteinrichtung`.
