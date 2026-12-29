#!/usr/bin/env bash
# nettoyage.sh - Menage prudent : ne supprime que du reconstructible.
#
#   Docker   images sans etiquette + cache de construction ancien
#            (JAMAIS de volumes, ni de conteneurs arretes : ils peuvent
#            etre voulus)
#   Journal  systemd au-dela de NETTOYAGE_JOURNAL (sudo)
#   Paquets  cache APT / Nala (sudo)
#   Vignettes ~/.cache/thumbnails plus vieilles que NETTOYAGE_VIGNETTES_JOURS
#
# Chaque rubrique se desactive dans acmechanic.conf (ex. NETTOYAGE_DOCKER=non).
# Installation : ln -s "$PWD/bibliotheque/nettoyage" services/nettoyage
#
# SPDX-License-Identifier: GPL-3.0-or-later

set -uo pipefail

SERVICE_NAME="nettoyage"
: "${ACMECHANIC_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../.." && pwd)}"
# shellcheck source=../../lib/service.sh
source "${ACMECHANIC_HOME}/lib/service.sh"

# acmechanic-cles: NETTOYAGE_DOCKER NETTOYAGE_DOCKER_CACHE_AGE NETTOYAGE_JOURNAL NETTOYAGE_PAQUETS
# acmechanic-entiers: NETTOYAGE_VIGNETTES_JOURS
# --- Reglages (surchargeables dans acmechanic.conf) ---------------------------------
: "${NETTOYAGE_DOCKER:=oui}"
: "${NETTOYAGE_DOCKER_CACHE_AGE:=168h}"     # cache de construction > 7 jours
: "${NETTOYAGE_JOURNAL:=4weeks}"            # non = ne pas toucher au journal
: "${NETTOYAGE_PAQUETS:=oui}"
: "${NETTOYAGE_VIGNETTES_JOURS:=90}"        # 0 = ne pas toucher aux vignettes
# -------------------------------------------------------------------------------

titre "NETTOYAGE"

# supprimer_fichiers : lit des chemins separes par NUL et supprime chaque fichier.
supprimer_fichiers() {
	local f n=0
	while IFS= read -r -d '' f; do
		rm -f -- "$f" && n=$((n + 1))
	done
	log "%s fichier(s) supprime(s)." "$n"
}

# Espace libre (Ko) sur la partition de $HOME et sur /.
libre_ko() { df -Pk "$@" 2>/dev/null | awk 'NR>1 && !vu[$1]++ {s+=$4} END {print s+0}'; }
LIBRE_AVANT="$(libre_ko "$HOME" /)"

# --- Docker --------------------------------------------------------------------
if [ "$NETTOYAGE_DOCKER" = oui ] && command -v docker >/dev/null 2>&1; then
	# nettoyer_images (lib/common.sh) : attend la fin des pulls en cours,
	# qu'un prune tuerait (magasin d'images containerd).
	run_etape "Docker : images sans etiquette" "$(delai_etape_prune)" nettoyer_images
	run_etape "$(tf "Docker : cache de construction > %s" "$NETTOYAGE_DOCKER_CACHE_AGE")" 300 \
		docker builder prune -f --filter "until=$NETTOYAGE_DOCKER_CACHE_AGE"
else
	ignorer_etape "Docker" "$(tf "desactive ou absent")"
fi

# --- Journal systemd -----------------------------------------------------------
if [ "$NETTOYAGE_JOURNAL" = non ] || ! command -v journalctl >/dev/null 2>&1; then
	ignorer_etape "Journal systemd" "$(tf "desactive ou absent")"
elif sudo_disponible; then
	run_etape "$(tf "Journal systemd : au-dela de %s" "$NETTOYAGE_JOURNAL")" 300 \
		sudo -n journalctl --vacuum-time="$NETTOYAGE_JOURNAL"
else
	ignorer_etape "Journal systemd" "$(tf "sudo indisponible sans mot de passe")"
fi

# --- Cache des paquets ---------------------------------------------------------
if [ "$NETTOYAGE_PAQUETS" != oui ]; then
	ignorer_etape "Cache des paquets" "$(tf "desactive")"
elif ! sudo_disponible; then
	ignorer_etape "Cache des paquets" "$(tf "sudo indisponible sans mot de passe")"
elif command -v nala >/dev/null 2>&1; then
	run_etape "Cache des paquets (Nala)" 300 sudo -n nala clean
elif command -v apt-get >/dev/null 2>&1; then
	run_etape "Cache des paquets (APT)" 300 sudo -n apt-get clean
else
	ignorer_etape "Cache des paquets" "$(tf "ni Nala ni APT")"
fi

# --- Vignettes -----------------------------------------------------------------
if [ "$NETTOYAGE_VIGNETTES_JOURS" -gt 0 ] && [ -d "$HOME/.cache/thumbnails" ]; then
	vignettes_anciennes() {
		find "$HOME/.cache/thumbnails" -type f -atime +"$NETTOYAGE_VIGNETTES_JOURS" -print0 2>/dev/null |
			supprimer_fichiers
	}
	run_etape "$(tf "Vignettes > %s jours" "$NETTOYAGE_VIGNETTES_JOURS")" 120 vignettes_anciennes
else
	ignorer_etape "Vignettes" "$(tf "desactive ou aucun cache")"
fi

LIBRE_APRES="$(libre_ko "$HOME" /)"
GAIN_MO=$(((LIBRE_APRES - LIBRE_AVANT) / 1024))
[ "$GAIN_MO" -lt 0 ] && GAIN_MO=0
ok "Espace recupere : ~%s Mo" "${GAIN_MO}"

bilan_service "Bilan du nettoyage"
exit $?
