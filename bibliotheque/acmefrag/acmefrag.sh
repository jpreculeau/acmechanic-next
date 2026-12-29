#!/usr/bin/env bash
# acmefrag.sh - AcmeFrag (defragmenteur XFS/EXT4 de la famille ACME).
#
# Operations courtes, jamais de defragmentation ici : elle peut
# durer des heures et doit rester dans sa propre tache planifiee (la
# nuit, bridee par AcmeFrag lui-meme).
#   1. mise a jour d'AcmeFrag depuis son depot (avance rapide seulement, sur
#      la branche par defaut de l'amont, sous le verrou du clone partage avec
#      depots-git)
#   2. tests d'AcmeFrag (make test) apres une mise a jour
#   3. mesure SANS modification (--auto --dry-run) sur ACMEFRAG_CIBLE,
#      si elle est definie : rapport consultable dans ses journaux
#   4. sante du disque (--health) qui porte ACMEFRAG_SANTE_CIBLE : lecture
#      SMART seule, sans reveiller un disque en veille ; une degradation
#      devient un point d'attention (une fois : au passage qui la constate)
#
# https://github.com/jpreculeau/acmefrag-next
# Installation : ln -s "$PWD/bibliotheque/acmefrag" services/acmefrag
#
# SPDX-License-Identifier: GPL-3.0-or-later

set -uo pipefail

SERVICE_NAME="acmefrag"
: "${ACMECHANIC_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../.." && pwd)}"
# shellcheck source=../../lib/service.sh
source "${ACMECHANIC_HOME}/lib/service.sh"

# acmechanic-cles: ACMEFRAG_DOSSIER ACMEFRAG_CIBLE ACMEFRAG_SANTE_CIBLE
# acmechanic-entiers: ACMEFRAG_DELAI_MESURE ACMEFRAG_DELAI_SANTE
# --- Reglages (surchargeables dans acmechanic.conf) ---------------------------------
: "${ACMEFRAG_DOSSIER:=$HOME/acmefrag}"   # clone du depot AcmeFrag
: "${ACMEFRAG_CIBLE:=}"                   # dossier mesure (vide = pas de mesure)
: "${ACMEFRAG_DELAI_MESURE:=1500}"        # s ; un gros disque est long a scanner
: "${ACMEFRAG_SANTE_CIBLE=$ACMEFRAG_CIBLE}" # dossier dont le disque est surveille (vide = rien)
: "${ACMEFRAG_DELAI_SANTE:=120}"          # s ; une lecture SMART prend quelques secondes
# -------------------------------------------------------------------------------

# AcmeFrag se relance par sudo s'il n'est pas root : sans droit sans mot de
# passe, il attendrait une saisie jusqu'au delai de l'etape.
root_ou_sudo() { [ "$(id -u)" -eq 0 ] || sudo_disponible; }
RAISON_SANS_SUDO="$(tf "sudo demande un mot de passe (AcmeFrag travaille en root)")"
# Code 8 : en root, il refuse son code, sa configuration ou ses
# rapports s'ils sont modifiables par un autre compte. Un probleme a corriger,
# jamais un refus attendu comme le code 10 (SSD, FS racine).
RAISON_NON_SURE="$(tf "installation d'AcmeFrag non sure (fichiers ou rapports modifiables par un autre compte, voir sa documentation)")"

titre "ACMEFRAG"
AF="$ACMEFRAG_DOSSIER/AcmeFrag.sh"

