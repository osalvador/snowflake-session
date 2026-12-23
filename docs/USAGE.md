# Guía de uso

## Ciclo de vida

```bash
sfs start      # daemon arriba, sin autenticar (conexión perezosa)
sfs sql "..."  # primera consulta: login por navegador; después se reutiliza
sfs status     # estado en cualquier momento
sfs stop       # detiene el daemon
```

## Estados de la conexión

| Estado | Significado | Qué hacer |
|---|---|---|
| `idle` | Daemon vivo, sin autenticar | Normal tras `start`; la primera consulta conecta |
| `connecting` | Login por navegador en curso | Completar el login |
| `ready` | Sesión autenticada y reutilizable | Nada |
| `connect_failed` | Falló el login | `sfs log -n 50` |

## Comandos

### Consultas

```bash
sfs sql "SELECT CURRENT_USER(), CURRENT_ROLE()"
sfs sql "SELECT COUNT(*) FROM MI_DB.MI_SCHEMA.MI_TABLA"
sfs file analisis.sql
```

La salida es una tabla de texto:

```
USUARIO | ROL
--------+-----------------------------
OSCARSM | R_ECOMMERCE_CORE_PLATFORM_USERS

1 fila(s)
```

### Exploración

```bash
sfs tables                          # lista bases de datos
sfs tables MI_DB                    # esquemas y tablas
sfs tables MI_DB.MI_SCHEMA          # tablas de un esquema
sfs cols MI_DB.MI_SCHEMA.MI_TABLA   # columnas, tipos y políticas
```

Conviene ejecutar `sfs cols` antes de escribir SQL, en lugar de adivinar nombres
y tipos.

### Ciclo de vida y diagnóstico

```bash
sfs start
sfs stop
sfs restart
sfs status
sfs log            # últimas 40 líneas
sfs log -f         # seguir en vivo
sfs log -n 100     # últimas 100
sfs login          # fuerza conexión (abre navegador si hace falta)
```

## Comportamiento del login

Solo la **primera** consulta tras `start` abre el navegador. Si vuelve a abrirse:

1. La sesión caducó por inactividad → normal, autentica una vez más.
2. El daemon se reinició (caída, `restart`, reinicio del equipo) → nueva sesión.
3. El token JWT expiró → `sfs login`.

El daemon valida con `SELECT 1` antes de cada consulta y reconecta si la conexión
murió, así que un token caducado se resuelve en la misma llamada.

## Uso desde scripts

```bash
#!/usr/bin/env bash
set -euo pipefail

sfs start >/dev/null 2>&1 || true

sfs sql "SELECT COUNT(*) AS n FROM MI_DB.MI_SCHEMA.MI_TABLA"
```

`sfs` devuelve código de salida distinto de cero si el daemon no responde o la
consulta falla, lo que permite usarlo con `set -e`.

Para procesar resultados en otro formato, guarda la salida y fíltrala, o ejecuta
la agregación en SQL (`COUNT`, `GROUP BY`) en lugar de traer muchas filas.

## Uso desde agentes

El repositorio incluye una skill (`skill/SKILL.md`) que enseña a los agentes a
preferir `sfs` sobre `snow sql`. Instálala con `./install.sh` o sigue
[docs/SKILLS.md](SKILLS.md).

Pautas que aplica la skill:

- `sfs cols` antes de escribir SQL.
- Agregar en SQL en lugar de volcar filas.
- `LIMIT` y cuidado con datos personales al guardar artefactos.

## Arranque automático

Con el LaunchAgent instalado, el daemon arranca al iniciar sesión **sin abrir el
navegador** (conexión perezosa) y launchd lo relanza si muere.

```bash
sfs status    # línea "arranque: automático (launchd) cargado"
```

Para gestionarlo:

```bash
launchctl print gui/$(id -u)/com.oscarsm.snowflake-session
```

Si no quieres arranque automático, reinstala con `./install.sh --no-autostart` y
usa `sfs start` cuando lo necesites.

## Seguridad

- Socket local `0600` en `~/.snowflake-session/run/`: solo tu usuario.
- Sin credenciales en disco: la sesión vive en memoria del daemon.
- Permisos del rol activo de tu usuario; `sfs` no eleva privilegios.
- Solo lectura: no modifica el gobierno del dato.

## Problemas frecuentes

| Síntoma | Causa | Acción |
|---|---|---|
| `daemon no iniciado` | no arrancado | `sfs start` |
| `Expired JWT` | token caducado | `sfs login` |
| Navegador en cada consulta | daemon caído | `sfs status`; `sfs restart` |
| `connect_failed` | login o rol incorrecto | `sfs log -n 50` |
| `socket: ...` | socket huérfano | `sfs stop && sfs start` |
| `sfs: command not found` | PATH | usar `~/.snowflake-session/bin/sfs` |

## Referencia de entorno

| Variable | Efecto | Por defecto |
|---|---|---|
| `SFS_CONNECTION` | Conexión del CLI de Snowflake a usar | `sender_oy` |

## Estructura en disco

```
~/.snowflake-session/
├── bin/sfs              comando
├── bin/sfsd.py          daemon
├── run/sfs.sock         socket (0600)
├── run/sfs.state.json   estado de la conexión
├── run/sfs.pid          pid del daemon
└── log/sfs.log          log
```
