#!/usr/bin/env bash
# L-Project: Neuinstallation auf einem Linux-Server mit Docker.
#
# Lädt das neueste (oder ein bestimmtes) Release aus dem öffentlichen Repository, legt die .env mit
# zufälligen Passwörtern an, startet die Anwendung und zeigt den Link zum Einrichtungsassistenten.
# Ein GitHub-Konto ist nicht nötig. Updates danach mit ./update.sh im Installationsordner.
#
# Aufruf:
#   curl -fsSL https://raw.githubusercontent.com/Leimi747/L-Project-Install/main/install.sh -o install.sh
#   bash install.sh
#
# Optionen:
#   --dir PFAD        Installationsordner (Standard: /opt/l-project)
#   --url URL         öffentliche Adresse, z. B. https://projekte.example.com
#   --port PORT       lokaler Port für den Reverse-Proxy (Standard: 8080)
#   --version X.Y.Z   bestimmte Version statt der neuesten
#   --no-start        nur Dateien anlegen, nicht starten
#   --no-agent        Update-Dienst für Updates aus der Oberfläche nicht einrichten
#   -y, --yes         keine Rückfragen (dann ist --url Pflicht)
#
# Umgebungsvariablen: GITHUB_REPO (Standard Leimi747/L-Project-Install), GITHUB_TOKEN (nur für
# private Repositories/Images), GHCR_USER.
set -Eeuo pipefail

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
usage() { sed -n '2,/^set -Eeuo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; }

INSTALL_DIR=/opt/l-project
PUBLIC_URL=''
WEB_PORT=8080
WANT_VERSION=''
START=1
AGENT=1
ASSUME_YES=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir | --url | --port | --version)
      [[ $# -ge 2 ]] || die "$1 braucht einen Wert (Hilfe: --help)"
      case "$1" in
        --dir) INSTALL_DIR="$2" ;;
        --url) PUBLIC_URL="$2" ;;
        --port) WEB_PORT="$2" ;;
        --version) WANT_VERSION="$2" ;;
      esac
      shift
      ;;
    --no-start) START=0 ;;
    --no-agent) AGENT=0 ;;
    -y | --yes) ASSUME_YES=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *) die "Unbekannte Option: $1 (Hilfe: --help)" ;;
  esac
  shift
done

GITHUB_REPO="${GITHUB_REPO:-Leimi747/L-Project-Install}"
GITHUB_API="${GITHUB_API:-https://api.github.com}"
GITHUB_TOKEN="${GITHUB_TOKEN:-}"
GHCR_USER="${GHCR_USER:-leimi747}"

# --- Voraussetzungen ---------------------------------------------------------------------------
for cmd in docker curl jq openssl flock; do
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' fehlt. Debian/Ubuntu: sudo apt install ${cmd/docker/docker.io} (Docker am besten nach docs.docker.com/engine/install)"
done
docker compose version >/dev/null 2>&1 || die "'docker compose' (Compose-Plugin) fehlt. Siehe https://docs.docker.com/engine/install/"
docker info >/dev/null 2>&1 || die "Docker ist nicht erreichbar. Läuft der Dienst, und ist dieser User in der Gruppe 'docker' (oder mit sudo starten)?"
arch="$(uname -m)"
[[ "$arch" == x86_64 || "$arch" == amd64 ]] || warn "Die Images gibt es nur für x86_64 (amd64); dieser Server ist $arch."
[[ "$WEB_PORT" =~ ^[0-9]+$ ]] || die "--port muss eine Zahl sein."

if [[ -e "$INSTALL_DIR/.env" ]]; then
  die "$INSTALL_DIR/.env gibt es schon: hier ist L-Project bereits installiert. Für ein Update: cd $INSTALL_DIR && ./update.sh"
fi
mkdir -p "$INSTALL_DIR" 2>/dev/null || die "$INSTALL_DIR kann nicht angelegt werden. Mit sudo anlegen und diesem User geben: sudo mkdir -p $INSTALL_DIR && sudo chown $(id -un): $INSTALL_DIR"
[[ -w "$INSTALL_DIR" ]] || die "Keine Schreibrechte in $INSTALL_DIR (sudo chown $(id -un): $INSTALL_DIR)."

# --- Release -----------------------------------------------------------------------------------
gh_get() {
  local path="$1" accept="${2:-application/vnd.github+json}"
  local args=(-fsSL --retry 3 --retry-delay 2 -H "Accept: $accept" -H "X-GitHub-Api-Version: 2022-11-28")
  [[ -n "$GITHUB_TOKEN" ]] && args+=(-H "Authorization: Bearer $GITHUB_TOKEN")
  curl "${args[@]}" "$GITHUB_API/repos/$GITHUB_REPO/$path"
}
normalize() { local v="$1"; printf '%s' "${v#[Vv]}"; }

