# `acmechanic` reference

[Français](acmechanic.fr.md) · [README](../README.md)

## Contents

[Role](#role) · [Installation](#installation) · [Usage](#usage) · [Display](#display) · [Configuration](#configuration) · [Services](#services) · [Language and themes](#language-and-themes) · [Logs](#logs) · [Exit codes](#exit-codes) · [JSON output](#json-output) · [Locks](#locks) · [Scheduling](#scheduling) · [Troubleshooting](#troubleshooting) · [Coming from version 1](#coming-from-version-1)

## Role

`acmechanic.sh` starts every service it finds, in parallel, then updates the system with Nala, or APT. It ends with a summary, the points of attention and, when a new version is available, its own update (fast-forward only).

## Installation

```bash
git clone https://github.com/jpreculeau/acmechanic-next ~/acmechanic
sudo ln -s ~/acmechanic/acmechanic.sh /usr/local/bin/acmechanic   # optional: global command
```

| Need | Commands |
|---|---|
| Always | `bash` ≥ 5, `curl`, `tar`, `flock`, `timeout` |
| Docker services | `docker` and its `compose` plugin; `jq` avoids needless downloads by querying Docker Hub |
| `--format json` | `jq` |
| Limits on services | `systemd-run` (user session), `nice`, `ionice` |
| Name of the process holding a lock | `fuser` (package `psmisc`) |
| Icons on the board | a [Nerd Font](https://www.nerdfonts.com/) in the terminal |

System updates need a `sudo` that works without a password: run `sudo -v` first, or write a `sudoers` rule. Otherwise these steps are skipped and reported.

## Usage

```bash
acmechanic                  # services, then system
acmechanic --dry-run        # what would be done, without doing anything
acmechanic --services -q    # services only; errors and verdict
acmechanic --format json    # a JSON object for a script
```

One action at a time:

| Action | Effect |
|---|---|
| *(none)* | services in parallel, then system |
| `--services` | services only |
| `--systeme` | system only |
| `-n`, `--dry-run`, `--liste` | services found, left out, fixed order; nothing is run |
| `--actions` | offer the actions of the last run again |
| `--themes` | preview the display themes |
| `--print-config` | effective configuration and origin of each value |
| `--version` | version |
| `-h`, `--help`, `--aide` | help |

| Option | Effect |
|---|---|
| `-q`, `--quiet` | errors, points of attention and verdict only; no question |
| `-v`, `--verbose` | line by line, with the details of each step |
| `--no-color` | no colour, like `NO_COLOR=1` |
| `--lang fr\|en` | language |
| `--format text\|json` | readable summary, or JSON object |
| `--config FILE` | read this file instead of the usual ones |

## Display

In a large enough terminal, each service has its box on a fixed board, ordered by the durations of the previous run. The mouse wheel and the arrow keys scroll. Otherwise (cron, redirection, `-v`, `-q`), you get one line per result: `✓` succeeded, `!` worth a look, `✗` failed.

At the end of the run, the **points of attention** gather whatever needs you. In a terminal, each command is offered with the reason and the expected effect; the default answer is no, and a reboot always comes last. After a cron run, `acmechanic --actions` offers them again.

| Setting | Effect |
|---|---|
| `ACMECHANIC_TABLEAU=non` | never show the board |
| `ACMECHANIC_ICONES=non` | plain Unicode symbols instead of icons |
| `ACMECHANIC_LIGNES_MIN` | minimum number of detail lines per box (default `6`) |
| `ACMECHANIC_SOURIS=non` | no mouse wheel; selecting text with the mouse still works |
| `ACMECHANIC_PROPOSER=non` | do not offer the actions |
| `ACMECHANIC_DELAI_REPONSE` | seconds to answer (default `30`; `0` = no limit); environment variable only |
| `ICONES_SERVICES[name]` | icon of a box |

## Configuration

Copy [`acmechanic.conf.example`](../acmechanic.conf.example) to `~/.config/acmechanic/acmechanic.conf` and keep what you need. Do not edit `config.sh`.

### Where settings are read

From weakest to strongest:

1. defaults;
2. `/etc/acmechanic/acmechanic.conf`;
3. `${XDG_CONFIG_HOME:-~/.config}/acmechanic/acmechanic.conf`;
4. exported environment variable of the same name (`DELAI_SERVICE=600 acmechanic`); tables have no equivalent.

`--config FILE` (or `ACMECHANIC_CONFIG`) replaces both files. `acmechanic --print-config` shows the result and where each value comes from; credentials in a URL and the values of keys containing `PASSWORD`, `SECRET` or `TOKEN` are masked.

### Format

The file is read, never executed. An unknown key or a malformed line is reported and ignored.

| Form | Meaning |
|---|---|
| `KEY=value` | simple setting; one pair of quotes around the value is removed. Durations and quantities are whole numbers: anything else is reported, and the default applies |
| `KEY=a b c` | list, on a single line, without parentheses; no space inside a value |
| `KEY[subkey]=value` | table |
| `# …` | comment; at the end of a line, after a space |

Only `~` at the start of a value and `$HOME` are expanded.

### General settings

`oui` means yes and `non` means no.

| Key | Default | Effect |
|---|---|---|
| `SERVICES_DIR` | `<acmechanic>/services` | directory searched for services |
| `ACMECHANIC_MODULES_DIRS` | empty | other service directories, separated by spaces |
| `ORDRE_DIR` | `<acmechanic>/ordre.d` | `NN-<name>.sh` links that set an order |
| `EXCLUS` | `acmechanic restore` | scripts never run as services |
| `DELAI_SERVICE` | `3000` | time limit of a service, in seconds |
| `DELAI_SYSTEME` | `1800` | time limit of the package upgrade |
| `DELAI_PULL` | `1200` | time limit of an image download. Beyond `1200`, the default of `DELAI_SERVICE` follows it |
| `DELAI_SAUVEGARDE` | `600` | time limit of a backup; beyond that, the service is not updated. The default of `DELAI_SERVICE` follows it |
| `DELAI_VERROU_PARTAGE` | `120` | how long a download waits for an image cleanup |
| `DELAI_VERROU_EXCLUSIF` | `DELAI_PULL` | how long an image cleanup waits for the downloads; beyond that, it is postponed |
| `VERROU_DIR` | `~/.local/state/acmechanic/verrous` | directory of the [locks](#locks) |
| `BACKUP_ROOT` | `~/backups` | root of the backups, one subdirectory per service |
| `BACKUP_GARDER` | `5` | archives kept per service |
| `LIMITE_CPU` | `200%` | CPU given to each service (`100%` = one core) |
| `LIMITE_RAM_SOUPLE` | `1G` | memory beyond which a service is slowed down |
| `LIMITE_RAM_DURE` | `2G` | memory beyond which a service is stopped |
| `LIMITES_RESSOURCES` | `oui` | `non`: no limits |
| `ACMECHANIC_AUTO_MAJ` | `oui` | Acmechanic's own update: `signaler` only reports it, `non` does nothing |
| `ACMECHANIC_LANG` | that of the system | see [Language and themes](#language-and-themes) |
| `ACMECHANIC_THEME` | `acme` | see [Language and themes](#language-and-themes) |
| `SERVICES_CONNUS`, `RESTAURATION[service:key]` | empty | services that can be restored, see [`restore.sh`](restore.md) |

The settings of the provided services (`<NAME>_PROJET`, `FLATPAK_*`, `NETTOYAGE_*`…) are in the [library](../bibliotheque/README.md#settings).

## Services

A service is an executable script `services/<name>/<name>.sh` that loads `lib/service.sh`. A link to the library is enough:

```bash
ln -s "$PWD/bibliotheque/jellyfin" services/jellyfin
```

Services stored elsewhere are plugged in with `ACMECHANIC_MODULES_DIRS`. A missing directory is ignored, and a script reached through two paths runs once.

To set an order: `mkdir -p ordre.d && ln -s ../services/a/a.sh ordre.d/10-a.sh`. Linked services come first, in the order of their numbers.

To write your own, see the [library](../bibliotheque/README.md#adding-a-service).

## Language and themes

The language is the first one found among `--lang`, `ACMECHANIC_LANG`, `LC_ALL`, `LC_MESSAGES`, `LANG`. A value starting with `en` gives English; anything else, or nothing, gives French. The log follows the same language; its levels (`INFO`, `WARN`, `ERROR`) do not change.

`ACMECHANIC_THEME` selects a theme: `acme`, `starwars`, `godzilla`, `matrix`, `terminator`, `delorean`, `enterprise`, or `hasard` (drawn at random at every run). A theme changes the colours and the flavour text, never the information. They are fan tributes: the names and lines quoted belong to their owners, with no affiliation or endorsement.

To add a theme, create `locale/themes/<name>/` with `fr.sh`, `en.sh` and `style.sh`, modelled on an existing theme; `make test` checks the keys.

## Logs

| File, under `${XDG_STATE_HOME:-~/.local/state}/acmechanic/` | Content |
|---|---|
| `acmechanic.log` | whole run |
| `services/<name>.log` | log of a service |
| `services/<name>.sortie` | full output of the last run of that service |

Each line carries the date (ISO 8601), the level and the message. Beyond 1 MiB, a log is renamed to `.log.1`, then `.log.2`…; five archives are kept. The directory is readable by you only.

## Exit codes

| Code | Meaning |
|---|---|
| `0` | all good |
| `1` | error |
| `2` | unknown option, or unreadable configuration |
| `3` | required command missing |
| `4` | another run is in progress |
| `5` | partial success: at least one step failed (the summary says how many) |
| `129`, `130`, `143` | terminal closed, Ctrl+C, TERM |

## JSON output

`--format json` writes a single object, on one line, to standard output. Keys and statuses are in English whatever the language; messages follow the language.

```json
{"version":"2.0.0","exit":5,
 "steps":{"ok":12,"failed":1,"skipped":2,"unchanged":7},
 "results":[{"name":"jellyfin","status":"updated","info":"95s"}],
 "attention":[{"service":"depots-git","message":"…","command":"…"}],
 "log":"/home/me/.local/state/acmechanic/acmechanic.log"}
```

`status` is `ok`, `updated`, `unchanged`, `skipped`, `failed`, `timeout` or `info`.

## Locks

One lock per script prevents two simultaneous runs; another prevents cleaning Docker images during a download. `restore.sh` takes the lock of Acmechanic and that of the service script of the same name. They live in `~/.local/state/acmechanic/verrous`, created when needed. Do not delete a lock file: it is released by itself when the script ends, even if killed.

If you set `VERROU_DIR`, create the directory yourself and give all scripts the same value. To clean images by hand without disturbing a run:

```bash
flock -x ~/.local/state/acmechanic/verrous/maintenance-docker-prune.lock docker image prune -f
```

## Scheduling

```cron
0 4 * * * /home/me/acmechanic/acmechanic.sh -q
```

With `-q`, only errors, points of attention and the verdict are written. Without an open session, a `sudo` that asks for a password makes the system updates be skipped, and `systemctl --user` needs your account to keep its session (`loginctl enable-linger`).

## Troubleshooting

| Symptom | What to try |
|---|---|
| Icons shown as squares or `?` | install a Nerd Font, or `ACMECHANIC_ICONES=non` |
| No board | redirected output, window too small, `NO_COLOR` or `ACMECHANIC_TABLEAU=non` |
| "sudo asks for a password" | `sudo -v` before starting |
| A service does not show up | `acmechanic --dry-run`: does the script have the name of its directory? does it load `lib/service.sh`? |
| A setting has no effect | `acmechanic --print-config` gives its value and origin |
| "unknown key" for a module of yours | declare it at the top of the module (`# acmechanic-cles: …`) |
| "docker-compose.yml not found" | set `<NAME>_PROJET`, or start from the template in the library |
| Code `4` | a run is still in progress; the message gives its process number |
| A service fails | read `services/<name>.sortie` in the [log](#logs) directory |

## Coming from version 1

- `local.conf` and `/etc/acmechanic.conf` were scripts; they are no longer read, and a warning says where to move their content.
- `SERVICES_EXTRA_DIRS` becomes `ACMECHANIC_MODULES_DIRS`, and `ACMECHANIC_LANGUE` becomes `ACMECHANIC_LANG`.
- `config_service()` becomes `RESTAURATION[service:key]=value`, and `FLATPAK_PAUSE=(…)` becomes `FLATPAK_PAUSE[identifier]=…`.
- The exit code is no longer the number of failures, but `5`.
- Logs leave `~/logs`, and locks leave `/tmp`.
