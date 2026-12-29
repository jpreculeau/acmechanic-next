#!/bin/bash
# backup.sh - Sauvegarde et restauration verifiables.
# Usage : source "${ACMECHANIC_HOME}/lib/backup.sh"  (necessite common.sh)
#
# Principe : chaque archive .tar.gz est accompagnee d'un fichier .manifest
# qui contient sa date, sa taille, son empreinte SHA-256 et la liste des
# dossiers sauvegardes. Sans manifeste valide, une archive est consideree
# comme douteuse et signalee comme telle a la restauration.

[ -n "${_BACKUP_SH_LOADED:-}" ] && return 0
_BACKUP_SH_LOADED=1

BACKUP_ROOT="${BACKUP_ROOT:-$HOME/backups}"
# Nombre d'archives conservees par service.
BACKUP_GARDER="${BACKUP_GARDER:-5}"

# creer_sauvegarde <service> <dossier_source> <element...>
#
# Cree BACKUP_ROOT/<service>/<service>_<horodatage>.tar.gz contenant les
# elements indiques, relatifs a <dossier_source>. Ecrit le manifeste,
# verifie l'integrite de l'archive, puis applique la rotation.
#
# Les exclusions sont lues dans la variable BACKUP_EXCLURE (tableau).
creer_sauvegarde() {
	local service="$1" source_dir="$2"
	shift 2
	local elements=("$@")

	if [ ${#elements[@]} -eq 0 ]; then
		err "creer_sauvegarde : aucun element a sauvegarder pour %s" "$service"
		return 1
	fi
	if ! donnee_existe "$source_dir"; then
		err "creer_sauvegarde : dossier source introuvable : %s" "$source_dir"
		return 1
	fi

	local dest="$BACKUP_ROOT/$service"
	(umask 077 && mkdir -p "$dest") || return 1   # une archive contient des secrets

	# Verifie que les elements existent vraiment avant de lancer tar,
	# sinon tar echoue a mi-parcours et laisse une archive tronquee.
	local presents=() absents=() el
	for el in "${elements[@]}"; do
		el="${el%/}"   # « conf/ » suivrait le lien
		# tar garderait le lien, pas ce qu'il designe.
		if [ -L "$source_dir/$el" ] || { [[ "${TAR_CMD:-}" == sudo* ]] && sudo -n test -L "$source_dir/$el"; }; then
			err "%s est un lien : l'archive ne contiendrait que lui, pas les donnees. Remplacez-le par le vrai dossier, ou reglez <NOM>_DONNEES et le compose sur le dossier qui contient le vrai (meme nom)." "$source_dir/$el"
			return 1
		fi
		if donnee_existe "$source_dir/$el"; then
			presents+=("$el")
		else
			absents+=("$el")
		fi
	done
	if [ ${#absents[@]} -gt 0 ]; then
		warn "Elements absents, ignores : %s" "${absents[*]}"
	fi
	if [ ${#presents[@]} -eq 0 ]; then
		err "Aucun element existant a sauvegarder dans %s" "$source_dir"
		return 1
	fi

	local horodatage archive manifeste
	horodatage="$(date +%Y-%m-%d_%H-%M-%S)"
	archive="$dest/${service}_${horodatage}.tar.gz"
	manifeste="${archive%.tar.gz}.manifest"
	# Ecrite sous un autre nom, puis renommee une fois controlee : une archive
	# interrompue n'est ni proposee, ni comptee par la rotation.
	local partielle="$archive.partielle"
	_effacer_partielles "$service"

	# Construction des options d'exclusion.
	local opts_exclusion=() motif
	for motif in "${BACKUP_EXCLURE[@]:-}"; do
		[ -n "$motif" ] && opts_exclusion+=("--exclude=$motif")
	done

	log "Sauvegarde de %s : %s" "$service" "${presents[*]}"
	[ ${#opts_exclusion[@]} -gt 0 ] && log "Exclusions : %s" "${BACKUP_EXCLURE[*]}"

	# Un fichier illisible fait echouer la sauvegarde : une archive incomplete
	# ne doit pas passer pour une reussite.
	# TAR_CMD permet de forcer sudo pour les dossiers appartenant a root
	# (ex. /srv/app/config) : on le prefixe uniquement a la creation,
	# pas a la verification (l'archive reste lisible par l'utilisateur).
	# tar+gzip est le seul vrai consommateur CPU de la maintenance
	# (plusieurs centaines de Mo de base SQLite, par exemple, sur un seul
	# coeur). En priorite basse CPU et IO, il ne rend plus le bureau
	# saccade ; la duree change a peine puisque la compression est
	# limitee par un coeur, pas par la concurrence.
	local prio=(nice -n 10)
	command -v ionice >/dev/null 2>&1 && prio+=(ionice -c2 -n7)
	# TAR_CMD peut contenir plusieurs mots (« sudo tar ») : tableau.
	local tar_cmd
	read -ra tar_cmd <<<"${TAR_CMD:-tar}"
	# L'archive est ecrite par le shell de l'utilisateur (czf - ... >archive),
	# sous umask 077 : fichier a l'utilisateur en 0600, meme quand tar tourne
	# sous sudo (une archive creee par root serait en 0644 et exposerait ce
	# qu'elle contient : mots de passe haches, cles...). Le code de retour
	# est celui de tar : la redirection n'est pas un pipe.
	if ! (
		umask 077
		"${prio[@]}" "${tar_cmd[@]}" czf - \
			"${opts_exclusion[@]}" \
			-C "$source_dir" "${presents[@]}" >"$partielle" 2>>"$LOG_FILE"
	); then
		err "Echec de la creation de l'archive %s (details dans %s)" "$archive" "$LOG_FILE"
		if [ -z "${TAR_CMD:-}" ] && [ -n "$(cd "$source_dir" && find "${presents[@]}" ! -readable -print -quit 2>/dev/null)" ]; then
			err "Des fichiers ne sont pas lisibles par ce compte (ils appartiennent a root ?). Service Docker : reglage <NOM>_SUDO=oui."
		fi
		rm -f "$partielle"
		return 1
	fi

	# Controle d'integrite : on relit l'archive entierement.
	if ! tar tzf "$partielle" >/dev/null 2>&1; then
		err "Archive corrompue apres creation, suppression : %s" "$archive"
		rm -f "$partielle"
		return 1
	fi

	local taille empreinte nb_fichiers
	taille="$(du -h "$partielle" | cut -f1)"
	empreinte="$(sha256sum "$partielle" | cut -d' ' -f1)"
	nb_fichiers="$(tar tzf "$partielle" | wc -l)"

	if ! { (umask 077 && {   # avant la redirection : le manifeste nait en 0600
		echo "service=$service"
		echo "date=$(date +'%Y-%m-%d %H:%M:%S')"
		echo "archive=$(basename "$archive")"
		echo "source=$source_dir"
		echo "elements=${presents[*]}"
		echo "exclusions=${BACKUP_EXCLURE[*]:-aucune}"
		echo "taille=$taille"
		echo "fichiers=$nb_fichiers"
		echo "sha256=$empreinte"
	} >"$manifeste") && mv "$partielle" "$archive"; }; then
		err "Echec de la creation de l'archive %s (details dans %s)" "$archive" "$LOG_FILE"
		rm -f "$partielle" "$manifeste"
		return 1
	fi

	ok "Sauvegarde creee : %s (%s, %s fichiers)" "$(basename "$archive")" "$taille" "$nb_fichiers"

	rotation_sauvegardes "$service"
	return 0
}

# _effacer_partielles <service> : restes d'une sauvegarde interrompue.
_effacer_partielles() { rm -f "$BACKUP_ROOT/$1/$1"_*.tar.gz.partielle; }

# etape_sauvegarde <libelle> <service> <dossier_source> <element...> :
# creer_sauvegarde comme une etape, dans la limite de DELAI_SAUVEGARDE.
etape_sauvegarde() {
	local libelle="$1"
	shift
	ETAPE_TUER_ARBRE=oui run_etape "$libelle" "${DELAI_SAUVEGARDE:-600}" creer_sauvegarde "$@"
	_effacer_partielles "$1"
}

# rotation_sauvegardes <service>
#
# Conserve les BACKUP_GARDER archives les plus recentes et supprime les
# autres, avec leur manifeste. Utilise un tableau bash plutot qu'un
# pipeline find|sort|tail : mixer des separateurs NUL avec tail casse
# silencieusement le comptage.
rotation_sauvegardes() {
	local service="$1"
	local dest="$BACKUP_ROOT/$service"
	[ -d "$dest" ] || return 0

	local archives=()
	local f
	# Tri par date de modification, du plus recent au plus ancien.
	while IFS= read -r f; do
		[ -n "$f" ] && archives+=("$f")
	done < <(find "$dest" -maxdepth 1 -name "${service}_*.tar.gz" -type f -printf '%T@ %p\n' 2>/dev/null |
		sort -rn | cut -d' ' -f2-)

	local total=${#archives[@]}
	if [ "$total" -le "$BACKUP_GARDER" ]; then
		log "Rotation : %s archive(s) conservee(s) sur %s autorisee(s)" "$total" "$BACKUP_GARDER"
		return 0
	fi

	local i supprimees=0
	for ((i = BACKUP_GARDER; i < total; i++)); do
		rm -f "${archives[i]}" "${archives[i]%.tar.gz}.manifest"
		log "Rotation : ancienne archive supprimee -- %s" "$(basename "${archives[i]}")"
		supprimees=$((supprimees + 1))
	done
	ok "Rotation : %s archive(s) supprimee(s), %s conservee(s)" "$supprimees" "$BACKUP_GARDER"
	return 0
}

# lister_sauvegardes <service>
# Affiche les archives disponibles, numerotees, avec les infos du manifeste.
lister_sauvegardes() {
	local service="$1"
	local dest="$BACKUP_ROOT/$service"
	if [ ! -d "$dest" ]; then
		err "Aucune sauvegarde pour '%s' (dossier %s inexistant)" "$service" "$dest"
		return 1
	fi

	local archives=() f
	while IFS= read -r f; do
		[ -n "$f" ] && archives+=("$f")
	done < <(find "$dest" -maxdepth 1 -name "${service}_*.tar.gz" -type f -printf '%T@ %p\n' 2>/dev/null |
		sort -rn | cut -d' ' -f2-)

	if [ ${#archives[@]} -eq 0 ]; then
		err "Aucune archive trouvee pour '%s' dans %s" "$service" "$dest"
		return 1
	fi

	printf '%s%-4s %-38s %-8s %-10s %s%s\n' "$C_BOLD" "N°" "ARCHIVE" "$(tf "TAILLE")" "$(tf "FICHIERS")" "$(tf "INTEGRITE")" "$C_OFF"
	printf '%s\n' "---------------------------------------------------------------------------------"
	local i manifeste taille nb etat
	for i in "${!archives[@]}"; do
		manifeste="${archives[i]%.tar.gz}.manifest"
		if [ -f "$manifeste" ]; then
			taille="$(grep '^taille=' "$manifeste" | cut -d= -f2)"
			nb="$(grep '^fichiers=' "$manifeste" | cut -d= -f2)"
			etat="$(tf "manifeste present")"
		else
			taille="$(du -h "${archives[i]}" | cut -f1)"
			nb="?"
			etat="${C_YELLOW}$(tf "sans manifeste")${C_OFF}"
		fi
		printf '%-4s %-38s %-8s %-10s %b\n' \
			"$((i + 1))" "$(basename "${archives[i]}")" "$taille" "$nb" "$etat"
	done
	printf '%s\n' "---------------------------------------------------------------------------------"
	# Rend la liste exploitable par l'appelant.
	ARCHIVES_TROUVEES=("${archives[@]}")
	return 0
}

# verifier_sauvegarde <chemin_archive>
# Compare l'empreinte SHA-256 de l'archive a celle du manifeste et relit
# l'archive de bout en bout.
verifier_sauvegarde() {
	local archive="$1"
	local manifeste="${archive%.tar.gz}.manifest"

	if [ ! -f "$archive" ]; then
		err "Archive introuvable : %s" "$archive"
		return 1
	fi

	log "Verification de la lisibilite de l'archive..."
	if ! tar tzf "$archive" >/dev/null 2>&1; then
		err "Archive illisible ou corrompue : %s" "$archive"
		return 1
	fi
	ok "Archive lisible de bout en bout"

	if [ ! -f "$manifeste" ]; then
		warn "Pas de manifeste pour cette archive : empreinte non verifiable"
		return 0
	fi

	local attendue obtenue
	attendue="$(grep '^sha256=' "$manifeste" | cut -d= -f2)"
	log "Calcul de l'empreinte SHA-256 (peut prendre un moment)..."
	obtenue="$(sha256sum "$archive" | cut -d' ' -f1)"
	if [ "$attendue" = "$obtenue" ]; then
		ok "Empreinte SHA-256 conforme au manifeste"
		return 0
	fi
	err "Empreinte differente du manifeste : archive alteree"
	err "  attendue : %s" "$attendue"
	err "  obtenue  : %s" "$obtenue"
	return 1
}

# _remettre_en_place <filet> <cible> <element>... : annule une mise de cote.
# Un element extrait entre-temps est retire. Retour 1, avec l'endroit ou est
# l'etat precedent, si un element n'a pas pu revenir.
_remettre_en_place() {
	local filet="$1" cible="$2" el rate=0
	shift 2
	for el in "$@"; do
		rm -rf "${cible:?}/${el:?}" && mv -T "$filet/$el" "$cible/$el" || rate=1
	done
	if [ "$rate" -ne 0 ]; then
		err "Retour a l'etat precedent incomplet : ce qui manque dans %s est dans %s" "$cible" "$filet"
		return 1
	fi
	if rmdir "$filet" 2>/dev/null; then
		err "Etat precedent restaure. Rien n'a ete perdu."
	else
		err "Etat precedent restaure ; a verifier aussi, car il n'est pas vide : %s" "$filet"
	fi
	return 0
}

# restaurer_sauvegarde <chemin_archive> <dossier_cible>
#
# Extrait l'archive, deja controlee (verifier_sauvegarde), dans le dossier cible. Avant d'ecraser quoi que ce
# soit, deplace l'etat actuel dans un dossier .avant-restauration-<date>
# afin que l'operation reste annulable. Retour 1 : rien n'a change ; 2 : la
# cible est incomplete (retour a l'etat precedent impossible).
restaurer_sauvegarde() {
	local archive="$1" cible="$2"

	if [ ! -d "$cible" ]; then
		err "Dossier cible introuvable : %s" "$cible"
		return 1
	fi

	# Elements presents dans l'archive, au premier niveau. tar echappe les noms
	# (accent sous une locale C : « \303\251 », saut de ligne : « \n ») : ils sont
	# decodes, sinon l'element ne serait pas reconnu, donc ecrase sans copie.
	local elements=() el
	while IFS= read -r el; do
		printf -v el '%b' "$el"
		case "$el" in
		"" | . | ..)
			err "Archive refusee : element inattendu au premier niveau (« %s »)" "$el"
			return 1
			;;
		esac
		elements+=("$el")
	done < <(tar --quoting-style=escape -tzf "$archive" | LC_ALL=C cut -d/ -f1 | LC_ALL=C sort -u)

	log "L'archive contient : %s" "${elements[*]}"

	local filet
	filet="$cible/.avant-restauration-$(date +%Y-%m-%d_%H-%M-%S)"
	# Deja pris (deux restaurations dans la meme seconde) : un nom voisin.
	(umask 077 && mkdir "$filet" 2>/dev/null) || filet="$(mktemp -d "$filet.XXXXXX")" || return 1

	# Ctrl+C ou arret demande : note, puis traite comme un echec (retour a
	# l'etat precedent) au lieu de laisser une cible a moitie restauree.
	local interrompu="" pieges rc=0
	local -a deplaces=() nouveaux=()
	pieges="$(trap -p INT TERM HUP)"
	trap 'interrompu=1' INT TERM HUP

	for el in "${elements[@]}"; do
		if [ -e "$cible/$el" ] || [ -L "$cible/$el" ]; then
			if [ -n "$interrompu" ] || ! mv -T "$cible/$el" "$filet/$el"; then
				err "Impossible de mettre de cote %s/%s, restauration annulee" "$cible" "$el"
				rc=1
				# Deplace malgre l'erreur (mv arrete juste apres) : a remettre aussi.
				if [ ! -e "$cible/$el" ] && [ ! -L "$cible/$el" ]; then deplaces+=("$el"); fi
				break
			fi
			deplaces+=("$el")
			log "Etat actuel mis de cote : %s -> %s/" "$el" "$(basename "$filet")"
		else
			nouveaux+=("$el")
		fi
	done

	if [ "$rc" -eq 0 ]; then
		log "Extraction de l'archive vers %s ..." "$cible"
		if ! tar xzf "$archive" -C "$cible" 2>>"$LOG_FILE" || [ -n "$interrompu" ]; then
			err "Echec de l'extraction. Retour a l'etat precedent..."
			for el in "${nouveaux[@]}"; do rm -rf "${cible:?}/${el:?}"; done
			rc=1
		fi
	fi
	if [ "$rc" -ne 0 ]; then
		trap '' INT TERM HUP   # le retour en arriere va au bout
		_remettre_en_place "$filet" "$cible" "${deplaces[@]}" || rc=2
	fi
	trap - INT TERM HUP
	[ -z "$pieges" ] || eval "$pieges"   # texte produit par `trap -p` ci-dessus
	[ "$rc" -eq 0 ] || return "$rc"

	ok "Restauration terminee dans %s" "$cible"
	log "L'etat precedent reste disponible ici : %s" "$filet"
	log "Supprimez-le vous-meme une fois le bon fonctionnement confirme."
	return 0
}
