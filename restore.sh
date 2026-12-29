#!/usr/bin/env bash
################################################################################
# restore.sh - Restauration interactive d'une sauvegarde Acmechanic.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Jean-Philippe Reculeau — voir LICENSE
################################################################################
#
# Fonctionne pour les services Docker comme pour les applications Flatpak.
#
# Usage :
#   ./restore.sh                 liste les services sauvegardes
#   ./restore.sh <service>       liste les archives et propose un choix
#   ./restore.sh <service> <N>   restaure directement l'archive numero N
#
# Le service est arrete, restaure, puis relance et verifie.
# L'etat precedent est toujours mis de cote avant ecrasement : aucune
# restauration n'est definitive.

set -uo pipefail

SERVICE_NAME="restore"
ACMECHANIC_HOME="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
export ACMECHANIC_HOME
# shellcheck source=lib/common.sh
source "${ACMECHANIC_HOME}/lib/common.sh"
# shellcheck source=config.sh
source "${ACMECHANIC_HOME}/config.sh"
# shellcheck source=lib/backup.sh
source "${ACMECHANIC_HOME}/lib/backup.sh"

service="${1:-}"

# --- Sans argument : on montre ce qui est disponible ---
if [ -z "$service" ]; then
	titre "SAUVEGARDES DISPONIBLES"
	printf '%-14s %-9s %s\n' "SERVICE" "TYPE" "$(tf "SAUVEGARDES")"
	printf '%s\n' "----------------------------------------------"
	for s in "${SERVICES_CONNUS[@]}"; do
		nb=$(find "$BACKUP_ROOT/$s" -maxdepth 1 -name "${s}_*.tar.gz" -type f 2>/dev/null | wc -l)
		type_s="$(config_service "$s" type)"
		if [ "$nb" -gt 0 ]; then
			printf '%s%-14s%s %-9s %s archive(s)\n' "$C_GREEN" "$s" "$C_OFF" "$type_s" "$nb"
		else
			printf '%s%-14s%s %-9s %s\n' "$C_YELLOW" "$s" "$C_OFF" "$type_s" "$(tf "aucune")"
		fi
	done
	echo
	dire "Pour restaurer :  %s <service>" "$0"
	exit 0
fi

# --- Verification que le service est connu ---
connu=false
for s in "${SERVICES_CONNUS[@]}"; do
	[ "$s" = "$service" ] && connu=true
done
if [ "$connu" != true ]; then
	err "Service inconnu : %s" "$service"
	dire "Services connus : %s" "${SERVICES_CONNUS[*]}"
	exit "$SORTIE_USAGE"
fi

type_service="$(config_service "$service" type)"
cible="$(config_service "$service" cible)"

titre "$(tf "RESTAURATION DE %s" "$service")"

lister_sauvegardes "$service" || exit 1

# --- Choix de l'archive ---
choix="${2:-}"
if [ -z "$choix" ]; then
	echo
	read -r -p "$(tf "Numero de l'archive a restaurer (Entree pour annuler) : ")" choix
	if [ -z "$choix" ]; then
		log "Restauration annulee par l'utilisateur."
		exit 0
	fi
fi

