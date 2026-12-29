# Acmechanic

[English](README.md)

> **Le mécano ACME de votre serveur maison** : une seule commande pour sauvegarder, mettre à jour et vérifier vos conteneurs, vos Flatpak et le système.

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Bash](https://img.shields.io/badge/bash-%23121011.svg?style=flat&logo=gnu-bash&logoColor=white)](https://www.gnu.org/software/bash/)
[![Version](https://img.shields.io/badge/version-2.0.0-green.svg)](CHANGELOG.md)

## Rôle

Acmechanic entretient un petit serveur Debian (ou dérivé) : chaque service est **sauvegardé**, **mis à jour seulement s'il y a du nouveau**, **relancé**, puis **contrôlé** (healthcheck Docker ou sonde HTTP). Les services passent en parallèle, bridés en processeur, mémoire et disque pour que la machine reste réactive. Dans un terminal, un tableau fixe montre l'avancement ; dans cron, il reste une ligne par résultat et un code de sortie clair.

## Fonctions

- **Bibliothèque de services** prêts à l'emploi (Jellyfin, Vaultwarden, Forgejo, AdGuard Home…), réglables sans toucher au code, et entretien de la machine : Flatpak, dépôts git, nettoyage. Voir la [bibliothèque](bibliotheque/README.fr.md).
- **Découverte automatique** : tout script `services/<nom>/<nom>.sh` bâti sur `lib/service.sh` est un service.
- **Sauvegardes vérifiables** : archive, manifeste SHA-256, rotation, et [restauration](docs/restore.fr.md) avec retour possible à l'état précédent.
- **Points d'attention** : ce qui reste à faire de votre main (redémarrage, fichier système à fusionner, mise à jour bloquée) est regroupé en fin de passage, avec la commande, la raison et l'effet attendu. Rien n'est lancé sans votre accord.
- **Français et anglais**, thèmes d'affichage, sortie JSON pour les scripts.

## Sûreté

- Les fichiers de réglages sont des lignes `CLE=valeur` : lus, jamais exécutés.
- Un conteneur actif n'est jamais arrêté tant que l'image cible n'est pas sur la machine.
- Le nettoyage ne supprime jamais les volumes Docker, les conteneurs arrêtés ni vos données.
- Une seule exécution à la fois (verrous) ; Ctrl+C arrête proprement tout ce qui a été lancé.
- Les sauvegardes et les journaux ne sont lisibles que par votre compte.
- `sudo` n'est employé que s'il répond sans mot de passe ; sinon l'étape est ignorée et signalée.

## Démarrage rapide

```bash
git clone https://github.com/jpreculeau/acmechanic-next ~/acmechanic
cd ~/acmechanic

# Réglages (facultatif)
mkdir -p ~/.config/acmechanic
cp acmechanic.conf.example ~/.config/acmechanic/acmechanic.conf

# Activer des services de la bibliothèque
ln -s "$PWD/bibliotheque/jellyfin" services/jellyfin
ln -s "$PWD/bibliotheque/flatpak"  services/flatpak

./acmechanic.sh --dry-run    # ce qui serait fait, sans rien faire
./acmechanic.sh              # services, puis système
```

Il faut `bash` 5 ou plus, `curl`, `tar`, `flock` et `timeout` ; `docker` avec le plugin `compose` pour les services Docker. Le reste est facultatif : voir la [référence](docs/acmechanic.fr.md#installation).

## Codes de sortie

| Code | Sens |
|---|---|
| `0` | tout va bien |
| `1` | erreur |
| `2` | usage ou configuration |
| `3` | commande absente |
| `4` | déjà en cours |
| `5` | succès partiel : au moins une étape en échec |
| `129`, `130`, `143` | interrompu (terminal fermé, Ctrl+C, TERM) |

## Documentation

- [Référence d'`acmechanic`](docs/acmechanic.fr.md) : options, réglages, journaux, sortie JSON, dépannage
- [`restore.sh`](docs/restore.fr.md) : restaurer une sauvegarde
- [Bibliothèque de services](bibliotheque/README.fr.md) : services fournis, et comment écrire le vôtre
- [Changements](CHANGELOG.md) et [feuille de route](ROADMAP.md) (en anglais)

## Développement

```bash
make lint    # shellcheck
make test    # tests sans root, sans Docker, sans réseau
make check   # les deux
```

## Licence

GPL-3.0-or-later, voir [LICENSE](LICENSE). Copyright (C) 2026 Jean-Philippe Reculeau.
