#!/usr/bin/env bash
# depots-git.sh - Mise a jour de vos scripts et outils installes par git.
#
# Pour chaque depot de DEPOTS_GIT : recherche des nouveautes (git fetch),
# puis avance rapide (--ff-only) si l'arbre de travail est propre. Des
# modifications locales ou un historique divergent ne sont JAMAIS
# ecrases : le script le signale et passe au suivant. L'avance rapide est
# aussi reportee tant qu'une unite systemd declaree pour ce depot tourne
# (DEPOTS_GIT_UNITES) ; apres elle, les services declares sont redemarres
# (DEPOTS_GIT_RELANCER). Seule la branche par defaut de l'amont, extraite
# sous le meme nom, est avancee ; un verrou par clone (partage avec acmefrag)
# evite deux mises a jour en parallele.
#
# Acmechanic lui-meme n'est pas traite ici : il se met a jour seul, en fin
# de run (ACMECHANIC_AUTO_MAJ), pour ne pas modifier des scripts en cours
# d'execution.
#
# chezmoi (si present) : les nouveautes du depot source sont SIGNALEES,
# jamais appliquees (un `chezmoi update` peut ecraser des fichiers).
#
# Installation : ln -s "$PWD/bibliotheque/depots-git" services/depots-git
#
# SPDX-License-Identifier: GPL-3.0-or-later

set -uo pipefail

SERVICE_NAME="depots-git"
: "${ACMECHANIC_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../.." && pwd)}"
# shellcheck source=../../lib/service.sh
source "${ACMECHANIC_HOME}/lib/service.sh"

# acmechanic-cles: DEPOTS_APPLIQUER CHEZMOI_VERIFIER VERROU_DEPOT_ATTENTE
# acmechanic-listes: DEPOTS_GIT
# acmechanic-tables: DEPOTS_GIT_UNITES DEPOTS_GIT_RELANCER
# --- Reglages (surchargeables dans acmechanic.conf) ---------------------------------
# Depots a suivre, ex. DEPOTS_GIT=~/acmefrag ~/outils/mon-script
if [[ -z "${DEPOTS_GIT+x}" ]]; then DEPOTS_GIT=(); fi
# Attente maximale (s) du verrou d'un clone tenu par un autre service (ex.
# acmefrag, qui met a jour son propre clone) ; au-dela, depot ignore ce passage.
: "${VERROU_DEPOT_ATTENTE:=300}"
# Unites systemd --user qui executent le code d'un depot : tant que l'une
# tourne, l'avance rapide est reportee au passage suivant (le fetch a lieu).
# Declarer le .service qui execute le code, pas son .timer (toujours actif) ;
# un service permanent bloquerait l'avance a chaque passage.
# ex. DEPOTS_GIT_UNITES[~/outils/mon-script]=mon-script.service
if ! declare -p DEPOTS_GIT_UNITES >/dev/null 2>&1; then declare -A DEPOTS_GIT_UNITES=(); fi
# Services permanents qui executent le code d'un depot : redemarres
# (try-restart : jamais demarres s'ils sont arretes) apres une avance rapide,
# sinon ils garderaient l'ancien code en memoire.
# ex. DEPOTS_GIT_RELANCER[~/outils/mon-script]=mon-script-web.service
if ! declare -p DEPOTS_GIT_RELANCER >/dev/null 2>&1; then declare -A DEPOTS_GIT_RELANCER=(); fi
: "${DEPOTS_APPLIQUER:=oui}"       # non = signaler seulement
: "${CHEZMOI_VERIFIER:=oui}"       # non = ignorer chezmoi
# -------------------------------------------------------------------------------

