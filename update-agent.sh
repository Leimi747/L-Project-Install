#!/usr/bin/env bash
# L-Project: Update-Dienst für Updates aus der Oberfläche (Konfiguration → System).
#
# Die Anwendung selbst darf keine Container steuern (kein Docker-Socket im Container). Dieser
# kleine Dienst läuft deshalb auf dem Server, fragt die API alle paar Sekunden nach einem
# Update-Auftrag und führt dann ./update.sh aus (mit Sicherung und automatischem Rollback).
# Fortschritt und Ergebnis meldet er an die API zurück. Er kann nur eine Versionsnummer
# entgegennehmen; welche Dateien und Images installiert werden, entscheidet update.sh.
#
# Anmeldung an der API mit UPDATE_AGENT_TOKEN aus der .env (legt --install an).
#
# Aufruf (im Installationsordner, z. B. /opt/l-project):
#   sudo ./update-agent.sh --install     Dienst einrichten (systemd) und starten
#   sudo ./update-agent.sh --uninstall   Dienst entfernen
#   ./update-agent.sh --status           Zustand anzeigen
#   ./update-agent.sh run                Dauerbetrieb (so startet ihn systemd)
#
# Einstellungen (optional) in update.env neben dieser Datei:
#   AGENT_API_URL        Standard: http://127.0.0.1:${WEB_PORT:-8080}/api
#   AGENT_POLL_SECONDS   Abstand der Nachfragen (Standard: 10)
#   AGENT_SERVICE_NAME   Name des systemd-Dienstes (Standard: l-project-updater)
set -Eeuo pipefail

AGENT_VERSION=1
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
INSTALL_DIR="$SCRIPT_DIR"
ENV_FILE="$INSTALL_DIR/.env"
CONFIG_FILE="$INSTALL_DIR/update.env"
UPDATE_SCRIPT="$INSTALL_DIR/update.sh"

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

# KEY=Wert aus einer Datei lesen, ohne sie auszuführen (wie update.sh).
conf_get() {
  local key="$1" file="$2"
  [[ -f "$file" ]] || return 0
  sed -n "s/^[[:space:]]*${key}=//p" "$file" | tail -n1 | sed -e 's/^["'\'']//' -e 's/["'\'']$//' -e 's/\r$//'
}
setting() { # Umgebung vor update.env
  local key="$1" default="${2:-}" value="${!1:-}"
  [[ -n "$value" ]] || value="$(conf_get "$key" "$CONFIG_FILE")"
  printf '%s' "${value:-$default}"
}

SERVICE_NAME="$(setting AGENT_SERVICE_NAME l-project-updater)"
[[ "$SERVICE_NAME" =~ ^[A-Za-z0-9_.-]+$ ]] || die "Ungültiger AGENT_SERVICE_NAME: $SERVICE_NAME"
UNIT_FILE="/etc/systemd/system/$SERVICE_NAME.service"

api_url() {
  local url
  url="$(setting AGENT_API_URL)"
  [[ -n "$url" ]] || url="http://127.0.0.1:$(conf_get WEB_PORT "$ENV_FILE" | grep -E '^[0-9]+$' || echo 8080)/api"
  [[ -n "$url" && "$url" != *"/api" && "$url" != *"/api/" ]] && warn "AGENT_API_URL sollte auf /api enden: $url"
  printf '%s' "${url%/}"
}

# POST an die API; Daten (JSON) von stdin. Das Token steht nicht in der Prozessliste.
api_post() {
  local path="$1"
  curl -fsS --max-time 20 \
    -H @<(printf 'Authorization: Bearer %s\n' "$TOKEN") \
    -H 'x-requested-with: l-project' \
    -H 'content-type: application/json' \
    --data-binary @- "$API_URL/$path"
}

script_update_pending() {
  [[ -f "$UPDATE_SCRIPT.new" || -f "$SELF.new" ]] && echo true || echo false
}

# --- Auftrag ausführen -------------------------------------------------------------------------
REPORT_MAX_BYTES=50000

