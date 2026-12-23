# Guía de instalación

## Requisitos

| Requisito | Comprobación | Instalación |
|---|---|---|
| macOS | `uname` | — |
| Homebrew | `brew --version` | [brew.sh](https://brew.sh) |
| CLI de Snowflake | `snow --version` | `brew install snowflake-cli` (automático) |
| Python con el conector | ver abajo | incluido en el CLI |
| Conexión configurada | `snow connection list` | asistente del instalador |

El instalador **instala el CLI de Snowflake automáticamente** si no lo encuentra,
usando Homebrew. Solo necesitas Homebrew.

El intérprete de Python debe poder importar `snowflake.connector`. El CLI de
Snowflake lo trae incluido, así que normalmente no hay que instalar nada más.
El instalador lo detecta solo; si no lo encuentra, prueba:

```bash
python3 -c "import snowflake.connector; print('ok')"
```

## Instalación

```bash
git clone https://github.com/osalvador/snowflake-session.git
cd snowflake-session
./install.sh
```

Qué hace:

1. Comprueba que existen `snow` y un Python con el conector. **Si `snow` no está
   instalado, lo instala con Homebrew** (`brew install snowflake-cli`).
2. Si no hay ninguna conexión configurada, lanza un **asistente interactivo**
   que crea una (ver abajo).
3. Copia `bin/sfs` y `bin/sfsd.py` a `~/.snowflake-session/bin/`.
4. Crea el enlace `~/.local/bin/sfs`.
5. Escribe `~/Library/LaunchAgents/com.oscarsm.snowflake-session.plist` para el
   arranque automático y lo carga con `launchctl`.
6. Copia la skill a `~/.agents/skills/snowflake-session` y la enlaza en los
   agentes que tengas instalados.

### Opciones

| Opción | Efecto |
|---|---|
| `--dry-run` | Muestra qué haría sin cambiar nada |
| `--no-autostart` | No instala el LaunchAgent (arranque manual con `sfs start`) |
| `--no-wizard` | No lanza el asistente de conexión |
| `--skill-only` | Solo despliega la skill, sin daemon |
| `--daemon-only` | Solo instala daemon y comando, sin skill |
| `--uninstall` | Desinstala todo |

Ejemplos:

```bash
./install.sh --dry-run            # ver el plan primero
./install.sh --no-autostart       # sin arranque automático
./install.sh --skill-only         # solo la skill en los agentes
```

## Asistente de configuración de la conexión

Si no hay ninguna conexión configurada, el instalador lanza un asistente.
También puede ejecutarse suelto:

```bash
./lib/wizard.sh
```

### Con conexiones existentes

Lista las que ya tienes y permite elegir una por número o nombre. Si eliges una,
el instalador la fija en `~/.snowflake-session/config.json` para que el daemon la
use también bajo launchd.

### Sin conexiones existentes

Pregunta, en orden. **Todos los valores obligatorios vienen propuestos**: basta
pulsar Enter.

| Campo | Obligatorio | Valor propuesto |
|---|---|---|
| Nombre de la conexión | sí | uno libre (`inditex`, `inditex2`, …) |
| Cuenta (account) | sí | la de tus conexiones existentes; si no hay, `inditex.west-europe.azure` |
| Usuario | sí | `git config user.email`, o el de una conexión existente |
| Autenticación | sí | `externalbrowser` (SSO), `username_password`, `keypair` |
| Database, Schema, Role, Warehouse | no | vacío |
| Marcar como por defecto | no | sí |
| Probar la conexión | no | no (abre el navegador) |

Ejemplo de sesión (solo pulsando Enter):

```
Nombre de la conexión [inditex]:
Cuenta Snowflake (account) [inditex.west-europe.azure]:
Usuario (email) [tu.email@empresa.com]:
Elige [1]:
Database por defecto:
¿Marcar como conexión por defecto del CLI? [Y/n]:
```

#### Cambiar la cuenta propuesta

La cuenta por defecto es `inditex.west-europe.azure`. Si trabajas en otra:

```bash
SFS_DEFAULT_ACCOUNT="miempresa.west-europe.azure" ./install.sh
```

O escríbela a mano cuando el asistente la pregunte; el corchete es solo la
propuesta.

Se invoca el propio `snow connection add` con `--no-interactive`, así que el
resultado es idéntico a configurarlo a mano.

## Configurar una conexión manualmente

Si prefieres no usar el asistente:

```bash
snow connection add \
  -n mi_conexion \
  -a <cuenta> \
  -u <usuario> \
  -A externalbrowser
```

Comprueba que funciona:

```bash
snow connection test -c mi_conexion
snow connection list
```

### Qué conexión usa `sfs`

Por orden de prioridad:

1. `SFS_CONNECTION` (variable de entorno)
2. `~/.snowflake-session/config.json` → `{"connection": "mi_conexion"}` (lo escribe el instalador)
3. La conexión marcada como **default** en el CLI
4. Si solo hay una configurada, esa

Para fijarla de forma permanente:

```bash
echo '{"connection": "mi_conexion"}' > ~/.snowflake-session/config.json
sfs restart
```

> El daemon lanzado por launchd no hereda tu entorno interactivo, por eso la
> conexión elegida se guarda en `config.json` en lugar de depender de una
> variable exportada.

## Verificar la instalación

```bash
sfs status
```

Salida esperada:

```
sfs — sesión persistente de Snowflake
  base:      /Users/<tu usuario>/.snowflake-session
  conexión:  sender_oy
  daemon:    EN EJECUCIÓN (pid 12345)
  socket:    OK (/Users/<tu usuario>/.snowflake-session/run/sfs.sock)
  conexión:  idle — inactivo (sin login todavía; se conectará en la primera consulta)
  arranque:  automático (launchd) cargado
```

La primera consulta abrirá el navegador:

```bash
sfs sql "SELECT CURRENT_USER(), CURRENT_ROLE()"
```

Después, comprueba que no vuelve a abrirse:

```bash
sfs sql "SELECT 1"
sfs sql "SELECT 2"
```

También hay un test automático:

```bash
./tests/smoke.sh
```

## Instalación manual (sin install.sh)

```bash
mkdir -p ~/.snowflake-session/{bin,run,log}
cp bin/sfs bin/sfsd.py ~/.snowflake-session/bin/
chmod +x ~/.snowflake-session/bin/sfs ~/.snowflake-session/bin/sfsd.py
ln -sf ~/.snowflake-session/bin/sfs ~/.local/bin/sfs
sfs start
```

Para el arranque automático, copia el plist generado por `install.sh` (o
ejecútalo con `--dry-run` para verlo) y cárgalo:

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.oscarsm.snowflake-session.plist
```

## Desinstalar

```bash
./install.sh --uninstall
```

Elimina el daemon, el comando, el LaunchAgent y la skill canónica. Los symlinks
de la skill en los agentes quedan huérfanos; el propio desinstalador imprime el
comando para limpiarlos:

```bash
find ~ -maxdepth 4 -type l -name snowflake-session -delete
```

## Problemas frecuentes

### `no se encontró el CLI de Snowflake`

```bash
brew install snowflake-cli
```

### `no se encontró un Python con snowflake-connector-python`

Instala el CLI (lo incluye) o el conector directamente:

```bash
pip install snowflake-connector-python
```

### El navegador se abre en cada consulta

Comprueba que el daemon sigue vivo:

```bash
sfs status
sfs log -n 30
```

Si murió, `sfs restart`. Si está gestionado por launchd, se relanza solo.

### `sfs: command not found`

`~/.local/bin` no está en el PATH:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
```

Alternativa inmediata: `~/.snowflake-session/bin/sfs`.

### `Expired JWT`

El token caducó por inactividad. Renueva con `sfs login`.
