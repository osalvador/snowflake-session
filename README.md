# snowflake-session

Una sola conexión a Snowflake para toda tu sesión de trabajo. El login por
navegador ocurre **una vez**; las siguientes consultas lo reutilizan.

```bash
sfs start
sfs sql "SELECT CURRENT_USER()"   # primera vez: abre el navegador
sfs sql "SELECT 1"                # reutiliza la sesión, sin navegador
```

## El problema que resuelve

Con el CLI oficial de Snowflake, **cada invocación abre el navegador**:

```bash
snow sql -q "SELECT 1"   # abre navegador
snow sql -q "SELECT 2"   # abre navegador otra vez
```

No es un problema de configuración local. El conector intenta cachear el token
en el Keychain (`client_store_temporary_credential`), pero el servidor devuelve
`id_token = NULL` con `externalbrowser`, así que la caché nunca se llena y el
conector registra:

```
no credential is given when try to store temporary credential
```

La solución práctica es mantener la conexión viva en un proceso y reutilizarla.

## Cómo funciona

```
   tú  ──sfs sql──▶  socket Unix  ──▶  daemon  ──▶  Snowflake
                    (0600)            (1 conexión,
                                      1 login)
```

- El daemon abre la conexión **de forma perezosa**: arranca al iniciar sesión
  sin abrir el navegador; el login ocurre en la primera consulta.
- Antes de cada consulta valida la conexión con `SELECT 1` y reconecta si murió.
- El socket es local con permisos `0600`: solo tu usuario puede consultarlo.

## Instalación rápida

```bash
git clone https://github.com/osalvador/snowflake-session.git
cd snowflake-session
./install.sh
```

El instalador detecta el intérprete de Python con el conector, instala el daemon,
crea el comando `sfs`, configura el arranque automático y despliega la skill en
los agentes que tengas. Ver [docs/INSTALL.md](docs/INSTALL.md) para el detalle y
las opciones.

Requisitos: macOS, Homebrew y una conexión de Snowflake. El instalador **instala
el CLI de Snowflake si falta** y **lanza un asistente** para configurar la
conexión, con la cuenta de Inditex ya propuesta: solo hay que pulsar Enter.
Ver [docs/INSTALL.md](docs/INSTALL.md) para el detalle y las opciones.

## Uso

| Comando | Qué hace |
|---|---|
| `sfs start` | Arranca el daemon (no abre navegador) |
| `sfs stop` | Detiene el daemon |
| `sfs restart` | Reinicia (mantiene el arranque automático) |
| `sfs status` | Estado del daemon y de la conexión |
| `sfs log [-f]` | Log del daemon |
| `sfs login` | Fuerza la conexión |
| `sfs sql "SQL"` | Ejecuta SQL |
| `sfs file consulta.sql` | Ejecuta un fichero |
| `sfs tables [db[.schema]]` | Lista bases o tablas |
| `sfs cols db.schema.tabla` | Describe columnas |

Detalle completo en [docs/USAGE.md](docs/USAGE.md).

## Skill para agentes

El repositorio incluye una skill que enseña a los agentes a usar `sfs` en lugar
del CLI, evitando logins repetidos. `install.sh` la despliega en los agentes
detectados (OpenCode, Claude, Codex, CodeBuddy, GitHub Copilot, Gemini, Cursor,
Amp) mediante symlinks a un almacén canónico.

Instalación manual y despliegue en AI Studio o en un workspace concreto:
[docs/SKILLS.md](docs/SKILLS.md).

## Estructura

```
snowflake-session/
├── install.sh          instalador / desinstalador
├── bin/
│   ├── sfs             comando de usuario
│   └── sfsd.py         daemon (socket Unix)
├── lib/
│   └── wizard.sh       asistente de configuración de conexión
├── skill/
│   └── SKILL.md        skill para agentes
├── docs/
│   ├── INSTALL.md
│   ├── USAGE.md
│   └── SKILLS.md
└── tests/
    └── smoke.sh        verificación de la instalación
```

## Desinstalar

```bash
./install.sh --uninstall
```

## Seguridad

- El socket es `0600` y vive en `~/.snowflake-session/run/`.
- No se almacenan credenciales en disco: la autenticación es por navegador y la
  sesión vive solo en memoria del daemon.
- Los permisos son los del rol activo de tu usuario; `sfs` no eleva privilegios.
- `sfs` solo lee datos. No sustituye al portal para tareas de gobierno del dato.

## Licencia

MIT
