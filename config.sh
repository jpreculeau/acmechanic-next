# shellcheck shell=bash
################################################################################
# CONFIGURATION - Acmechanic
#
# Ne modifiez pas ce fichier : vos reglages vont dans des fichiers CLE=valeur,
# jamais sources (lecteur : lib/config.sh ; modele : acmechanic.conf.example).
# Priorite, du plus faible au plus fort :
#   1. defauts ci-dessous
#   2. /etc/acmechanic/acmechanic.conf
#   3. ${XDG_CONFIG_HOME:-~/.config}/acmechanic/acmechanic.conf
#   4. variables d'environnement exportees (CLE=valeur acmechanic ...)
# --config FICHIER (ACMECHANIC_CONFIG) remplace 2 et 3.
# `acmechanic --print-config` affiche la configuration effective.
#
# Source par acmechanic.sh, restore.sh et chaque script de service.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

[ -n "${_CONFIG_SH_LOADED:-}" ] && return 0
_CONFIG_SH_LOADED=1

: "${ACMECHANIC_HOME:=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck source=lib/config.sh
source "${ACMECHANIC_HOME}/lib/config.sh"

# --- Reglages acceptes dans un fichier (ceux des modules : voir lib/config.sh) ---
config_declarer entier DELAI_SERVICE DELAI_SYSTEME DELAI_PULL DELAI_SAUVEGARDE DELAI_VERROU_PARTAGE DELAI_VERROU_EXCLUSIF \
	BACKUP_GARDER ACMECHANIC_LIGNES_MIN
CONFIG_MIN[BACKUP_GARDER]=1   # 0 effacerait l'archive a peine creee
config_declarer scalaire SERVICES_DIR ACMECHANIC_MODULES_DIRS ORDRE_DIR VERROU_DIR \
	BACKUP_ROOT LIMITE_CPU LIMITE_RAM_SOUPLE LIMITE_RAM_DURE LIMITES_RESSOURCES \
	ACMECHANIC_LANG ACMECHANIC_THEME ACMECHANIC_AUTO_MAJ \
	ACMECHANIC_TABLEAU ACMECHANIC_ICONES ACMECHANIC_PROPOSER ACMECHANIC_SOURIS
config_declarer liste EXCLUS SERVICES_CONNUS FLATPAK_SAUVEGARDES
config_declarer table RESTAURATION ICONES_SERVICES

config_charger
# Tous les scripts doivent voir le meme dossier de verrous : les services lances par
# l'orchestrateur (meme ceux qui ne relisent pas ce fichier) l'heritent.
[[ -z "${VERROU_DIR:-}" ]] || export VERROU_DIR

# lib/common.sh a pose ces deux defauts, mais il est charge avant : une valeur
# vide ou refusee dans un reglage les a effaces.
: "${DELAI_PULL:=1200}" "${DELAI_VERROU_PARTAGE:=120}" "${DELAI_SAUVEGARDE:=600}"

# --- Decouverte des services -------------------------------------------------
# Tout script <nom>/<nom>.sh qui source lib/common.sh est un service.
: "${SERVICES_DIR:=${ACMECHANIC_HOME}/services}"
# Point d'extension : dossiers de modules supplementaires scannes (meme regle),
# separes par des espaces (ex. ACMECHANIC_MODULES_DIRS="/opt/a /opt/b").
# Vide ou absent : aucun. Les noms contenant une espace ne sont pas geres.
: "${ACMECHANIC_MODULES_DIRS:=}"
read -r -a _MODULES_DIRS <<<"$ACMECHANIC_MODULES_DIRS"
for _i in "${!_MODULES_DIRS[@]}"; do _config_dev "${_MODULES_DIRS[$_i]}"; _MODULES_DIRS[_i]="$REPLY"; done
unset _i
# Liens NN-<nom>.sh imposant l'ordre d'execution (10-x avant 20-y).
: "${ORDRE_DIR:=${ACMECHANIC_HOME}/ordre.d}"
# Noms de scripts a ne jamais executer comme service (outils).
if [[ -z "${EXCLUS+x}" ]]; then EXCLUS=(acmechanic restore); fi

# --- Delais (secondes) -------------------------------------------------------
# Par service : doit couvrir un gros pull (DELAI_PULL, lib/common.sh)
# + arret + sauvegarde + redemarrage + verification + nettoyage, attentes
# du verrou des images comprises (~2970 s au pire avec les defauts) ;
# SEUIL_FIGE (3600 s) reste au-dessus, meme si ces delais sont releves.
: "${DELAI_SERVICE:=$((1200 + (DELAI_PULL > 1200 ? DELAI_PULL : 1200) + DELAI_SAUVEGARDE))}"
: "${DELAI_SYSTEME:=1800}"             # upgrade Nala / APT
if declare -F surveiller_au_moins >/dev/null; then surveiller_au_moins $((DELAI_SERVICE + 600)); fi

# --- Sauvegardes -------------------------------------------------------------
: "${BACKUP_ROOT:=$HOME/backups}"      # un sous-dossier par service
: "${BACKUP_GARDER:=5}"                # archives conservees par service

# --- Services restaurables (restore.sh) --------------------------------------
# A declarer dans le fichier de configuration (voir acmechanic.conf.example).
if [[ -z "${SERVICES_CONNUS+x}" ]]; then SERVICES_CONNUS=(); fi
# Applications Flatpak dont la configuration est sauvegardee
# (format « nom-court:identifiant.flatpak »).
if [[ -z "${FLATPAK_SAUVEGARDES+x}" ]]; then FLATPAK_SAUVEGARDES=(); fi
declare -gA RESTAURATION ICONES_SERVICES

# config_service <service> <cle> : decrit un service restaurable, a partir de
# RESTAURATION[<service>:<cle>]=valeur. Cles :
#   type      : docker | flatpak | fichiers
#   cible     : dossier ou les donnees sont restaurees
#   projet    : (docker) dossier contenant docker-compose.yml
#   conteneur : (docker) nom du service dans le compose
#   url       : (docker) adresse testee apres redemarrage
#   appid     : (flatpak) identifiant Flatpak
# Vide si le service ou la cle n'est pas declare.
config_service() { printf '%s\n' "${RESTAURATION[$1:$2]-}"; }

# Langue et theme : ACMECHANIC_LANG / ACMECHANIC_THEME peuvent venir d'un
# fichier (lib/i18n.sh les relit). CONFIG_THEME_BRUT garde « hasard » avant tirage.
CONFIG_THEME_BRUT="${ACMECHANIC_THEME:-}"
declare -F i18n_charger >/dev/null && i18n_charger
