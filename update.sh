#!/usr/bin/env bash
# L-Project: Update auf die neueste Version aus den GitHub-Releases.
#
# Für Server, die nicht über den Deploy-Workflow aktualisiert werden (manuelle Installation,
# z. B. Debian mit Docker). Ablauf:
#   1. neuestes Release auf GitHub abfragen und mit der installierten Version vergleichen
#   2. Compose-Datei und Docker-Images dieses Release herunterladen
#   3. Datenbank sichern (pg_dump), dann umstellen; die Migrationen laufen beim Start
#   4. Health-Check; schlägt etwas fehl, wird die alte Version samt Datenbank wiederhergestellt
#
# Aufruf (als deploy-User im Installationsordner, Details: deploy/README.md):
#   ./update.sh               prüfen und nach Rückfrage aktualisieren
#   ./update.sh --check       nur prüfen (Exit-Code 10 = Update verfügbar)
#   ./update.sh --yes         ohne Rückfrage (z. B. per Cron)
#   ./update.sh --version 1.2.0   eine bestimmte Version installieren
#   ./update.sh --self-update     neue Fassung dieses Skripts (update.sh.new) und des
#                                 Update-Dienstes (update-agent.sh.new) prüfen und übernehmen
#
# Updates aus der Oberfläche (Konfiguration → System): Der Update-Dienst update-agent.sh ruft
# dieses Skript mit --yes --version X auf. Einrichten: sudo ./update-agent.sh --install
#
# Sicherheit: Die Compose-Datei eines Release wird vor der Übernahme gegen feste Regeln geprüft
# (nur die bekannten Dienste und Images, keine privilegierten Container, keine Host-Mounts usw.).
# Eine neue Fassung dieses Skripts wird nicht automatisch ausgeführt, sondern als update.sh.new
# abgelegt und erst mit --self-update übernommen (oder automatisch mit AUTO_SELF_UPDATE=1).
#
# Releases und Images sind öffentlich; ein GitHub-Konto oder Token ist nicht nötig.
#
# Einstellungen (alle optional) in update.env neben dieser Datei oder als Umgebungsvariablen:
#   GITHUB_REPO    Repository mit den Releases (Standard: Leimi747/L-Project-Install, öffentlich)
#   GITHUB_TOKEN   nur nötig, wenn Releases oder Images privat sind: Classic PAT mit
#                  "repo" und "read:packages". Hebt außerdem das Abfragelimit von GitHub an.
#   GHCR_USER      GitHub-Benutzername zum Token für ghcr.io (Standard: leimi747)
#   INSTALL_DIR    Standard: Ordner dieses Skripts
#   KEEP_BACKUPS   Anzahl aufbewahrter Update-Sicherungen (Standard: 10)
#   HEALTH_URL     Standard: http://127.0.0.1:${WEB_PORT:-8080}/api/health/ready
#   AUTO_SELF_UPDATE  1 = neue Fassung dieses Skripts ohne Rückfrage übernehmen (Standard: 0)
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${UPDATE_CONFIG:-$SCRIPT_DIR/update.env}"

# --- Ausgabe -----------------------------------------------------------------------------------
if [[ -t 1 ]]; then
  C_RED=$'\e[31m' C_GREEN=$'\e[32m' C_YELLOW=$'\e[33m' C_BOLD=$'\e[1m' C_OFF=$'\e[0m'
else
  C_RED='' C_GREEN='' C_YELLOW='' C_BOLD='' C_OFF=''
fi
log() { printf '%s[%s]%s %s\n' "$C_BOLD" "$(date '+%H:%M:%S')" "$C_OFF" "$*"; }
ok() { printf '%s✔ %s%s\n' "$C_GREEN" "$*" "$C_OFF"; }
warn() { printf '%s⚠ %s%s\n' "$C_YELLOW" "$*" "$C_OFF" >&2; }
die() {
  printf '%s✘ %s%s\n' "$C_RED" "$*" "$C_OFF" >&2
  exit 1
}

usage() {
  sed -n '2,/^set -Eeuo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
}

