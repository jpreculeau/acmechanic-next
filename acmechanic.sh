#!/usr/bin/env bash
################################################################################
# ACMECHANIC - Le mecano ACME de votre serveur maison
# Mise a jour globale de la machine, en une seule commande.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################
#
# Enchaine, dans cet ordre :
#   1. maintenance des services (sauvegarde + mise a jour + relance)
#   2. mise a jour du systeme (Nala, ou APT en repli)
#
# DECOUVERTE AUTOMATIQUE DES SERVICES
# Tout script `<nom>/<nom>.sh` place sous services/ est detecte et
# execute automatiquement, sans aucune declaration prealable. Il suffit
# de creer le dossier et le script, et de le rendre executable.
#
# L'ordre d'execution est libre : creer un lien symbolique numerote dans
# ordre.d/ impose une position precise (10-xxx passe
# avant 20-yyy). Les scripts non lies passent ensuite, par ordre
# alphabetique.
#
# Chaque etape est independante : un echec n'interrompt pas la suite.
# Code de sortie : 0 = tout s'est bien passe, 5 = au moins une etape en
# echec (leur nombre est dans le bilan) ; liste complete : README.
#
# Usage :
#   ./acmechanic.sh              tout mettre a jour
#   ./acmechanic.sh --services   uniquement les services
#   ./acmechanic.sh --systeme    uniquement le systeme
#   ./acmechanic.sh --liste      afficher ce qui serait fait, sans rien faire
#   ./acmechanic.sh --version    afficher la version
#   ./acmechanic.sh --aide       afficher l'aide
# Autres options : --aide.

# Pas de `set -e` : chaque etape est independante, un echec est compte
# (run_etape) et n'interrompt pas la suite.
set -uo pipefail

readonly ACMECHANIC_VERSION="2.0.0"
# readlink -f : fonctionne aussi via un lien symbolique (/usr/local/bin/acmechanic)
ACMECHANIC_HOME="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# Exporte : les scripts de service le lisent pour trouver lib/.
export ACMECHANIC_HOME

# --lang est lu avant tout le reste : une erreur d'usage est deja dans la
# bonne langue. La variable passe aux services.
for ((i = 1; i <= $#; i++)); do
	case "${!i}" in
	--lang=*) langue="${!i#*=}" ;;
	--lang) j=$((i + 1)) langue="${!j:-}" ;;
	*) continue ;;
	esac
	case "$langue" in fr | en) export ACMECHANIC_LANG="$langue" ;; esac
done
# shellcheck source=lib/i18n.sh
source "${ACMECHANIC_HOME}/lib/i18n.sh"

# Options communes, retirees des arguments avant le choix du mode. Elles
# passent aux services par des variables exportees.
usage() { printf '✗ %s\n  %s\n' "$(tf "$1")" "$(tf "Options : acmechanic --help")" >&2; exit 2; }
imprimer_config=false
FORMAT=text
args=()
while (($#)); do
	case "$1" in
	--config | --lang | --format)
		(($# >= 2)) || usage "$(tf "%s demande une valeur" "$1")"
		option="$1" valeur="$2"
		shift
		;;
	--config=* | --lang=* | --format=*) option="${1%%=*}" valeur="${1#*=}" ;;
	*) option="$1" valeur="" ;;
	esac
	shift
	case "$option" in
	--config) export ACMECHANIC_CONFIG="$valeur" ;;
	--lang)
		case "$valeur" in fr | en) ;; *) usage "--lang : fr ou en attendu" ;; esac
		;;
	--format)
		case "$valeur" in text | json) FORMAT="$valeur" ;; *) usage "--format : text ou json attendu" ;; esac
		;;
	--print-config) imprimer_config=true ;;
	-q | --quiet) export ACMECHANIC_VERBOSITE=0 ACMECHANIC_TABLEAU=non ACMECHANIC_PROPOSER=non ;;
	-v | --verbose) export ACMECHANIC_VERBOSITE=2 ACMECHANIC_TABLEAU=non ;;
	--no-color) export NO_COLOR=1 ;;
	# -n : la liste des etapes prevues, rien n'est execute.
	-n | --dry-run) args+=(--liste) ;;
	*) args+=("$option") ;;
	esac
