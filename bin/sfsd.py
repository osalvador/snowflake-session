#!/usr/bin/env python3
"""sfsd — daemon de sesión persistente de Snowflake.

Mantiene UNA conexión abierta y atiende consultas SQL por un socket Unix.
El login por navegador (externalbrowser) ocurre una sola vez, de forma
perezosa: en la primera consulta que recibe el daemon, no al arrancar.

Protocolo: una línea JSON por conexión al socket.
  petición : {"sql": "SELECT ..."}
  respuesta: {"ok": true, "columns": [...], "rows": [...], "row_count": N}
             {"ok": false, "error": "..."}

Comandos especiales (campo sql):
  __PING__   comprueba que el daemon responde
  __STATUS__ estado de la conexión sin forzar login
  __CLOSE__  cierra el daemon
"""
from __future__ import annotations

import json
import os
import signal
import socket
import subprocess
import sys
import time
import traceback

HOME = os.path.expanduser("~")
BASE = os.path.join(HOME, ".snowflake-session")
SOCK = os.path.join(BASE, "run", "sfs.sock")
STATE_F = os.path.join(BASE, "run", "sfs.state.json")
PID_F = os.path.join(BASE, "run", "sfs.pid")

CONF_F = os.path.join(BASE, "config.json")

_conn = None
_connecting = False


def resolve_connection() -> str:
    """Nombre de la conexión a usar, por orden de prioridad.

    1. SFS_CONNECTION (entorno)
    2. ~/.snowflake-session/config.json  {"connection": "..."}  (lo escribe install.sh)
    3. La conexión marcada como default en el CLI de Snowflake
    4. Si solo hay una configurada, esa
    """
    env = os.environ.get("SFS_CONNECTION")
    if env:
        return env

    try:
        with open(CONF_F) as fh:
            name = (json.load(fh) or {}).get("connection")
        if name:
            return name
    except (OSError, json.JSONDecodeError):
        pass

    # Preguntar al CLI de Snowflake.
    try:
        out = subprocess.run(
            ["snow", "connection", "list", "--format", "json"],
            capture_output=True, text=True, timeout=30,
        ).stdout
        # El CLI puede imprimir un aviso de versión antes del JSON.
        start = out.find("[")
        data = json.loads(out[start:]) if start >= 0 else []
    except (OSError, subprocess.SubprocessError, json.JSONDecodeError, ValueError):
        return "default"

    for c in data:
        if c.get("is_default") and c.get("connection_name"):
            return c["connection_name"]
    if len(data) == 1 and data[0].get("connection_name"):
        return data[0]["connection_name"]
    return "default"


CONN_NAME = resolve_connection()


def write_state(**kw):
    kw["pid"] = os.getpid()
    kw["updated"] = time.strftime("%Y-%m-%d %H:%M:%S")
    tmp = STATE_F + ".tmp"
    try:
        with open(tmp, "w") as fh:
            json.dump(kw, fh, default=str)
        os.replace(tmp, STATE_F)
    except OSError:
        pass


def log(msg):
    print(f"{time.strftime('%Y-%m-%d %H:%M:%S')} {msg}", flush=True)


def get_conn():
    """Devuelve la conexión, estableciéndola si hace falta (login perezoso)."""
    global _conn, _connecting

    if _conn is not None:
        try:
            cur = _conn.cursor()
            cur.execute("SELECT 1")
            cur.fetchone()
            cur.close()
            return _conn
        except Exception as exc:  # noqa: BLE001
            log(f"conexion previa no valida ({exc!r}); reconectando")
            try:
                _conn.close()
            except Exception:  # noqa: BLE001
                pass
            _conn = None

    _connecting = True
    write_state(state="connecting", conn=CONN_NAME)
    log(f"estableciendo conexion con '{CONN_NAME}' (login por navegador)")
    try:
        from snowflake.connector import connect

        _conn = connect(
            connection_name=CONN_NAME,
            client_store_temporary_credential=True,
        )
    except Exception as exc:  # noqa: BLE001
        write_state(state="connect_failed", conn=CONN_NAME, error=repr(exc))
        log(f"fallo al conectar: {exc!r}")
        raise
    finally:
        _connecting = False

    write_state(state="ready", conn=CONN_NAME)
    log("conexion establecida")
    return _conn


def handle(sql: str) -> dict:
    s = (sql or "").strip()
    if not s:
        return {"ok": False, "error": "sql vacia"}

    up = s.upper()
    if up == "__PING__":
        return {"ok": True, "ping": True, "pid": os.getpid()}
    if up == "__STATUS__":
        return {
            "ok": True,
            "state": "ready" if _conn is not None else ("connecting" if _connecting else "idle"),
            "conn": CONN_NAME,
            "pid": os.getpid(),
        }

    conn = get_conn()
    cur = conn.cursor()
    try:
        cur.execute(s)
        cols = [d[0] for d in cur.description] if cur.description else []
        rows = cur.fetchall() if cur.description else []
        return {"ok": True, "columns": cols, "rows": rows, "row_count": len(rows)}
    finally:
        cur.close()


def shutdown(signum, frame):  # noqa: ARG001
    log(f"senal {signum} recibida; cerrando")
    global _conn
    if _conn is not None:
        try:
            _conn.close()
        except Exception:  # noqa: BLE001
            pass
    for path in (SOCK, PID_F):
        try:
            os.unlink(path)
        except OSError:
            pass
    write_state(state="stopped")
    sys.exit(0)


def main() -> int:
    for d in ("run", "log"):
        os.makedirs(os.path.join(BASE, d), exist_ok=True)

    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)

    with open(PID_F, "w") as fh:
        fh.write(str(os.getpid()))

    if os.path.exists(SOCK):
        os.unlink(SOCK)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(SOCK)
    srv.listen(8)
    os.chmod(SOCK, 0o600)

    write_state(state="idle", conn=CONN_NAME)
    log(f"daemon escuchando en {SOCK} (conexion perezosa, conn={CONN_NAME})")

    while True:
        try:
            client, _ = srv.accept()
        except OSError:
            break

        with client:
            try:
                data = b""
                while not data.endswith(b"\n"):
                    chunk = client.recv(65536)
                    if not chunk:
                        break
                    data += chunk
                if not data.strip():
                    continue

                req = json.loads(data.decode())
                sql = req.get("sql") or ""

                if sql.strip().upper() == "__CLOSE__":
                    resp = {"ok": True, "closed": True}
                    try:
                        client.sendall((json.dumps(resp) + "\n").encode())
                    except OSError:
                        pass
                    shutdown(signal.SIGTERM, None)

                resp = handle(sql)
            except Exception as exc:  # noqa: BLE001
                resp = {
                    "ok": False,
                    "error": repr(exc),
                    "trace": traceback.format_exc(limit=3)[-600:],
                }
            try:
                client.sendall((json.dumps(resp, default=str) + "\n").encode())
            except (BrokenPipeError, ConnectionResetError):
                pass

    srv.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
