# Bibliothèque de services

[English](README.md) · [Référence](../docs/acmechanic.fr.md)

Des services prêts à l'emploi, tous bâtis sur `lib/service.sh`. Aucun n'est actif d'office : on en active un par un lien dans `services/`.

```bash
ln -s "$PWD/bibliotheque/jellyfin" services/jellyfin
./acmechanic.sh --dry-run        # vérifier la détection
```

Journaux, codes de sortie et dépannage sont communs à tous : voir la [référence](../docs/acmechanic.fr.md).

## Services Docker

Chaque service est sauvegardé, mis à jour seulement si le registre a du nouveau, relancé puis contrôlé. Un modèle de `docker-compose.yml` est fourni.

| Service | Image | Sonde par défaut | Sauvegardé |
|---|---|---|---|
| [`adguardhome`](adguardhome/) | `adguard/adguardhome` | `:3000/` | `conf/` (voir [AdGuard Home](#adguard-home)) |
| [`audiobookshelf`](audiobookshelf/) | `advplyr/audiobookshelf` | `:13378/healthcheck` | `config/`, `metadata/` |
| [`beszel`](beszel/) | `henrygd/beszel`, `beszel-agent` | `:8090`, port de l'agent | `beszel_data/`, `beszel_agent_data/` |
| [`forgejo`](forgejo/) | `codeberg.org/forgejo/forgejo` | `:3000/api/healthz` | `data/`, sans journaux ni sessions |
| [`jellyfin`](jellyfin/) | `jellyfin/jellyfin` | `:8096/health` | `config/`, `data/`, `plugins/`, `root/` (médiathèques), sans métadonnées ni cache |
| [`open-webui`](open-webui/) | `ghcr.io/open-webui/open-webui` | `:3080/health` | `data/`, sans cache |
| [`plex`](plex/) | `plexinc/pms-docker` | `:32400/identity` | `config/`, sans cache ni métadonnées |
| [`portainer`](portainer/) | `portainer/portainer-ce` | `:9000/api/system/status` | `data/` |
| [`syncthing`](syncthing/) | `syncthing/syncthing` | `:8384/rest/noauth/health` | `config/` |
| [`uptime-kuma`](uptime-kuma/) | `louislam/uptime-kuma` | `:3001` | `data/` |
| [`vaultwarden`](vaultwarden/) | `vaultwarden/server` | `:8081/alive` | `data/`, sans cache d'icônes |

Hors de Docker Hub (Forgejo, Open WebUI), l'image est demandée à chaque passage ; le conteneur n'est recréé que si elle a changé.

## Entretien de la machine

| Service | Ce qu'il fait | Ce qu'il ne fait jamais |
|---|---|---|
| [`acmefrag`](acmefrag/) | met à jour [AcmeFrag](https://github.com/jpreculeau/acmefrag-next) (5.0 ou plus), lance ses tests, surveille la santé du disque et mesure la fragmentation | défragmenter |
| [`depots-git`](depots-git/) | met à jour vos clones git en avance rapide, sur leur branche par défaut ; redémarre les services déclarés ; signale les nouveautés de chezmoi | écraser des modifications locales, démarrer un service arrêté, lancer `chezmoi apply` |
| [`flatpak`](flatpak/) | met à jour les Flatpak ; sauvegarde, fermées, les applications déclarées, puis les relance | |
| [`nettoyage`](nettoyage/) | images Docker sans étiquette, vieux cache de construction, journal systemd, cache des paquets, vieilles vignettes | toucher aux volumes, aux conteneurs arrêtés, à vos données |
| [`veille-depots`](veille-depots/) | signale une fois ce qui change dans des dépôts git suivis sans être installés | exécuter ou télécharger leur contenu, employer un identifiant |

## Réglages

Tout se règle dans [`acmechanic.conf`](../docs/acmechanic.fr.md#configuration), sans toucher aux scripts.

### Services Docker

| Clé | Effet | Exemple |
|---|---|---|
| `<NOM>_PROJET` | dossier du `docker-compose.yml` (défaut `~/<nom>`) | `JELLYFIN_PROJET=/opt/media/jellyfin` |
| `<NOM>_DONNEES` | dossier des données à sauvegarder (défaut : le précédent ; `<projet>/config` pour Jellyfin) | `SYNCTHING_DONNEES=~/syncthing` |
| `<NOM>_URL` | adresse testée ; vide : healthcheck Docker seul | `JELLYFIN_URL=http://192.0.2.10:8096/health` |
| `<NOM>_SUDO` | `oui` : les données appartiennent à root, la sauvegarde passe par `sudo -n tar` (`non` par défaut, `oui` pour AdGuard Home) | `PORTAINER_SUDO=oui` |
| `<NOM>_CANAL` | étiquette suivie, `latest` par défaut (`15` pour Forgejo, `main` pour Open WebUI) | `JELLYFIN_CANAL=unstable` |

`<NOM>` est le nom du service en majuscules, avec `_` pour `-` (`UPTIME_KUMA_URL`). Avec un canal de pointe (`edge`, `unstable`, `beta`…), c'est le plus récent du canal et de `latest` qui est retenu ; toute autre étiquette (`1`, `lts`…) est suivie telle quelle. Réglages propres à un service : `BESZEL_AGENT_PORT`.

Sans sauvegarde complète, un service n'est pas mis à jour : si un fichier est illisible, le conteneur est relancé dans sa version actuelle et le passage signale un échec. Beaucoup d'images écrivent leurs données en root : réglez alors `<NOM>_SUDO=oui` (Forgejo : ses clés SSH). Les dossiers sauvegardés doivent être de vrais dossiers, pas des liens symboliques ; pour des données sur un autre disque, réglez `<NOM>_DONNEES` et les volumes du compose sur le dossier qui les contient (mêmes noms : `data/`, `config/`…).

### AdGuard Home

- Pendant sa mise à jour, le DNS du réseau est coupé quelques instants : prévoyez un second résolveur pour cette machine, sinon les autres téléchargements du passage peuvent échouer. Si le redémarrage échoue, relancez-le avec `docker compose up -d`.
- `conf/` appartient à root : la sauvegarde passe par `sudo -n tar`. `ADGUARDHOME_SUDO=non` si le dossier est à vous. Sans `sudo`, le service s'arrête avant toute action. Autoriser `tar` sans mot de passe dans `sudoers` équivaut à donner root.
- `ADGUARDHOME_ELEMENTS=conf work` ajoute les statistiques et le journal des requêtes à la sauvegarde.
- `ADGUARDHOME_URL` doit porter le port et l'adresse choisis dans l'assistant d'installation ; une redirection (302) compte comme une réponse saine.
- La restauration se fait à la main, conteneur arrêté : `sudo mv <dossier>/conf <dossier>/conf.avant`, puis `sudo tar xzf <archive> -C <dossier>`.

### Entretien

| Clé | Défaut | Effet |
|---|---|---|
| `ACMEFRAG_DOSSIER` | `~/acmefrag` | clone d'AcmeFrag |
| `ACMEFRAG_CIBLE` | vide | dossier dont la fragmentation est mesurée |
| `ACMEFRAG_SANTE_CIBLE` | `ACMEFRAG_CIBLE` | dossier dont le disque est surveillé ; vide : aucun |
| `ACMEFRAG_DELAI_MESURE`, `ACMEFRAG_DELAI_SANTE` | `1500`, `120` | durées maximales, en secondes |
| `DEPOTS_GIT` | vide | liste de clones à mettre à jour |
| `DEPOTS_GIT_UNITES[clone]` | vide | unités `systemd --user` (`.service`) qui font attendre la mise à jour tant qu'elles tournent |
| `DEPOTS_GIT_RELANCER[clone]` | vide | unités à redémarrer après une mise à jour |
| `DEPOTS_APPLIQUER` | `oui` | `non` : signaler seulement |
| `CHEZMOI_VERIFIER` | `oui` | `non` : ignorer chezmoi |
| `VERROU_DEPOT_ATTENTE` | `300` | attente, en secondes, d'un clone pris par un autre service |
| `FLATPAK_SAUVEGARDES` | vide | applications à sauvegarder : `nom:identifiant` |
| `FLATPAK_PAUSE[identifiant]` | vide | minuteries `systemd --user` suspendues pendant que l'application est fermée |
| `FLATPAK_PAUSE_DELAI` | `900` | attente maximale de leur passage en cours, en secondes ; au-delà, la mise à jour est reportée |
| `FLATPAK_LANCEUR[identifiant]` | `flatpak run` | exécutable qui relance l'application |
| `NETTOYAGE_DOCKER` | `oui` | nettoyer les images et le cache de construction |
| `NETTOYAGE_DOCKER_CACHE_AGE` | `168h` | âge du cache de construction supprimé |
| `NETTOYAGE_JOURNAL` | `4weeks` | durée gardée du journal systemd ; `non` : ne pas y toucher |
| `NETTOYAGE_PAQUETS` | `oui` | vider le cache des paquets |
| `NETTOYAGE_VIGNETTES_JOURS` | `90` | âge des vignettes supprimées ; `0` : ne pas y toucher |
| `VEILLE_DEPOTS` | vide | dépôts suivis : `nom\|https://hote/chemin[\|chemin:chemin]` |
| `VEILLE_DEPOTS_ETAT` | `~/.local/state/acmechanic/veille-depots` | mémoire du dernier passage |
| `VEILLE_DEPOTS_DELAI` | `60` | durée maximale par dépôt, de 1 à 600 secondes |

Une application Flatpak est relancée par `systemd-run --user` : votre session graphique doit transmettre son environnement (`dbus-update-activation-environment --systemd --all`).

## Compose compatible

- `container_name` identique au nom du service ;
- étiquette de l'image donnée par `${<NOM>_TAG:-latest}` ;
- un `healthcheck` avec `start_interval: 5s`, pour un contrôle rapide après le redémarrage ;
- un `name:` de projet si plusieurs fichiers compose partagent un dossier ;
- les secrets dans un fichier `.env`, jamais dans un dépôt.

## Ajouter un service

```bash
cp -r bibliotheque/_modele services/mon-app
mv services/mon-app/_modele.sh services/mon-app/mon-app.sh
```

Adaptez `SERVICE_NAME`, les réglages et l'appel à `docker_standard`. Déclarez chaque réglage dans une ligne `# acmechanic-cles:` (ou `acmechanic-entiers:` pour un nombre entier, `acmechanic-listes:`, `acmechanic-tables:`), sinon il serait signalé comme inconnu.

| Fonction | Usage |
|---|---|
| `docker_standard <conteneur> <image:canal> <url> <données> <éléments…>` | tout le cycle d'un service Docker |
| `run_etape "libellé" <délai> commande…` | une étape comptée au bilan |
| `etape "libellé" <délai> commande…` | la même, qui renvoie 1 en cas d'échec |
| `ignorer_etape "libellé" "raison"` | étape ignorée |
| `inchanger_etape "libellé" "raison"` | étape sans changement |
| `noter_bilan "libellé" "valeur"` | constat au bilan, sans compter comme une étape |
| `point_attention "message" "commande" "pourquoi" "attendu"` | action laissée à l'utilisateur |
| `creer_sauvegarde`, `enregistrer_version` | sauvegarde et versions |
| `log`, `ok`, `warn`, `err` | journal ; une phrase et ses valeurs, comme `printf` : `log "Total : %s" "$n"` |
| `espace_reel <chemins…>` | taille en Kio, chaque fichier compté une fois même s'il a plusieurs noms |