# --- Argumente ---------------------------------------------------------------------------------
MODE=update
ASSUME_YES=0
FORCE=0
WANT_VERSION=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) MODE=check ;;
    -y | --yes) ASSUME_YES=1 ;;
    --force) FORCE=1 ;;
    --self-update) MODE=self-update ;;
    --version)
      [[ $# -ge 2 ]] || die "--version braucht eine Versionsnummer, z. B. --version 1.2.0"
      WANT_VERSION="$2"
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *) die "Unbekannte Option: $1 (Hilfe: --help)" ;;
  esac
  shift
done

# --- Einstellungen -----------------------------------------------------------------------------
# update.env wird nicht per "source" geladen, sondern zeilenweise gelesen (KEY=Wert),
# damit dort kein Code ausgeführt wird. Umgebungsvariablen haben Vorrang.
conf_get() {
  local key="$1" file="$2"
  [[ -f "$file" ]] || return 0
  sed -n "s/^[[:space:]]*${key}=//p" "$file" | tail -n1 | sed -e 's/^["'\'']//' -e 's/["'\'']$//' -e 's/\r$//'
}
for key in GITHUB_TOKEN GHCR_USER GITHUB_REPO INSTALL_DIR KEEP_BACKUPS HEALTH_URL GITHUB_API AUTO_SELF_UPDATE; do
  if [[ -z "${!key:-}" ]]; then
    printf -v "$key" '%s' "$(conf_get "$key" "$CONFIG_FILE")"
  fi
done
# Öffentliches Verteil-Repo (nur Compose-Datei, Skripte, Anleitung und Releases) und das private
# Quell-Repo. Ist GITHUB_REPO nicht gesetzt und das Verteil-Repo nicht erreichbar, nimmt das Skript
# mit Token das Quell-Repo (bisheriges Verhalten).
DIST_REPO="Leimi747/L-Project-Install"
SOURCE_REPO="Leimi747/L-Project"
REPO_FROM_CONFIG=0
[[ -n "$GITHUB_REPO" ]] && REPO_FROM_CONFIG=1
GITHUB_REPO="${GITHUB_REPO:-$DIST_REPO}"
GITHUB_API="${GITHUB_API:-https://api.github.com}"
GHCR_USER="${GHCR_USER:-leimi747}"
INSTALL_DIR="${INSTALL_DIR:-$SCRIPT_DIR}"
KEEP_BACKUPS="${KEEP_BACKUPS:-10}"
IMAGE_PREFIX="ghcr.io/leimi747/l-project"
COMPOSE_FILE="$INSTALL_DIR/docker-compose.yml"
ENV_FILE="$INSTALL_DIR/.env"
BACKUP_ROOT="$INSTALL_DIR/backups"

# --- Neue Fassung dieses Skripts übernehmen ----------------------------------------------------
SELF="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
# Update-Dienst für Updates aus der Oberfläche (update-agent.sh); wird genauso behandelt.
AGENT="$SCRIPT_DIR/update-agent.sh"
if [[ "$MODE" == self-update ]]; then
  [[ -f "$SELF.new" || -f "$AGENT.new" ]] || die "Keine neue Fassung vorhanden ($SELF.new). Sie entsteht bei einem Update, wenn sich das Skript geändert hat."
  for target in "$SELF" "$AGENT"; do
    [[ -f "$target.new" ]] || continue
    head -n1 "$target.new" | grep -q '^#!/usr/bin/env bash' || die "$target.new ist kein gültiges Skript."
    if command -v diff >/dev/null 2>&1; then
      if [[ -t 1 ]]; then
        diff -u "$target" "$target.new" | ${PAGER:-less} || true
      else
        diff -u "$target" "$target.new" || true
      fi
    fi
    if [[ $ASSUME_YES -eq 0 ]]; then
      [[ -t 0 ]] || die "Keine Rückfrage möglich (kein Terminal). Mit --yes ausführen."
      read -r -p "Neue Fassung von $(basename "$target") übernehmen? [j/N] " answer
      [[ "$answer" =~ ^[jJyY]$ ]] || die "Abgebrochen."
    fi
    chmod 755 "$target.new" && mv "$target.new" "$target"
    ok "$(basename "$target") übernommen."
  done
  if [[ -f "$AGENT" ]] && command -v systemctl >/dev/null 2>&1 &&
    systemctl is-active --quiet l-project-updater 2>/dev/null; then
    echo "Der Update-Dienst übernimmt die neue Fassung beim nächsten Neustart (sudo systemctl restart l-project-updater)."
  fi
  exit 0
fi

