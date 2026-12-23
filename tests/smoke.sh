#!/usr/bin/env bash
#
# smoke.sh — verifica que la instalación de sfs funciona.
#
# Uso: ./tests/smoke.sh [--with-login]
#
#   --with-login   ejecuta una consulta real (puede abrir el navegador)
#
set -uo pipefail

BASE="$HOME/.snowflake-session"
SOCK="$BASE/run/sfs.sock"
WITH_LOGIN=0
[ "${1:-}" = "--with-login" ] && WITH_LOGIN=1

pass=0
fail=0

ok()   { printf '  \033[0;32mPASS\033[0m %s\n' "$*"; pass=$((pass+1)); }
bad()  { printf '  \033[0;31mFAIL\033[0m %s\n' "$*"; fail=$((fail+1)); }
skip() { printf '  \033[0;33mSKIP\033[0m %s\n' "$*"; }

echo "smoke test: snowflake-session"
echo

# --- ficheros instalados
echo "1. ficheros"
for f in "$BASE/bin/sfs" "$BASE/bin/sfsd.py"; do
  if [ -x "$f" ]; then ok "$f"; else bad "falta o no ejecutable: $f"; fi
done
if [ -L "$HOME/.local/bin/sfs" ] || [ -x "$HOME/.local/bin/sfs" ]; then
  ok "comando en PATH ($HOME/.local/bin/sfs)"
else
  bad "no existe $HOME/.local/bin/sfs"
fi

# --- skill
echo
echo "2. skill"
CANON="$HOME/.agents/skills/snowflake-session/SKILL.md"
if [ -r "$CANON" ]; then
  ok "skill canónica"
  if head -5 "$CANON" | grep -q "^name: snowflake-session"; then
    ok "frontmatter con name correcto"
  else
    bad "frontmatter sin name: snowflake-session"
  fi
else
  bad "falta $CANON"
fi

for d in "$HOME/.opencode/skills" "$HOME/.claude/skills" "$HOME/.codex/skills"; do
  if [ -r "$d/snowflake-session/SKILL.md" ]; then
    ok "enlazada en $d"
  else
    skip "no enlazada en $d (agente ausente o no instalado)"
  fi
done

# --- daemon
echo
echo "3. daemon"
SFS="$(command -v sfs || echo "$BASE/bin/sfs")"
if [ -S "$SOCK" ]; then
  ok "socket existe"
else
  skip "socket no existe (daemon parado); arrancando…"
  "$SFS" start >/dev/null 2>&1 || true
  sleep 1
  [ -S "$SOCK" ] && ok "socket tras start" || bad "no se pudo arrancar el daemon"
fi

if "$SFS" status >/dev/null 2>&1; then
  ok "sfs status responde"
else
  bad "sfs status falla"
fi

# --- consulta real (opcional)
echo
echo "4. consulta"
if [ "$WITH_LOGIN" -eq 1 ]; then
  if out=$("$SFS" sql "SELECT 1 AS ok" 2>&1); then
    ok "consulta ejecutada"
    echo "$out" | grep -q "1 fila" && ok "salida con formato de tabla" || skip "formato inesperado"
  else
    bad "la consulta falló: $out"
  fi
else
  skip "consulta omitida (usa --with-login para probarla)"
fi

# --- resumen
echo
echo "resultado: $pass correctos, $fail fallidos"
[ "$fail" -eq 0 ] && exit 0 || exit 1