log "Frage Releases von $GITHUB_REPO ab …"
release_json=''
if [[ -n "$WANT_VERSION" ]]; then
  for candidate in "V$(normalize "$WANT_VERSION")" "v$(normalize "$WANT_VERSION")" "$(normalize "$WANT_VERSION")"; do
    release_json="$(gh_get "releases/tags/$candidate" 2>/dev/null)" && break
    release_json=''
  done
else
  release_json="$(gh_get releases/latest 2>/dev/null)" || release_json=''
fi
[[ -n "$release_json" ]] || die "Kein Release in https://github.com/$GITHUB_REPO gefunden${WANT_VERSION:+ (Version $WANT_VERSION)}."
RELEASE_TAG="$(jq -r '.tag_name' <<<"$release_json")"
RELEASE_VERSION="$(normalize "$RELEASE_TAG")"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"; docker logout ghcr.io >/dev/null 2>&1 || true' EXIT
for f in docker-compose.yml update.sh .env.example release.env; do
  gh_get "contents/$f?ref=$RELEASE_TAG" application/vnd.github.raw >"$TMP_DIR/$f" ||
    die "$f aus Release $RELEASE_TAG konnte nicht geladen werden."
done
grep -q '^services:' "$TMP_DIR/docker-compose.yml" || die "Geladene Compose-Datei ist ungültig."
# Update-Dienst (ab 1.7.0; ältere Releases haben ihn nicht)
gh_get "contents/update-agent.sh?ref=$RELEASE_TAG" application/vnd.github.raw >"$TMP_DIR/update-agent.sh" 2>/dev/null &&
  head -n1 "$TMP_DIR/update-agent.sh" | grep -q '^#!/usr/bin/env bash' || rm -f "$TMP_DIR/update-agent.sh"
IMAGE_TAG="$(sed -n 's/^[[:space:]]*IMAGE_TAG=//p' "$TMP_DIR/release.env" | tail -n1 | tr -d '\r"'\'' ')"
[[ "$IMAGE_TAG" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$ ]] || die "release.env enthält keinen gültigen IMAGE_TAG."
ok "Version $RELEASE_VERSION"

# --- Angaben -----------------------------------------------------------------------------------
if [[ -z "$PUBLIC_URL" ]]; then
  [[ $ASSUME_YES -eq 0 && -t 0 ]] || die "--url fehlt (z. B. --url https://projekte.example.com)."
  echo
  echo "Unter welcher Adresse soll L-Project erreichbar sein? Für HTTPS braucht es davor einen"
  echo "Reverse-Proxy (z. B. Caddy, siehe README). Zum Ausprobieren ohne Domain: http://<server-ip>:$WEB_PORT"
  read -r -p "Adresse: " PUBLIC_URL
