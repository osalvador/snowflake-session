# Guía de instalación

## Requisitos

| Requisito | Comprobación | Instalación |
|---|---|---|
| macOS | `uname` | — |
| CLI de Snowflake | `snow --version` | `brew install snowflake-cli` |
| Python con el conector | ver abajo | incluido en el CLI |
| Conexión configurada | `snow connection list` | `snow connection add` |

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

1. Comprueba que existen `snow` y un Python con el conector.
2. Copia `bin/sfs` y `bin/sfsd.py` a `~/.snowflake-session/bin/`.
3. Crea el enlace `~/.local/bin/sfs`.
4. Escribe `~/Library/LaunchAgents/com.oscarsm.snowflake-session.plist` para el
   arranque automático y lo carga con `launchctl`.
5. Copia la skill a `~/.agents/skills/snowflake-session` y la enlaza en los
   agentes que tengas instalados.

### Opciones

| Opción | Efecto |
|---|---|
| `--dry-run` | Muestra qué haría sin cambiar nada |
| `--no-autostart` | No instala el LaunchAgent (arranque manual con `sfs start`) |
| `--skill-only` | Solo despliega la skill, sin daemon |
| `--daemon-only` | Solo instala daemon y comando, sin skill |
| `--uninstall` | Desinstala todo |

Ejemplos:

```bash
./install.sh --dry-run            # ver el plan primero
./install.sh --no-autostart       # sin arranque automático
./install.sh --skill-only         # solo la skill en los agentes
```

## Configurar una conexión de Snowflake

`sfs` usa las conexiones del CLI de Snowflake. Si aún no tienes ninguna:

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

`sfs` usa `sender_oy` por defecto. Para usar otra conexión:

```bash
SFS_CONNECTION=mi_conexion sfs start
```

Para fijarla de forma permanente, edita el valor por defecto de `CONN_NAME` en
`~/.snowflake-session/bin/sfsd.py`, o exporta la variable en tu `~/.zshrc`:

```bash
export SFS_CONNECTION=mi_conexion
```

> El daemon lanzado por launchd no hereda tu entorno interactivo. Si quieres que
> use otra conexión al arrancar, añade `SFS_CONNECTION` al bloque
> `EnvironmentVariables` del plist, o vuelve a ejecutar `./install.sh` con la
> variable exportada en esa sesión.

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
