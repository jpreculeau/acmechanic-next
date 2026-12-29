# `restore.sh` : restaurer une sauvegarde

[English](restore.md) · [README](../README.fr.md)

## Rôle

`restore.sh` remet en place une archive créée par Acmechanic : il vérifie l'archive, arrête le service, met l'état actuel de côté, extrait, relance, puis contrôle que le service répond.

## Installation

Le script est fourni avec Acmechanic : rien à installer. Il lit les mêmes fichiers de réglages (voir la [référence](acmechanic.fr.md#configuration)).

## Configuration

Un service n'est restaurable que s'il est déclaré :

```ini
SERVICES_CONNUS=mon-app monapp
RESTAURATION[mon-app:type]=docker
RESTAURATION[mon-app:projet]=~/mon-app
RESTAURATION[mon-app:conteneur]=mon-app
RESTAURATION[mon-app:cible]=~/mon-app
RESTAURATION[mon-app:url]=http://127.0.0.1:8080/health
RESTAURATION[monapp:type]=flatpak
RESTAURATION[monapp:appid]=org.exemple.MonApp
RESTAURATION[monapp:cible]=~/.var/app/org.exemple.MonApp
```

| Clé | Pour | Rôle |
|---|---|---|
| `type` | tous | `docker`, `flatpak` ou `fichiers` |
| `cible` | tous | dossier où les données sont restaurées |
| `projet` | docker | dossier du `docker-compose.yml` |
| `conteneur` | docker | nom du service dans le compose |
| `url` | docker | adresse testée après le redémarrage |
| `appid` | flatpak | identifiant de l'application |

`BACKUP_ROOT` (défaut `~/backups`) dit où chercher les archives : `<BACKUP_ROOT>/<service>/`.

## Exemples

```bash
./restore.sh              # services connus et nombre d'archives
./restore.sh mon-app      # choisir une archive, puis confirmer
./restore.sh mon-app 1    # la plus récente, puis confirmer
```

Rien n'est touché avant la confirmation (`oui`, ou `yes`). L'état précédent est gardé dans `<cible>/.avant-restauration-<date>` : supprimez-le vous-même une fois que tout fonctionne. Si la restauration échoue ou est interrompue, il est remis en place et le service est relancé ; si c'est impossible, un message dit où il se trouve.

Une application Flatpak est fermée avant la restauration et n'est pas relancée.

## Journaux

`~/.local/state/acmechanic/services/restore.log` (voir la [référence](acmechanic.fr.md#journaux)).

## Codes de sortie

| Code | Sens |
|---|---|
| `0` | restauration réussie, ou annulée par vous |
| `1` | échec (archive illisible, extraction ou redémarrage en échec) |
| `2` | service inconnu ou numéro d'archive invalide |
| `4` | Acmechanic, ou une mise à jour de ce service, est en cours : rien n'a été touché |

## Dépannage

| Symptôme | Piste |
|---|---|
| « Service inconnu » | l'ajouter à `SERVICES_CONNUS`, avec ses clés `RESTAURATION[…]` |
| « Aucune sauvegarde » | vérifier `BACKUP_ROOT`, et que le service a déjà été sauvegardé |
| « Empreinte différente du manifeste » | l'archive a changé depuis sa création : en choisir une autre |
| Données appartenant à root | restaurer à la main, conteneur arrêté : mettre de côté les données actuelles (`sudo mv <cible>/<élément> <cible>/<élément>.avant`), puis `sudo tar xzf <archive> -C <cible>` |
