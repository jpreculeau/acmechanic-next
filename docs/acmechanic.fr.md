# Référence d'`acmechanic`

[English](acmechanic.md) · [README](../README.fr.md)

## Sommaire

[Rôle](#rôle) · [Installation](#installation) · [Utilisation](#utilisation) · [Affichage](#affichage) · [Configuration](#configuration) · [Services](#services) · [Langue et thèmes](#langue-et-thèmes) · [Journaux](#journaux) · [Codes de sortie](#codes-de-sortie) · [Sortie JSON](#sortie-json) · [Verrous](#verrous) · [Automatiser](#automatiser) · [Dépannage](#dépannage) · [Venir de la version 1](#venir-de-la-version-1)

## Rôle

`acmechanic.sh` lance tous les services détectés en parallèle, puis met à jour le système avec Nala, ou APT. Il finit par un bilan, les points d'attention et, si une nouvelle version est disponible, sa propre mise à jour (en avance rapide seulement).

## Installation

```bash
git clone https://github.com/jpreculeau/acmechanic-next ~/acmechanic
sudo ln -s ~/acmechanic/acmechanic.sh /usr/local/bin/acmechanic   # facultatif : commande globale
```

| Besoin | Commandes |
|---|---|
| Toujours | `bash` ≥ 5, `curl`, `tar`, `flock`, `timeout` |
| Services Docker | `docker` et son plugin `compose` ; `jq` évite des téléchargements inutiles en interrogeant Docker Hub |
| `--format json` | `jq` |
| Bridage des services | `systemd-run` (session utilisateur), `nice`, `ionice` |
| Nom du processus qui tient un verrou | `fuser` (paquet `psmisc`) |
| Icônes du tableau | une [Nerd Font](https://www.nerdfonts.com/) dans le terminal |

Les mises à jour du système demandent un `sudo` utilisable sans mot de passe : `sudo -v` avant de lancer, ou une règle `sudoers`. Sinon ces étapes sont ignorées et signalées.

## Utilisation

```bash
acmechanic                  # services, puis système
acmechanic --dry-run        # ce qui serait fait, sans rien faire
acmechanic --services -q    # services seulement ; erreurs et verdict
acmechanic --format json    # un objet JSON pour un script
```

Une seule action à la fois :

| Action | Effet |
|---|---|
| *(aucune)* | services en parallèle, puis système |
| `--services` | uniquement les services |
| `--systeme` | uniquement le système |
| `-n`, `--dry-run`, `--liste` | services détectés, écartés, ordre imposé ; rien n'est exécuté |
| `--actions` | reproposer les actions du dernier passage |
| `--themes` | aperçu des thèmes d'affichage |
| `--print-config` | configuration effective et origine de chaque valeur |
| `--version` | version |
| `-h`, `--help`, `--aide` | aide |

| Option | Effet |
|---|---|
| `-q`, `--quiet` | erreurs, points d'attention et verdict seulement ; aucune question |
| `-v`, `--verbose` | ligne à ligne, avec le détail des étapes |
| `--no-color` | sans couleur, comme `NO_COLOR=1` |
| `--lang fr\|en` | langue |
| `--format text\|json` | bilan lisible, ou objet JSON |
| `--config FICHIER` | lire ce fichier à la place des fichiers habituels |

## Affichage

Dans un terminal assez grand, chaque service a sa case dans un tableau fixe, rangée d'après les durées du passage précédent. La molette et les flèches font défiler. Sinon (cron, redirection, `-v`, `-q`), une ligne par résultat : `✓` réussi, `!` à surveiller, `✗` en échec.

En fin de passage, les **points d'attention** rassemblent ce qui demande votre main. Dans un terminal, chaque commande vous est proposée avec la raison et l'effet attendu ; la réponse par défaut est non, et un redémarrage vient toujours en dernier. Après un passage de cron, `acmechanic --actions` les repropose.

| Réglage | Effet |
|---|---|
| `ACMECHANIC_TABLEAU=non` | jamais de tableau |
| `ACMECHANIC_ICONES=non` | symboles Unicode simples au lieu des icônes |
| `ACMECHANIC_LIGNES_MIN` | lignes de détail par case, au moins (défaut `6`) |
| `ACMECHANIC_SOURIS=non` | pas de molette ; la sélection à la souris reste possible |
| `ACMECHANIC_PROPOSER=non` | ne pas proposer les actions |
| `ACMECHANIC_DELAI_REPONSE` | secondes pour répondre (défaut `30` ; `0` = sans limite) ; variable d'environnement seulement |
| `ICONES_SERVICES[nom]` | icône d'une case |

## Configuration

Copiez [`acmechanic.conf.example`](../acmechanic.conf.example) vers `~/.config/acmechanic/acmechanic.conf` et gardez ce qui vous sert. Ne modifiez pas `config.sh`.

### Où sont lus les réglages

Du plus faible au plus fort :

1. défauts ;
2. `/etc/acmechanic/acmechanic.conf` ;
3. `${XDG_CONFIG_HOME:-~/.config}/acmechanic/acmechanic.conf` ;
4. variable d'environnement exportée du même nom (`DELAI_SERVICE=600 acmechanic`) ; les tables n'ont pas d'équivalent.

`--config FICHIER` (ou `ACMECHANIC_CONFIG`) remplace les deux fichiers. `acmechanic --print-config` montre le résultat et l'origine de chaque valeur ; les identifiants d'une URL et les valeurs de clés contenant `PASSWORD`, `SECRET` ou `TOKEN` y sont masqués.

### Format

Le fichier est lu, jamais exécuté. Une clé inconnue ou une ligne mal formée est signalée et ignorée.

| Forme | Sens |
|---|---|
| `CLE=valeur` | réglage simple ; une paire de guillemets autour de la valeur est retirée. Durées et quantités sont des nombres entiers : le reste est signalé, et le défaut s'applique |
| `CLE=a b c` | liste, sur une seule ligne, sans parenthèses ; pas d'espace dans une valeur |
| `CLE[sous-clé]=valeur` | table |
| `# …` | commentaire ; en fin de ligne, après une espace |

Seuls `~` au début d'une valeur et `$HOME` sont développés.

### Réglages généraux

| Clé | Défaut | Effet |
|---|---|---|
| `SERVICES_DIR` | `<acmechanic>/services` | dossier où chercher les services |
| `ACMECHANIC_MODULES_DIRS` | vide | autres dossiers de services, séparés par des espaces |
| `ORDRE_DIR` | `<acmechanic>/ordre.d` | liens `NN-<nom>.sh` qui imposent un ordre |
| `EXCLUS` | `acmechanic restore` | scripts jamais lancés comme services |
| `DELAI_SERVICE` | `3000` | durée maximale d'un service, en secondes |
| `DELAI_SYSTEME` | `1800` | durée maximale de la mise à jour des paquets |
| `DELAI_PULL` | `1200` | durée maximale du téléchargement d'une image. Au-delà de `1200`, le défaut de `DELAI_SERVICE` suit cette valeur |
| `DELAI_SAUVEGARDE` | `600` | durée maximale d'une sauvegarde ; au-delà, le service n'est pas mis à jour. Le défaut de `DELAI_SERVICE` suit cette valeur |
| `DELAI_VERROU_PARTAGE` | `120` | attente d'un téléchargement derrière un nettoyage d'images |
| `DELAI_VERROU_EXCLUSIF` | `DELAI_PULL` | attente d'un nettoyage d'images derrière les téléchargements ; au-delà, il est reporté |
| `VERROU_DIR` | `~/.local/state/acmechanic/verrous` | dossier des [verrous](#verrous) |
| `BACKUP_ROOT` | `~/backups` | racine des sauvegardes, un sous-dossier par service |
| `BACKUP_GARDER` | `5` | archives gardées par service |
| `LIMITE_CPU` | `200%` | processeur accordé à chaque service (`100%` = un cœur) |
| `LIMITE_RAM_SOUPLE` | `1G` | mémoire au-delà de laquelle un service est ralenti |
| `LIMITE_RAM_DURE` | `2G` | mémoire au-delà de laquelle un service est arrêté |
| `LIMITES_RESSOURCES` | `oui` | `non` : aucun bridage |
| `ACMECHANIC_AUTO_MAJ` | `oui` | mise à jour d'Acmechanic : `signaler` prévient seulement, `non` ne fait rien |
| `ACMECHANIC_LANG` | celle du système | voir [Langue et thèmes](#langue-et-thèmes) |
| `ACMECHANIC_THEME` | `acme` | voir [Langue et thèmes](#langue-et-thèmes) |
| `SERVICES_CONNUS`, `RESTAURATION[service:clé]` | vides | services restaurables, voir [`restore.sh`](restore.fr.md) |

Les réglages des services fournis (`<NOM>_PROJET`, `FLATPAK_*`, `NETTOYAGE_*`…) sont dans la [bibliothèque](../bibliotheque/README.fr.md#réglages).

## Services

Un service est un script exécutable `services/<nom>/<nom>.sh` qui charge `lib/service.sh`. Un lien vers la bibliothèque suffit :

```bash
ln -s "$PWD/bibliotheque/jellyfin" services/jellyfin
```

Des services rangés ailleurs se branchent avec `ACMECHANIC_MODULES_DIRS`. Un dossier absent est ignoré, et un script atteint par deux chemins ne passe qu'une fois.

Pour imposer un ordre : `mkdir -p ordre.d && ln -s ../services/a/a.sh ordre.d/10-a.sh`. Les services liés passent d'abord, dans l'ordre des numéros.

Pour écrire le vôtre, voir la [bibliothèque](../bibliotheque/README.fr.md#ajouter-un-service).

## Langue et thèmes

La langue est la première trouvée parmi : `--lang`, `ACMECHANIC_LANG`, `LC_ALL`, `LC_MESSAGES`, `LANG`. Une valeur qui commence par `en` donne l'anglais ; tout le reste, ou rien, donne le français. Le journal suit la même langue ; ses niveaux (`INFO`, `WARN`, `ERROR`) ne changent pas.

`ACMECHANIC_THEME` choisit un thème : `acme`, `starwars`, `godzilla`, `matrix`, `terminator`, `delorean`, `enterprise`, ou `hasard` (tiré au sort à chaque passage). Un thème change les couleurs et les phrases d'ambiance, jamais les informations. Ce sont des hommages de fans : les noms et répliques cités appartiennent à leurs ayants droit, sans affiliation ni approbation.

Pour ajouter un thème, créez `locale/themes/<nom>/` avec `fr.sh`, `en.sh` et `style.sh` sur le modèle d'un thème existant ; `make test` vérifie les clés.

## Journaux

| Fichier, sous `${XDG_STATE_HOME:-~/.local/state}/acmechanic/` | Contenu |
|---|---|
| `acmechanic.log` | passage complet |
| `services/<nom>.log` | journal d'un service |
| `services/<nom>.sortie` | sortie complète du dernier passage de ce service |

Chaque ligne porte la date (ISO 8601), le niveau et le message. Au-delà de 1 Mio, un journal est renommé en `.log.1`, puis `.log.2`… ; cinq archives sont gardées. Le dossier n'est lisible que par vous.

## Codes de sortie

| Code | Sens |
|---|---|
| `0` | tout va bien |
| `1` | erreur |
| `2` | option inconnue, ou configuration illisible |
| `3` | commande nécessaire absente |
| `4` | une autre exécution est en cours |
| `5` | succès partiel : au moins une étape en échec (leur nombre est dans le bilan) |
| `129`, `130`, `143` | terminal fermé, Ctrl+C, TERM |

## Sortie JSON

`--format json` écrit un seul objet, sur une ligne, sur la sortie standard. Les clés et les statuts sont en anglais quelle que soit la langue ; les messages suivent la langue.

```json
{"version":"2.0.0","exit":5,
 "steps":{"ok":12,"failed":1,"skipped":2,"unchanged":7},
 "results":[{"name":"jellyfin","status":"updated","info":"95s"}],
 "attention":[{"service":"depots-git","message":"…","command":"…"}],
 "log":"/home/me/.local/state/acmechanic/acmechanic.log"}
```

`status` vaut `ok`, `updated`, `unchanged`, `skipped`, `failed`, `timeout` ou `info`.

## Verrous

Un verrou par script empêche deux exécutions simultanées ; un autre empêche de nettoyer les images Docker pendant un téléchargement. `restore.sh` prend le verrou d'Acmechanic et celui du script de service du même nom. Ils sont dans `~/.local/state/acmechanic/verrous`, créé au besoin. Ne supprimez pas un fichier de verrou : il se libère seul à la fin du script, même tué.

Si vous fixez `VERROU_DIR`, créez le dossier vous-même et donnez la même valeur à tous les scripts. Pour nettoyer les images à la main sans gêner un passage :

```bash
flock -x ~/.local/state/acmechanic/verrous/maintenance-docker-prune.lock docker image prune -f
```

## Automatiser

```cron
0 4 * * * /home/me/acmechanic/acmechanic.sh -q
```

Avec `-q`, seuls les erreurs, les points d'attention et le verdict sont écrits. Sans session ouverte, un `sudo` à mot de passe fait ignorer les mises à jour du système, et `systemctl --user` demande que votre compte garde sa session (`loginctl enable-linger`).

## Dépannage

| Symptôme | Piste |
|---|---|
| Icônes en carrés ou `?` | installer une Nerd Font, ou `ACMECHANIC_ICONES=non` |
| Pas de tableau | sortie redirigée, fenêtre trop petite, `NO_COLOR` ou `ACMECHANIC_TABLEAU=non` |
| « sudo demande un mot de passe » | `sudo -v` avant de lancer |
| Un service n'apparaît pas | `acmechanic --dry-run` : le script porte-t-il le nom de son dossier ? charge-t-il `lib/service.sh` ? |
| Un réglage est sans effet | `acmechanic --print-config` donne sa valeur et son origine |
| « clé inconnue » pour un module à vous | la déclarer en tête du module (`# acmechanic-cles: …`) |
| « docker-compose.yml introuvable » | régler `<NOM>_PROJET`, ou partir du modèle de la bibliothèque |
| Code `4` | une exécution tourne encore ; le message donne son numéro de processus |
| Un service échoue | lire `services/<nom>.sortie` dans le dossier des [journaux](#journaux) |

## Venir de la version 1

- `local.conf` et `/etc/acmechanic.conf` étaient des scripts ; ils ne sont plus lus, et un avertissement dit où reporter leur contenu.
- `SERVICES_EXTRA_DIRS` devient `ACMECHANIC_MODULES_DIRS`, et `ACMECHANIC_LANGUE` devient `ACMECHANIC_LANG`.
- `config_service()` devient `RESTAURATION[service:clé]=valeur`, et `FLATPAK_PAUSE=(…)` devient `FLATPAK_PAUSE[identifiant]=…`.
- Le code de sortie n'est plus le nombre d'échecs, mais `5`.
- Les journaux quittent `~/logs`, et les verrous `/tmp`.
