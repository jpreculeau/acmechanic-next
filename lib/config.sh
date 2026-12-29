# shellcheck shell=bash
################################################################################
# config.sh (lib) - Lecteur de configuration d'Acmechanic.
#
# Les fichiers de reglages sont des DONNEES au format CLE=valeur : lus ligne a
# ligne, JAMAIS sources ni evalues (sourcer un fichier de config executerait
# son contenu). Les valeurs sont rangees par `printf -v` / `read -a` dans des
# noms pris dans une liste blanche (config_declarer) : une cle inconnue est
# signalee, jamais appliquee.
#
#   CLE=valeur          scalaire
#   CLE=a b c           liste : valeurs sur UNE ligne, separees par des espaces
#                       (pas d'espace dans une valeur)
#   CLE[sous-cle]=val   table (tableau associatif)
# Un reglage declare « entier » n'accepte que des chiffres : Bash evalue
# (donc peut executer) un texte quelconque dans un calcul. Un module qui
# controle lui-meme sa valeur et s'arrete si elle est fausse la declare en cle.
# Une paire de guillemets autour de la valeur est retiree. Aucune expansion,
# sauf `~` au debut et $HOME / ${HOME}.
#
# Priorite, du plus faible au plus fort :
#   defauts (config.sh) < /etc/acmechanic/acmechanic.conf
#   < ${XDG_CONFIG_HOME:-~/.config}/acmechanic/acmechanic.conf
#   < variable d'environnement EXPORTEE du meme nom.
# ACMECHANIC_CONFIG (option --config) remplace les deux fichiers.
#
# Un module declare ses cles par des lignes de commentaire, lues sans etre
# executees :
#   # acmechanic-cles: NOM_A NOM_B_*     (« * » : motif de nom)
#   # acmechanic-entiers: NOM_E
#   # acmechanic-listes: NOM_C
#   # acmechanic-tables: NOM_D
# Ces lignes sont cherchees dans bibliotheque/, SERVICES_DIR et
# ACMECHANIC_MODULES_DIRS.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################

[ -n "${_LIB_CONFIG_SH_LOADED:-}" ] && return 0
_LIB_CONFIG_SH_LOADED=1

# Avertissements traduits (trad, tf).
# shellcheck source=i18n.sh
source "$(dirname "${BASH_SOURCE[0]}")/i18n.sh"

declare -gA CONFIG_TYPE=()     # cle -> scalaire | entier | liste | table
declare -gA CONFIG_MIN=()      # cle entiere -> plus petite valeur acceptee (0 sinon)
declare -gA CONFIG_ORIGINE=()  # cle -> fichier:ligne du dernier fichier qui l'a posee
CONFIG_MOTIFS=()               # « type:motif » pour les noms contenant « * »
CONFIG_AVERTISSEMENTS=()
_CONFIG_MARQUEURS_LUS=""
CONFIG_LISTES_ENV=()           # « CLE=texte » : listes recues de l'environnement, a retransmettre

# config_declarer <scalaire|entier|liste|table> <nom>... : cles acceptees dans un fichier.
config_declarer() {
	local type="$1" nom
	shift
	for nom in "$@"; do
		if [[ "$nom" == *'*'* ]]; then CONFIG_MOTIFS+=("$type:$nom"); else CONFIG_TYPE[$nom]="$type"; fi
	done
}

# Avertissement : a l'ecran (stderr) sauf si un processus parent l'a deja fait
# (ACMECHANIC_CONF_AVERTI), et en memoire pour que l'orchestrateur le reprenne
# au journal une fois l'ecran efface.
_config_avertir() {
	local texte
	trad texte "$@"
	CONFIG_AVERTISSEMENTS+=("$texte")
	[[ -n "${ACMECHANIC_CONF_AVERTI:-}" ]] || printf '! %s\n' "$texte" >&2
}

_config_arreter() {
	printf '✗ %s\n' "$(tf "$@")" >&2
	exit 2
}

