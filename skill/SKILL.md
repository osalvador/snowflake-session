---
name: snowflake-session
description: "Use whenever you need to query Snowflake from the command line via the `sfs` command: running SQL, exploring tables and columns, or when the user mentions Snowflake, snowsql, fetching data, querying tables, or asks to avoid repeated browser logins. Covers the persistent-session daemon (log in once, reuse for every subsequent query), the start/stop/status/log/restart lifecycle, the LaunchAgent autostart, and troubleshooting expired JWT or repeated authentication prompts. Do not use for the Snowflake Portal web UI (snowflakeportal.inditex.com) or for designing or reviewing Snowflake data models."
metadata:
    version: 1.2
---

# Snowflake via `sfs` (persistent session)

`sfs` runs SQL against Snowflake over **a single reused connection**. The browser
login (`externalbrowser` against the corporate IdP) happens once per daemon
session; every later query skips authentication.

## Why it exists

With the official CLI (`snow sql ...`) **every invocation opens the browser**:
the connector cannot cache the token. Verified behaviour: the server returns
`id_token = NULL` with `externalbrowser`, so the Keychain cache
(`client_store_temporary_credential`) is never populated and the connector logs
`no credential is given when try to store temporary credential`.

This is not a local configuration or `keyring` problem — it is how the IdP
behaves. The only practical fix is to keep the connection alive.

## Basic usage

```bash
sfs start                 # start the daemon (does NOT open a browser)
sfs sql "SELECT 1"        # first query: opens the browser; later ones: no
sfs sql "SELECT 2"        # reuses the session
sfs stop                  # stop the daemon
```

`~/.local/bin/sfs` is on the PATH. If it does not resolve, use the full path
`~/.snowflake-session/bin/sfs`.

## Commands

| Command | What it does |
|---|---|
| `sfs start` | Starts the daemon. **Lazy** connection: does not authenticate yet. |
| `sfs stop` | Stops the daemon and unloads it from launchd. |
| `sfs restart` | Restarts; if a LaunchAgent exists it hands control back to launchd. |
| `sfs status` | Daemon, socket and connection state (`idle`/`connecting`/`ready`/`connect_failed`). |
| `sfs log [-f] [-n N]` | Daemon log. `-f` to follow live. |
| `sfs login` | Forces the connection (opens the browser if there is no session yet). |
| `sfs sql "SQL"` | Runs SQL and prints a table. |
| `sfs file query.sql` | Runs a `.sql` file. |
| `sfs tables [db[.schema]]` | Lists databases, or schemas/tables. |
| `sfs cols db.schema.table` | Describes table columns. |
| `sfs install` / `sfs uninstall` | Installs/removes the autostart LaunchAgent. |

## Connection states

- `idle` — daemon up, not authenticated. Normal after `start` or at login.
- `connecting` — browser login in progress.
- `ready` — authenticated session, reusable.
- `connect_failed` — login failed; check `sfs log`.

## Expected login behaviour

Only the **first** query after `start` opens the browser. From then on, every
query shares the connection. If the browser appears again:

1. The session expired through inactivity → normal, authenticate once more.
2. The daemon restarted (crash, `restart`, system reboot) → new session.
3. The JWT expired (`Expired JWT`) → run `sfs login` to renew.

Before each query the daemon validates the connection with `SELECT 1` and, if it
is dead, reconnects within that same call.

## Autostart (launchd)

`sfs install` writes
`~/Library/LaunchAgents/com.oscarsm.snowflake-session.plist` with `RunAtLoad` and
`KeepAlive`, so:

- the daemon starts at login **without opening a browser** (lazy connection),
- if the process dies, launchd restarts it.

Check with: `sfs status` → `arranque: automático (launchd) cargado`.

## Configuration

The connection is resolved in this order:

1. `SFS_CONNECTION` environment variable
2. `~/.snowflake-session/config.json` → `{"connection": "name"}` (written by `install.sh`)
3. The connection marked as default in the Snowflake CLI
4. If only one connection is configured, that one

To change it:

```bash
echo '{"connection": "my_connection"}' > ~/.snowflake-session/config.json
sfs restart
```

Available connections are listed with `snow connection list`. If none exists,
run `./lib/wizard.sh` from the repo, or `snow connection add`.

## On-disk layout

```
~/.snowflake-session/
├── bin/sfs              # user command
├── bin/sfsd.py          # daemon (Unix socket, lazy connection)
├── config.json          # chosen connection (optional)
├── run/sfs.sock         # socket (0600)
├── run/sfs.state.json   # connection state
├── run/sfs.pid          # daemon pid
└── log/sfs.log          # daemon log
```

The socket is local with `0600` permissions: only this user can query it.

## Using it from an agent

Prefer `sfs sql` over `snow sql`. For several queries, run them back to back in
the same daemon session: only the first one may prompt for login.

```bash
sfs sql "SELECT CURRENT_USER(), CURRENT_ROLE()"     # identity and active role
sfs cols MY_DB.MY_SCHEMA.MY_TABLE                   # inspect before querying
sfs file /path/to/analysis.sql                      # long batches
```

Good practice:

- Run `sfs cols` before writing SQL, instead of guessing column names and types.
- Aggregate in SQL (`COUNT`, `GROUP BY`) rather than pulling many rows.
- Be careful with personal data: apply `LIMIT` and do not dump full samples into artifacts.
- For large results, write to a file with `sfs file` and filter afterwards.

## Troubleshooting

| Symptom | Cause | Action |
|---|---|---|
| `daemon no iniciado` | not started | `sfs start` |
| `Expired JWT` | token expired | `sfs login` |
| Browser on every query | daemon down or restarted | `sfs status`; `sfs restart` |
| `connect_failed` | login or role failure | `sfs log -n 50` |
| `socket: ...` | orphaned socket | `sfs stop && sfs start` |
| Role cannot see a database | active role permissions | check with `SELECT CURRENT_ROLE()` |

Quick diagnosis:

```bash
sfs status
sfs log -n 30
ps -p "$(cat ~/.snowflake-session/run/sfs.pid)"
```

## Limits

- One connection per user: the daemon serves queries serially.
- Permissions are those of the user's active role (`R_<VERTICAL>_USERS`); nothing is elevated.
- It does not replace the portal for data governance work: `sfs` only reads data.
- If the Snowflake CLI is upgraded, the interpreter path
  (`/opt/homebrew/opt/snowflake-cli/libexec/bin/python`) is a stable symlink and
  stays valid.

## Notes for agents

- The command prints user-facing messages in Spanish (`daemon detenido`,
  `daemon no iniciado`, `arranque: automático`). That is expected output, not an error.
- `sfs` exits non-zero when the daemon is down or the query fails; check the exit code.
- Query output is a plain-text table followed by a `N fila(s)` line.