titre "MISE A JOUR DES DEPOTS GIT"
verifier_commandes git || { err "git absent, arret."; exit "$SORTIE_DEPENDANCE"; }
# Sans -A, ${TABLEAU[chemin]} serait un calcul d'indice : aucune unite ne
# serait trouvee, et le code avancerait sous un processus en cours ou
# resterait ancien dans un service jamais redemarre.
for tableau in DEPOTS_GIT_UNITES DEPOTS_GIT_RELANCER; do
	if [[ "$(declare -p "$tableau")" != "declare -A"* ]]; then
		err "%s doit etre un tableau associatif (NOM[cle]=valeur dans acmechanic.conf), arret." "$tableau"
		exit "$SORTIE_USAGE"
	fi
done

# retard <depot> : nombre de commits de l'amont absents localement.
retard() { git -C "$1" rev-list --count 'HEAD..@{u}' 2>/dev/null || echo 0; }

# unites_du_depot <tableau> <depot> : unites declarees pour ce depot dans le
# tableau associatif nomme, separees par des espaces (toutes les cles qui le
# designent). Les cles se comparent apres readlink -f (« / » final, lien
# symbolique) ; maj_depot a deja verifie que le depot existe.
unites_du_depot() {
	local -n _unites_tab="$1"
	local cle cible
	cible="$(readlink -f "$2")"
	for cle in "${!_unites_tab[@]}"; do
		[ "$(readlink -f "$cle")" = "$cible" ] && printf '%s ' "${_unites_tab[$cle]}"
	done
}

# unite_en_cours <depot> : affiche « <unite> en cours (<etat>) » pour la
# premiere unite de DEPOTS_GIT_UNITES qui n'est ni inactive ni en echec ;
# code 1 si aucune. L'etat affiche fait foi, pas le code : `is-active` rend 3
# pour un service oneshot en cours (« activating »). Un etat illisible bloque
# aussi (on ne change pas un code peut-etre en execution).
unite_en_cours() {
	local unite etat unites
	read -ra unites <<<"$(unites_du_depot DEPOTS_GIT_UNITES "$1")"
	for unite in "${unites[@]}"; do
		etat="$(timeout 10 systemctl --user is-active -- "$unite" 2>/dev/null)"
		case "$etat" in
			inactive | failed) ;;
			"") dire "%s : etat illisible (systemctl --user injoignable ?)" "$unite"; return 0 ;;
			*) dire "%s en cours (%s)" "$unite" "$etat"; return 0 ;;
		esac
	done
	return 1
}

maj_depot() {
	local depot="$1" nom hors
	nom="$(basename "$depot")"
	if ! git -C "$depot" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
		ignorer_etape "$nom" "$(tf "pas un depot git : %s" "$depot")"
		return
	fi
	if [ "$(readlink -f "$depot")" = "$(readlink -f "$ACMECHANIC_HOME")" ]; then
		ignorer_etape "$nom" "$(tf "Acmechanic se met a jour lui-meme en fin de run")"
		return
	fi
	if ! git -C "$depot" rev-parse -q --verify '@{u}' >/dev/null 2>&1; then
		ignorer_etape "$nom" "$(tf "aucune branche amont suivie")"
		return
	fi
	hors="$(hors_branche_par_defaut "$depot")"
	case $? in
		0) ;;
		2) signaler_sans_branche_par_defaut "$nom" "$depot" "$hors"; return ;;
		*) ignorer_etape "$nom" "$hors"; return ;;
	esac
	verrou_depot "$depot"
	case $? in
		0) ;;
		1) ignorer_etape "$nom" "$(tf "depot en cours de mise a jour par un autre service (verrou tenu plus de %s s)" "${VERROU_DEPOT_ATTENTE}")"; return ;;
		*) ignorer_etape "$nom" "$(tf "verrou du depot impossible a prendre (dossier git non inscriptible, ou VERROU_DEPOT_ATTENTE non entier)")"; return ;;
	esac
	avancer_depot "$depot" "$nom"
	liberer_depot
}