report() { # report JOB STATUS LOGDATEI [MELDUNG] [EXITCODE]
  local job="$1" status="$2" file="$3" message="${4:-}" code="${5:-}"
  jq -n --arg jobId "$job" --arg status "$status" --arg message "$message" --arg code "$code" \
    --rawfile log <(tail -c "$REPORT_MAX_BYTES" "$file" 2>/dev/null || true) \
    '{jobId: $jobId, status: $status, log: $log}
      + (if $message != "" then {message: $message} else {} end)
      + (if $code != "" then {exitCode: ($code | tonumber)} else {} end)' |
    api_post update-agent/report >/dev/null
}

run_job() {
  local job="$1" version="$2"
  [[ "$job" =~ ^[0-9a-fA-F-]{36}$ ]] || { warn "Ungültige Auftrags-ID; ignoriert."; return 0; }
  local logdir="$INSTALL_DIR/backups"
  mkdir -p "$logdir" && chmod 700 "$logdir"
  local logfile
  logfile="$logdir/ui-update-$(date '+%Y%m%d-%H%M%S').log"
  : >"$logfile"
  chmod 600 "$logfile"

  if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$ ]]; then
    echo "Ungültige Versionsnummer vom Server: $version" >>"$logfile"
    report "$job" failed "$logfile" "Ungültige Versionsnummer." 1 || true
    return 0
  fi
  if [[ ! -x "$UPDATE_SCRIPT" ]]; then
    echo "$UPDATE_SCRIPT fehlt oder ist nicht ausführbar." >>"$logfile"
    report "$job" failed "$logfile" "update.sh fehlt im Installationsordner." 1 || true
    return 0
  fi

  log "Update auf $version (Auftrag $job), Protokoll: $logfile"
  printf '[%s] Update-Dienst: starte update.sh --yes --version %s\n' "$(date '+%H:%M:%S')" "$version" >>"$logfile"
  report "$job" running "$logfile" || true
  # Eigene Prozessgruppe nicht nötig: update.sh hält seine Sperre selbst.
  "$UPDATE_SCRIPT" --yes --version "$version" </dev/null >>"$logfile" 2>&1 &
  local pid=$! last=""
  while kill -0 "$pid" 2>/dev/null; do
    sleep 4
    local size
    size="$(stat -c %s "$logfile" 2>/dev/null || echo 0)"
    if [[ "$size" != "$last" ]]; then
      # Während des Umstellens ist die API kurz weg; dann einfach weiter.
      report "$job" running "$logfile" 2>/dev/null && last="$size" || true
    fi
  done
  local code=0
  wait "$pid" || code=$?

  local status message
  case "$code" in
    0) status=succeeded ;;
    2) status=rolled_back ;;
    *) status=failed ;;
  esac
  # Letzte Ergebniszeile von update.sh (✔ … / ✘ …) als Meldung
  message="$(sed -e 's/\x1b\[[0-9;]*[A-Za-z]//g' "$logfile" | grep -E '^(✔|✘) ' | tail -n1 | sed -E 's/^(✔|✘) //')" || true
  log "update.sh beendet mit $code ($status): $message"

  # Nach dem Umstellen startet die API neu: Ergebnis so lange zustellen, bis sie wieder antwortet.
  for _ in $(seq 1 90); do
    if report "$job" "$status" "$logfile" "$message" "$code" 2>/dev/null; then
      ok "Ergebnis gemeldet."
      return 0
    fi
    sleep 10
  done
  warn "Ergebnis konnte der API nicht gemeldet werden (Protokoll: $logfile)."
}

