#!/usr/bin/env bash
#
# wizard.sh — configura una conexión del CLI de Snowflake de forma interactiva.
#
# Se invoca desde install.sh, pero también puede ejecutarse suelto:
#   ./lib/wizard.sh
#
# Variables de salida (se exportan al llamador):
#   SFS_WIZ_CONNECTION   nombre de la conexión creada o elegida
#
set -uo pipefail

WIZ_BOLD=$'\033[1m'; WIZ_DIM=$'\033[2m'; WIZ_OFF=$'\033[0m'
WIZ_BLUE=$'\033[0;34m'; WIZ_GREEN=$'\033[0;32m'; WIZ_YELL=$'\033[0;33m'; WIZ_RED=$'\033[0;31m'

wiz_info() { printf '%s==>%s %s\n' "$WIZ_BLUE" "$WIZ_OFF" "$*"; }
wiz_ok()   { printf '%s  ok%s %s\n' "$WIZ_GREEN" "$WIZ_OFF" "$*"; }
wiz_warn() { printf '%s  !!%s %s\n' "$WIZ_YELL" "$WIZ_OFF" "$*"; }
wiz_err()  { printf '%s  xx%s %s\n' "$WIZ_RED" "$WIZ_OFF" "$*" >&2; }

# Cuenta propuesta cuando no hay ninguna conexión de la que deducirla.
# Sobrescribible:  SFS_DEFAULT_ACCOUNT=miempresa.west-europe.azure ./install.sh
DEFAULT_ACCOUNT="${SFS_DEFAULT_ACCOUNT:-inditex.west-europe.azure}"

# Cuenta a proponer: la de las conexiones existentes si hay alguna; si no, la conocida.
guess_account() {
  local acct=""
  acct="$(snow connection list --format json 2>/dev/null | python3 -c '
import collections, json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
c = collections.Counter(x.get("parameters", {}).get("account", "") for x in data)
c.pop("", None)
if c:
    print(c.most_common(1)[0][0])
' 2>/dev/null || true)"
  [ -n "$acct" ] || acct="$DEFAULT_ACCOUNT"
  printf '%s' "$acct"
}

# Email a proponer: git config, o el usuario de una conexión existente.
guess_user() {
  local u=""
  u="$(git config --global user.email 2>/dev/null || true)"
  if [ -z "$u" ]; then
    u="$(snow connection list --format json 2>/dev/null | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for x in data:
    u = x.get("parameters", {}).get("user", "")
    if u:
        print(u)
        break
' 2>/dev/null || true)"
  fi
  printf '%s' "$u"
}

# Pregunta con valor por defecto. Uso: ask <variable> <pregunta> [defecto]
ask() {
  local __var="$1" __prompt="$2" __default="${3:-}" __reply=""
  if [ -n "$__default" ]; then
    printf '  %s [%s]: ' "$__prompt" "$__default" >&2
  else
    printf '  %s: ' "$__prompt" >&2
  fi
  read -r __reply || __reply=""
  [ -z "$__reply" ] && __reply="$__default"
  printf -v "$__var" '%s' "$__reply"
}

# Pregunta sí/no. Uso: ask_yn <variable> <pregunta> <defecto: y|n>
ask_yn() {
  local __var="$1" __prompt="$2" __default="${3:-y}" __reply="" __low=""
  local __hint="[Y/n]"; [ "$__default" = "n" ] && __hint="[y/N]"
  printf '  %s %s: ' "$__prompt" "$__hint" >&2
  read -r __reply || __reply=""
  [ -z "$__reply" ] && __reply="$__default"
  __low="$(printf '%s' "$__reply" | tr '[:upper:]' '[:lower:]')"
  case "$__low" in
    y|yes|s|si) printf -v "$__var" 'y' ;;
    *)          printf -v "$__var" 'n' ;;
  esac
}

# Lista las conexiones existentes como "nombre<TAB>detalle".
list_connections() {
  snow connection list --format json 2>/dev/null | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for c in data:
    p = c.get("parameters", {})
    parts = [p.get("account", "?")]
    if p.get("user"):
        parts.append(p["user"])
    if p.get("database"):
        parts.append(p["database"])
    name = c.get("connection_name", "")
    detail = ", ".join(parts)
    print(name + "\t" + detail)
'
}

