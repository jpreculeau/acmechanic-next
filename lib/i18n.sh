# shellcheck shell=bash
################################################################################
# i18n.sh - Textes affiches par Acmechanic, dans la langue de l'utilisateur.
#
# Catalogues :
#   - locale/fr.sh et locale/en.sh : tableau MSG[cle]=texte (affichage du
#     tableau et du bilan ; fr.sh est la REFERENCE, la langue choisie ecrase
#     ses cles).
#   - locale/messages/en.sh : tableau TRAD[phrase francaise]=phrase anglaise,
#     pour le journal, les etapes et les erreurs. La phrase francaise du code
#     est la cle : une phrase sans traduction (module personnel) s'affiche
#     telle quelle. tf / trad la traduisent et remplissent ses %s.
# Langue : ACMECHANIC_LANG (option --lang, environnement ou acmechanic.conf),
# sinon LC_ALL, LC_MESSAGES, LANG : « en... » donne l'anglais, tout le reste
# (fr, C, POSIX, une autre langue, rien) le francais.
# tests/run_tests.sh verifie que les catalogues sont complets.
#
# Themes : locale/themes/<theme>/<langue>.sh remplacent seulement les
# textes « fun » (statuts, onomatopees, titres, fin). ACMECHANIC_THEME
# (acmechanic.conf) ; sans fichier pour la langue, la version anglaise du theme.
# ACMECHANIC_THEME=hasard / ACMECHANIC_LANG=hasard : tirage au sort a
# chaque passage.
#
# Les textes peuvent contenir des %s / %d (format printf) : t les remplit.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

[ -n "${_I18N_SH_LOADED:-}" ] && return 0
_I18N_SH_LOADED=1

declare -gA MSG=() TRAD=()
_I18N_DOSSIER="$(cd "$(dirname "${BASH_SOURCE[0]}")/../locale" && pwd)"

# i18n_langue : code de langue retenu (fr ou en).
i18n_langue() {
	local l="${ACMECHANIC_LANG:-${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}}"
	case "$l" in en*) echo en ;; *) echo fr ;; esac
}

# i18n_charger : (re)charge les catalogues. Appele au chargement, puis par
# config.sh une fois acmechanic.conf lu (ACMECHANIC_LANG peut y etre fixee).
# _i18n_tirer <variable> <commande> : range dans <variable> une ligne
# au hasard de la sortie de <commande>.
_i18n_tirer() {
	local -n _tirage="$1"
	local -a l
	mapfile -t l < <("$2")
	_tirage="${l[RANDOM % ${#l[@]}]}"
}

# i18n_langues : codes des langues disponibles, un par ligne.
i18n_langues() {
	local f
	for f in "$_I18N_DOSSIER"/*.sh; do basename "$f" .sh; done
}

# hasard (ou random, aleatoire) : langue et/ou theme tires au sort UNE fois
# par passage ; le tirage est exporte, donc identique pour tout le passage
# (rechargements, services lances par Acmechanic).
_i18n_hasard() {
	case "${1:-}" in hasard | random | aleatoire | aléatoire) return 0 ;; esac
	return 1
}

i18n_charger() {
	local l
	if _i18n_hasard "${ACMECHANIC_LANG:-}"; then
		_i18n_tirer ACMECHANIC_LANG i18n_langues
		export ACMECHANIC_LANG
	fi
	if _i18n_hasard "${ACMECHANIC_THEME:-}"; then
		_i18n_tirer ACMECHANIC_THEME i18n_themes
		export ACMECHANIC_THEME
	fi
	l="$(i18n_langue)"
	MSG=() TRAD=()
	# shellcheck source=../locale/fr.sh
	source "$_I18N_DOSSIER/fr.sh"
	if [ "$l" != fr ]; then
		# shellcheck source=/dev/null
		source "$_I18N_DOSSIER/$l.sh"
		# shellcheck source=/dev/null
		source "$_I18N_DOSSIER/messages/$l.sh"
	fi
	I18N_LANGUE="$l"
	# Theme (facultatif) par-dessus la langue ; son style (couleurs, icone)
	# est lu par lib/tableau.sh.
	local th="${ACMECHANIC_THEME:-}" d
	I18N_THEME="" THEME_ICONE="" THEME_TITRE=""
	THEME_ARC=()
	case "$th" in "" | acme | *[!A-Za-z0-9_-]*) return 0 ;; esac   # un nom, jamais un chemin
	d="$_I18N_DOSSIER/themes/$th"
	if [ -r "$d/$l.sh" ]; then
		# shellcheck source=/dev/null
		source "$d/$l.sh"
	elif [ -r "$d/en.sh" ]; then
		# shellcheck source=/dev/null
		source "$d/en.sh"
	else
		return 0
	fi
	# shellcheck source=/dev/null
	[ -r "$d/style.sh" ] && source "$d/style.sh"
	I18N_THEME="$th"
}

# i18n_themes : noms des themes disponibles, un par ligne.
i18n_themes() {
	local d
	echo acme
	for d in "$_I18N_DOSSIER"/themes/*/; do
		[ -d "$d" ] && basename "$d"
	done
}

# t <cle> [valeurs...] : texte traduit, rempli par printf. Une cle
# inconnue s'affiche telle quelle (visible, jamais bloquant).
t() {
	local f="${MSG[$1]:-$1}"
	shift
	# shellcheck disable=SC2059 # le format vient du catalogue (fichier du depot)
	printf -- "$f" "$@"
}

# tv <variable> <cle> [valeurs...] : comme t, sans sous-shell (boucle
# d'affichage).
tv() {
	local -n _tv_dest="$1"
	local f="${MSG[$2]:-$2}"
	shift 2
	# shellcheck disable=SC2059
	printf -v _tv_dest -- "$f" "$@"
}

# trad <variable> <phrase francaise> [valeurs...] : phrase traduite, rangee
# dans <variable> sans sous-shell. Sans valeur, la phrase est rendue telle
# quelle (un « % » y est permis) ; avec, c'est un format printf.
trad() {
	local __f="${2:-}"
	if [ -n "$__f" ]; then __f="${TRAD[$__f]:-$__f}"; fi
	# shellcheck disable=SC2059 # le format vient du code ou du catalogue du depot
	if [ $# -gt 2 ]; then printf -v "$1" -- "$__f" "${@:3}"; else printf -v "$1" '%s' "$__f"; fi
}

# tf <phrase> [valeurs...] : comme trad, sur la sortie standard, sans saut de
# ligne ; dire : avec.
tf() {
	local __t
	trad __t "$@"
	printf '%s' "$__t"
}
dire() {
	local __t
	trad __t "$@"
	printf '%s\n' "$__t"
}

i18n_charger