# --- Voraussetzungen ---------------------------------------------------------------------------
for cmd in docker curl jq flock sort; do
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' fehlt. Installieren mit: sudo apt install $cmd"
done
docker compose version >/dev/null 2>&1 || die "'docker compose' (Compose-Plugin) fehlt."
docker info >/dev/null 2>&1 || die "Docker ist nicht erreichbar. Läuft der Dienst, und ist dieser User in der Gruppe 'docker'?"
[[ -f "$ENV_FILE" ]] || die "$ENV_FILE fehlt. Ist $INSTALL_DIR der Installationsordner? (INSTALL_DIR setzen)"
[[ -f "$COMPOSE_FILE" ]] || die "$COMPOSE_FILE fehlt. Ist $INSTALL_DIR der Installationsordner? (INSTALL_DIR setzen)"
[[ -w "$INSTALL_DIR" && -w "$ENV_FILE" ]] || die "Keine Schreibrechte in $INSTALL_DIR. Als Besitzer des Ordners (z. B. deploy) ausführen."

# Nur ein Update gleichzeitig.
exec 9>"$INSTALL_DIR/.update.lock"
flock -n 9 || die "Es läuft bereits ein Update (Sperre $INSTALL_DIR/.update.lock)."

cd "$INSTALL_DIR"

env_get() { conf_get "$1" "$ENV_FILE"; }
# Setzt KEY=Wert in der .env (ersetzt eine vorhandene Zeile oder hängt sie an).
env_set() {
  local key="$1" value="$2" tmp
  tmp="$(mktemp "$INSTALL_DIR/.env.XXXXXX")"
  grep -v "^[[:space:]]*${key}=" "$ENV_FILE" >"$tmp" || true
  printf '%s=%s\n' "$key" "$value" >>"$tmp"
  chmod --reference="$ENV_FILE" "$tmp" 2>/dev/null || chmod 600 "$tmp"
  mv "$tmp" "$ENV_FILE"
}

POSTGRES_USER="$(env_get POSTGRES_USER)"
POSTGRES_DB="$(env_get POSTGRES_DB)"
[[ -n "$POSTGRES_USER" && -n "$POSTGRES_DB" ]] || die "POSTGRES_USER/POSTGRES_DB fehlen in $ENV_FILE."
# Die Namen landen in SQL-Befehlen (Sicherung, Rollback): nur einfache Bezeichner zulassen.
for name in "$POSTGRES_USER" "$POSTGRES_DB"; do
  [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ ]] ||
    die "Ungültiger Name '$name' für POSTGRES_USER/POSTGRES_DB in $ENV_FILE (erlaubt: Buchstaben, Ziffern, _)."
done
WEB_PORT="$(env_get WEB_PORT)"
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:${WEB_PORT:-8080}/api/health/ready}"

# Ein IMAGE_TAG aus der Shell würde die .env überdecken; das Skript steuert ihn selbst.
unset IMAGE_TAG

# --- GitHub ------------------------------------------------------------------------------------
gh_get() {
  local path="$1" accept="${2:-application/vnd.github+json}"
  local args=(-fsSL --retry 3 --retry-delay 2 -H "Accept: $accept" -H "X-GitHub-Api-Version: 2022-11-28")
  [[ -n "$GITHUB_TOKEN" ]] && args+=(-H "Authorization: Bearer $GITHUB_TOKEN")
  curl "${args[@]}" "$GITHUB_API/repos/$GITHUB_REPO/$path"
}
gh_hint() {
  if [[ -z "$GITHUB_TOKEN" ]]; then
    echo "Ist https://github.com/$GITHUB_REPO erreichbar und öffentlich? Für ein privates Repository GITHUB_TOKEN in $CONFIG_FILE eintragen. Ohne Token erlaubt GitHub 60 Abfragen pro Stunde."
  else
    echo "Ist GITHUB_TOKEN gültig und hat er die Berechtigung 'repo'?"
  fi
}

