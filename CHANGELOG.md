# Changelog

## 2.0.0 — 2026-12-29

First release of this repository.

### Breaking

- **Configuration is read, no longer executed.** Settings are `KEY=value` lines in
  `/etc/acmechanic/acmechanic.conf` and
  `${XDG_CONFIG_HOME:-~/.config}/acmechanic/acmechanic.conf`. `local.conf` and
  `/etc/acmechanic.conf` are no longer read: a warning says where to move their
  content. An exported environment variable wins over the files.
- `SERVICES_EXTRA_DIRS` is replaced by `ACMECHANIC_MODULES_DIRS`,
  `config_service()` by `RESTAURATION[service:key]=value`, and
  `ACMECHANIC_LANGUE` by `ACMECHANIC_LANG`.
- **Exit codes**: `5` for a partial success (it was the number of failed steps), `2`
  usage or configuration, `3` missing command, `4` already running, `129`/`130`/`143`
  when interrupted.
- **Logs** move to `${XDG_STATE_HOME:-~/.local/state}/acmechanic/`, and **locks** to
  its `verrous/` subdirectory (they were in `~/logs` and `/tmp`).
- **Language**: English when the system is in English, French in every other case (it
  was English when the language was unknown).
- The `acmefrag` service requires AcmeFrag 5.0 or later.
- `NETTOYAGE_LOG_MO` is gone: logs are now rotated.

### Added

- Options `-n`/`--dry-run`, `-q`/`--quiet`, `-v`/`--verbose`, `--no-color`, `--lang`,
  `--format text|json`, `--config`, `--print-config`, `--help`. `NO_COLOR` is honoured.
- JSON summary (`--format json`) with stable English keys.
- Logs, steps, errors and help in English as well as in French.
- `ACMECHANIC_MODULES_DIRS`: services stored outside the repository.
- Documentation in English and French.

### Changed

- Outside a terminal, one line per result (`✓`, `!`, `✗`) and a one-line verdict.
- `restore.sh` waits for nobody: it stops with code `4` when Acmechanic or an update of the
  same service is running.
- An empty `<NAME>_URL` now means "Docker healthcheck only", as documented.
- Logs carry ISO 8601 dates and stable levels, and are rotated at 1 MiB, five archives.

### Fixed

- A backup that misses unreadable files is a failure, no longer a success. A service whose
  backup fails is not updated: it is started again in its current version. New setting
  `<NAME>_SUDO` for data that belong to root.
- Data directory that is a symbolic link: the backup held only the link and was reported as a
  success. It now fails, and the service is not updated.
- A backup that takes too long or is interrupted no longer leaves a truncated archive, which
  the rotation counted as a good one. New setting `DELAI_SAUVEGARDE`.
- Library: the backup of Forgejo no longer leaves out git branches named `tmp`, `log`,
  `sessions` or `queues`; that of Jellyfin contains the libraries (`root/`); that of
  Open WebUI contains the uploaded files. Forgejo follows version 15 (LTS) by default.
- A pinned tag (`<NAME>_CANAL=1`, `lts`…) is followed as it is: it was replaced by `latest`
  as soon as `latest` was more recent. Only leading-edge channels are compared with it.
- `docker-compose.override.yml` and `COMPOSE_FILE` (in `.env`) are honoured: a service that
  used them was recreated without them. Containers absent from the compose file are no
  longer removed.
- Under cron, `systemctl --user` finds the user manager.
- Data already present are backed up before the first start of a container whose image is
  not on the machine.
- A run interrupted between the stop and the restart of a container starts it again.
- `restore.sh` starts the container it stopped, in the same version.
- Restore: a file whose name has an accent was overwritten without being set aside when
  the locale was `C`; a restore that failed or was interrupted halfway left the target
  incomplete. The previous state is now put back.

### Security

- Settings files can no longer run code, numbers included (Bash evaluates text used in a
  calculation).
- Backups, manifests, logs and state directories are readable by the owner only.
- No predictable path in `/tmp`.