# _config_attrs <variable> : ATTRS = attributs declare (a, A, x...) ; vide si absente.
_config_attrs() {
	local - n="$1"
	set +u
	ATTRS="${!n@a}"
}

# _config_est_table <variable> : tableau associatif, meme vide (${x@a} ne le dit
# pas avec toutes les versions de bash 5).
_config_est_table() { [[ "$(declare -p "$1" 2>/dev/null)" =~ ^declare\ -[a-zA-Z]*A ]]; }

# _config_entier <cle> <valeur> : REPLY = entier decimal ; code 1 s'il est refuse.
_config_entier() {
	[[ "$2" =~ ^[0-9]{1,9}$ ]] || return 1
	REPLY=$((10#$2))
	((REPLY >= ${CONFIG_MIN[$1]:-0}))
}

# _config_type <cle> : REPLY = type de la cle ; code 1 si elle est inconnue.
_config_type() {
	local m
	REPLY="${CONFIG_TYPE[$1]-}"
	[[ -z "$REPLY" ]] || return 0
	for m in "${CONFIG_MOTIFS[@]}"; do
		# shellcheck disable=SC2053  # motif voulu
		if [[ "$1" == ${m#*:} ]]; then REPLY="${m%%:*}"; return 0; fi
	done
	return 1
}

# Declarations des modules (voir l'en-tete) : lues une seule fois.
_config_lire_marqueurs() {
	local d f ligne marque noms type
	# shellcheck disable=SC2153   # ACMECHANIC_HOME est pose par l'appelant
	local -a fichiers=() extra=() dossiers=("${ACMECHANIC_HOME}/bibliotheque" "${SERVICES_DIR:-${ACMECHANIC_HOME}/services}")
	[[ -z "$_CONFIG_MARQUEURS_LUS" ]] || return 0
	_CONFIG_MARQUEURS_LUS=1
	read -r -a extra <<<"${ACMECHANIC_MODULES_DIRS:-}"
	for d in "${extra[@]}"; do _config_dev "$d"; dossiers+=("$REPLY"); done
	for d in "${dossiers[@]}"; do
		for f in "$d"/*/*.sh; do [[ -f "$f" ]] && fichiers+=("$f"); done
	done
	((${#fichiers[@]})) || return 0
	while IFS= read -r ligne; do
		read -r _ marque noms <<<"$ligne"
		case "$marque" in
		acmechanic-cles:) type=scalaire ;;
		acmechanic-entiers:) type=entier ;;
		acmechanic-listes:) type=liste ;;
		acmechanic-tables:) type=table ;;
		esac
		# shellcheck disable=SC2086  # decoupage voulu : une cle par mot
		config_declarer "$type" $noms
	done < <(grep -hE '^# acmechanic-(cles|entiers|listes|tables): ' "${fichiers[@]}" 2>/dev/null)
}

# _config_ligne <ligne> : pose CFG_CLE / CFG_SOUS / CFG_VAL.
# Retour 0 : ok ; 1 : vide ou commentaire ; 2 : mal formee.
_config_ligne() {
	local l="${1%$'\r'}" v q reste
	CFG_CLE="" CFG_SOUS="" CFG_VAL=""
	l="${l#"${l%%[![:space:]]*}"}"
	l="${l%"${l##*[![:space:]]}"}"
	[[ -z "$l" || "$l" == '#'* ]] && return 1
	[[ "$l" =~ ^([A-Za-z_][A-Za-z0-9_]*)(\[([^]]+)\])?[[:space:]]*=(.*)$ ]] || return 2
	CFG_CLE="${BASH_REMATCH[1]}" CFG_SOUS="${BASH_REMATCH[3]}" v="${BASH_REMATCH[4]}"
	v="${v#"${v%%[![:space:]]*}"}"
	# Commentaire de fin de ligne : une espace puis « # », hors des guillemets.
	case "$v" in
	\"* | \'*)
		q="${v:0:1}" reste="${v:1}"
		if [[ "$reste" == *"$q"* && "${reste#*"$q"}" =~ ^([[:space:]]+#.*)?$ ]]; then
			v="${reste%%"$q"*}"
		elif ((${#v} >= 2)) && [[ "${v: -1}" == "$q" ]]; then
			v="${v:1:${#v}-2}"   # guillemet au milieu : 'l'atelier'
		else
			return 2
		fi
		;;
	*) v=" $v"; v="${v%%[[:space:]]\#*}"; v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}" ;;
	esac
	CFG_VAL="$v"
	return 0
}

# _config_dev <texte> : REPLY = texte avec $HOME / ${HOME} developpes et « ~ » initial.
_config_dev() {
	local home="${HOME:-}" v="$1"
	v="${v//\$\{HOME\}/$home}"
	v="${v//\$HOME/$home}"
	# shellcheck disable=SC2088  # « ~ » litteral voulu : on le developpe nous-memes
	if [[ "$v" == '~' || "$v" == '~/'* ]]; then v="$home${v:1}"; fi
	REPLY="$v"
}

# _config_poser <indice> <type> : range l'entree lue dans sa variable.
_config_poser() {
	local cle="${_CFG_CLE[$1]}" sous="${_CFG_SOUS[$1]}" val="${_CFG_VAL[$1]}" lieu="${_CFG_LIEU[$1]}" type="$2"
	local -a mots=()
	local mot bad=false i
	if [[ "$type" != table && -n "$sous" ]]; then
		_config_avertir "%s : %s n'est pas une table, « %s[%s] » ignore" "$lieu" "$cle" "${cle}" "${sous}"
		return 0
	fi
	# Variable d'environnement exportee : elle l'emporte sur les fichiers.
	_config_attrs "$cle"
	if [[ "$type" != table && "$ATTRS" == *x* ]]; then return 0; fi
	case "$type" in
	scalaire)
		_config_dev "$val"
		printf -v "$cle" '%s' "$REPLY"
		;;
	entier)
		if [[ -z "$val" ]]; then
			REPLY=""   # vide : defaut
		elif ! _config_entier "$cle" "$val"; then
			_config_avertir "%s : %s attend un nombre entier (%s au moins) : ignore" "$lieu" "$cle" "${CONFIG_MIN[$cle]:-0}"
			return 0
		fi
		printf -v "$cle" '%s' "$REPLY"
		;;
	liste)
		# Un tableau Bash recopie tel quel (« (a b) », « "a" ») donnerait des valeurs
		# qui ne correspondent a rien, sans bruit : refuse.
		[[ "$val" == '('* ]] && bad=true
		read -ra mots <<<"$val"
		for i in "${!mots[@]}"; do
			case "${mots[$i]}" in \'* | \"*) bad=true ;; esac
			_config_dev "${mots[$i]}"
			mots[i]="$REPLY"
		done
		if $bad; then
			_config_avertir "%s : %s : valeurs sur une ligne, separees par des espaces, sans parentheses ni guillemets : ignore" "$lieu" "$cle"
			return 0
		fi
		local -n _cfg_liste="$cle"
		_cfg_liste=("${mots[@]}")
		;;
	table)
		if [[ -z "$sous" ]]; then
			_config_avertir "%s : %s est une table : ecrire %s[cle]=valeur" "$lieu" "$cle" "${cle}"
			return 0
		fi
		if ! _config_est_table "$cle"; then
			unset -v "$cle"
			declare -gA "$cle"
		fi
		local -n _cfg_table="$cle"
		_config_dev "$sous"
		mot="$REPLY"
		_config_dev "$val"
		# shellcheck disable=SC2004  # table associative : « $ » necessaire
		_cfg_table[$mot]="$REPLY"
		;;
	esac
	CONFIG_ORIGINE[$cle]="$lieu"
}

# _config_lire <fichier> : ajoute les entrees du fichier a _CFG_*.
_config_lire() {
	local f="$1" ligne n=0 rc
	while IFS= read -r ligne || [[ -n "$ligne" ]]; do
		n=$((n + 1))
		rc=0
		_config_ligne "$ligne" || rc=$?
		case "$rc" in
		1) continue ;;
		2) _config_avertir "%s : ligne mal formee (attendu CLE=valeur) : ignoree" "$1:$n"; continue ;;
		esac
		_CFG_LIEU+=("$f:$n") _CFG_CLE+=("$CFG_CLE") _CFG_SOUS+=("$CFG_SOUS") _CFG_VAL+=("$CFG_VAL")
	done <"$f"
}

# Anciens fichiers shell (local.conf, /etc/acmechanic.conf) : plus sources,
# mais jamais ignores en silence.
_config_signaler_anciens() {
	local f cible="$1"
	for f in "${ACMECHANIC_HOME}/local.conf" "${ACMECHANIC_CONF_ANCIEN:-/etc/acmechanic.conf}"; do
		[[ -e "$f" ]] || continue
		_config_avertir "%s : ancien format (shell), plus lu. A reporter dans %s au format CLE=valeur : listes sur une ligne separees par des espaces, tables NOM[cle]=valeur, config_service() remplacee par RESTAURATION[service:cle]=valeur (modele : acmechanic.conf.example)" "$f" "${cible:-$ACMECHANIC_HOME/acmechanic.conf}"
		if grep -q 'SERVICES_EXTRA_DIRS' "$f" 2>/dev/null; then
			_config_avertir "%s : SERVICES_EXTRA_DIRS est remplace par ACMECHANIC_MODULES_DIRS (dossiers separes par des espaces)" "$f"
		fi
	done
}

# _config_entiers_env : une valeur d'environnement refusee est retiree AVANT la
# lecture des fichiers, dont la valeur s'applique alors.
_config_entiers_env() {
	local f
	for f in "${!CONFIG_TYPE[@]}"; do
		[[ "${CONFIG_TYPE[$f]}" == entier ]] || continue
		_config_attrs "$f"
		[[ "$ATTRS" == *x* && -n "${!f}" ]] || continue
		if _config_entier "$f" "${!f}"; then
			printf -v "$f" '%s' "$REPLY"
		else
			_config_avertir "%s : %s attend un nombre entier (%s au moins) : ignore" "$(tf "environnement")" "$f" "${CONFIG_MIN[$f]:-0}"
			unset -v "$f"
		fi
	done
}

# config_charger : lit les fichiers et range les valeurs. A appeler avant
# l'application des defauts (config.sh).
config_charger() {
	local f i user=""
	local -a fichiers=() _CFG_LIEU=() _CFG_CLE=() _CFG_SOUS=() _CFG_VAL=() _CFG_FAIT=()
	if [[ -n "${XDG_CONFIG_HOME:-}" ]]; then
		user="$XDG_CONFIG_HOME/acmechanic/acmechanic.conf"
	elif [[ -n "${HOME:-}" ]]; then
		user="$HOME/.config/acmechanic/acmechanic.conf"
	fi
	if [[ -n "${ACMECHANIC_CONFIG:-}" ]]; then
		[[ -f "$ACMECHANIC_CONFIG" && -r "$ACMECHANIC_CONFIG" ]] ||
			_config_arreter "configuration illisible : %s (--config attend un fichier existant)" "$ACMECHANIC_CONFIG"
		fichiers=("$ACMECHANIC_CONFIG")
	else
		fichiers=("${ACMECHANIC_CONF_SYSTEME:-/etc/acmechanic/acmechanic.conf}")
		[[ -z "$user" ]] || fichiers+=("$user")
	fi
	for f in "${fichiers[@]}"; do
		[[ -e "$f" ]] || continue
		if [[ -f "$f" && -r "$f" ]]; then _config_lire "$f"; else _config_avertir "%s : fichier illisible, ignore" "$f"; fi
	done
	# 1re passe : cles de config.sh. 2e : cles des modules (declarations lues alors).
	_config_entiers_env
	for i in "${!_CFG_CLE[@]}"; do
		_config_type "${_CFG_CLE[$i]}" || continue
		_config_poser "$i" "$REPLY"
		_CFG_FAIT[i]=1
	done
	_config_lire_marqueurs
	_config_entiers_env
	for i in "${!_CFG_CLE[@]}"; do
		[[ -z "${_CFG_FAIT[$i]:-}" ]] || continue
		if _config_type "${_CFG_CLE[$i]}"; then
			_config_poser "$i" "$REPLY"
		else
			_config_avertir "%s : cle inconnue %s, ignoree" "${_CFG_LIEU[$i]}" "${_CFG_CLE[$i]}"
		fi
	done
	# Liste donnee par l'environnement (chaine) : decoupee comme dans un fichier.
	# Bash n'exporte pas les tableaux : le texte d'origine est garde pour etre
	# transmis aux services (acmechanic.sh).
	for f in "${!CONFIG_TYPE[@]}"; do
		[[ "${CONFIG_TYPE[$f]}" == liste ]] || continue
		_config_attrs "$f"
		[[ "$ATTRS" == *x* && "$ATTRS" != *a* ]] || continue
		CONFIG_LISTES_ENV+=("$f=${!f}")
		# shellcheck disable=SC2229  # nom pris dans la liste blanche
		read -r -d '' -a "$f" <<<"${!f}" || true   # -d '' : plusieurs lignes acceptees
	done
	_config_signaler_anciens "$user"
	export ACMECHANIC_CONF_AVERTI=1
}

# config_afficher : une ligne par reglage pose, « CLE=valeur  # origine ».
# Les identifiants d'une URL et les valeurs de cles PASSWORD/SECRET/TOKEN sont masques.
config_afficher() {
	local - k origine type ref
	set +u   # liste vide : « ${!ref} » est une erreur sous set -u
	while IFS= read -r k; do
		_config_type "$k" || continue
		type="$REPLY"
		origine="${CONFIG_ORIGINE[$k]:-}"
		_config_attrs "$k"
		if [[ -z "$origine" ]]; then
			if [[ "$ATTRS" == *x* ]]; then origine="env"; else origine="defaut"; fi
		fi
		case "$type" in
		table)
			_config_est_table "$k" && _config_afficher_table "$k" "$origine"
			;;
		liste)
			[[ -n "$ATTRS" ]] || continue
			ref="${k}[*]"
			_config_afficher_ligne "$k" "${!ref}" "$origine"
			;;
		*)
			[[ -v "$k" ]] || continue
			_config_afficher_ligne "$k" "${!k}" "$origine"
			;;
		esac
	done < <(printf '%s\n' "${!CONFIG_TYPE[@]}" "${!CONFIG_ORIGINE[@]}" | sort -u)
}

_config_afficher_table() {
	local -n _cfg_t="$1"
	local s
	((${#_cfg_t[@]})) || return 0
	while IFS= read -r s; do
		_config_afficher_ligne "$1[$s]" "${_cfg_t[$s]}" "$2"
	done < <(printf '%s\n' "${!_cfg_t[@]}" | sort)
}

_config_afficher_ligne() {
	local v="$2"
	shopt -s nocasematch
	if [[ "$1" == *PASSWORD* || "$1" == *SECRET* || "$1" == *TOKEN* ]]; then v='***'; fi
	shopt -u nocasematch
	if [[ "$v" == *://* ]]; then
		v="$(sed -E 's#://[^/[:space:]]*@#://***@#g; s#([?&][^=&[:space:]]*(token|key|secret|pass|auth|sig)[^=&[:space:]]*=)[^&\#[:space:]]*#\1***#gI' <<<"$v")"
	fi
	printf '%s=%s  # %s\n' "$1" "$v" "$3"
}