if [ ! -x "$AF" ]; then
	ignorer_etape "AcmeFrag" "$(tf "introuvable dans %s (git clone https://github.com/jpreculeau/acmefrag-next)" "$ACMEFRAG_DOSSIER")"
	bilan_service "Bilan AcmeFrag"
	exit $?
fi

# --- 1. Mise a jour --------------------------------------------------------------
avant="$(version_commande "$AF" --version)"
MIS_A_JOUR=non
# mettre_a_jour : fetch puis avance rapide du clone, sous son verrou (depots-git
# peut viser le meme clone en parallele).
mettre_a_jour() {
	etape "AcmeFrag : recherche de nouveautes" 90 git -C "$ACMEFRAG_DOSSIER" fetch -q || return
	n="$(git -C "$ACMEFRAG_DOSSIER" rev-list --count 'HEAD..@{u}')"
	if [ "$n" -eq 0 ]; then
		inchanger_etape "AcmeFrag" "$(tf "a jour (%s)" "$avant")"
	elif [ -n "$(git -C "$ACMEFRAG_DOSSIER" status --porcelain --untracked-files=no)" ]; then
		printf -v cmd 'git -C %q status' "$ACMEFRAG_DOSSIER"
		point_attention "$(tf "AcmeFrag : %s commit(s) disponible(s), non appliques : modifications locales" "$n")" \
			"$cmd" \
			"$(tf "la mise a jour automatique est bloquee par des modifications locales")" \
			"$(tf "affiche les fichiers modifies, sans rien changer ; a committer ou ecarter vous-meme")"
	elif etape "$(tf "AcmeFrag : mise a jour (%s commit(s))" "$n")" 120 \
		git -C "$ACMEFRAG_DOSSIER" merge -q --ff-only '@{u}'; then
		MIS_A_JOUR=oui
		NB_MAJ=$((NB_MAJ + 1))
	fi
}
if ! git -C "$ACMEFRAG_DOSSIER" rev-parse -q --verify '@{u}' >/dev/null 2>&1; then
	ignorer_etape "AcmeFrag : mise a jour" "$(tf "pas un clone git suivant une branche amont")"
else
	hors="$(hors_branche_par_defaut "$ACMEFRAG_DOSSIER")"
	case $? in
		0)
			verrou_depot "$ACMEFRAG_DOSSIER"
			case $? in
				0) mettre_a_jour; liberer_depot ;;
				1) ignorer_etape "AcmeFrag : mise a jour" "$(tf "depot en cours de mise a jour par un autre service (verrou tenu plus de %s s)" "${VERROU_DEPOT_ATTENTE:-300}")" ;;
				*) ignorer_etape "AcmeFrag : mise a jour" "$(tf "verrou du depot impossible a prendre (dossier git non inscriptible, ou VERROU_DEPOT_ATTENTE non entier)")" ;;
			esac
			;;
		2) signaler_sans_branche_par_defaut "AcmeFrag" "$ACMEFRAG_DOSSIER" "$hors" ;;
		*) ignorer_etape "AcmeFrag : mise a jour" "$hors" ;;
	esac
fi
enregistrer_version "acmefrag" "$avant" "$(version_commande "$AF" --version)"

# Codes de sortie et bilan JSON lus ci-dessous : ceux d'AcmeFrag 5.
majeure="$(LC_ALL=C grep -oE '[0-9]+' <<<"$(version_commande "$AF" --version)" | head -n 1)"
if [ "${majeure:-0}" -lt 5 ]; then
	ignorer_etape "AcmeFrag : mesure et sante du disque" "$(tf "AcmeFrag 5.0 ou plus requis")"
	bilan_service "Bilan AcmeFrag"
	exit $?
fi

# --- 2. Tests apres mise a jour --------------------------------------------------
if [ "$MIS_A_JOUR" = oui ] && [ -f "$ACMEFRAG_DOSSIER/Makefile" ] && command -v make >/dev/null 2>&1; then
	run_etape "AcmeFrag : tests" 300 make -C "$ACMEFRAG_DOSSIER" -s test
fi

# --- 3. Mesure sans modification -------------------------------------------------
if [ -z "$ACMEFRAG_CIBLE" ]; then
	# Choix de configuration, pas un incident : simple mention au journal.
	log "AcmeFrag : mesure desactivee (ACMEFRAG_CIBLE non definie)."
elif [ ! -d "$ACMEFRAG_CIBLE" ]; then
	ignorer_etape "AcmeFrag : mesure" "$(tf "dossier absent : %s (disque debranche ?)" "$ACMEFRAG_CIBLE")"
elif ! root_ou_sudo; then
	ignorer_etape "AcmeFrag : mesure" "$RAISON_SANS_SUDO"
else
	# Codes AcmeFrag : 10 = refus de securite (SSD, FS racine...), 4 = deja
	# en cours (la defragmentation planifiee tourne) : pas des echecs.
	step "AcmeFrag : mesure de %s (simulation)" "$ACMEFRAG_CIBLE"
	timeout "$ACMEFRAG_DELAI_MESURE" "$AF" "$ACMEFRAG_CIBLE" --auto --dry-run </dev/null
	case $? in
	0) ok "AcmeFrag : mesure terminee (rapport dans les journaux d'AcmeFrag)." ;;
	10) ignorer_etape "AcmeFrag : mesure" "$(tf "refus de securite d'AcmeFrag (SSD, FS racine...)")" ;;
	4) ignorer_etape "AcmeFrag : mesure" "$(tf "AcmeFrag deja en cours")" ;;
	3) err "AcmeFrag : mesure impossible : outil absent (voir son message)"; NB_ECHEC=$((NB_ECHEC + 1)) ;;
	8) err "AcmeFrag : mesure refusee : %s" "$RAISON_NON_SURE"; NB_ECHEC=$((NB_ECHEC + 1)) ;;
	124) err "AcmeFrag : mesure trop longue (> %ss)" "${ACMEFRAG_DELAI_MESURE}"; NB_ECHEC=$((NB_ECHEC + 1)) ;;
	*) err "AcmeFrag : mesure en echec"; NB_ECHEC=$((NB_ECHEC + 1)) ;;
	esac