# avancer_depot <depot> <nom> : fetch, puis avance rapide si possible, sous le
# verrou du clone (pris par maj_depot).
avancer_depot() {
	local depot="$1" nom="$2" n avant apres occupe unite relancer cmd
	etape "$(tf "%s : recherche de nouveautes" "$nom")" 90 git -C "$depot" fetch -q || return
	n="$(retard "$depot")"
	avant="$(git -C "$depot" rev-parse --short HEAD)"
	if [ "$n" -eq 0 ]; then
		inchanger_etape "$nom" "$(tf "a jour (%s)" "$avant")"
		enregistrer_version "$nom" "$avant" "$avant"
		return
	fi
	if [ "$DEPOTS_APPLIQUER" != oui ]; then
		printf -v cmd 'git -C %q pull --ff-only' "$depot"
		point_attention "$(tf "%s : %s commit(s) disponible(s), non appliques (DEPOTS_APPLIQUER=non)" "$nom" "$n")" \
			"$cmd" \
			"$(tf "le depot reste en retard sur sa branche suivie")" \
			"$(tf "avance rapide du depot ; refus sans rien toucher s'il a diverge ou si des modifications locales touchent les memes fichiers")"
		return
	fi
	if [ -n "$(git -C "$depot" status --porcelain --untracked-files=no)" ]; then
		printf -v cmd 'git -C %q status' "$depot"
		point_attention "$(tf "%s : %s commit(s) disponible(s), non appliques : modifications locales" "$nom" "$n")" \
			"$cmd" \
			"$(tf "la mise a jour automatique est bloquee par des modifications locales")" \
			"$(tf "affiche les fichiers modifies, sans rien changer ; a committer ou ecarter vous-meme")"
		return
	fi
	# Une unite peut demarrer entre ce controle et le merge : fenetre assumee
	# (quelques millisecondes, contre des minutes pour un passage).
	if occupe="$(unite_en_cours "$depot")"; then
		ignorer_etape "$nom" "$(tf "avance rapide reportee : %s, %s commit(s) en attente" "$occupe" "$n")"
		return
	fi
	if etape "$(tf "%s : avance rapide (%s commit(s))" "$nom" "$n")" 120 git -C "$depot" merge -q --ff-only '@{u}'; then
		apres="$(git -C "$depot" rev-parse --short HEAD)"
		NB_MAJ=$((NB_MAJ + 1))
		enregistrer_version "$nom" "$avant" "$apres"
		git -C "$depot" log --oneline "$avant..$apres" 2>/dev/null | head -10 | sed 's/^/    /'
		read -ra relancer <<<"$(unites_du_depot DEPOTS_GIT_RELANCER "$depot")"
		# 200 s : arret puis demarrage, chacun borne a 90 s par defaut par systemd.
		# Une unite aux delais plus longs est vue en echec au-dela, alors que
		# systemd poursuit le redemarrage. Un echec n'est pas retente : au
		# passage suivant, le depot est a jour.
		for unite in "${relancer[@]}"; do
			etape "$(tf "%s : redemarrage de %s" "$nom" "$unite")" 200 systemctl --user try-restart -- "$unite" ||
				point_attention "$(tf "%s : %s non redemarre apres l'avance rapide (%s -> %s)" "$nom" "$unite" "$avant" "$apres")" \
					"systemctl --user restart -- $unite" \
					"$(tf "le service est arrete ou tourne sur l'ancien code, et les passages suivants ne le relanceront pas (depot a jour)")" \
					"$(tf "redemarre le service sur le nouveau code ; s'il echoue encore : journalctl --user-unit %s, ou retour arriere par git -C %s reset --keep %s puis systemctl --user restart -- %s, en retirant le depot de DEPOTS_GIT le temps de corriger (sinon le passage suivant refait l'avance)" "$unite" "$depot" "$avant" "$unite")"
		done
	fi
}