# "V1.2.0" / "v1.2.0" -> "1.2.0"
normalize() { sed -e 's/^[Vv]//' <<<"$1"; }
# true, wenn $1 echt größer als $2 ist (Versionsvergleich wie sort -V)
version_gt() { [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" == "$1" ]]; }

fetch_release() {
  local candidate
  if [[ -n "$WANT_VERSION" ]]; then
    for candidate in "V$(normalize "$WANT_VERSION")" "v$(normalize "$WANT_VERSION")" "$(normalize "$WANT_VERSION")"; do
      gh_get "releases/tags/$candidate" 2>/dev/null && return 0
    done
    return 1
  fi
  gh_get releases/latest 2>/dev/null
}

log "Frage Releases von $GITHUB_REPO ab …"
if ! release_json="$(fetch_release)"; then
  if [[ $REPO_FROM_CONFIG -eq 0 && -n "$GITHUB_TOKEN" ]]; then
    warn "$GITHUB_REPO liefert kein Release; nehme das Quell-Repo $SOURCE_REPO (mit Token)."
    GITHUB_REPO="$SOURCE_REPO"
    release_json="$(fetch_release)" || release_json=""
  else
    release_json=""
  fi
  if [[ -z "$release_json" ]]; then
    if [[ -n "$WANT_VERSION" ]]; then die "Release $WANT_VERSION nicht gefunden. $(gh_hint)"; fi
    die "Releases konnten nicht abgefragt werden. $(gh_hint)"
  fi
fi
RELEASE_TAG="$(jq -r '.tag_name' <<<"$release_json")"
RELEASE_NAME="$(jq -r '.name // .tag_name' <<<"$release_json")"
RELEASE_URL="$(jq -r '.html_url' <<<"$release_json")"
RELEASE_VERSION="$(normalize "$RELEASE_TAG")"
[[ "$RELEASE_TAG" != null && -n "$RELEASE_TAG" ]] || die "Antwort von GitHub enthält kein Release."

# Welcher Image-Tag gehört zum Release, und wo liegen Compose-Datei und Skript?
#  - Verteil-Repo: release.env (IMAGE_TAG = Commit-SHA im Quell-Repo), Dateien im Hauptordner
#  - Quell-Repo:   Commit-SHA des Tags, Dateien unter deploy/
if release_env="$(gh_get "contents/release.env?ref=$RELEASE_TAG" application/vnd.github.raw 2>/dev/null)"; then
  RELEASE_SHA="$(sed -n 's/^[[:space:]]*IMAGE_TAG=//p' <<<"$release_env" | tail -n1 | tr -d '\r"'\'' ')"
  COMPOSE_PATH="docker-compose.yml"
  SELF_PATH="update.sh"
  AGENT_PATH="update-agent.sh"
else
  RELEASE_SHA="$(gh_get "commits/$RELEASE_TAG" | jq -r '.sha')" || die "Commit zu $RELEASE_TAG nicht gefunden. $(gh_hint)"
  COMPOSE_PATH="deploy/docker-compose.prod.yml"
  SELF_PATH="deploy/update.sh"
  AGENT_PATH="deploy/update-agent.sh"
fi
[[ "$RELEASE_SHA" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$ && "$RELEASE_SHA" != null ]] ||
  die "Image-Tag zu $RELEASE_TAG nicht gefunden."

# --- Installierte Version ----------------------------------------------------------------------
# 1. Version im laufenden API-Container (package.json), 2. zuletzt vom Skript installierte
# Version aus der .env, 3. Image-Tag (Commit-SHA) einem Release zuordnen.
current_image_tag() {
  local cid image
  cid="$(docker compose ps -q api 2>/dev/null | head -n1)"
  [[ -n "$cid" ]] || return 0
  image="$(docker inspect --format '{{.Config.Image}}' "$cid" 2>/dev/null)" || return 0
  printf '%s' "${image##*:}"
}
CURRENT_TAG="$(env_get IMAGE_TAG)"
RUNNING_TAG="$(current_image_tag)"
[[ -n "$RUNNING_TAG" ]] && CURRENT_TAG="$RUNNING_TAG"
CURRENT_TAG="${CURRENT_TAG:-latest}"

CURRENT_VERSION=""
if [[ -n "$(docker compose ps -q api 2>/dev/null)" ]]; then
  CURRENT_VERSION="$(docker compose exec -T api node -p "require('./package.json').version" 2>/dev/null | tr -d '\r' || true)"
fi
[[ -n "$CURRENT_VERSION" ]] || CURRENT_VERSION="$(env_get APP_VERSION)"
if [[ -z "$CURRENT_VERSION" && "$CURRENT_TAG" == "$RELEASE_SHA" ]]; then
  CURRENT_VERSION="$RELEASE_VERSION"
fi

log "Installiert: ${CURRENT_VERSION:-unbekannt} (Image ${CURRENT_TAG:0:12})"
log "Release:     $RELEASE_VERSION ($RELEASE_NAME) $RELEASE_URL"

if [[ "$CURRENT_TAG" == "$RELEASE_SHA" && $FORCE -eq 0 ]]; then
  ok "Version $RELEASE_VERSION ist bereits installiert."
  exit 0
fi
if [[ -n "$CURRENT_VERSION" && $FORCE -eq 0 ]]; then
  if [[ "$CURRENT_VERSION" == "$RELEASE_VERSION" && -z "$WANT_VERSION" ]]; then
    ok "Version $CURRENT_VERSION ist aktuell."
    [[ "$CURRENT_TAG" != "$RELEASE_SHA" ]] &&
      warn "Der Stand (${CURRENT_TAG:0:12}) weicht vom Release (${RELEASE_SHA:0:12}) ab. Mit --force wird genau das Release installiert."
    exit 0
  fi
  if ! version_gt "$RELEASE_VERSION" "$CURRENT_VERSION" && [[ "$CURRENT_VERSION" != "$RELEASE_VERSION" ]]; then
    if [[ -z "$WANT_VERSION" ]]; then
      ok "Installiert ist $CURRENT_VERSION, neuer als das neueste Release $RELEASE_VERSION. Nichts zu tun."
      exit 0
    fi
    die "$RELEASE_VERSION ist älter als die installierte Version $CURRENT_VERSION. Ein Downgrade dreht Datenbank-Migrationen nicht zurück; nur mit --force, besser eine Sicherung aus $BACKUP_ROOT zurückspielen."
  fi
fi

if [[ "$MODE" == check ]]; then
  ok "Update verfügbar: ${CURRENT_VERSION:-unbekannt} → $RELEASE_VERSION"
  exit 10
fi

echo
printf '%sUpdate %s → %s%s\n' "$C_BOLD" "${CURRENT_VERSION:-unbekannt}" "$RELEASE_VERSION" "$C_OFF"
notes="$(jq -r '.body // ""' <<<"$release_json" | head -n 30)"
[[ -n "$notes" ]] && printf '%s\n' "$notes" | sed 's/^/  │ /'
echo
if [[ $ASSUME_YES -eq 0 ]]; then
  [[ -t 0 ]] || die "Keine Rückfrage möglich (kein Terminal). Mit --yes ausführen."
  read -r -p "Jetzt aktualisieren? Die Anwendung ist dabei kurz nicht erreichbar. [j/N] " answer
  [[ "$answer" =~ ^[jJyY]$ ]] || die "Abgebrochen."
fi

# --- Vorbereitung (noch keine Änderung am laufenden System) -------------------------------------
# Arbeitsordner; er wird erst nach erfolgreicher DB-Sicherung zum Sicherungsordner, damit
# abgebrochene Versuche keine echten Sicherungen aus der Aufbewahrung verdrängen.
STAMP="$(date '+%Y%m%d-%H%M%S')"
mkdir -p "$BACKUP_ROOT"
chmod 700 "$BACKUP_ROOT"
WORK_DIR="$(mktemp -d "$BACKUP_ROOT/.work-XXXXXX")"
BACKUP_DIR="$WORK_DIR"
exec > >(tee -a "$WORK_DIR/update.log") 2>&1

DID_LOGIN=0
logout_ghcr() { [[ $DID_LOGIN -eq 1 ]] && docker logout ghcr.io >/dev/null 2>&1 || true; }
on_exit() {
  logout_ghcr
  # Abbruch vor der Sicherung: Arbeitsordner wegräumen
  [[ "$BACKUP_DIR" == "$WORK_DIR" ]] && rm -rf "$WORK_DIR"
  return 0
}
trap on_exit EXIT

log "Lade Compose-Datei von $RELEASE_TAG …"
NEW_COMPOSE="$WORK_DIR/docker-compose.new.yml"
gh_get "contents/$COMPOSE_PATH?ref=$RELEASE_TAG" application/vnd.github.raw >"$NEW_COMPOSE" ||
  die "Compose-Datei konnte nicht geladen werden. $(gh_hint)"
grep -q '^services:' "$NEW_COMPOSE" || die "Geladene Compose-Datei ist ungültig."

# Prüft, ob die neue Compose-Datei mit der vorhandenen .env funktioniert (z. B. neue Pflichtvariablen).
if ! IMAGE_TAG="$RELEASE_SHA" docker compose -f "$NEW_COMPOSE" --env-file "$ENV_FILE" --project-directory "$INSTALL_DIR" config -q 2>"$WORK_DIR/config-check.txt"; then
  cat "$WORK_DIR/config-check.txt" >&2
  die "Die neue Version braucht Anpassungen an $ENV_FILE (siehe Meldung oben und die Release-Notizen). Es wurde nichts geändert."
fi

# Sicherheitsprüfung der neuen Compose-Datei: nur die bekannten Dienste und Images, keine
# Einstellungen, mit denen ein Container Zugriff auf den Server bekäme. So kann eine manipulierte
# Compose-Datei im Release keinen Root-Zugang zum Server verschaffen.
COMPOSE_POLICY='
  def svc_ok($name; $img):
    ($name == "postgres" and ($img | test("^postgres:[0-9][0-9a-z.-]*$")))
    or (($name == "migrate" or $name == "api" or $name == "web")
        and ($img | startswith("ghcr.io/leimi747/l-project-" + $name + ":")));
  .services | to_entries[] | .key as $n | .value as $s |
  (if svc_ok($n; ($s.image // "")) then empty else "\($n): Dienst oder Image nicht erlaubt (\($s.image // "ohne Image"))" end),
  (if $s.build then "\($n): build nicht erlaubt" else empty end),
  (if $s.privileged == true then "\($n): privileged" else empty end),
  (($s.cap_add // [])[] | select(. != "NET_BIND_SERVICE" and . != "CAP_NET_BIND_SERVICE") | "\($n): cap_add \(.)"),
  (if ($s.devices // []) | length > 0 then "\($n): devices" else empty end),
  (["network_mode", "pid", "ipc", "userns_mode", "uts", "cgroup"][] as $k |
     select(($s[$k] // "") | tostring | test("^(host|service:|container:)")) | "\($n): \($k) \($s[$k])"),
  (($s.security_opt // [])[] | select(test("unconfined|no-new-privileges[:=]false")) | "\($n): security_opt \(.)"),
  (($s.volumes // [])[] | select(.type != "volume" and .type != "tmpfs") | "\($n): Host-Mount \(.source // "?") → \(.target // "?")"),
  (($s.volumes_from // [])[] | "\($n): volumes_from \(.)")
'
policy_json="$(IMAGE_TAG="$RELEASE_SHA" docker compose -f "$NEW_COMPOSE" --env-file "$ENV_FILE" --project-directory "$INSTALL_DIR" config --format json 2>/dev/null)" ||
  die "Compose-Datei konnte nicht als JSON gelesen werden (docker compose zu alt? Mindestens 2.17)."
violations="$(jq -r "$COMPOSE_POLICY" <<<"$policy_json")" || die "Sicherheitsprüfung der Compose-Datei fehlgeschlagen."
if [[ -n "$violations" ]]; then
  printf '%s\n' "$violations" | sed 's/^/  ✘ /' >&2
  die "Die Compose-Datei von $RELEASE_TAG enthält nicht erlaubte Einstellungen (siehe oben). Es wurde nichts geändert. Bitte melden: https://github.com/$GITHUB_REPO/issues"
fi

free_kb="$(df -Pk "$(docker info --format '{{.DockerRootDir}}' 2>/dev/null || echo /var/lib/docker)" 2>/dev/null | awk 'NR==2 {print $4}')"
if [[ -n "$free_kb" && "$free_kb" -lt 2097152 ]]; then
  warn "Weniger als 2 GB frei für Docker. Alte Images entfernen: docker image prune -a"
fi

# Nur die Images der Anwendung; PostgreSQL bleibt, wie es ist. Zuerst ohne Anmeldung
# (öffentliche Images), mit Token erst, wenn das nicht klappt.
pull_images() {
  IMAGE_TAG="$RELEASE_SHA" docker compose -f "$NEW_COMPOSE" --env-file "$ENV_FILE" --project-directory "$INSTALL_DIR" pull --quiet migrate api web
}
log "Lade Images ${RELEASE_SHA:0:12} …"
if ! pull_images 2>"$WORK_DIR/pull.txt"; then
  if [[ -n "$GITHUB_TOKEN" ]]; then
    log "Ohne Anmeldung nicht möglich; melde mich mit GITHUB_TOKEN bei ghcr.io an …"
    printf '%s' "$GITHUB_TOKEN" | docker login ghcr.io -u "$GHCR_USER" --password-stdin >/dev/null ||
      die "Anmeldung an ghcr.io fehlgeschlagen. Braucht der Token die Berechtigung 'read:packages'?"
    DID_LOGIN=1
    pull_images ||
      die "Images für $RELEASE_TAG konnten nicht geladen werden. Gibt es sie unter $IMAGE_PREFIX-*:${RELEASE_SHA}? Es wurde nichts geändert."
  else
    cat "$WORK_DIR/pull.txt" >&2
    die "Images für $RELEASE_TAG konnten nicht geladen werden ($IMAGE_PREFIX-*:${RELEASE_SHA}). Sind sie öffentlich? Sonst GITHUB_TOKEN eintragen. Es wurde nichts geändert."
  fi
fi
logout_ghcr
DID_LOGIN=0

# --- Sicherung ---------------------------------------------------------------------------------
log "Sichere Datenbank und Konfiguration …"
cp -p "$ENV_FILE" "$BACKUP_DIR/env.backup"
cp -p "$COMPOSE_FILE" "$BACKUP_DIR/docker-compose.backup.yml"
printf 'IMAGE_TAG=%s\nAPP_VERSION=%s\n' "$CURRENT_TAG" "$CURRENT_VERSION" >"$BACKUP_DIR/previous.txt"
docker compose up -d --wait postgres >/dev/null 2>&1 || docker compose up -d postgres
for _ in $(seq 1 30); do
  docker compose exec -T postgres pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null 2>&1 && break
  sleep 2
done
DUMP="$BACKUP_DIR/db.dump"
docker compose exec -T postgres pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc >"$DUMP" ||
  die "Datenbank-Sicherung fehlgeschlagen. Es wurde nichts geändert."
[[ -s "$DUMP" ]] || die "Datenbank-Sicherung ist leer. Es wurde nichts geändert."
# Ab hier ist es eine echte Sicherung (gleiches Dateisystem: tee schreibt weiter ins Log).
BACKUP_DIR="$BACKUP_ROOT/update-$STAMP-${CURRENT_VERSION:-unbekannt}-to-$RELEASE_VERSION"
mv "$WORK_DIR" "$BACKUP_DIR"
DUMP="$BACKUP_DIR/db.dump"
NEW_COMPOSE="$BACKUP_DIR/docker-compose.new.yml"
ok "Sicherung: $DUMP ($(du -h "$DUMP" | cut -f1))"

# --- Rollback ----------------------------------------------------------------------------------
rollback() {
  warn "Update fehlgeschlagen. Stelle die vorherige Version wieder her …"
  set +e
  docker compose logs --no-color --tail 100 migrate api >"$BACKUP_DIR/failed-logs.txt" 2>&1
  docker compose stop web api migrate >/dev/null 2>&1
  cp -p "$BACKUP_DIR/env.backup" "$ENV_FILE"
  cp -p "$BACKUP_DIR/docker-compose.backup.yml" "$COMPOSE_FILE"
  # Lief die alte Version ohne IMAGE_TAG in der .env (GitHub-Deploy), den Stand festhalten.
  [[ -z "$(env_get IMAGE_TAG)" && "$CURRENT_TAG" != latest ]] && env_set IMAGE_TAG "$CURRENT_TAG"
  docker compose up -d postgres >/dev/null 2>&1
  for _ in $(seq 1 30); do
    docker compose exec -T postgres pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null 2>&1 && break
    sleep 2
  done
  local restored=1
  docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres -q \
    -c "DROP DATABASE IF EXISTS \"$POSTGRES_DB\" WITH (FORCE);" \
    -c "CREATE DATABASE \"$POSTGRES_DB\";" &&
    docker compose exec -T postgres pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --exit-on-error <"$DUMP" &&
    restored=0
  if [[ $restored -ne 0 ]]; then
    printf '%s✘ Datenbank konnte nicht automatisch zurückgespielt werden. Sicherung: %s%s\n' "$C_RED" "$DUMP" "$C_OFF" >&2
    echo "  Manuell: siehe deploy/README.md, Abschnitt \"Update-Skript\" → \"Von Hand zurückspielen\"." >&2
    exit 2
  fi
  IMAGE_TAG="$CURRENT_TAG" docker compose up -d --remove-orphans
  if wait_healthy; then
    printf '%s✘ Update auf %s fehlgeschlagen; Version %s läuft wieder mit dem Datenstand vor dem Update.%s\n' \
      "$C_RED" "$RELEASE_VERSION" "${CURRENT_VERSION:-unbekannt}" "$C_OFF" >&2
  else
    printf '%s✘ Update fehlgeschlagen, und auch die alte Version startet nicht. docker compose logs api prüfen.%s\n' "$C_RED" "$C_OFF" >&2
  fi
  echo "  Logs der fehlgeschlagenen Version: $BACKUP_DIR/failed-logs.txt" >&2
  exit 2
}

wait_healthy() {
  for _ in $(seq 1 60); do
    curl -fsS -o /dev/null --max-time 5 "$HEALTH_URL" 2>/dev/null && return 0
    sleep 3
  done
  return 1
}

# --- Umstellen ---------------------------------------------------------------------------------
log "Installiere $RELEASE_VERSION (Migrationen laufen vor dem Start der API) …"
cp "$NEW_COMPOSE" "$COMPOSE_FILE"
env_set IMAGE_TAG "$RELEASE_SHA"
env_set APP_VERSION "$RELEASE_VERSION"
if ! docker compose up -d --remove-orphans; then
  docker compose logs --no-color --tail 40 migrate api >&2 || true
  rollback
fi
migrate_cid="$(docker compose ps -a -q migrate | head -n1)"
if [[ -n "$migrate_cid" && "$(docker inspect --format '{{.State.ExitCode}}' "$migrate_cid")" != 0 ]]; then
  docker compose logs --no-color --tail 40 migrate >&2 || true
  rollback
fi
log "Warte auf $HEALTH_URL …"
wait_healthy || {
  docker compose logs --no-color --tail 40 api >&2 || true
  rollback
}
ok "Version $RELEASE_VERSION läuft."

# --- Aufräumen ---------------------------------------------------------------------------------
# Images dieser Anwendung außer der neuen und der vorherigen Version entfernen
# (andere Images auf dem Server bleiben unangetastet).
docker images --format '{{.Repository}}:{{.Tag}}' |
  grep "^$IMAGE_PREFIX-" |
  grep -v -e ":$RELEASE_SHA\$" -e ":$CURRENT_TAG\$" |
  xargs -r docker rmi >/dev/null 2>&1 || true
docker image prune -f >/dev/null 2>&1 || true

# Nur die letzten KEEP_BACKUPS Update-Sicherungen behalten.
find "$BACKUP_ROOT" -maxdepth 1 -type d -name 'update-*' | sort | head -n "-$KEEP_BACKUPS" | xargs -r rm -rf

# Neue Fassungen dieses Skripts (und des Update-Dienstes, falls eingerichtet) aus dem Release
# holen. Sie werden nicht ausgeführt, sondern als *.new abgelegt; übernehmen mit --self-update
# (zeigt die Änderungen) oder automatisch mit AUTO_SELF_UPDATE=1.
fetch_script() { # LOKALE_DATEI PFAD_IM_REPO
  local target="$1" path="$2"
  if gh_get "contents/$path?ref=$RELEASE_TAG" application/vnd.github.raw >"$target.download" 2>/dev/null &&
    head -n1 "$target.download" | grep -q '^#!/usr/bin/env bash' && ! cmp -s "$target" "$target.download"; then
    if [[ "${AUTO_SELF_UPDATE:-0}" == 1 ]]; then
      chmod 755 "$target.download" && mv "$target.download" "$target" && log "$(basename "$target") aktualisiert."
    else
      chmod 644 "$target.download" && mv "$target.download" "$target.new"
      warn "Neue Fassung von $(basename "$target"): $target.new. Prüfen und übernehmen mit: $SELF --self-update"
    fi
  fi
  rm -f "$target.download"
}
fetch_script "$SELF" "$SELF_PATH"
if [[ -f "$AGENT" ]]; then
  fetch_script "$AGENT" "$AGENT_PATH"
elif gh_get "contents/$AGENT_PATH?ref=$RELEASE_TAG" application/vnd.github.raw >"$AGENT.download" 2>/dev/null &&
  head -n1 "$AGENT.download" | grep -q '^#!/usr/bin/env bash'; then
  # Noch nicht vorhanden: ablegen (läuft erst nach "sudo ./update-agent.sh --install").
  chmod 755 "$AGENT.download" && mv "$AGENT.download" "$AGENT"
  log "Update-Dienst für Updates aus der Oberfläche abgelegt. Einrichten mit: sudo $AGENT --install"
fi
rm -f "$AGENT.download"

ok "Update abgeschlossen: ${CURRENT_VERSION:-unbekannt} → $RELEASE_VERSION. Sicherung: $BACKUP_DIR"