fi

# --- 4. Sante du disque -----------------------------------------------------------
# Apres la mesure : celle-ci reveille le disque ; --health, qui ne reveille
# pas un disque en veille, aboutit alors au lieu d'etre ignore.
# Codes de --health : 0 pas de nouvelle degradation, 12 alerte, 13 mesure
# impossible (SMART indisponible, disque en veille), 8 installation non sure.
# Les valeurs viennent du bilan JSON, jamais d'une phrase ; sortie d'un autre
# processus : caracteres de controle retires (le fichier d'attention est
# separe par \x1f), longueur bornee.
resume_sante() {
	command -v jq >/dev/null 2>&1 || return 0
	local -a v=()
	mapfile -t v < <(jq -r '.attributes | (.overall_assessment, .reallocated_sectors, .pending_sectors,
		.offline_uncorrectable, .temperature_celsius) | (. // "?") | tostring | gsub("[[:cntrl:]]"; "")' <<<"$1" 2>/dev/null)
	[ "${#v[@]}" -eq 5 ] || return 0
	tf "bilan %s, secteurs realloues %s, en attente %s, illisibles %s, temperature %s C" "${v[@]}" | cut -c1-300
}
if [ -z "$ACMEFRAG_SANTE_CIBLE" ]; then
	log "AcmeFrag : sante du disque non surveillee (ACMEFRAG_SANTE_CIBLE vide)."
elif [ ! -d "$ACMEFRAG_SANTE_CIBLE" ]; then
	ignorer_etape "AcmeFrag : sante du disque" "$(tf "dossier absent : %s (disque debranche ?)" "$ACMEFRAG_SANTE_CIBLE")"
elif ! root_ou_sudo; then
	ignorer_etape "AcmeFrag : sante du disque" "$RAISON_SANS_SUDO"
else
	step "AcmeFrag : sante du disque de %s" "$ACMEFRAG_SANTE_CIBLE"
	# Sortie standard : le JSON seul ; messages d'AcmeFrag : sortie d'erreur.
	sortie="$(timeout "$ACMEFRAG_DELAI_SANTE" "$AF" "$ACMEFRAG_SANTE_CIBLE" --health --format json </dev/null)"
	code=$?
	bilan="$(resume_sante "$sortie")"
	case $code in
	0)
		# Bilan autre que PASSED : deja mauvais (FAILED connu, signale a son
		# apparition) ou inconnu (pont sans statut SMART) : mention au
		# journal, jamais un OK.
		# Le verdict est lu dans le JSON : la phrase, elle, est traduite.
		case $(jq -r '.attributes.overall_assessment' <<<"$sortie" 2>/dev/null) in
		PASSED) ok "AcmeFrag : sante du disque : %s" "$bilan" ;;
		*) log "AcmeFrag : sante du disque : %s" "${bilan:-pas de nouvelle degradation}" ;;
		esac ;;
	12) point_attention "$(tf "AcmeFrag : sante du disque degradee%s" "${bilan:+ : $bilan}")" \
		"$(printf '%q %q --health' "$AF" "$ACMEFRAG_SANTE_CIBLE")" \
		"$(tf "le disque se degrade : ses donnees sont en danger tant qu'elles n'ont pas d'autre copie")" \
		"$(tf "relit SMART sans rien ecrire sur le disque surveille et affiche les valeurs du jour ; l'evolution complete est dans l'historique sante des rapports d'AcmeFrag. Ensuite : sauvegarder, puis remplacer le disque")" ;;
	13) ignorer_etape "AcmeFrag : sante du disque" "$(tf "mesure impossible (disque en veille, SMART indisponible...)")" ;;
	8) err "AcmeFrag : sante du disque refusee : %s" "$RAISON_NON_SURE"; NB_ECHEC=$((NB_ECHEC + 1)) ;;
	124) err "AcmeFrag : sante du disque trop longue (> %ss)" "${ACMEFRAG_DELAI_SANTE}"; NB_ECHEC=$((NB_ECHEC + 1)) ;;
	*) err "AcmeFrag : sante du disque en echec (code %s)" "$code"; NB_ECHEC=$((NB_ECHEC + 1)) ;;
	esac
fi

bilan_service "Bilan AcmeFrag"
exit $?
