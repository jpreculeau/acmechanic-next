#!/usr/bin/env bash
# veille-depots.sh - Signale ce qui change dans des depots git que vous
# suivez sans les installer : une specification, un protocole, un projet
# dont le votre depend. Ne modifie rien, n'installe rien, n'execute rien de
# ce qui est lu.
#
# Pour chaque depot de VEILLE_DEPOTS : les empreintes git des chemins suivis
# sont comparees a celles du passage precedent.
#   - premier passage (ou chemin, ou adresse, nouveau dans les reglages) :
#     la reference est enregistree, sans alerte ;
#   - changement : un point d'attention, une seule fois ;
#   - depot injoignable : etape en echec, « non verifie », reference gardee.
#
# Seul l'index du dernier commit est lu (clone nu, un commit, sans contenu
# de fichier : « --filter=blob:none »), dans un dossier temporaire efface
# ensuite. Une requete ou deux par depot, sans compte ni identifiant.
#
# Installation : ln -s "$PWD/bibliotheque/veille-depots" services/veille-depots
#
# SPDX-License-Identifier: GPL-3.0-or-later

set -uo pipefail

SERVICE_NAME="veille-depots"
: "${ACMECHANIC_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../.." && pwd)}"
# shellcheck source=../../lib/service.sh
source "${ACMECHANIC_HOME}/lib/service.sh"

# acmechanic-cles: VEILLE_DEPOTS_ETAT VEILLE_DEPOTS_DELAI
# acmechanic-listes: VEILLE_DEPOTS
# --- Reglages (surchargeables dans acmechanic.conf) ---------------------------------
# « nom|adresse https[|chemin:chemin...] » ; sans chemin, le depot entier.
# ex. VEILLE_DEPOTS=api|https://exemple.org/projet/api|docs:openapi.yaml
if [[ -z "${VEILLE_DEPOTS+x}" ]]; then VEILLE_DEPOTS=(); fi
# Ce qui a ete vu au dernier passage : un fichier par depot.
: "${VEILLE_DEPOTS_ETAT:=${XDG_STATE_HOME:-$HOME/.local/state}/acmechanic/veille-depots}"
: "${VEILLE_DEPOTS_DELAI:=60}"        # delai par depot (s, de 1 a 600)
# -------------------------------------------------------------------------------

titre "VEILLE DES DEPOTS SUIVIS"

# refuser <depot> <raison> : echec. L'adresse n'est pas citee : elle peut
# contenir un mot de passe.
refuser() {
	err "VEILLE_DEPOTS : %s : %s" "$1" "$2"
	NB_ECHEC=$((NB_ECHEC + 1))
}

nom_valide() {
	local LC_ALL=C
	[[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,29}$ ]]
}

# adresse_valide <v> : https, sans identifiant (« @ ») ni parametre.
adresse_valide() {
	local LC_ALL=C
	[[ "$1" =~ ^https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?/[A-Za-z0-9._~/-]+$ ]]
}

# chemin_valide <v> : « . » (depot entier), ou chemin depuis la racine du
# depot, sans « / » final ni partie vide, « . » ou « .. ».
chemin_valide() {
	[[ -n "$1" && "$1" != [-/]* && "$1" != */ && "$1" != *[[:cntrl:]]* ]] &&
		[[ "$1" = . || ! "/$1/" =~ /\.{0,2}/ ]]
}

# relever <adresse> <releve> <chemin...> : ecrit une ligne
# « <empreinte> <chemin> » par chemin (« absent » s'il n'y est pas).
# Tourne dans le sous-shell de l'etape ; le depot lu n'est jamais extrait.
relever() {
	local adresse="$1" releve="$2" clone chemin empreinte lecture=""
	shift 2
	clone="$(mktemp -d "${TMPDIR:-/tmp}/veille-depots-XXXXXX")" || return 1
	# Le delai de l'etape l'interrompt aussi : rien ne reste derriere lui.
	# shellcheck disable=SC2064
	trap "rm -rf -- '$clone'" EXIT
	trap 'kill -- "-$lecture" 2>/dev/null; exit 143' TERM
	# Un depot demesure, ou qui se deplie demesurement, est abandonne.
	ulimit -f 204800 -v 524288   # Kio : taille d'un fichier, memoire
	# Ni reglage, ni identifiant du compte : HOME ailleurs (~/.netrc est lu
	# par curl), aucun programme de saisie. Pas de telechargement differe :
	# ce que le serveur n'a pas envoye fait echouer la lecture.
	export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0 \
		GIT_ASKPASS="" GIT_NO_LAZY_FETCH=1 HOME="$clone"
	# Ce que git affiche peut venir du serveur : jamais repris.
	exec 2>/dev/null
	# setsid : git lit le reseau par des enfants, a interrompre avec lui.
	setsid git -c protocol.allow=never -c protocol.https.allow=always -c credential.helper= -c pack.threads=1 \
		clone -q --bare --depth 1 --filter=blob:none -- "$adresse" "$clone/depot" >/dev/null &
	lecture=$!
	wait "$lecture" || return 1
	# Un depot vide se clone sans erreur, mais HEAD ne s'y lit pas : echec.
	for chemin in "$@"; do
		if [ "$chemin" = . ]; then
			empreinte="$(git -C "$clone/depot" rev-parse 'HEAD^{tree}')" || return 1
		else
			# Rend 0 sans rien afficher si le chemin n'existe pas : un echec
			# de lecture n'est pas pris pour une absence.
			empreinte="$(git -C "$clone/depot" ls-tree HEAD -- "$chemin")" || return 1
			read -r _ _ empreinte _ <<<"$empreinte"
		fi
		printf '%s %s\n' "${empreinte:-absent}" "$chemin" || return 1
	done >"$releve"
}

