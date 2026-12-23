#!/usr/bin/env bash
#
# install.sh — instala la sesión persistente de Snowflake (sfs) y su skill.
#
# Uso:
#   ./install.sh                 instala todo (instala `snow` si falta y configura conexión)
#   ./install.sh --no-autostart  no instala el LaunchAgent
#   ./install.sh --no-wizard     no lanza el asistente de conexión
#   ./install.sh --skill-only    solo la skill
#   ./install.sh --daemon-only   solo daemon + comando
#   ./install.sh --dry-run       muestra qué haría, sin cambiar nada
#   ./install.sh --uninstall     desinstala todo
#
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE="$HOME/.snowflake-session"
SKILL_CANON="$HOME/.agents/skills/snowflake-session"
LAUNCH_AGENT="$HOME/Library/LaunchAgents/com.oscarsm.snowflake-session.plist"
LOCAL_BIN="$HOME/.local/bin"
CONF_F="$BASE/config.json"

DO_AUTOSTART=1
DO_SKILL=1
DO_DAEMON=1
DO_WIZARD=1
DRY_RUN=0
UNINSTALL=0

for arg in "$@"; do
  case "$arg" in
    --no-autostart) DO_AUTOSTART=0 ;;
    --no-wizard)    DO_WIZARD=0 ;;
    --skill-only)   DO_DAEMON=0; DO_WIZARD=0 ;;
    --daemon-only)  DO_SKILL=0 ;;
    --dry-run)      DRY_RUN=1 ;;
    --uninstall)    UNINSTALL=1 ;;
    -h|--help)      sed -n '3,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "opción desconocida: $arg" >&2; exit 2 ;;
  esac
done

# ------------------------------------------------------------------ utilidades

c_info()  { printf '\033[0;34m==>\033[0m %s\n' "$*"; }
c_ok()    { printf '\033[0;32m  ok\033[0m %s\n' "$*"; }
c_warn()  { printf '\033[0;33m  !!\033[0m %s\n' "$*"; }
c_err()   { printf '\033[0;31m  xx\033[0m %s\n' "$*" >&2; }

run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '     [dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

# Localiza un intérprete de Python que tenga snowflake-connector instalado.
find_python() {
  local cands=()
  for d in /opt/homebrew/opt/snowflake-cli/libexec/bin/python \
           /usr/local/opt/snowflake-cli/libexec/bin/python; do
    [ -x "$d" ] && cands+=("$d")
  done
  for d in /opt/homebrew/Cellar/snowflake-cli/*/libexec/bin/python \
           /usr/local/Cellar/snowflake-cli/*/libexec/bin/python; do
    [ -x "$d" ] && cands+=("$d")
  done
  local p3; p3="$(command -v python3 2>/dev/null || true)"
  [ -n "$p3" ] && cands+=("$p3")

  for c in "${cands[@]}"; do
    if "$c" -c "import snowflake.connector" >/dev/null 2>&1; then
      printf '%s' "$c"
      return 0
    fi
  done
  return 1
}

# ------------------------------------------------------------------ desinstalar

if [ "$UNINSTALL" -eq 1 ]; then
  c_info "desinstalando"
  if [ -f "$LAUNCH_AGENT" ]; then
    run launchctl bootout "gui/$(id -u)" "$LAUNCH_AGENT" 2>/dev/null || true
    run rm -f "$LAUNCH_AGENT"
    c_ok "LaunchAgent eliminado"
  fi
  if [ -x "$BASE/bin/sfs" ]; then
    run "$BASE/bin/sfs" stop >/dev/null 2>&1 || true
  fi
  run rm -rf "$BASE"
  c_ok "daemon y datos eliminados ($BASE)"
  run rm -f "$LOCAL_BIN/sfs"
  c_ok "comando eliminado ($LOCAL_BIN/sfs)"
  if [ -d "$SKILL_CANON" ]; then
    run rm -rf "$SKILL_CANON"
    c_ok "skill eliminada ($SKILL_CANON)"
  fi
  c_warn "los symlinks de la skill en los agentes quedan huérfanos; elimínalos con:"
  echo "     find ~ -maxdepth 4 -type l -name snowflake-session -delete"
  c_info "nota: el CLI de Snowflake ('snow') y tus conexiones NO se han tocado"
  exit 0
fi

# ------------------------------------------------------------------ requisitos

c_info "comprobando requisitos"