verifier_chezmoi() {
	local source n cmd
	source="$(chezmoi source-path 2>/dev/null)" || return 0
	# source-path peut designer un sous-dossier (.chezmoiroot) : on remonte
	# a la racine du depot.
	source="$(git -C "$source" rev-parse --show-toplevel 2>/dev/null)" || return 0
	git -C "$source" rev-parse -q --verify '@{u}' >/dev/null 2>&1 || return 0
	etape "chezmoi : recherche de nouveautes" 90 git -C "$source" fetch -q || return
	n="$(retard "$source")"
	if [ "$n" -gt 0 ]; then
		# Jamais `chezmoi update` : il appliquerait tout, y compris par-dessus des
		# fichiers modifies a la main ou des changements de source d'une autre
		# session. On tire seulement ; appliquer reste un choix, par chemins.
		printf -v cmd 'git -C %q pull --ff-only' "$source"
		point_attention "$(tf "chezmoi : %s commit(s) en attente dans le depot source" "$n")" "$cmd" \
			"$(tf "les fichiers de la machine ne suivent pas les derniers commits de la source")" \
			"$(tf "tire le depot source sans rien appliquer ; ensuite chezmoi status, puis chezmoi apply des chemins voulus")"
	else
		inchanger_etape "chezmoi" "$(tf "depot source a jour")"
	fi
	if [ -n "$(chezmoi status 2>/dev/null)" ]; then
		point_attention "chezmoi : des fichiers different de la source" "chezmoi status" \
			"$(tf "la machine et la source divergent : un chezmoi apply alignerait ces fichiers sur la source (en demandant pour un fichier modifie a la main)")" \
			"$(tf "liste les fichiers en ecart, sans rien changer")"
	fi
}

if [ ${#DEPOTS_GIT[@]} -eq 0 ]; then
	ignorer_etape "Depots git" "$(tf "aucun depot declare (DEPOTS_GIT dans acmechanic.conf)")"
fi
# verifier_unites <tableau> : une cle sans depot (faute de frappe, « ~ » non
# developpe) ou une unite inconnue ne sert a rien, un .timer attendu bloque
# toujours : le dire plutot que de laisser croire a une protection.
verifier_unites() {
	local -n _verif_tab="$1"
	local cle chemin depot trouve unite liste effet
	case "$1" in
		DEPOTS_GIT_UNITES) effet="$(tf "l'avance rapide n'attend pas")" ;;
		*) effet="$(tf "une avance rapide ne redemarre pas")" ;;
	esac
	for cle in "${!_verif_tab[@]}"; do
		trouve=non chemin="$(readlink -f "$cle")"
		for depot in "${DEPOTS_GIT[@]}"; do
			[ -n "$chemin" ] && [ "$chemin" = "$(readlink -f "$depot")" ] && trouve=oui
		done
		[ "$trouve" = oui ] ||
			point_attention "$(tf "%s : %s ne correspond a aucun depot de DEPOTS_GIT, ses unites sont sans effet" "$1" "$cle")" "" \
				"$(tf "%s ses unites" "$effet")" "$(tf "corriger la cle dans acmechanic.conf (chemin ecrit comme dans DEPOTS_GIT)")"
		read -ra liste <<<"${_verif_tab[$cle]}"
		for unite in "${liste[@]}"; do
			case "$1:$unite" in
				DEPOTS_GIT_UNITES:*.timer) point_attention "$(tf "%s : %s est un timer, toujours actif" "$1" "$unite")" "" \
					"$(tf "l'avance rapide de %s sera reportee a chaque passage" "$cle")" "$(tf "declarer le .service qu'il declenche")" ;;
			esac
			[ "$(timeout 10 systemctl --user show -p LoadState --value -- "$unite" 2>/dev/null)" = not-found ] &&
				point_attention "$(tf "%s : unite %s inconnue de systemd --user" "$1" "$unite")" "" \
					"$(tf "%s cette unite" "$effet")" "$(tf "corriger le nom de l'unite dans acmechanic.conf")"
		done
	done
}
verifier_unites DEPOTS_GIT_UNITES
verifier_unites DEPOTS_GIT_RELANCER
for depot in "${DEPOTS_GIT[@]}"; do
	maj_depot "$depot"
done

if [ "$CHEZMOI_VERIFIER" = oui ] && command -v chezmoi >/dev/null 2>&1; then
	verifier_chezmoi
fi

bilan_service "Bilan des depots git"
exit $?