# comparer <nom> <adresse> <releve> : signale ce qui differe de la reference,
# puis enregistre le releve a sa place.
comparer() {
	local nom="$1" adresse="$2" releve="$3" etat="$VEILLE_DEPOTS_ETAT/$1" ecrit="$VEILLE_DEPOTS_ETAT/.$1.tmp"
	local empreinte chemin quoi liste="" absents="" connue=""
	local -A avant=()
	if [ -f "$etat" ]; then
		{
			IFS= read -r connue
			while read -r empreinte chemin; do
				[ -n "$chemin" ] && avant[$chemin]="$empreinte"
			done
		} <"$etat"
		[ "$connue" = "$adresse" ] || avant=()
	fi
	while read -r empreinte chemin; do
		if [ -z "${avant[$chemin]:-}" ]; then
			[ "$empreinte" != absent ] || absents+="${absents:+, }$chemin"
			continue
		fi
		[ "${avant[$chemin]}" != "$empreinte" ] || continue
		quoi="$(tf "modifie")"
		[ "${avant[$chemin]}" != absent ] || quoi="$(tf "apparu")"
		[ "$empreinte" != absent ] || quoi="$(tf "disparu")"
		[ "$chemin" != . ] || chemin="$(tf "depot entier")"
		liste+="${liste:+, }$quoi : $chemin"
	done <"$releve"

	# La reference d'abord : signaler sans pouvoir la garder repeterait
	# l'alerte a chaque passage.
	if ! { (umask 077 && mkdir -p "$VEILLE_DEPOTS_ETAT" && { printf '%s\n' "$adresse"; cat "$releve"; } >"$ecrit") &&
		mv -f "$ecrit" "$etat"; } 2>/dev/null; then
		err "%s : etat impossible a ecrire dans %s" "$nom" "$VEILLE_DEPOTS_ETAT"
		NB_ECHEC=$((NB_ECHEC + 1))
		return
	fi
	[ -z "$absents" ] || point_attention "$(tf "%s : absent du depot : %s" "$nom" "$absents")" "" \
		"$(tf "rien n'est suivi a cet endroit : %s" "$adresse")" \
		"$(tf "verifier ce chemin dans VEILLE_DEPOTS")"
	if [ -n "$liste" ]; then
		point_attention "$nom : $liste" "" \
			"$(tf "le projet suivi a change : %s" "$adresse")" \
			"$(tf "rien n'est modifie ici ; a vous de voir si ce changement vous concerne")"
	elif [ ${#avant[@]} -eq 0 ]; then
		log "%s : reference enregistree" "$nom"
	else
		log "%s : aucun changement" "$nom"
	fi
}

if ! [[ "$VEILLE_DEPOTS_DELAI" =~ ^([1-9][0-9]?|[1-5][0-9][0-9]|600)$ ]]; then
	err "reglage invalide : VEILLE_DEPOTS_DELAI (attendu : entier de 1 a 600)"
	NB_ECHEC=$((NB_ECHEC + 1))
elif [ ${#VEILLE_DEPOTS[@]} -eq 0 ]; then
	ignorer_etape "Veille" "$(tf "aucun reglage (VEILLE_DEPOTS dans acmechanic.conf)")"
elif ! verifier_commandes git mktemp setsid; then
	NB_ECHEC=$((NB_ECHEC + 1))
else
	declare -A VUS=()
	RANG=0
	RELEVE=""
	fichier_temp RELEVE || exit 1
	for suivi in "${VEILLE_DEPOTS[@]}"; do
		RANG=$((RANG + 1))
		IFS='|' read -r nom adresse chemins <<<"$suivi"
		if ! nom_valide "$nom"; then
			refuser "$(tf "entree n° %s" "$RANG")" "$(tf "nom invalide (30 lettres, chiffres, . _ - au plus)")"
			continue
		elif [ -n "${VUS[$nom]:-}" ]; then
			refuser "$nom" "$(tf "nom deja employe")"
			continue
		fi
		VUS[$nom]=oui
		if ! adresse_valide "$adresse"; then
			refuser "$nom" "$(tf "adresse invalide (https://hote/chemin, sans identifiant)")"
			continue
		fi
		IFS=: read -ra CHEMINS <<<"${chemins:-.}"
		for chemin in "${CHEMINS[@]}"; do
			chemin_valide "$chemin" && continue
			refuser "$nom" "$(tf "chemin invalide (relatif a la racine du depot, separes par « : »)")"
			continue 2
		done
		: >"$RELEVE"
		if etape "$(tf "veille : %s" "$nom")" "$VEILLE_DEPOTS_DELAI" relever "$adresse" "$RELEVE" "${CHEMINS[@]}"; then
			comparer "$nom" "$adresse" "$RELEVE"
		else
			warn "%s : non verifie (depot injoignable, vide ou trop lent)" "$nom"
		fi
	done
fi

bilan_service "Bilan de la veille"
exit $?