# --- 1. CLI de Snowflake: instalarlo si falta
if ! command -v snow >/dev/null 2>&1; then
  c_warn "el CLI de Snowflake ('snow') no está instalado"

  if ! command -v brew >/dev/null 2>&1; then
    c_err "Homebrew no está disponible, no puedo instalarlo automáticamente."
    echo "     Instala Homebrew:  https://brew.sh"
    echo "     Después:           brew install snowflake-cli"
    exit 1
  fi

  c_info "instalando snowflake-cli con Homebrew (puede tardar)"
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "     [dry-run] brew install snowflake-cli"
  else
    if ! brew install snowflake-cli; then
      c_err "la instalación con Homebrew falló"
      echo "     Prueba a mano:  brew install snowflake-cli"
      exit 1
    fi
    hash -r 2>/dev/null || true
  fi

  if [ "$DRY_RUN" -eq 0 ] && ! command -v snow >/dev/null 2>&1; then
    c_err "'snow' sigue sin estar en el PATH tras la instalación"
    echo "     Abre una terminal nueva y vuelve a ejecutar ./install.sh"
    exit 1
  fi
  c_ok "CLI de Snowflake instalado"
else
  c_ok "CLI de Snowflake: $(command -v snow)"
fi

# --- 2. Intérprete con el conector
PY="$(find_python || true)"
if [ -z "$PY" ]; then
  c_err "no se encontró un Python con 'snowflake-connector-python'."
  echo "     El CLI lo incluye; si acabas de instalarlo, abre una terminal nueva."
  echo "     Alternativa:  pip install snowflake-connector-python"
  exit 1
fi
c_ok "intérprete: $PY"

# ------------------------------------------------------------------ conexión

HAVE_CONNECTIONS=0
if snow connection list --format json 2>/dev/null | grep -q connection_name; then
  HAVE_CONNECTIONS=1
fi

if [ "$DO_WIZARD" -eq 1 ] && [ "$DO_DAEMON" -eq 1 ]; then
  if [ "$HAVE_CONNECTIONS" -eq 0 ]; then
    c_info "no hay ninguna conexión configurada"
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "     [dry-run] lanzaría el asistente de conexión (lib/wizard.sh)"
    else
      # shellcheck source=/dev/null
      source "$REPO_DIR/lib/wizard.sh"
      if wizard_main; then
        SELECTED_CONN="${SFS_WIZ_CONNECTION:-}"
      else
        c_err "el asistente no completó la configuración"
        echo "     Puedes configurarla luego con:  snow connection add"
        echo "     y volver a ejecutar:            ./install.sh"
        exit 1
      fi
    fi
  else
    c_ok "conexión de Snowflake ya configurada"
    if [ "$DRY_RUN" -eq 0 ]; then
      echo
      local_choice=""
      printf '  ¿Reconfigurar la conexión con el asistente? [y/N]: '
      read -r local_choice || local_choice=""
      local_choice="$(printf '%s' "$local_choice" | tr '[:upper:]' '[:lower:]')"
      case "$local_choice" in
        y|yes|s|si|sí)
          # shellcheck source=/dev/null
          source "$REPO_DIR/lib/wizard.sh"
          wizard_main || c_warn "asistente cancelado; se conserva la conexión actual"
          SELECTED_CONN="${SFS_WIZ_CONNECTION:-}"
          ;;
        *) SELECTED_CONN="" ;;
      esac
    fi
  fi
else
  [ "$DO_WIZARD" -eq 0 ] && c_warn "asistente de conexión omitido (--no-wizard)"
fi

# ------------------------------------------------------------------ daemon

