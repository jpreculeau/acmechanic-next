# Acmechanic

[Français](README.fr.md)

> **The ACME mechanic for your home server**: one command to back up, update and check your containers, your Flatpak applications and the system.

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Bash](https://img.shields.io/badge/bash-%23121011.svg?style=flat&logo=gnu-bash&logoColor=white)](https://www.gnu.org/software/bash/)
[![Version](https://img.shields.io/badge/version-2.0.0-green.svg)](CHANGELOG.md)

## What it is

Acmechanic looks after a small Debian (or derivative) server: each service is **backed up**, **updated only when there is something new**, **restarted**, then **checked** (Docker healthcheck or HTTP probe). Services run in parallel, with limits on CPU, memory and disk so that the machine stays responsive. In a terminal, a fixed board shows the progress; under cron, you get one line per result and a clear exit code.

## Features

- **Library of ready-made services** (Jellyfin, Vaultwarden, Forgejo, AdGuard Home…), configured without touching the code, plus machine upkeep: Flatpak, git repositories, cleanup. See the [library](bibliotheque/README.md).
- **Automatic discovery**: every `services/<name>/<name>.sh` script built on `lib/service.sh` is a service.
- **Verifiable backups**: archive, SHA-256 manifest, rotation, and a [restore](docs/restore.md) that lets you go back to the previous state.
- **Points of attention**: whatever is left for you to do (reboot, system file to merge, blocked update) is gathered at the end of the run, with the command, the reason and the expected effect. Nothing is started without your consent.
- **English and French**, display themes, JSON output for scripts.

## Safety stance

- Settings files hold `KEY=value` lines: they are read, never executed.
- A running container is never stopped before the target image is on the machine.
- The cleanup never deletes Docker volumes, stopped containers or your data.
- One run at a time (locks); Ctrl+C cleanly stops everything that was started.
- Backups and logs are readable by your account only.
- `sudo` is used only when it works without a password; otherwise the step is skipped and reported.

## Quick start

```bash
git clone https://github.com/jpreculeau/acmechanic-next ~/acmechanic
cd ~/acmechanic

# Settings (optional)
mkdir -p ~/.config/acmechanic
cp acmechanic.conf.example ~/.config/acmechanic/acmechanic.conf

# Enable services from the library
ln -s "$PWD/bibliotheque/jellyfin" services/jellyfin
ln -s "$PWD/bibliotheque/flatpak"  services/flatpak

./acmechanic.sh --dry-run    # what would be done, without doing anything
./acmechanic.sh              # services, then system
```

You need `bash` 5 or later, `curl`, `tar`, `flock` and `timeout`; `docker` with the `compose` plugin for Docker services. Everything else is optional: see the [reference](docs/acmechanic.md#installation).

The code, the setting names and some option values are in French (`oui` = yes, `non` = no, `hasard` = random). The [reference](docs/acmechanic.md#configuration) explains each of them.

## Exit codes

| Code | Meaning |
|---|---|
| `0` | all good |
| `1` | error |
| `2` | usage or configuration |
| `3` | missing command |
| `4` | already running |
| `5` | partial success: at least one step failed |
| `129`, `130`, `143` | interrupted (terminal closed, Ctrl+C, TERM) |

## Documentation

- [`acmechanic` reference](docs/acmechanic.md): options, settings, logs, JSON output, troubleshooting
- [`restore.sh`](docs/restore.md): restore a backup
- [Service library](bibliotheque/README.md): the services provided, and how to write your own
- [Changelog](CHANGELOG.md) and [roadmap](ROADMAP.md)

## Development

```bash
make lint    # shellcheck
make test    # tests without root, Docker or network
make check   # both
```

## License

GPL-3.0-or-later, see [LICENSE](LICENSE). Copyright (C) 2026 Jean-Philippe Reculeau.
