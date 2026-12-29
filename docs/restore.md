# `restore.sh`: restore a backup

[Français](restore.fr.md) · [README](../README.md)

## Role

`restore.sh` puts back an archive made by Acmechanic: it verifies the archive, stops the service, sets the current state aside, extracts, restarts, then checks that the service answers.

## Installation

The script comes with Acmechanic: there is nothing to install. It reads the same settings files (see the [reference](acmechanic.md#configuration)).

## Configuration

A service can be restored only if it is declared:

```ini
SERVICES_CONNUS=my-app myapp
RESTAURATION[my-app:type]=docker
RESTAURATION[my-app:projet]=~/my-app
RESTAURATION[my-app:conteneur]=my-app
RESTAURATION[my-app:cible]=~/my-app
RESTAURATION[my-app:url]=http://127.0.0.1:8080/health
RESTAURATION[myapp:type]=flatpak
RESTAURATION[myapp:appid]=org.example.MyApp
RESTAURATION[myapp:cible]=~/.var/app/org.example.MyApp
```

| Key | For | Role |
|---|---|---|
| `type` | all | `docker`, `flatpak` or `fichiers` (plain files) |
| `cible` | all | target directory, where the data is restored |
| `projet` | docker | directory of the `docker-compose.yml` |
| `conteneur` | docker | name of the service in the compose file |
| `url` | docker | address tested after the restart |
| `appid` | flatpak | application identifier |

`BACKUP_ROOT` (default `~/backups`) says where to look for the archives: `<BACKUP_ROOT>/<service>/`.

## Examples

```bash
./restore.sh              # known services and number of archives
./restore.sh my-app       # choose an archive, then confirm
./restore.sh my-app 1     # the latest one, then confirm
```

Nothing is touched before you confirm (`yes`, or `oui`). The previous state is kept in `<target>/.avant-restauration-<date>`: delete it yourself once everything works. If the restore fails or is interrupted, it is put back and the service is started again; if that is not possible, a message says where it is.

A Flatpak application is closed before the restore and is not started again.

## Logs

`~/.local/state/acmechanic/services/restore.log` (see the [reference](acmechanic.md#logs)).

## Exit codes

| Code | Meaning |
|---|---|
| `0` | restore successful, or cancelled by you |
| `1` | failure (unreadable archive, failed extraction or restart) |
| `2` | unknown service or invalid archive number |
| `4` | Acmechanic, or an update of this service, is running: nothing was touched |

## Troubleshooting

| Symptom | What to try |
|---|---|
| "Unknown service" | add it to `SERVICES_CONNUS`, with its `RESTAURATION[…]` keys |
| "No backup" | check `BACKUP_ROOT`, and that the service has been backed up at least once |
| "Checksum differs from the manifest" | the archive has changed since it was made: choose another one |
| Data owned by root | restore by hand, container stopped: set the current data aside (`sudo mv <target>/<item> <target>/<item>.before`), then `sudo tar xzf <archive> -C <target>` |