run_loop() {
  command -v jq >/dev/null 2>&1 || die "'jq' fehlt (sudo apt install jq)."
  command -v curl >/dev/null 2>&1 || die "'curl' fehlt (sudo apt install curl)."
  TOKEN="$(conf_get UPDATE_AGENT_TOKEN "$ENV_FILE")"
  [[ ${#TOKEN} -ge 32 ]] || die "UPDATE_AGENT_TOKEN fehlt in $ENV_FILE. Einrichten mit: sudo $SELF --install"
  API_URL="$(api_url)"
  local interval
  interval="$(setting AGENT_POLL_SECONDS 10)"
  [[ "$interval" =~ ^[0-9]+$ && "$interval" -ge 2 ]] || interval=10
  local host failures=0
  host="$(hostname 2>/dev/null || echo '')"
  log "Update-Dienst $AGENT_VERSION gestartet: $API_URL, alle ${interval}s, Ordner $INSTALL_DIR"
  while true; do
    local response
    if response="$(jq -n --arg v "$AGENT_VERSION" --arg h "$host" --argjson p "$(script_update_pending)" \
      '{version: $v, hostname: $h, scriptUpdatePending: $p}' | api_post update-agent/poll 2>&1)"; then
      [[ $failures -gt 0 ]] && log "API wieder erreichbar."
      failures=0
      local job version
      job="$(jq -r '.job.id // empty' <<<"$response" 2>/dev/null || true)"
      version="$(jq -r '.job.version // empty' <<<"$response" 2>/dev/null || true)"
      if [[ -n "$job" ]]; then
        run_job "$job" "$version"
        # Neu starten (systemd), damit eine neue Fassung dieses Skripts greift.
        exit 0
      fi
    else
      failures=$((failures + 1))
      # Nicht bei jedem Versuch ins Journal schreiben
      if [[ $failures -eq 1 || $((failures % 60)) -eq 0 ]]; then
        warn "API nicht erreichbar oder Token abgelehnt ($failures×): $response"
        [[ "$response" == *401* ]] &&
          warn "Token abgelehnt: Kennt die API UPDATE_AGENT_TOKEN? (docker compose up -d api nach Änderung der .env)"
        [[ "$response" == *404* ]] &&
          warn "Die installierte Version kennt den Update-Dienst noch nicht (ab 1.7.0). Einmal ./update.sh ausführen."
      fi
    fi
    sleep "$interval"
  done
}

# --- Einrichten --------------------------------------------------------------------------------
env_set() { # KEY WERT in der .env setzen, Besitzer und Rechte bleiben
  local key="$1" value="$2" tmp
  tmp="$(mktemp "$INSTALL_DIR/.env.XXXXXX")"
  grep -v "^[[:space:]]*${key}=" "$ENV_FILE" >"$tmp" || true
  printf '%s=%s\n' "$key" "$value" >>"$tmp"
  chmod --reference="$ENV_FILE" "$tmp" 2>/dev/null || chmod 600 "$tmp"
  chown --reference="$ENV_FILE" "$tmp" 2>/dev/null || true
  mv "$tmp" "$ENV_FILE"
}

as_owner() { # Befehl als Besitzer des Installationsordners
  if [[ "$RUN_USER" == root || "$(id -un)" == "$RUN_USER" ]]; then
    "$@"
  else
    runuser -u "$RUN_USER" -- "$@"
  fi
}

install_service() {
  [[ $EUID -eq 0 ]] || die "Zum Einrichten braucht es Root-Rechte: sudo $SELF --install"
  command -v systemctl >/dev/null 2>&1 || die "systemd fehlt. Ohne systemd den Dienst selbst starten: $SELF run"
  for cmd in docker curl jq openssl; do
    command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' fehlt. Installieren mit: sudo apt install $cmd"
  done
  [[ -f "$ENV_FILE" ]] || die "$ENV_FILE fehlt. Liegt dieses Skript im Installationsordner?"
  [[ -x "$UPDATE_SCRIPT" ]] || die "$UPDATE_SCRIPT fehlt. Es kommt mit der Installation (install.sh) bzw. aus dem Verteil-Repository."
  RUN_USER="$(stat -c %U "$INSTALL_DIR")"
  [[ "$RUN_USER" == root ]] && warn "Der Installationsordner gehört root; der Dienst läuft deshalb als root."
  if [[ "$RUN_USER" != root ]] && ! id -nG "$RUN_USER" | tr ' ' '\n' | grep -qx docker; then
    die "$RUN_USER ist nicht in der Gruppe 'docker' (sudo usermod -aG docker $RUN_USER)."
  fi

  local token restart_api=0
  token="$(conf_get UPDATE_AGENT_TOKEN "$ENV_FILE")"
  if [[ ${#token} -lt 32 ]]; then
    env_set UPDATE_AGENT_TOKEN "$(openssl rand -hex 32)"
    ok "UPDATE_AGENT_TOKEN in $ENV_FILE angelegt."
    restart_api=1
  fi

  if grep -q 'UPDATE_AGENT_TOKEN' "$INSTALL_DIR/docker-compose.yml" 2>/dev/null; then
    if [[ $restart_api -eq 1 ]]; then
      log "Starte die API neu, damit sie das Token kennt …"
      (cd "$INSTALL_DIR" && as_owner docker compose up -d --no-deps api >/dev/null) ||
        warn "API konnte nicht neu gestartet werden: cd $INSTALL_DIR && docker compose up -d api"
    fi
  else
    warn "Die installierte Version reicht das Token noch nicht an die API weiter. Einmal ./update.sh ausführen (ab Version 1.7.0); danach verbindet sich der Dienst von selbst."
  fi

  chmod 755 "$SELF"
  cat >"$UNIT_FILE" <<EOF
# Angelegt von $SELF --install
[Unit]
Description=L-Project Update-Dienst (Updates aus der Oberfläche)
After=network-online.target docker.service
Wants=network-online.target

[Service]
Type=simple
User=$RUN_USER
WorkingDirectory=$INSTALL_DIR
ExecStart=/usr/bin/env bash $SELF run
Restart=always
RestartSec=5
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable "$SERVICE_NAME" >/dev/null 2>&1
  systemctl restart "$SERVICE_NAME"
  sleep 2
  if systemctl is-active --quiet "$SERVICE_NAME"; then
    ok "Dienst $SERVICE_NAME läuft (als $RUN_USER). Updates jetzt unter Konfiguration → System."
  else
    systemctl --no-pager status "$SERVICE_NAME" || true
    die "Dienst $SERVICE_NAME startet nicht (journalctl -u $SERVICE_NAME)."
  fi
  echo "Logs: journalctl -u $SERVICE_NAME -f"
}

uninstall_service() {
  [[ $EUID -eq 0 ]] || die "Zum Entfernen braucht es Root-Rechte: sudo $SELF --uninstall"
  systemctl disable --now "$SERVICE_NAME" >/dev/null 2>&1 || true
  rm -f "$UNIT_FILE"
  systemctl daemon-reload
  ok "Dienst $SERVICE_NAME entfernt. Das Token bleibt in der .env (UPDATE_AGENT_TOKEN); ohne Dienst bleibt es ungenutzt."
}

show_status() {
  echo "Installationsordner: $INSTALL_DIR"
  echo "API:                 $(api_url)"
  local token
  token="$(conf_get UPDATE_AGENT_TOKEN "$ENV_FILE")"
  if [[ ${#token} -ge 32 ]]; then echo "Token:               gesetzt"; else echo "Token:               fehlt (sudo $SELF --install)"; fi
  if command -v systemctl >/dev/null 2>&1 && [[ -f "$UNIT_FILE" ]]; then
    echo "Dienst:              $(systemctl is-active "$SERVICE_NAME" 2>/dev/null || true) ($SERVICE_NAME)"
  else
    echo "Dienst:              nicht eingerichtet"
  fi
  [[ "$(script_update_pending)" == true ]] && echo "Hinweis:             neue Fassung der Skripte liegt bereit: ./update.sh --self-update"
  return 0
}

case "${1:-}" in
  run) run_loop ;;
  --install) install_service ;;
  --uninstall) uninstall_service ;;
  --status | status) show_status ;;
  -h | --help | '')
    usage
    ;;
  *) die "Unbekannte Option: $1 (Hilfe: --help)" ;;
esac