wizard_main() {
  echo
  printf '%s%s%s\n' "$WIZ_BOLD" "Configuración de la conexión de Snowflake" "$WIZ_OFF"
  echo "  El CLI de Snowflake necesita una conexión configurada."
  echo

  local -a existing=()
  local line
  while IFS= read -r line; do
    [ -n "$line" ] && existing+=("$line")
  done < <(list_connections)

  local conn_name=""

  if [ "${#existing[@]}" -gt 0 ]; then
    echo "  Conexiones ya configuradas:"
    local i=1
    for line in "${existing[@]}"; do
      printf '    %d) %-24s %s%s\n' "$i" "${line%%$'\t'*}" "$WIZ_DIM${line#*$'\t'}$WIZ_OFF"
      i=$((i+1))
    done
    echo
    local use_existing=""
    ask_yn use_existing "¿Usar una de estas conexiones?" "y"

    if [ "$use_existing" = "y" ]; then
      local chosen=""
      ask chosen "Número o nombre de la conexión" "1"
      if [[ "$chosen" =~ ^[0-9]+$ ]] && [ "$chosen" -ge 1 ] && [ "$chosen" -le "${#existing[@]}" ]; then
        conn_name="${existing[$((chosen-1))]%%$'\t'*}"
      else
        conn_name="$chosen"
      fi
      if [ -z "$conn_name" ]; then
        wiz_err "no se eligió ninguna conexión"
        return 1
      fi
      wiz_ok "conexión seleccionada: $conn_name"
      SFS_WIZ_CONNECTION="$conn_name"
      export SFS_WIZ_CONNECTION
      return 0
    fi
    echo
  fi

  # ---------------------------------------------------------------- nueva conexión
  echo "  Vamos a crear una conexión nueva."
  echo
  local account="" user="" db="" schema="" role="" wh="" default_conn=""

  # Un nombre de conexión no puede repetirse: buscar uno libre.
  local base="inditex" n=1 candidate="inditex"
  while :; do
    local clash=0
    for line in "${existing[@]:-}"; do
      [ "${line%%$'\t'*}" = "$candidate" ] && clash=1 && break
    done
    [ "$clash" -eq 0 ] && break
    n=$((n+1)); candidate="inditex$n"
  done

  ask conn_name "Nombre de la conexión" "$candidate"

  local def_account def_user
  def_account="$(guess_account)"
  def_user="$(guess_user)"

  echo "  ${WIZ_DIM}Pulsa Enter para aceptar el valor propuesto entre corchetes.${WIZ_OFF}"
  ask account "Cuenta Snowflake (account)" "$def_account"
  if [ -z "$account" ]; then
    wiz_err "la cuenta es obligatoria"
    return 1
  fi

  if [ -n "$def_user" ]; then
    ask user "Usuario (email)" "$def_user"
  else
    ask user "Usuario (email corporativo)" ""
  fi
  if [ -z "$user" ]; then
    wiz_err "el usuario es obligatorio"
    return 1
  fi

  echo
  echo "  Autenticación:"
  echo "    1) externalbrowser  ${WIZ_DIM}(SSO por navegador; la que usa sfs)${WIZ_OFF}"
  echo "    2) username_password"
  echo "    3) keypair"
  local auth_choice=""
  ask auth_choice "Elige" "1"
  local auth="externalbrowser"
  case "$auth_choice" in
    2) auth="username_password" ;;
    3) auth="snowflake_jwt" ;;
    *) auth="externalbrowser" ;;
  esac

  echo
  echo "  ${WIZ_DIM}Los campos siguientes son opcionales; pulsa Enter para omitirlos.${WIZ_OFF}"
  ask db     "Database por defecto" ""
  ask schema "Schema por defecto" ""
  ask role   "Role por defecto" ""
  ask wh     "Warehouse por defecto" ""

  echo
  ask_yn default_conn "¿Marcar como conexión por defecto del CLI?" "y"

  local -a args=(
    -n "$conn_name"
    -a "$account"
    -u "$user"
    -A "$auth"
    --no-interactive
  )
  [ -n "$db" ]     && args+=(-d "$db")
  [ -n "$schema" ] && args+=(-s "$schema")
  [ -n "$role" ]   && args+=(-r "$role")
  [ -n "$wh" ]     && args+=(-w "$wh")

  echo
  wiz_info "creando conexión '$conn_name'"
  local out
  if ! out=$(snow connection add "${args[@]}" 2>&1); then
    wiz_err "no se pudo crear la conexión:"
    echo "$out" | sed 's/^/     /' >&2
    return 1
  fi
  wiz_ok "conexión '$conn_name' creada"

  if [ "$default_conn" = "y" ]; then
    if snow connection set-default "$conn_name" >/dev/null 2>&1; then
      wiz_ok "marcada como conexión por defecto"
    else
      wiz_warn "no se pudo marcar como por defecto; da igual, sfs usa SFS_CONNECTION"
    fi
  fi

  # ---------------------------------------------------------------- verificación
  echo
  local test_conn=""
  ask_yn test_conn "¿Probar la conexión ahora? (abre el navegador)" "n"
  if [ "$test_conn" = "y" ]; then
    wiz_info "probando '$conn_name'…"
    if snow connection test -c "$conn_name" 2>&1 | sed 's/^/     /'; then
      wiz_ok "conexión verificada"
    else
      wiz_warn "la prueba falló; revisa la cuenta/usuario antes de usar sfs"
    fi
  fi

  SFS_WIZ_CONNECTION="$conn_name"
  export SFS_WIZ_CONNECTION
  return 0
}

# Permite ejecutarlo suelto: ./lib/wizard.sh
if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  wizard_main
  rc=$?
  echo
  if [ "$rc" -eq 0 ] && [ -n "${SFS_WIZ_CONNECTION:-}" ]; then
    echo "conexión resultante: $SFS_WIZ_CONNECTION"
    echo
    echo "para que sfs la use:"
    echo "  SFS_CONNECTION=$SFS_WIZ_CONNECTION sfs start"
  fi
  exit "$rc"
fi