[[ ! "$choix" =~ ^[0-9]{1,9}$ ]] || choix=$((10#$choix))   # « 08 » : 8, pas de l'octal
if ! [[ "$choix" =~ ^[0-9]{1,9}$ ]] || [ "$choix" -lt 1 ] || [ "$choix" -gt ${#ARCHIVES_TROUVEES[@]} ]; then
	err "Numero invalide : %s (attendu entre 1 et %s)" "$choix" "${#ARCHIVES_TROUVEES[@]}"
	exit "$SORTIE_USAGE"
fi

archive="${ARCHIVES_TROUVEES[$((choix - 1))]}"
manifeste="${archive%.tar.gz}.manifest"

echo
printf '%s%s%s\n' "$C_BOLD" "$(tf "Archive selectionnee")" "$C_OFF"
if [ -f "$manifeste" ]; then
	sed 's/^/  /' "$manifeste"
else
	warn "Aucun manifeste : origine et integrite non documentees."
fi

echo
printf '%s%s%s\n' "$C_BOLD" "$(tf "Ce qui va se passer :")" "$C_OFF"
if [ "$type_service" = "flatpak" ]; then
	appid="$(config_service "$service" appid)"
	dire "  1. Fermeture de l'application  : %s" "$appid"
elif [ "$type_service" = "fichiers" ]; then
	dire "  1. Aucun service a arreter (restauration de fichiers)"
else
	projet="$(config_service "$service" projet)"
	conteneur="$(config_service "$service" conteneur)"
	dire "  1. Arret du service            : %s" "$conteneur"
fi
dire "  2. Mise de cote de l'etat actuel dans %s/.avant-restauration-<date>" "$cible"
dire "  3. Extraction de l'archive dans %s" "$cible"
if [ "$type_service" = "flatpak" ]; then
	dire "  4. Verification des fichiers restaures"
	dire "     (l'application n'est pas relancee : lancez-la vous-meme)"
elif [ "$type_service" = "fichiers" ]; then
	dire "  4. Verification des fichiers restaures"
	dire "     (si une application utilise ces fichiers, relancez-la ensuite)"
else
	dire "  4. Redemarrage et verification que le service repond"
fi
echo

read -r -p "$(tf "Confirmer la restauration ? (tapez oui) : ")" reponse
if [ "$reponse" != oui ] && [ "$reponse" != yes ]; then
	log "Restauration annulee : confirmation non donnee."
	exit 0
fi

# Ni passage d'Acmechanic, ni mise a jour du service pendant la restauration
# (code 4 sinon). fd 7 garde le premier verrou quand fd 9 prend le second.
trap '' PIPE   # sortie dans un tube qui se ferme : la restauration va au bout
prendre_verrou acmechanic
exec 7>&9
if [ "$type_service" = flatpak ]; then prendre_verrou flatpak; else prendre_verrou "$service"; fi

# relancer : redemarre le conteneur d'avant, avec sa version (`up -d` pourrait
# en creer un autre : le tag suivi n'est connu que du service). S'il n'existe
# plus : `up`, avec le canal regle. Sous le verrou des images, comme tout `up`
# (il peut tirer une image, qu'un prune en cours tuerait). La sortie d'erreur
# va au journal et a l'ecran (tee).
relancer() {
	if [ "$relance" = start ]; then
		compose "$projet" start "$conteneur" 2> >(tee -a "$LOG_FILE" >&2)
		return
	fi
	demarrer_service "$projet" "$conteneur" 2> >(tee -a "$LOG_FILE" >&2)
}

# Avant tout arret : une archive illisible ne doit pas couper le service.
verifier_sauvegarde "$archive" || exit 1

# =====================================================================
# Cas d'une application Flatpak
# =====================================================================
if [ "$type_service" = "flatpak" ]; then
	appid="$(config_service "$service" appid)"

	# 1. Fermeture de l'application.
	if flatpak ps --columns=application 2>/dev/null | grep -qx "$appid"; then
		step "Fermeture de %s" "$appid"
		flatpak kill "$appid" 2>/dev/null
		sleep 3
		if flatpak ps --columns=application 2>/dev/null | grep -qx "$appid"; then
			err "L'application ne se ferme pas. Fermez-la manuellement puis relancez."
			exit 1
		fi
		ok "Application fermee"
	else
		log "L'application n'est pas en cours d'execution."
	fi

	# 2 et 3. Restauration.
	if ! restaurer_sauvegarde "$archive" "$cible"; then
		err "La restauration a echoue. Consultez %s" "$LOG_FILE"
		exit 1
	fi

	# 4. Verification : les fichiers de configuration attendus sont-ils la ?
	step "Verification des fichiers restaures"
	if [ -d "$cible/config" ]; then
		nb="$(find "$cible/config" -type f | wc -l)"
		ok "Configuration restauree (%s fichier(s) dans config/)" "$nb"
	else
		warn "Pas de dossier config apres restauration : verifiez le contenu de l'archive."
	fi

	echo
	ok "Restauration terminee pour %s." "$service"
	log "Lancez l'application pour verifier :  flatpak run %s" "$appid"

# =====================================================================
# Cas d'une restauration de fichiers (ni Docker ni Flatpak)
# =====================================================================
elif [ "$type_service" = "fichiers" ]; then
	if ! restaurer_sauvegarde "$archive" "$cible"; then
		err "La restauration a echoue. Consultez %s" "$LOG_FILE"
		exit 1
	fi

	step "Verification des fichiers restaures"
	nb="$(find "$cible" -maxdepth 2 -type f 2>/dev/null | wc -l)"
	ok "%s fichier(s) presents dans %s" "$nb" "$cible"

	echo
	ok "Restauration terminee pour %s." "$service"
	log "Relancez l'application concernee pour qu'elle relise ses fichiers."

# =====================================================================
# Cas d'un service Docker
# =====================================================================
else
	projet="$(config_service "$service" projet)"
	conteneur="$(config_service "$service" conteneur)"
	url="$(config_service "$service" url)"
	# Canal regle : a transmettre au compose, commande de secours comprise.
	canal="$(tr 'a-z-' 'A-Z_' <<<"$service")_CANAL"
	[ "$service" != beszel-agent ] || canal=BESZEL_CANAL   # commun au hub et a l'agent
	tag="$(tr 'a-z-' 'A-Z_' <<<"$conteneur")_TAG" avec_tag=""
	if [[ "$canal$tag" =~ ^[A-Z_][A-Z0-9_]*$ && -n "${!canal:-}" ]]; then
		export "$tag=${!canal}"
		avec_tag="$tag=$(printf %q "${!canal}") "
	fi

	# 1. Arret du service. Une interruption est notee, le temps d'etre sur de
	# pouvoir le relancer.
	tournait="" existait="" interrompu="" relance="up -d"
	pieges="$(trap -p INT TERM HUP)"
	trap 'interrompu=130' INT
	trap 'interrompu=143' TERM
	trap 'interrompu=129' HUP
	if [ -n "$projet" ] && [ -d "$projet" ]; then
		step "Arret de %s" "$conteneur"
		existait="$(compose "$projet" ps -aq "$conteneur" 2>/dev/null)"
		[ -z "$existait" ] || relance=start
		tournait="$(compose "$projet" ps -q --status running "$conteneur" 2>/dev/null)"
		if compose "$projet" stop "$conteneur" 2>>"$LOG_FILE"; then
			ok "Service arrete"
		else
			warn "L'arret via docker compose a echoue, tentative directe..."
			if docker stop "$conteneur" >/dev/null 2>&1; then
				ok "Conteneur arrete"
			else
				warn "Le conteneur n'etait peut-etre pas demarre"
			fi
		fi
	else
		warn "Pas de projet docker declare : aucun arret effectue"
	fi
	if [ -n "$interrompu" ]; then
		trap '' INT TERM HUP
		err "Interrompu : rien n'a ete restaure."
		[ -z "$tournait" ] || relancer
		exit "$interrompu"
	fi

	# 2 et 3. Restauration.
	restaurer_sauvegarde "$archive" "$cible"
	rc=$?
	# Interrompu a partir d'ici : relance (lib/common.sh), sauf cible incomplete.
	if [ -n "$projet" ] && [ -d "$projet" ] && { [ "$rc" -eq 0 ] || { [ "$rc" -eq 1 ] && [ -n "$tournait" ]; }; }; then
		_SERVICE_COUPE=("$projet" "$conteneur")
	fi
	trap - INT TERM HUP
	eval "$pieges"   # texte produit par `trap -p` ci-dessus
	if [ "$rc" -eq 1 ] && [ -n "$tournait" ] && relancer; then
		err "La restauration a echoue. Le service est relance avec ses donnees d'avant."
		exit 1
	fi
	if [ "$rc" -ne 0 ]; then
		err "La restauration a echoue. Le service reste arrete."
		if [ "$rc" -eq 2 ]; then
			err "Ne le relancez pas avant d'avoir remis en place ce qui manque : il repartirait sans ses donnees."
		fi
		err "Pour le relancer :"
		err "  (cd %s && %sdocker compose %s %s)" "$(printf %q "$projet")" "$avec_tag" "$relance" "$conteneur"
		exit 1
	fi

	# 4. Redemarrage et verification.
	if [ -n "$projet" ] && [ -d "$projet" ]; then
		step "Redemarrage de %s" "$conteneur"
		if relancer; then
			_SERVICE_COUPE=()
			ok "Conteneur relance"
		else
			err "Echec du redemarrage. Relancez a la main :"
			err "  (cd %s && %sdocker compose %s %s)" "$(printf %q "$projet")" "$avec_tag" "$relance" "$conteneur"
			exit 1
		fi

		if [ -n "$url" ]; then
			step "Verification que le service repond"
			if attendre_http "$url" 20 3; then
				echo
				ok "Restauration reussie : %s fonctionne avec les donnees restaurees." "$service"
			else
				err "Le service ne repond pas apres restauration."
				err "Journal du conteneur :"
				compose "$projet" logs --tail=20 "$conteneur" 2>&1 | sed 's/^/    /'
				err "Pour revenir en arriere, les donnees precedentes sont dans :"
				err "  %s/.avant-restauration-*" "$cible"
				exit 1
			fi
		fi
	fi
fi

echo
log "Pense-bete : une fois %s verifie de votre cote, vous pouvez supprimer" "$service"
log "le dossier %s/.avant-restauration-* pour recuperer de l'espace disque." "$cible"
exit 0
