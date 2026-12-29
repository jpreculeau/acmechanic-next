# Service library

[Français](README.fr.md) · [Reference](../docs/acmechanic.md)

Ready-made services, all built on `lib/service.sh`. None is active by default: you enable one with a link in `services/`.

```bash
ln -s "$PWD/bibliotheque/jellyfin" services/jellyfin
./acmechanic.sh --dry-run        # check that it is found
```

Logs, exit codes and troubleshooting are the same for all: see the [reference](../docs/acmechanic.md).

## Docker services

Each service is backed up, updated only if the registry has something new, restarted, then checked. A template `docker-compose.yml` is provided.

| Service | Image | Default probe | Backed up |
|---|---|---|---|
| [`adguardhome`](adguardhome/) | `adguard/adguardhome` | `:3000/` | `conf/` (see [AdGuard Home](#adguard-home)) |
| [`audiobookshelf`](audiobookshelf/) | `advplyr/audiobookshelf` | `:13378/healthcheck` | `config/`, `metadata/` |
| [`beszel`](beszel/) | `henrygd/beszel`, `beszel-agent` | `:8090`, port of the agent | `beszel_data/`, `beszel_agent_data/` |
| [`forgejo`](forgejo/) | `codeberg.org/forgejo/forgejo` | `:3000/api/healthz` | `data/`, without logs or sessions |
| [`jellyfin`](jellyfin/) | `jellyfin/jellyfin` | `:8096/health` | `config/`, `data/`, `plugins/`, `root/` (libraries), without metadata or cache |
| [`open-webui`](open-webui/) | `ghcr.io/open-webui/open-webui` | `:3080/health` | `data/`, without cache |
| [`plex`](plex/) | `plexinc/pms-docker` | `:32400/identity` | `config/`, without cache or metadata |
| [`portainer`](portainer/) | `portainer/portainer-ce` | `:9000/api/system/status` | `data/` |
| [`syncthing`](syncthing/) | `syncthing/syncthing` | `:8384/rest/noauth/health` | `config/` |
| [`uptime-kuma`](uptime-kuma/) | `louislam/uptime-kuma` | `:3001` | `data/` |
| [`vaultwarden`](vaultwarden/) | `vaultwarden/server` | `:8081/alive` | `data/`, without the icon cache |

Outside Docker Hub (Forgejo, Open WebUI), the image is requested at every run; the container is recreated only if it has changed.

## Machine upkeep

| Service | What it does | What it never does |
|---|---|---|
| [`acmefrag`](acmefrag/) | updates [AcmeFrag](https://github.com/jpreculeau/acmefrag-next) (5.0 or later), runs its tests, watches the health of the disk and measures fragmentation | defragment |
| [`depots-git`](depots-git/) | fast-forwards your git clones, on their default branch; restarts the declared services; reports what is new in chezmoi | overwrite local changes, start a stopped service, run `chezmoi apply` |
| [`flatpak`](flatpak/) | updates Flatpak applications; closes the declared ones, backs them up, then starts them again | |
| [`nettoyage`](nettoyage/) (cleanup) | untagged Docker images, old build cache, systemd journal, package cache, old thumbnails | touch volumes, stopped containers or your data |
| [`veille-depots`](veille-depots/) (repository watch) | reports once what changes in git repositories you follow without installing them | run or download their content, use credentials |

## Settings

Everything is set in [`acmechanic.conf`](../docs/acmechanic.md#configuration), without touching the scripts. `oui` means yes and `non` means no.

### Docker services

| Key | Effect | Example |
|---|---|---|
| `<NAME>_PROJET` | directory of the `docker-compose.yml` (default `~/<name>`) | `JELLYFIN_PROJET=/opt/media/jellyfin` |
| `<NAME>_DONNEES` | directory of the data to back up (default: the previous one; `<project>/config` for Jellyfin) | `SYNCTHING_DONNEES=~/syncthing` |
| `<NAME>_URL` | address tested; empty: Docker healthcheck only | `JELLYFIN_URL=http://192.0.2.10:8096/health` |
| `<NAME>_SUDO` | `oui`: the data belong to root, the backup goes through `sudo -n tar` (`non` by default, `oui` for AdGuard Home) | `PORTAINER_SUDO=oui` |
| `<NAME>_CANAL` | tag followed, `latest` by default (`15` for Forgejo, `main` for Open WebUI) | `JELLYFIN_CANAL=unstable` |

`<NAME>` is the name of the service in capitals, with `_` for `-` (`UPTIME_KUMA_URL`). With a leading-edge channel (`edge`, `unstable`, `beta`…), the more recent of that channel and `latest` is used; any other tag (`1`, `lts`…) is followed as it is. Settings of a single service: `BESZEL_AGENT_PORT`.

Without a complete backup, a service is not updated: if a file cannot be read, the container is started again in its current version and the run reports a failure. Many images write their data as root: set `<NAME>_SUDO=oui` for them (Forgejo: its SSH keys). The backed-up directories must be real directories, not symbolic links; for data on another disk, point `<NAME>_DONNEES` and the volumes of the compose file at the directory that contains them (same names: `data/`, `config/`…).

### AdGuard Home

- During its update, the DNS of the network is down for a moment: give this machine a second resolver, otherwise the other downloads of the run may fail. If the restart fails, start it again with `docker compose up -d`.
- `conf/` belongs to root: the backup goes through `sudo -n tar`. Set `ADGUARDHOME_SUDO=non` if the directory is yours. Without `sudo`, the service stops before doing anything. Allowing `tar` without a password in `sudoers` amounts to giving root.
- `ADGUARDHOME_ELEMENTS=conf work` adds the statistics and the query log to the backup.
- `ADGUARDHOME_URL` must hold the port and address chosen in the setup wizard; a redirection (302) counts as a healthy answer.
- Restore by hand, container stopped: `sudo mv <directory>/conf <directory>/conf.before`, then `sudo tar xzf <archive> -C <directory>`.

### Upkeep

| Key | Default | Effect |
|---|---|---|
| `ACMEFRAG_DOSSIER` | `~/acmefrag` | clone of AcmeFrag |
| `ACMEFRAG_CIBLE` | empty | directory whose fragmentation is measured |
| `ACMEFRAG_SANTE_CIBLE` | `ACMEFRAG_CIBLE` | directory whose disk is watched; empty: none |
| `ACMEFRAG_DELAI_MESURE`, `ACMEFRAG_DELAI_SANTE` | `1500`, `120` | time limits, in seconds |
| `DEPOTS_GIT` | empty | list of clones to update |
| `DEPOTS_GIT_UNITES[clone]` | empty | `systemd --user` units (`.service`) that hold back the update while they run |
| `DEPOTS_GIT_RELANCER[clone]` | empty | units to restart after an update |
| `DEPOTS_APPLIQUER` | `oui` | `non`: only report |
| `CHEZMOI_VERIFIER` | `oui` | `non`: ignore chezmoi |
| `VERROU_DEPOT_ATTENTE` | `300` | how long to wait, in seconds, for a clone held by another service |
| `FLATPAK_SAUVEGARDES` | empty | applications to back up: `name:identifier` |
| `FLATPAK_PAUSE[identifier]` | empty | `systemd --user` timers suspended while the application is closed |
| `FLATPAK_PAUSE_DELAI` | `900` | how long to wait, in seconds, for their current run; beyond that, the update is postponed |
| `FLATPAK_LANCEUR[identifier]` | `flatpak run` | executable that starts the application again |
| `NETTOYAGE_DOCKER` | `oui` | clean images and build cache |
| `NETTOYAGE_DOCKER_CACHE_AGE` | `168h` | age of the build cache that is removed |
| `NETTOYAGE_JOURNAL` | `4weeks` | how much of the systemd journal is kept; `non`: leave it alone |
| `NETTOYAGE_PAQUETS` | `oui` | empty the package cache |
| `NETTOYAGE_VIGNETTES_JOURS` | `90` | age in days of the thumbnails that are removed; `0`: leave them alone |
| `VEILLE_DEPOTS` | empty | repositories to follow: `name\|https://host/path[\|path:path]` |
| `VEILLE_DEPOTS_ETAT` | `~/.local/state/acmechanic/veille-depots` | memory of the last run |
| `VEILLE_DEPOTS_DELAI` | `60` | time limit per repository, from 1 to 600 seconds |

A Flatpak application is started again with `systemd-run --user`: your graphical session must pass on its environment (`dbus-update-activation-environment --systemd --all`).

## Compatible compose file

- `container_name` identical to the name of the service;
- image tag given by `${<NAME>_TAG:-latest}`;
- a `healthcheck` with `start_interval: 5s`, for a quick check after the restart;
- a project `name:` if several compose files share a directory;
- secrets in a `.env` file, never in a repository.

## Adding a service

```bash
cp -r bibliotheque/_modele services/my-app
mv services/my-app/_modele.sh services/my-app/my-app.sh
```

Adapt `SERVICE_NAME`, the settings and the call to `docker_standard`. Declare each setting in a `# acmechanic-cles:` line (or `acmechanic-entiers:` for whole numbers, `acmechanic-listes:` for lists, `acmechanic-tables:` for tables), otherwise it would be reported as unknown.

| Function | Use |
|---|---|
| `docker_standard <container> <image:channel> <url> <data> <items…>` | the whole cycle of a Docker service |
| `run_etape "label" <limit> command…` | a step counted in the summary |
| `etape "label" <limit> command…` | the same, returning 1 on failure |
| `ignorer_etape "label" "reason"` | skipped step |
| `inchanger_etape "label" "reason"` | step without change |
| `noter_bilan "label" "value"` | finding in the summary, not counted as a step |
| `point_attention "message" "command" "why" "expected"` | action left to the user |
| `creer_sauvegarde`, `enregistrer_version` | backup and versions |
| `log`, `ok`, `warn`, `err` | log; a sentence and its values, like `printf`: `log "Total: %s" "$n"` |
| `espace_reel <paths…>` | size in KiB, each file counted once even if it has several names |