fi
PUBLIC_URL="${PUBLIC_URL%/}"
[[ "$PUBLIC_URL" =~ ^https?://[^[:space:]/]+(/[^[:space:]]*)?$ ]] || die "Ungültige Adresse: $PUBLIC_URL (mit http:// oder https://)"

# Ohne HTTPS (Test über die IP) muss der Port von außen erreichbar sein.
WEB_BIND=127.0.0.1
if [[ "$PUBLIC_URL" == http://* ]]; then
  WEB_BIND=0.0.0.0
  warn "Adresse ohne HTTPS: Port $WEB_PORT wird auf ALLEN Netzwerkschnittstellen geöffnet, Passwörter gehen unverschlüsselt durchs Netz. Nur zum Testen in einem vertrauenswürdigen Netz."
  if [[ $ASSUME_YES -eq 0 ]]; then
    [[ -t 0 ]] || die "Ohne HTTPS nur mit Bestätigung: --yes anhängen oder eine https://-Adresse verwenden."
    read -r -p "Trotzdem ohne HTTPS installieren? [j/N] " answer
    [[ "$answer" =~ ^[jJyY]$ ]] || die "Abgebrochen. Mit https://-Adresse und Reverse-Proxy installieren (siehe README)."
  fi
fi

# --- Dateien -----------------------------------------------------------------------------------
cd "$INSTALL_DIR"
install -m 644 "$TMP_DIR/docker-compose.yml" docker-compose.yml
install -m 755 "$TMP_DIR/update.sh" update.sh
[[ -f "$TMP_DIR/update-agent.sh" ]] && install -m 755 "$TMP_DIR/update-agent.sh" update-agent.sh
install -m 644 "$TMP_DIR/.env.example" .env.example

SETUP_TOKEN="$(openssl rand -hex 24)"
set_value() { # KEY WERT: ersetzt "KEY=" oder "#KEY=" in der .env, sonst anhängen
  local key="$1" value="$2" escaped
  escaped="$(printf '%s' "$value" | sed -e 's/[\\&|]/\\&/g')"
  if grep -Eq "^#?${key}=" .env; then
    sed -i -E "0,/^#?${key}=.*/s||${key}=${escaped}|" .env
  else
    printf '%s=%s\n' "$key" "$value" >>.env
  fi
}
umask 077
cp .env.example .env
set_value PUBLIC_URL "$PUBLIC_URL"
set_value POSTGRES_PASSWORD "$(openssl rand -hex 24)"
set_value SETTINGS_SECRET "$(openssl rand -hex 32)"
set_value SETUP_TOKEN "$SETUP_TOKEN"
set_value WEB_PORT "$WEB_PORT"
set_value WEB_BIND "$WEB_BIND"
set_value IMAGE_TAG "$IMAGE_TAG"
set_value APP_VERSION "$RELEASE_VERSION"
[[ -f update-agent.sh ]] && set_value UPDATE_AGENT_TOKEN "$(openssl rand -hex 32)"
chmod 600 .env
umask 022
mkdir -p backups && chmod 700 backups
docker compose config -q || die "Die Konfiguration ist ungültig (siehe oben)."
ok "Angelegt: $INSTALL_DIR/{docker-compose.yml,.env,update.sh}"

if [[ $START -eq 0 ]]; then
  echo "Starten mit: cd $INSTALL_DIR && docker compose up -d"
  exit 0
fi

# --- Update-Dienst -----------------------------------------------------------------------------
# Für Updates aus der Oberfläche läuft auf dem Server ein kleiner systemd-Dienst (update-agent.sh).
# Ihn einzurichten braucht Root-Rechte; ohne sie bleibt ein Hinweis.
setup_agent() {
  [[ $AGENT -eq 1 && -f "$INSTALL_DIR/update-agent.sh" ]] || return 0
  command -v systemctl >/dev/null 2>&1 || {
    warn "Ohne systemd kein Update-Dienst; Updates mit ./update.sh."
    return 0
  }
  local ok_agent=1
  if [[ $EUID -eq 0 ]]; then
    "$INSTALL_DIR/update-agent.sh" --install || ok_agent=0
  elif command -v sudo >/dev/null 2>&1 && [[ $ASSUME_YES -eq 0 && -t 0 ]]; then
    echo
    echo "Für Updates aus der Oberfläche (Konfiguration → System) richte ich einen kleinen Dienst ein."
    read -r -p "Update-Dienst jetzt einrichten (braucht sudo)? [J/n] " answer
    if [[ ! "$answer" =~ ^[nN]$ ]]; then
      sudo "$INSTALL_DIR/update-agent.sh" --install || ok_agent=0
    else
      ok_agent=0
    fi
  else
    ok_agent=0
  fi
  [[ $ok_agent -eq 1 ]] ||
    echo "Update-Dienst später einrichten: sudo $INSTALL_DIR/update-agent.sh --install"
  return 0
}

# --- Start -------------------------------------------------------------------------------------
log "Lade Images (das dauert beim ersten Mal etwas) …"
if ! docker compose pull --quiet 2>"$TMP_DIR/pull.txt"; then
  if [[ -n "$GITHUB_TOKEN" ]]; then
    printf '%s' "$GITHUB_TOKEN" | docker login ghcr.io -u "$GHCR_USER" --password-stdin >/dev/null ||
      die "Anmeldung an ghcr.io fehlgeschlagen."
    docker compose pull --quiet || die "Images konnten nicht geladen werden."
  else
    cat "$TMP_DIR/pull.txt" >&2
    die "Images konnten nicht geladen werden. Internetverbindung zu ghcr.io prüfen."
  fi
fi
log "Starte (Datenbank, Migrationen, API, Web) …"
docker compose up -d
HEALTH_URL="http://127.0.0.1:$WEB_PORT/api/health/ready"
for _ in $(seq 1 60); do
  if curl -fsS -o /dev/null --max-time 5 "$HEALTH_URL" 2>/dev/null; then
    echo
    ok "L-Project $RELEASE_VERSION läuft."
    echo
    printf '%sErsteinrichtung:%s %s/setup?token=%s\n' "$C_BOLD" "$C_OFF" "$PUBLIC_URL" "$SETUP_TOKEN"
    echo "  (Der Token steht auch als SETUP_TOKEN in $INSTALL_DIR/.env.)"
    echo
    setup_agent
    echo "Updates:   Konfiguration → System in der Oberfläche, oder: cd $INSTALL_DIR && ./update.sh"
    echo "Logs:      cd $INSTALL_DIR && docker compose logs -f api"
    [[ "$PUBLIC_URL" == https://* ]] &&
      echo "HTTPS:     Reverse-Proxy auf 127.0.0.1:$WEB_PORT einrichten (siehe README), falls noch nicht geschehen."
    exit 0
  fi
  sleep 3
done
docker compose logs --no-color --tail 40 migrate api >&2 || true
die "Die Anwendung antwortet nicht auf $HEALTH_URL. Logs oben; danach erneut: docker compose up -d"