done
((${#args[@]} <= 1)) || usage "$(tf "une seule de ces options a la fois : %s" "${args[*]}")"
set -- "${args[@]}"
# Chemin relatif rendu absolu : les services changent de dossier de travail.
if [[ -n "${ACMECHANIC_CONFIG:-}" && "$ACMECHANIC_CONFIG" != /* ]]; then
	export ACMECHANIC_CONFIG="$PWD/$ACMECHANIC_CONFIG"
fi

afficher_aide() {
	local texte
	texte="$(<"$ACMECHANIC_HOME/locale/aide.$I18N_LANGUE.txt")"
	printf '%s\n' "${texte//@VERSION@/$ACMECHANIC_VERSION}"
}

case "${1:-}" in
--version) echo "acmechanic ${ACMECHANIC_VERSION}"; exit 0 ;;
--aide | --help | -h) afficher_aide; exit 0 ;;
--themes)
	# Apercu de chaque theme dans la langue choisie (reglages lus).
	brut="${ACMECHANIC_THEME:-}" # avant tout tirage au sort
	# shellcheck source=config.sh
	source "${ACMECHANIC_HOME}/config.sh"
	actif="${ACMECHANIC_THEME:-acme}"
	# Avec « hasard », config.sh vient de tirer un theme : on montre le reglage.
	if _i18n_hasard "$brut" || _i18n_hasard "$CONFIG_THEME_BRUT"; then
		actif=hasard
	fi
	while read -r theme; do
		ACMECHANIC_THEME="$theme" i18n_charger
		coul="${THEME_TITRE:-$'\033[95m'}" echantillon=""
		for c in "${THEME_ARC[@]}"; do echantillon+="$c█"; done
		printf '%s %s%-10s\033[0m %s\033[0m %s\n  %12s%s  ·  %s\n' \
			"$([ "$theme" = "$actif" ] && echo '*' || echo ' ')" "$coul" "$theme" \
			"${echantillon:-$'\033[95m█\033[96m█\033[93m█\033[92m█\033[94m█\033[91m█'}" \
			"${MSG[sous_titre]}" "" "${MSG[bruit_maj]}" "${MSG[fin_ok]}"
	done < <(i18n_themes)
	echo
	printf '%s hasard     %s\n' "$([ "$actif" = hasard ] && echo '*' || echo ' ')" "$(tf "un theme tire au sort a chaque passage")"
	echo
	dire "ACMECHANIC_THEME=<theme|hasard> dans acmechanic.conf (langue : %s ; ACMECHANIC_LANG=hasard possible)" "$(i18n_langue)"
	exit 0
	;;
esac

SERVICE_NAME="acmechanic"
# Le watchdog de common.sh tue le script au-dela de SEUIL_FIGE (1 h par
# defaut, calibre pour UN service). Acmechanic enchaine services (jusqu'a
# DELAI_SERVICE = 3000 s) puis systeme (jusqu'a 600+1800+600 s) : 1 h
# pouvait le tuer en plein `nala upgrade`. 2 h 30 couvre le pire cas.
SEUIL_FIGE="${SEUIL_FIGE:-9000}"
# shellcheck source=lib/common.sh
source "${ACMECHANIC_HOME}/lib/common.sh"
# shellcheck source=config.sh
source "${ACMECHANIC_HOME}/config.sh"
if declare -F surveiller_au_moins >/dev/null; then
	surveiller_au_moins $((DELAI_SERVICE + DELAI_SYSTEME + 1800))
fi
# shellcheck source=lib/tableau.sh
source "${ACMECHANIC_HOME}/lib/tableau.sh"

if $imprimer_config; then
	config_afficher
	exit 0
fi

# Dossiers et delais : voir config.sh (SERVICES_DIR, ORDRE_DIR,
# ACMECHANIC_MODULES_DIRS, DELAI_SERVICE, DELAI_SYSTEME, EXCLUS).
DOSSIER_ORDRE="$ORDRE_DIR"

# ---------------------------------------------------------------------
# decouvrir_services
#
# Construit la liste ordonnee des scripts de service a executer.
# Ecrit le resultat dans le tableau SERVICES_TROUVES sous la forme
# "origine|nom|chemin".
#
# CRITERE DE RECONNAISSANCE
# Un script est reconnu comme service de maintenance s'il utilise la
# bibliotheque commune (lib/common.sh). C'est la signature du cadre :
# tout script ecrit sur ce modele est detecte automatiquement, et les
# autres scripts presents sur la machine (outils, interfaces
# interactives, anciens utilitaires) sont ignores sans risque.
#
# Deux sources :
#   1. les liens de ordre.d/ (ordre impose par leur prefixe)
#   2. tout script <dossier>/<meme-nom>.sh sous SERVICES_DIR (ou un
#      dossier de ACMECHANIC_MODULES_DIRS) utilisant lib/common.sh et non deja pris
#      en compte (chemins compares resolus)
# ---------------------------------------------------------------------
decouvrir_services() {
	SERVICES_TROUVES=()
	SERVICES_ECARTES=()
	local deja_vus=()

	est_exclu() {
		local nom="$1" e
		for e in "${EXCLUS[@]}"; do
			[ "$nom" = "$e" ] && return 0
		done
		return 1
	}

	deja_pris() {
		local chemin="$1" d
		for d in "${deja_vus[@]}"; do
			[ "$d" = "$chemin" ] && return 0
		done
		return 1
	}

	# Un script de maintenance source la bibliotheque commune.
	utilise_la_bibliotheque() {
		grep -qE '(source|\.)[[:space:]].*lib/(common|service)\.sh' "$1" 2>/dev/null
	}

	# --- 1. Ordre impose par les liens numerotes ---
	if [ -d "$DOSSIER_ORDRE" ]; then
		local lien nom cible
		for lien in "$DOSSIER_ORDRE"/*.sh; do
			[ -e "$lien" ] || continue
			cible="$(readlink -f "$lien")"
			nom="$(basename "$lien" .sh)"
			# On retire le prefixe numerique du nom affiche.
			nom="${nom#[0-9][0-9]-}"
			if [ ! -f "$cible" ]; then
				SERVICES_TROUVES+=("lien|$nom|MANQUANT:$cible")
				continue
			fi
			SERVICES_TROUVES+=("lien|$nom|$cible")
			deja_vus+=("$cible")
		done
	fi

	# --- 2. Decouverte automatique ---
	local candidats=() script nom reel
	while IFS= read -r script; do
		[ -n "$script" ] && candidats+=("$script")
	done < <(
		for racine in "$SERVICES_DIR" "${_MODULES_DIRS[@]}"; do
			[ -d "$racine" ] || continue
			find -L "$racine" -mindepth 2 -maxdepth 2 -name '*.sh' -type f 2>/dev/null
		done | sort -u
	)

	for script in "${candidats[@]}"; do
		nom="$(basename "$script" .sh)"
		# Le script doit porter le nom de son dossier.
		[ "$(basename "$(dirname "$script")")" = "$nom" ] || continue
		est_exclu "$nom" && continue
		# Chemin resolu, comme celui des liens numerotes : un service de la
		# bibliotheque active par lien et place dans l'ordre, ou un script
		# atteint par deux dossiers de decouverte, ne compte qu'une fois.
		reel="$(readlink -f "$script")"
		deja_pris "$reel" && continue
		# Les bibliotheques ne sont pas des services.
		[ "$(basename "$(dirname "$script")")" = "lib" ] && continue

		if utilise_la_bibliotheque "$script"; then
			SERVICES_TROUVES+=("auto|$nom|$script")
			deja_vus+=("$reel")
		else
			# Signale sans executer : c'est peut-etre un service en
			# cours d'ecriture, ou un simple outil sans rapport.
			SERVICES_ECARTES+=("$nom|$script")
		fi
	done
}

faire_services=true
faire_systeme=true

case "${1:-}" in
--services) faire_systeme=false ;;
--systeme) faire_services=false ;;
--liste)
	titre_ecran "ETAPES PREVUES PAR ACMECHANIC"
	decouvrir_services
	dire "1. Services detectes :"
	if [ ${#SERVICES_TROUVES[@]} -eq 0 ]; then
		dire "     (aucun)"
	else
		for entree in "${SERVICES_TROUVES[@]}"; do
			IFS='|' read -r origine nom chemin <<<"$entree"
			if [ "$origine" = "lien" ]; then
				marque="$(tf "ordre impose")"
			else
				marque="$(tf "detecte automatiquement")"
			fi
			printf '     %-14s %-26s %s\n' "$nom" "$marque" "$chemin"
		done
	fi
	echo
	if [ ${#SERVICES_ECARTES[@]} -gt 0 ]; then
		dire "Scripts ecartes (ils n'utilisent pas lib/common.sh, donc ce ne"
		dire "sont pas des scripts de maintenance) :"
		for entree in "${SERVICES_ECARTES[@]}"; do
			IFS='|' read -r nom chemin <<<"$entree"
			printf '     %-14s %s\n' "$nom" "$chemin"
		done
		echo
	fi
	dire "2. Systeme : %s" "$(command -v nala >/dev/null && echo 'Nala' || echo 'APT')"
	echo
	dire "Pour qu'un nouveau service soit detecte automatiquement :"
	dire "  - le placer dans %s/<nom>/<nom>.sh" "$SERVICES_DIR"
	dire "    ou lier un service de la bibliotheque :"
	dire "    ln -s %s/bibliotheque/<nom> %s/<nom>" "$ACMECHANIC_HOME" "$SERVICES_DIR"
	dire "  - y ecrire :  source \"\${ACMECHANIC_HOME}/lib/service.sh\""
	dire "  - le rendre executable :  chmod +x"
	dire "Pour imposer sa position dans l'ordre d'execution :"
	[ -d "$DOSSIER_ORDRE" ] || dire "  mkdir -p %s" "$DOSSIER_ORDRE"
	dire "  ln -s %s/<nom>/<nom>.sh %s/NN-<nom>.sh" "$SERVICES_DIR" "$DOSSIER_ORDRE"
	echo
	dire "Journal : %s" "$LOG_FILE"
	exit 0
	;;
--actions)
	# Points d'attention du dernier passage (lance par cron, par exemple).
	if [ -s "$LOG_DIR/attention" ]; then
		rapport_attention "$LOG_DIR/attention"
		proposer_actions "$LOG_DIR/attention"
	else
		t aucune_action; echo
	fi
	exit 0
	;;
"") ;;
*)
	err "Option inconnue : %s" "$1"
	dire "Options : acmechanic --help" >&2
	exit "$SORTIE_USAGE"
	;;
esac

# Ecran vide en toute premiere action (affichage fixe) : rien de la
# session precedente ne reste au-dessus ni dans le defilement.
if [ -t 1 ] && [ "$FORMAT" = text ] && [ "${ACMECHANIC_TABLEAU:-oui}" = oui ]; then
	printf '\033[H\033[2J\033[3J'
fi

# --format json : la sortie standard ne porte que l'objet JSON final (fd 4) ;
# tout le reste va sur la sortie d'erreur.
if [ "$FORMAT" = json ]; then
	if ! verifier_commandes jq; then
		err "--format json demande jq."
		exit "$SORTIE_DEPENDANCE"
	fi
	exec 4>&1 1>&2
	ACMECHANIC_TABLEAU=non ACMECHANIC_PROPOSER=non
fi

prendre_verrou acmechanic

titre "MISE A JOUR GLOBALE (ACMECHANIC)"
log "Journal de cette execution : %s" "$LOG_FILE"
# Avertissements de lecture de la configuration (emis avant l'effacement de l'ecran).
for _m in "${CONFIG_AVERTISSEMENTS[@]}"; do warn "$_m"; done

# --- Fichiers d'echange avec les scripts de service ---
# Versions (avant -> apres) et compteurs partages (INCHANGE / IGNORE /
# statut par service). Supprimes automatiquement a la sortie
# (fichier_temp, lib/common.sh) : ils s'accumulaient dans /tmp.
#
# Ils sont transmis aux FILS uniquement (env, au lancement), jamais
# exportes dans le shell de Acmechanic : sinon les ignorer_etape de Acmechanic
# lui-meme etaient ecrits dans le fichier PUIS relus au bilan, donc
# comptes deux fois.
fichier_temp FICHIER_VERSIONS "${TMPDIR:-/tmp}/acmechanic-versions-XXXXXX"
fichier_temp FICHIER_COMPTEURS "${TMPDIR:-/tmp}/acmechanic-compteurs-XXXXXX"
# Points d'attention (point_attention) : ceux des services ET d'Acmechanic.
fichier_temp FICHIER_ATTENTION "${TMPDIR:-/tmp}/acmechanic-attention-XXXXXX"
ACMECHANIC_ATTENTION_FICHIER="$FICHIER_ATTENTION"
# rapport_versions (lib/common.sh) lit ACMECHANIC_VERSIONS_FICHIER : variable
# locale a Acmechanic, non exportee.
ACMECHANIC_VERSIONS_FICHIER="$FICHIER_VERSIONS"

# Sortie detaillee de chaque service (tableaux, sorties de docker,
# flatpak, nala...). En parallele, ces sorties s'entremelaient a
# l'ecran ; elles vont desormais dans un fichier par service, et seules
# les lignes de progression (prefixees [service]) s'affichent en direct.
DOSSIER_SORTIES="$LOG_DIR/services"
mkdir -p "$DOSSIER_SORTIES"

# --- Verification prealable de sudo ---
# Les mises a jour systeme en ont besoin. Sans sudo utilisable sans mot
# de passe, ces etapes bloqueraient : on les annonce comme ignorees.
if sudo_disponible; then
	SUDO_OK=true
	log "sudo est utilisable sans mot de passe : mises a jour systeme possibles."
else
	SUDO_OK=false
	warn "sudo demande un mot de passe : les mises a jour systeme seront ignorees."
	warn "Lancez d'abord : sudo -v"
fi

# --- Rafraichissement des depots ANTICIPE ---
# `nala update` ne fait que telecharger les listes de paquets : aucun
# conflit possible avec la maintenance des services. On le lance donc
# des maintenant, en arriere-plan, pendant les services
# (une dizaine de secondes gagnees). La MISE A JOUR des paquets, elle, reste apres les
# services : elle peut redemarrer dockerd.
# Etat de chaque ligne de l'affichage fixe (voir lib/tableau.sh).
# Remis a zero a chaque run.
DOSSIER_ETAT="$LOG_DIR/etat"
mkdir -p "$DOSSIER_ETAT"
rm -f "$DOSSIER_ETAT"/* "$DOSSIER_ETAT"/.dessine

# Gestionnaire de paquets : nala s'il est la, sinon APT. Le
# rafraichissement anticipe vaut pour les deux.
GESTIONNAIRE=""
if command -v nala >/dev/null 2>&1; then
	GESTIONNAIRE=nala
elif command -v apt-get >/dev/null 2>&1; then
	GESTIONNAIRE=apt-get
fi

# Sortie du rafraichissement anticipe : visible a l'ecran dans la case
# « systeme » tant qu'elle attend les services (lib/tableau.sh lit
# <case>.anticipe), puis versee au journal par attendre_rafraichissement.
FICHIER_ANTICIPE="$DOSSIER_SORTIES/systeme.anticipe"
rm -f "$DOSSIER_SORTIES"/*.anticipe
PID_RAFRAICHISSEMENT=""
if [ "$faire_systeme" = true ] && [ "$SUDO_OK" = true ] && [ -n "$GESTIONNAIRE" ]; then
	fichier_temp FICHIER_RAFRAICHISSEMENT "${TMPDIR:-/tmp}/acmechanic-depots-XXXXXX"
	(
		printf '\x1fETAPE\x1f%s\n' "$(t anticipe_debut "$GESTIONNAIRE update")"
		timeout 600 sudo -n env DEBIAN_FRONTEND=noninteractive "$GESTIONNAIRE" update 2>&1
		code_maj=$?
		if [ "$code_maj" -eq 0 ]; then
			printf '\x1fOK\x1f%s\n' "$(t anticipe_ok)"
		else
			printf '\x1fERREUR\x1f%s\n' "$(t anticipe_echec "$code_maj")"
		fi
		# Code ecrit en DERNIER : la section systeme l'attend.
		echo "CODE=$code_maj" >"$FICHIER_RAFRAICHISSEMENT"
	) </dev/null >"$FICHIER_ANTICIPE" 9>&- 4>&- &
	PID_RAFRAICHISSEMENT=$!
fi

# sans_marqueurs : rend lisible une sortie de service ou de tache
# anticipee. Les marqueurs \x1fETAPE\x1f de l'affichage fixe (lib/common.sh,
# _log_raw) y deviennent « ETAPE : », au lieu de rester colles au texte.
sans_marqueurs() {
	LC_ALL=C sed -E $'s/^\x1f([A-Z]+)\x1f/\\1 : /; s/\x1f//g'
}

# fin_de_sortie <service> : les 20 dernieres lignes de sa sortie, a
# l'ecran ET au journal : le fichier <service>.sortie est ecrase au
# passage suivant, le journal garde la trace d'un echec.
# Plus haut, les seules lignes ERREUR : l'etape en echec peut etre loin
# de la fin, les etapes suivantes ayant tourne. « [...] » marque un saut.
# Au journal, sans sequences de terminal (sans_sequences).
fin_de_sortie() {
	local extrait
	# tr : un octet nul ferait protester bash a la substitution. 2>/dev/null
	# avant <, pour taire aussi un fichier absent.
	extrait="$(tr -d '\0' 2>/dev/null <"$DOSSIER_SORTIES/$1.sortie" |
		LC_ALL=C awk -v m=$'\x1fERREUR\x1f' '{ l[NR] = $0 } END {
			for (i = 1; i <= NR; i++)
				if (i > NR - 20 || index(l[i], m) == 1) {
					if (i > der + 1) print "[...]"
					print l[i]
					der = i
				}
		}' | sans_marqueurs | sed 's/^/    /')"
	[ -n "$extrait" ] || return 0
	printf '%s\n' "$extrait"
	printf '%s\n' "$extrait" | sans_sequences >>"$LOG_FILE"
}

# sans_sequences : retire ce qui n'a de sens que sur un terminal.
# Sequences CSI (couleurs, curseur ; forme ECMA-48 : parametres 0-?,
# intermediaires espace-/, octet final @-~), OSC (titre, liens), choix
# du jeu de caracteres (ESC ( B, emis par tput sgr0). Un retour chariot
# de fin de ligne (CRLF) disparait ; ailleurs (barre de progression), il
# devient une espace. LC_ALL=C : les plages sont des plages d'octets ;
# sous une locale comme fr_FR.UTF-8, sed les refuse (« fin d'intervalle
# invalide »). Les octets UTF-8 (>= 0x80) sont hors de ces plages.
sans_sequences() {
	LC_ALL=C sed -E \
		-e $'s/\x1b\\[[0-?]*[ -\\/]*[@-~]//g' \
		-e $'s/\x1b\\][^\x07\x1b]*(\x07|\x1b\\\\)//g' \
		-e $'s/\x1b[()][0-9A-Za-z]//g' \
		-e $'s/\r$//' \
		-e $'s/\r/ /g'
}

# attendre_rafraichissement : attend la fin du rafraichissement anticipe
# et renvoie son code (appele via run_etape, donc dans un sous-shell :
# on ne peut pas `wait` sur le PID, on lit le code dans le fichier).
attendre_rafraichissement() {
	while ! grep -q '^CODE=' "$FICHIER_RAFRAICHISSEMENT" 2>/dev/null; do
		sleep 1
	done
	sans_marqueurs <"$FICHIER_ANTICIPE" >>"$LOG_FILE"
	return "$(sed -n 's/^CODE=//p' "$FICHIER_RAFRAICHISSEMENT" | tail -1)"
}

# =====================================================================
# Affichage fixe
# =====================================================================
# Une ligne par service (+ une pour le systeme), redessinee en place au
# lieu d'empiler les journaux (lib/tableau.sh). Pendant ce temps, la
# sortie de Acmechanic lui-meme et celle de nala vont dans des fichiers de
# $DOSSIER_SORTIES ; les ATTENTION / ERREUR sont reprises au bilan.
# Sortie non-terminal (cron, pipe) ou ACMECHANIC_TABLEAU=non : affichage
# ligne a ligne comme avant.
LIGNES_TABLEAU=()
if [ "$faire_services" = true ]; then
	decouvrir_services
	for entree in "${SERVICES_TROUVES[@]}"; do
		IFS='|' read -r _ nom _ <<<"$entree"
		LIGNES_TABLEAU+=("$nom")
	done
fi
# Du plus rapide au plus lent (durees reelles du run precedent) ; le
# systeme passe toujours en dernier : il attend la fin des services.
FICHIER_DUREES="$LOG_DIR/durees"
if [ ${#LIGNES_TABLEAU[@]} -gt 1 ]; then
	mapfile -t LIGNES_TABLEAU < <(tableau_ordonner "$FICHIER_DUREES" "${LIGNES_TABLEAU[@]}")
fi
[ "$faire_systeme" = true ] && LIGNES_TABLEAU+=(systeme)

TABLEAU=non
SERVICES_EN_ECHEC=()
if [ ${#LIGNES_TABLEAU[@]} -gt 0 ] && tableau_possible "${#LIGNES_TABLEAU[@]}"; then
	TABLEAU=oui
	# Ecran nettoye (sans effacer l'historique de defilement) : le
	# tableau part du haut de la fenetre et peut en occuper toute la
	# hauteur. Le titre et les INFO de depart restent dans le journal.
	printf '\033[H\033[J'
	tableau_demarrer "$DOSSIER_ETAT" "$DOSSIER_SORTIES" "${LIGNES_TABLEAU[@]}"
	exec 5>&1 6>&2 >"$DOSSIER_SORTIES/acmechanic.sortie" 2>&1
	ACMECHANIC_ETAT_FICHIER="$DOSSIER_ETAT/acmechanic"
fi

# recolter_termines : recolte TOUS les services termines a cet instant
# (statut, duree, compteurs). Appelee pendant les lancements ET ensuite
# toutes les 0,5 s : un service fini tot n'attend plus la fin des
# lancements pour etre affiche termine. Un service termine
# n'existe plus (bash l'a deja recolte) : `wait <pid>` rend son code.
NB_SVC_OK=0 NB_SVC_ECHEC=0 NB_SVC_TIMEOUT=0
recolter_termines() {
	local svc_pid svc_code nom svc_duree svc_statut
	for svc_pid in "${!SVC_NOM[@]}"; do
		kill -0 "$svc_pid" 2>/dev/null && continue
		if wait "$svc_pid"; then
			svc_code=0
		else
			svc_code=$?
		fi
		nom="${SVC_NOM[$svc_pid]}"
		unset 'SVC_NOM[$svc_pid]'
		svc_duree=$((SECONDS - SVC_DEBUT[$svc_pid]))
		svc_restants=$((svc_restants - 1))

		if [ "$svc_code" -eq 124 ] || [ "$svc_code" -eq 137 ]; then
			err "%s -- delai de %ss depasse, etape abandonnee" "$nom" "${DELAI_SERVICE}"
			svc_statut="TIMEOUT"
			NB_SVC_TIMEOUT=$((NB_SVC_TIMEOUT + 1))
		else
			svc_statut="$(grep "^SERVICE_$nom=" "$FICHIER_COMPTEURS" 2>/dev/null | cut -d= -f2 | head -1)"
			if [ -z "$svc_statut" ]; then
				if [ "$svc_code" -eq 0 ]; then
					svc_statut="OK"
				else
					svc_statut="ECHEC"
				fi
			fi
			if [ "$svc_code" -eq 0 ]; then
				ok "%s -- %s en %ss" "$nom" "$(t "statut_${svc_statut,,}")" "${svc_duree}"
			else
				err "%s -- echec (code %s) apres %ss" "$nom" "$svc_code" "${svc_duree}"
			fi
		fi
		# En cas d'echec, on montre la fin de la sortie detaillee :
		# c'est la qu'est l'explication.
		# Avec l'affichage fixe, elle est montree apres le tableau.
		echo "$svc_statut|${svc_duree}s" >"$DOSSIER_ETAT/$nom.fin"
		if [ "$svc_code" -ne 0 ]; then
			if [ "$TABLEAU" = oui ]; then
				SERVICES_EN_ECHEC+=("$nom")
			else
				warn "Fin de la sortie de %s (%s/%s.sortie) :" "$nom" "$DOSSIER_SORTIES" "$nom"
				fin_de_sortie "$nom"
			fi
		fi

		_enregistrer "$nom" "$svc_statut" "${svc_duree}s"
		# Comptabilite identique a run_etape : une etape « reussie »
		# = sous-script sorti en 0 (INCHANGE/IGNORE sont totalises
		# separement, plus bas, depuis le fichier de compteurs).
		if [ "$svc_code" -eq 0 ]; then
			NB_OK=$((NB_OK + 1))
			NB_SVC_OK=$((NB_SVC_OK + 1))
		else
			NB_ECHEC=$((NB_ECHEC + 1))
			NB_SVC_ECHEC=$((NB_SVC_ECHEC + 1))
		fi
	done
}

# =====================================================================
# 1. Services
# =====================================================================
if [ "$faire_services" = true ]; then
	titre_ecran "1. Services"

	if [ ${#SERVICES_TROUVES[@]} -eq 0 ]; then
		ignorer_etape "Services" "$(tf "aucun script de service detecte")"
	else
		log "%s service(s) detecte(s), lancement en parallele." "${#SERVICES_TROUVES[@]}"
		log "Sortie detaillee de chaque service : %s/<service>.sortie" "$DOSSIER_SORTIES"
		# --- Lancement en parallele ---
		# Chaque service est independant : verrou propre (prendre_verrou),
		# projet compose propre, et ecritures compteurs/versions rendues
		# atomiques par flock (voir _sous_verrou dans lib/common.sh).
		# Le mur total passe donc de la SOMME des durees au MAXIMUM des
		# durees.
		#
		# On n'utilise pas run_etape ici : lance en arriere-plan, il
		# compterait dans un sous-shell et ses compteurs seraient perdus.
		# La minuterie est donc deleguee a `timeout` et la comptabilite
		# est refaite a la recolte, a l'identique de run_etape.
		declare -A SVC_NOM=() SVC_DEBUT=()
		svc_restants=0
		# Detection du cgroup faite UNE fois ici, dans le shell parent
		# (en arriere-plan, sous_ressources la referait a chaque service).
		preparer_ressources
		# Prechauffage du cache du registre (date + digest de chaque
		# tag), en serie : les services le liront au lieu de bombarder
		# ensemble l'API Docker Hub, qui ralentit alors.
		prechauffage_debut=$SECONDS
		mapfile -t IMAGES_CONNUES < <(images_des_projets)
		prechauffer_registre "${IMAGES_CONNUES[@]}"
		log "Cache du registre prechauffe : %s image(s) en %ss" "${#IMAGES_CONNUES[@]}" "$((SECONDS - prechauffage_debut))"
		for entree in "${SERVICES_TROUVES[@]}"; do
			IFS='|' read -r origine nom chemin <<<"$entree"

			if [[ "$chemin" == MANQUANT:* ]]; then
				ignorer_etape "$nom" "$(tf "cible du lien introuvable : %s" "${chemin#MANQUANT:}")"
				echo "IGNORE|-" >"$DOSSIER_ETAT/$nom.fin"
				continue
			fi
			if [ ! -x "$chemin" ]; then
				ignorer_etape "$nom" "$(tf "script non executable (chmod +x %s)" "$chemin")"
				echo "IGNORE|-" >"$DOSSIER_ETAT/$nom.fin"
				continue
			fi

			[ "$origine" = "auto" ] && log "Service detecte automatiquement : %s" "$nom"
			step "%s : lancement" "$nom"
			# </dev/null : aucune saisie possible. 9>&- : le verrou de
			# Acmechanic (fd 9) n'est pas herite par le fils (meme convention
			# que run_etape).
			# sous_ressources : chaque service tourne dans un cgroup
			# borne (CPU/RAM/IO) et en priorite basse. Avec une dizaine de services
			# en parallele sur une petite machine, c'est ce qui
			# garantit que la maintenance ne fige jamais le bureau.
			# Ordre important : sous_ressources est une FONCTION bash,
			# `timeout` (binaire externe) ne saurait pas l'executer.
			# C'est donc le scope qui englobe timeout, qui englobe le
			# script : la minuterie tue le script a l'interieur du cgroup.
			echo "$EPOCHSECONDS" >"$DOSSIER_ETAT/$nom.debut"
			etat_service=""
			[ "$TABLEAU" = oui ] && etat_service="$DOSSIER_ETAT/$nom"
			sous_ressources env "${CONFIG_LISTES_ENV[@]}" \
				ACMECHANIC_ETAT_FICHIER="$etat_service" \
				RAPPORT_COMPACT="$([ "$TABLEAU" = oui ] && echo oui)" \
				ACMECHANIC_VERSIONS_FICHIER="$FICHIER_VERSIONS" \
				ACMECHANIC_COMPTEURS_FICHIER="$FICHIER_COMPTEURS" \
				ACMECHANIC_ATTENTION_FICHIER="$FICHIER_ATTENTION" \
				ACMECHANIC_PARALLELE=1 \
				DELAI_SERVICE="$DELAI_SERVICE" \
				timeout "$DELAI_SERVICE" bash "$chemin" \
				</dev/null >"$DOSSIER_SORTIES/$nom.sortie" 2>&1 9>&- 4>&- &
			SVC_NOM[$!]="$nom"
			SVC_DEBUT[$!]="$SECONDS"
			svc_restants=$((svc_restants + 1))
			# Petit decalage entre lancements : sans lui, les services
			# interrogent l'API du registre dans la meme seconde et
			# celle-ci ralentit (reponses > 15 s = garde-fou declenche =
			# pull inutile).
			sleep 1
			recolter_termines
		done

		# --- Recolte ---
		# Scrutation toutes les 0,5 s plutot que `wait -n` :
		# bloque dans `wait -n`, Acmechanic ne traiterait un Ctrl+C qu'a la fin
		# du service suivant. Ici le trap passe en
		# moins d'une demi-seconde. Un service termine n'existe plus
		# (bash l'a deja recolte) : `wait <pid>` rend alors son code.
		# Le statut REEL (MAJ / INCHANGE / ECHEC) est lu dans le fichier
		# de compteurs, ecrit par le sous-script.
		while [ "$svc_restants" -gt 0 ]; do
			recolter_termines
			[ "$svc_restants" -gt 0 ] && sleep 0.5
		done
	fi
fi

# =====================================================================
# 2. Systeme
# =====================================================================
if [ "$faire_systeme" = true ]; then
	echo "$EPOCHSECONDS" >"$DOSSIER_ETAT/systeme.debut"
	debut_systeme=$SECONDS
	echecs_avant_systeme=$NB_ECHEC
	if [ "$TABLEAU" = oui ]; then
		# Sortie de nala (tableaux, telechargements) vers son fichier ;
		# les etapes s'affichent sur la ligne « systeme ».
		exec >"$DOSSIER_SORTIES/systeme.sortie" 2>&1
		ACMECHANIC_ETAT_FICHIER="$DOSSIER_ETAT/systeme"
	fi
	titre_ecran "2. Mise a jour du systeme"

	if [ "$SUDO_OK" != true ]; then
		ignorer_etape "Mise a jour du systeme" "$(tf "sudo indisponible sans mot de passe")"
	elif [ -n "$GESTIONNAIRE" ]; then
		# DEBIAN_FRONTEND=noninteractive : aucune question posee pendant
		# l'installation, indispensable sans surveillance. Il ne couvre
		# que debconf : la question de dpkg sur un fichier de
		# configuration modifie sur la machine demande ses propres
		# options, sans quoi la mise a jour echoue faute de reponse.
		# --force-confdef : choix par defaut de dpkg quand il en a un ;
		# --force-confold : sinon, le fichier de la machine est garde et
		# celui du paquet est pose a cote, en .dpkg-dist.
		options_dpkg=(-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
		nom_gest="Nala"
		[ "$GESTIONNAIRE" = apt-get ] && nom_gest="APT"
		if [ -n "$PID_RAFRAICHISSEMENT" ]; then
			run_etape "$(tf "%s : rafraichissement des depots (anticipe)" "$nom_gest")" 600 \
				attendre_rafraichissement
		else
			run_etape "$(tf "%s : rafraichissement des depots" "$nom_gest")" 600 \
				sudo -n env DEBIAN_FRONTEND=noninteractive "$GESTIONNAIRE" update
		fi
		if [ "$GESTIONNAIRE" = nala ]; then
			run_etape "Nala : mise a jour des paquets" "$DELAI_SYSTEME" \
				sudo -n env DEBIAN_FRONTEND=noninteractive nala upgrade -y "${options_dpkg[@]}"
			run_etape "Nala : suppression des paquets inutiles" 600 \
				sudo -n env DEBIAN_FRONTEND=noninteractive nala autoremove -y
		else
			run_etape "APT : mise a jour des paquets" "$DELAI_SYSTEME" \
				sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -y "${options_dpkg[@]}" full-upgrade
			run_etape "APT : suppression des paquets inutiles" 600 \
				sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -y autoremove
		fi
	else
		ignorer_etape "Mise a jour du systeme" "$(tf "ni Nala ni APT trouve")"
	fi

	# Signale un redemarrage necessaire, sans jamais le declencher.
	if [ -f /var/run/reboot-required ]; then
		paquets="$(tr '\n' ' ' </var/run/reboot-required.pkgs 2>/dev/null)"
		point_attention "$(t att_redemarrage "${paquets:-?}")" "sudo reboot" \
			"$(t att_redemarrage_pourquoi)" "$(t att_redemarrage_attendu)"
	fi
	if [ "$NB_ECHEC" -gt "$echecs_avant_systeme" ]; then
		statut_systeme=ECHEC
	elif [ "$SUDO_OK" != true ]; then
		statut_systeme=IGNORE
	else
		statut_systeme=OK
	fi
	echo "$statut_systeme|$((SECONDS - debut_systeme))s" >"$DOSSIER_ETAT/systeme.fin"
fi

# ---------------------------------------------------------------------
# auto_mise_a_jour : Acmechanic se met a jour lui-meme, EN FIN de run
# (jamais pendant : les services en cours liraient un melange de deux
# versions de lib/). Avance rapide seulement, arbre propre seulement ;
# la nouvelle version sert au prochain lancement. Ce qui n'est pas
# applique devient un point d'attention.
# ACMECHANIC_AUTO_MAJ : oui (defaut) | signaler | non
# ---------------------------------------------------------------------
auto_mise_a_jour() {
	local mode="${ACMECHANIC_AUTO_MAJ:-oui}" d="$ACMECHANIC_HOME" n avant raison=""
	[ "$mode" = non ] && return 0
	git -C "$d" rev-parse -q --verify '@{u}' >/dev/null 2>&1 || return 0
	if ! timeout 60 git -C "$d" fetch -q 2>/dev/null; then
		warn "Acmechanic : depot distant injoignable, auto-mise a jour sautee."
		return 0
	fi
	n="$(git -C "$d" rev-list --count 'HEAD..@{u}' 2>/dev/null || echo 0)"
	[ "$n" -eq 0 ] && return 0
	avant="$(git -C "$d" rev-parse --short HEAD)"
	if [ "$mode" != oui ]; then
		raison="$(t raison_signaler)"
	elif [ -n "$(git -C "$d" status --porcelain --untracked-files=no)" ]; then
		raison="$(t raison_modifs)"
	elif git -C "$d" merge -q --ff-only '@{u}' 2>/dev/null; then
		ok "Acmechanic mis a jour (%s -> %s, %s commit(s)) : actif au prochain lancement." "$avant" "$(git -C "$d" rev-parse --short HEAD)" "$n"
		enregistrer_version acmechanic "$avant" "$(git -C "$d" rev-parse --short HEAD)"
		return 0
	else
		raison="$(t raison_divergent)"
	fi
	point_attention "$(t att_auto_maj "$n" "$raison")" "git -C $(printf '%q' "$d") pull --ff-only" \
		"$(t att_auto_maj_pourquoi)" "$(t att_auto_maj_attendu)"
}

# conserver_et_proposer : garde les points d'attention du passage
# (acmechanic --actions), puis propose de lancer leurs commandes.
conserver_et_proposer() {
	if [ -s "$FICHIER_ATTENTION" ]; then
		cp "$FICHIER_ATTENTION" "$LOG_DIR/attention"
		proposer_actions "$FICHIER_ATTENTION"
		[ -t 1 ] && { echo; printf ' %s%s%s\n' "$_T_TERNE" "$(t action_plus_tard)" "$_T_RAZ"; }
	else
		rm -f "$LOG_DIR/attention"
	fi
	return 0
}

# Fin de l'affichage fixe : dernier dessin, retour a l'ecran normal.
if [ "$TABLEAU" = oui ]; then
	tableau_arreter
	exec 1>&5 2>&6 5>&- 6>&-
	ACMECHANIC_ETAT_FICHIER=""
	RAPPORT_COMPACT=oui
fi
# Durees reelles de ce run : ordre des cadres au prochain lancement.
TABLEAU_DOSSIER="$DOSSIER_ETAT" tableau_memoriser_durees "$FICHIER_DUREES"

auto_mise_a_jour

# =====================================================================
# Bilan
# =====================================================================
# Totaux des sous-scripts (ils ecrivent dans le fichier de compteurs,
# qu'Acmechanic seul ne voit pas : il ne lit que leur code de retour).
compteur() { grep "^$1=" "$FICHIER_COMPTEURS" 2>/dev/null | cut -d= -f2 | head -1; }
c_inch="$(compteur INCHANGE)" c_ign="$(compteur IGNORE)"
c_ok="$(compteur ETAPES_OK)" c_ech="$(compteur ETAPES_ECHEC)"
NB_INCHANGE=$((NB_INCHANGE + ${c_inch:-0}))
NB_IGNORE=$((NB_IGNORE + ${c_ign:-0}))
# Etapes de tous les services + etapes systeme d'Acmechanic lui-meme ;
# un service coupe par son delai compte pour une etape en echec.
ETAPES_OK=$((${c_ok:-0} + NB_OK - NB_SVC_OK))
ETAPES_ECHEC=$((${c_ech:-0} + NB_ECHEC - NB_SVC_ECHEC + NB_SVC_TIMEOUT))

# journal_disque : occupation du disque et des sauvegardes, au journal (et a
# l'ecran avec -v) : les sauvegardes s'accumulent.
journal_disque() {
	local libre occupe
	read -r libre occupe < <(df -h "$HOME" | awk 'NR==2 {print $4, $5}')
	log "Espace disque : %s" "$(t disque "${libre:-?}" "${occupe:-?}")"
	log "Sauvegardes : %s dans %s" "$(du -sh "$BACKUP_ROOT" 2>/dev/null | cut -f1)" "$BACKUP_ROOT"
}

# bilan_json <code> : un objet JSON sur une ligne ; cles et statuts en
# anglais, stables (README, « Sortie JSON »).
bilan_json() {
	# jq echappe tout ; -R : les lignes sont des textes, pas du JSON.
	jq -cn --arg version "$ACMECHANIC_VERSION" --argjson exit "$1" --arg log "$LOG_FILE" \
		--argjson ok "$ETAPES_OK" --argjson failed "$ETAPES_ECHEC" \
		--argjson skipped "$NB_IGNORE" --argjson unchanged "$NB_INCHANGE" \
		--rawfile resultats <(((${#RESULTATS[@]})) && printf '%s\n' "${RESULTATS[@]}") \
		--rawfile attention "$FICHIER_ATTENTION" '
		{OK: "ok", MAJ: "updated", INCHANGE: "unchanged", IGNORE: "skipped",
		 INFO: "info", ECHEC: "failed", TIMEOUT: "timeout"} as $statuts |
		def lignes: split("\n") | map(select(. != ""));
		{version: $version, exit: $exit,
		 steps: {ok: $ok, failed: $failed, skipped: $skipped, unchanged: $unchanged},
		 results: [$resultats | lignes[] | split("|") |
			{name: .[0], status: ($statuts[.[1]] // .[1]), info: (.[2:] | join("|"))}],
		 attention: [$attention | lignes[] | split("\u001f") |
			{service: .[0], message: .[1], command: .[2]}],
		 log: $log}' >&4
}

rapport_final "Bilan de la mise a jour globale"
code=$?

if [ "$TABLEAU" = oui ]; then
	# Points d'attention, erreurs, fin de sortie des services en echec.
	rapport_attention "$FICHIER_ATTENTION"
	erreurs="$(tableau_erreurs)"
	if [ -n "$erreurs" ]; then
		echo
		printf ' %s%s %s%s\n' "$_T_GRAS$_T_ROUGE" "${_ICONE_STATUT[ERREUR]}" "${MSG[titre_erreurs]}" "$_T_RAZ"
		printf '%s\n' "$erreurs"
	fi
	for nom in "${SERVICES_EN_ECHEC[@]}"; do
		echo
		warn "Fin de la sortie de %s (%s/%s.sortie) :" "$nom" "$DOSSIER_SORTIES" "$nom"
		fin_de_sortie "$nom"
	done
	tableau_bilan "$ETAPES_OK" "$NB_IGNORE" "$ETAPES_ECHEC"
	printf ' %s%s %s%s\n' "$_T_TERNE" "${_ICONE_STATUT[DOSSIER]}" "$(t sorties "$DOSSIER_SORTIES/")" "$_T_RAZ"
	printf ' %s%s %s%s\n' "$_T_TERNE" "${_ICONE_STATUT[DOSSIER]}" "$(t journal "$LOG_FILE")" "$_T_RAZ"
	tableau_versions "$FICHIER_VERSIONS"
	tableau_fin "$NB_ECHEC"
	conserver_et_proposer
	journal_disque
	exit "$code"
fi
if [ "${ACMECHANIC_VERBOSITE:-1}" -ge 1 ]; then rapport_versions; fi
rapport_attention "$FICHIER_ATTENTION"
conserver_et_proposer
if [ "$code" -ne 0 ] && [ "${ACMECHANIC_VERBOSITE:-1}" -ge 1 ]; then
	dire "  Pour restaurer un service a partir d'une sauvegarde : %s/restore.sh" "$ACMECHANIC_HOME"
fi
journal_disque
if [ "$FORMAT" = json ]; then bilan_json "$code"; fi

exit "$code"