if [ "$DO_DAEMON" -eq 1 ]; then
  c_info "instalando daemon y comando"
  run mkdir -p "$BASE"/{bin,run,log}
  run cp "$REPO_DIR/bin/sfs"     "$BASE/bin/sfs"
  run cp "$REPO_DIR/bin/sfsd.py" "$BASE/bin/sfsd.py"
  run chmod +x "$BASE/bin/sfs" "$BASE/bin/sfsd.py"
  c_ok "instalado en $BASE"

  # Guardar la conexión elegida para que el daemon la use (y launchd también).
  if [ -n "${SELECTED_CONN:-}" ] && [ "$DRY_RUN" -eq 0 ]; then
    printf '{"connection": "%s"}\n' "$SELECTED_CONN" > "$CONF_F"
    c_ok "conexión fijada: $SELECTED_CONN"
  elif [ "$DRY_RUN" -eq 1 ] && [ -n "${SELECTED_CONN:-}" ]; then
    echo "     [dry-run] escribiría $CONF_F con connection=$SELECTED_CONN"
  fi

  run mkdir -p "$LOCAL_BIN"
  if [ -e "$LOCAL_BIN/sfs" ] && [ ! -L "$LOCAL_BIN/sfs" ]; then
    c_warn "$LOCAL_BIN/sfs existe y no es un enlace; se sobrescribe"
    run rm -f "$LOCAL_BIN/sfs"
  fi
  run ln -sf "$BASE/bin/sfs" "$LOCAL_BIN/sfs"
  c_ok "comando enlazado: $LOCAL_BIN/sfs"

  case ":$PATH:" in
    *":$LOCAL_BIN:"*) c_ok "$LOCAL_BIN está en el PATH" ;;
    *) c_warn "$LOCAL_BIN no está en el PATH"
       echo "     Añade a tu ~/.zshrc:  export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
  esac

  if [ "$DO_AUTOSTART" -eq 1 ]; then
    c_info "instalando arranque automático (launchd)"
    run mkdir -p "$(dirname "$LAUNCH_AGENT")"
    if [ "$DRY_RUN" -eq 0 ]; then
      cat > "$LAUNCH_AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.oscarsm.snowflake-session</string>
    <key>ProgramArguments</key>
    <array>
        <string>$PY</string>
        <string>$BASE/bin/sfsd.py</string>
    </array>
    <key>WorkingDirectory</key>
    <string>$BASE</string>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>StandardOutPath</key>
    <string>$BASE/log/sfs.log</string>
    <key>StandardErrorPath</key>
    <string>$BASE/log/sfs.log</string>
    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    </dict>
</dict>
</plist>
PLIST
      c_ok "LaunchAgent escrito: $LAUNCH_AGENT"
    else
      echo "     [dry-run] escribiría $LAUNCH_AGENT"
    fi
    run launchctl bootout "gui/$(id -u)" "$LAUNCH_AGENT" 2>/dev/null || true
    if run launchctl bootstrap "gui/$(id -u)" "$LAUNCH_AGENT" 2>/dev/null; then
      c_ok "arranque automático activado"
    else
      c_warn "no se pudo cargar el LaunchAgent; arranca a mano con: sfs start"
    fi
  else
    c_warn "arranque automático omitido (--no-autostart)"
  fi
fi

# ------------------------------------------------------------------ skill

if [ "$DO_SKILL" -eq 1 ]; then
  c_info "instalando skill en los agentes detectados"
  run mkdir -p "$(dirname "$SKILL_CANON")"
  run rm -rf "$SKILL_CANON"
  run cp -R "$REPO_DIR/skill" "$SKILL_CANON"
  c_ok "skill canónica: $SKILL_CANON"

  link_skill() {
    local dir="$1" rel="$2"
    [ -d "$dir" ] || return 0
    local target="$dir/snowflake-session"
    if [ -L "$target" ]; then
      c_ok "$dir (ya enlazada)"
    elif [ -e "$target" ]; then
      c_warn "$dir/snowflake-session existe y no es un enlace; se omite"
    else
      run ln -s "$rel" "$target"
      c_ok "$dir"
    fi
  }

  link_skill "$HOME/.opencode/skills"       "../../.agents/skills/snowflake-session"
  link_skill "$HOME/.claude/skills"         "../../.agents/skills/snowflake-session"
  link_skill "$HOME/.codex/skills"          "../../.agents/skills/snowflake-session"
  link_skill "$HOME/.codebuddy/skills"      "../../.agents/skills/snowflake-session"
  link_skill "$HOME/.github/skills"         "../../.agents/skills/snowflake-session"
  link_skill "$HOME/.gemini/config/skills"  "../../../.agents/skills/snowflake-session"
  link_skill "$HOME/.cursor/skills"         "../../.agents/skills/snowflake-session"
  link_skill "$HOME/.amp/skills"            "../../.agents/skills/snowflake-session"
fi

# ------------------------------------------------------------------ resumen

echo
c_info "instalación completada"
echo
echo "  Siguiente paso:"
echo "    sfs start                 arranca el daemon (no abre navegador)"
echo "    sfs sql \"SELECT 1\"        primera consulta: abre el navegador una vez"
echo "    sfs status                comprueba el estado"
echo
echo "  Documentación:"
echo "    $REPO_DIR/README.md"
echo "    $REPO_DIR/docs/INSTALL.md"
echo "    $REPO_DIR/docs/USAGE.md"
echo "    $REPO_DIR/docs/SKILLS.md"
