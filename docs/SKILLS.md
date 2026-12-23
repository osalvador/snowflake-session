# Instalación de la skill en agentes

La skill enseña a los agentes a usar `sfs` en lugar de `snow sql`, para que no
abran el navegador en cada consulta.

## Modelo: un almacén canónico, muchos enlaces

Cada agente busca skills en su propio directorio, pero todos pueden apuntar al
mismo sitio. Se mantiene **una sola copia** y se enlaza desde cada agente:

```
~/.agents/skills/snowflake-session/SKILL.md     ← única copia real
        ▲
        │ symlink
        ├── ~/.opencode/skills/snowflake-session
        ├── ~/.claude/skills/snowflake-session
        ├── ~/.codex/skills/snowflake-session
        └── ...
```

Ventaja: editar el canónico actualiza todos los agentes a la vez.

## Instalación automática

```bash
./install.sh            # instala daemon + comando + skill
./install.sh --skill-only   # solo la skill
```

El instalador copia `skill/` a `~/.agents/skills/snowflake-session` y crea
symlinks en los agentes cuyo directorio exista.

## Directorios por agente

| Agente | Directorio de skills | Enlace |
|---|---|---|
| Canónico | `~/.agents/skills/` | — |
| OpenCode | `~/.opencode/skills/` | `../../.agents/skills/snowflake-session` |
| Claude | `~/.claude/skills/` | `../../.agents/skills/snowflake-session` |
| Codex | `~/.codex/skills/` | `../../.agents/skills/snowflake-session` |
| CodeBuddy | `~/.codebuddy/skills/` | `../../.agents/skills/snowflake-session` |
| GitHub Copilot | `~/.github/skills/` | `../../.agents/skills/snowflake-session` |
| Gemini | `~/.gemini/config/skills/` | `../../../.agents/skills/snowflake-session` |
| Cursor | `~/.cursor/skills/` | `../../.agents/skills/snowflake-session` |
| Amp | `~/.amp/skills/` | `../../.agents/skills/snowflake-session` |

Las rutas relativas varían según la profundidad del directorio. El instalador ya
las calcula; si lo haces a mano, verifica que el enlace resuelve:

```bash
head -3 ~/.opencode/skills/snowflake-session/SKILL.md
```

## Instalación manual en un agente

```bash
mkdir -p ~/.agents/skills
cp -R skill ~/.agents/skills/snowflake-session

# Enlazar en el agente que quieras
ln -s ../../.agents/skills/snowflake-session ~/.opencode/skills/snowflake-session
```

## AI Studio y workspaces con aicontext

Los workspaces de AI Studio (los que tienen `aicontext.yaml`) **no** se gestionan
copiando ficheros: `aicontext` declara los recursos en el manifest y los
materializa. Copiar la skill a `.opencode/skills/` a mano se pierde en el
siguiente `aicontext install`.

Declara la skill en cada workspace:

```bash
cd ~/aistudio/workspaces/<workspace>
aicontext resource add skill ~/.agents/skills/snowflake-session \
  --name snowflake-session
aicontext install
```

Queda así en `aicontext.yaml`:

```yaml
resources:
  skills:
    snowflake-session:
      source: /Users/<usuario>/.agents/skills/snowflake-session
```

Verificar:

```bash
aicontext status | grep snowflake
ls -l .aicontext/skills/snowflake-session
```

### Nota sobre la propagación

`aicontext` **copia** el contenido, no enlaza al canónico. Si actualizas la
skill, hay que reaplicar en cada workspace:

```bash
for ws in ~/aistudio/workspaces/*/; do
  [ -f "$ws/aicontext.yaml" ] || continue
  ( cd "$ws" && aicontext install >/dev/null 2>&1 && echo "actualizado: $(basename "$ws")" )
done
```

Los symlinks de los agentes del home sí se actualizan solos.

### Workspaces sin `assistants` declarados

Si un workspace tiene `assistants: none`, `aicontext install` no enlaza nada en
`.opencode/skills/`. En ese caso el contenido queda en `.aicontext/skills/` y
puedes enlazarlo a mano:

```bash
ln -s ../../.aicontext/skills/snowflake-session \
      <workspace>/.opencode/skills/snowflake-session
```

### Manifest inválido

Si `aicontext` falla con un error de sintaxis en `repos`, ninguna operación
funciona, incluido `resource add`. Ejemplo de error:

```
error: repos.X: `gh:` source `local:/ruta` must be `owner/repo`
```

Corrige el manifest (usa `gh:owner/repo`) antes de intentar instalar la skill.

## Verificar que el agente la ve

En una sesión nueva del agente, pide algo que active la skill:

> consulta cuántas tablas hay en MI_DB.MI_SCHEMA

Señales de que funciona:

- El agente usa `sfs`, no `snow sql`.
- No se abre el navegador (si el daemon ya está autenticado).
- El agente menciona la sesión persistente o el daemon.

## Actualizar la skill

```bash
cd snowflake-session
git pull
./install.sh --skill-only
```

Los agentes del home quedan actualizados al instante (son symlinks). Los
workspaces de AI Studio requieren el bucle `aicontext install` de arriba.

## Desinstalar

```bash
./install.sh --uninstall

# Limpiar symlinks huérfanos en los agentes
find ~ -maxdepth 4 -type l -name snowflake-session -delete
```
