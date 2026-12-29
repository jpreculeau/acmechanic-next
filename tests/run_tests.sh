#!/usr/bin/env bash
# Tests unitaires Acmechanic — sans root, sans Docker, sans reseau.
# Usage : tests/run_tests.sh
set -uo pipefail

PASS=0 FAIL=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# Les tests tournent sur une copie du depot, sans les reglages ni les
# services de la machine (local.conf, services/, ordre.d/) : ceux d'un
# clone en service primeraient sur l'environnement des tests (local.conf
# l'emporte sur l'environnement), et ses services seraient a portee.
SOURCE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$TMP/acmechanic"
mkdir -p "$ROOT"
tar -C "$SOURCE" --exclude=./.git --exclude=./local.conf --exclude=./ordre.d \
	--exclude='./services/*' -cf - . | tar -xf - -C "$ROOT" ||
	{ echo "Copie du depot impossible dans $ROOT : tests arretes." >&2; exit 1; }

check() {  # check "description" commande...
	local desc="$1"; shift
	if "$@"; then PASS=$((PASS + 1)); printf '  ok   %s\n' "$desc"
	else FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$desc"; fi
}
not() { ! "$@"; }
eq() { [[ "$1" == "$2" ]] || { printf '       attendu [%s] obtenu [%s]\n' "$2" "$1"; return 1; }; }

export LC_ALL=C.UTF-8 NO_COLOR=1 ACMECHANIC_TABLEAU=non LIMITES_RESSOURCES=non
export LOG_DIR="$TMP/logs" BACKUP_ROOT="$TMP/backups" CACHE_REGISTRE_DIR="$TMP/cache" VERROU_DIR="$TMP"
export ACMECHANIC_HOME="$ROOT"
# Jamais le /etc/acmechanic.conf de la machine : un ACMECHANIC_MODULES_DIRS
# y ferait decouvrir de vrais services par les passages des tests.
export ACMECHANIC_CONF_SYSTEME="$TMP/aucun-conf-systeme" ACMECHANIC_CONF_ANCIEN="$TMP/aucun-conf-ancien"
# Jamais le fichier utilisateur de la machine non plus.
export XDG_CONFIG_HOME="$TMP/xdg-vide"

echo "isolement"
check "copie du depot : ni local.conf, ni services, ni ordre.d" \
	eq "$(find "$ROOT/services" -mindepth 1 | wc -l)/$(test -e "$ROOT/local.conf" && echo oui)$(test -e "$ROOT/ordre.d" && echo oui)" "0/"
check "copie du depot : le code y est" test -x "$ROOT/acmechanic.sh"

echo "syntaxe"
for f in "$ROOT"/acmechanic.sh "$ROOT"/restore.sh "$ROOT"/config.sh "$ROOT"/lib/*.sh \
	"$ROOT"/bibliotheque/*/*.sh; do
	check "bash -n ${f#"$ROOT"/}" bash -n "$f"
done

echo "options"
check "--version" eq "$("$ROOT/acmechanic.sh" --version)" "acmechanic 2.0.0"
check "--aide mentionne --liste" grep -q -- '--liste' <("$ROOT/acmechanic.sh" --aide)
"$ROOT/acmechanic.sh" --nimportequoi >/dev/null 2>&1; check "option inconnue => code 2" eq "$?" "2"

echo "decouverte des services"
S="$TMP/services"
mkdir -p "$S/alpha" "$S/beta" "$S/gamma"
printf '#!/bin/bash\nsource "${ACMECHANIC_HOME}/lib/common.sh"\n' >"$S/alpha/alpha.sh"
printf '#!/bin/bash\necho outil\n' >"$S/beta/beta.sh"
printf '#!/bin/bash\nsource "${ACMECHANIC_HOME}/lib/common.sh"\n' >"$S/gamma/autre.sh"
chmod +x "$S"/*/*.sh
liste="$(SERVICES_DIR="$S" ORDRE_DIR="$TMP/ordre" "$ROOT/acmechanic.sh" --liste 2>&1)"
check "service qui source lib/common.sh detecte" grep -qE 'alpha +detecte automatiquement' <<<"$liste"
check "script sans lib/common.sh ecarte" grep -qE '^ +beta +' <<<"$liste"
check "script mal nomme ignore" not grep -q 'autre' <<<"$liste"
mkdir -p "$TMP/ordre"
ln -s "$S/alpha/alpha.sh" "$TMP/ordre/10-alpha.sh"
liste="$(SERVICES_DIR="$S" ORDRE_DIR="$TMP/ordre" "$ROOT/acmechanic.sh" --liste 2>&1)"
check "lien numerote : ordre impose" grep -qE 'alpha +ordre impose' <<<"$liste"
ln -s "$ROOT/bibliotheque/syncthing" "$S/syncthing"
liste="$(SERVICES_DIR="$S" ORDRE_DIR="$TMP/vide" "$ROOT/acmechanic.sh" --liste 2>&1)"
check "service de la bibliotheque lie (symlink) detecte" grep -qE 'syncthing +detecte automatiquement' <<<"$liste"
# Service de la bibliotheque lie ET place dans l'ordre (lien vers le lien) :
# compte une seule fois, a sa place dans l'ordre.
mkdir -p "$TMP/ordre-lien"
ln -s "$S/syncthing/syncthing.sh" "$TMP/ordre-lien/20-syncthing.sh"
liste="$(SERVICES_DIR="$S" ORDRE_DIR="$TMP/ordre-lien" "$ROOT/acmechanic.sh" --liste 2>&1)"
check "service de la bibliotheque lie et ordonne : une seule fois" \
	eq "$(grep -cE '^ +syncthing +' <<<"$liste")/$(grep -cE 'syncthing +ordre impose' <<<"$liste")" "1/1"
ln -sfn "$ROOT/bibliotheque/syncthing/syncthing.sh" "$TMP/ordre-lien/20-syncthing.sh"
liste="$(SERVICES_DIR="$S" ORDRE_DIR="$TMP/ordre-lien" "$ROOT/acmechanic.sh" --liste 2>&1)"
check "service lie, ordonne par un lien vers la bibliotheque : une seule fois" \
	eq "$(grep -cE '^ +syncthing +' <<<"$liste")/$(grep -cE 'syncthing +ordre impose' <<<"$liste")" "1/1"
# Point d'extension ACMECHANIC_MODULES_DIRS : dossiers de modules en plus, separes par des espaces.
# Un meme script atteint par deux dossiers : une fois.
mkdir -p "$TMP/x1" "$TMP/x2" "$TMP/x3/delta"
ln -s "$S/alpha" "$TMP/x1/alpha"; ln -s "$S/alpha" "$TMP/x2/alpha"
printf '#!/bin/bash\nsource "${ACMECHANIC_HOME}/lib/common.sh"\n' >"$TMP/x3/delta/delta.sh"
printf 'ACMECHANIC_MODULES_DIRS="%s %s"\n' "$TMP/x1" "$TMP/x2" >"$TMP/conf-extra"
liste="$(ACMECHANIC_CONF_SYSTEME="$TMP/conf-extra" SERVICES_DIR="$TMP/vide" ORDRE_DIR="$TMP/vide" \
	"$ROOT/acmechanic.sh" --liste 2>&1)"
check "script atteint par deux dossiers de decouverte : une seule fois" \
	eq "$(grep -cE '^ +alpha +detecte automatiquement' <<<"$liste")" 1
# Variable d'environnement : un module d'un dossier supplementaire est decouvert,
# un dossier absent est ignore, et SERVICES_DIR reste scanne.
liste="$(ACMECHANIC_MODULES_DIRS="$TMP/absent $TMP/x3" SERVICES_DIR="$S" ORDRE_DIR="$TMP/vide" \
	"$ROOT/acmechanic.sh" --liste 2>&1)"
check "ACMECHANIC_MODULES_DIRS : module du dossier en plus decouvert, SERVICES_DIR aussi, dossier absent ignore" \
	eq "$(grep -cE '^ +delta +detecte automatiquement' <<<"$liste")/$(grep -cE '^ +alpha +detecte automatiquement' <<<"$liste")" "1/1"
liste="$(ACMECHANIC_MODULES_DIRS="" SERVICES_DIR="$TMP/vide" ORDRE_DIR="$TMP/vide" "$ROOT/acmechanic.sh" --liste 2>&1)"
check "ACMECHANIC_MODULES_DIRS vide : aucun module en plus" eq "$(grep -cE '^ +delta +' <<<"$liste")" 0
# --liste n'a aucun effet : rien n'est ecrit au journal d'Acmechanic.
: >"$LOG_DIR/acmechanic.log"
SERVICES_DIR="$S" ORDRE_DIR="$TMP/vide" "$ROOT/acmechanic.sh" --liste >/dev/null 2>&1
check "--liste : rien ecrit au journal" not test -s "$LOG_DIR/acmechanic.log"

echo "bibliotheque (lib/service.sh)"
out="$(bash -c '
	SERVICE_NAME=test-service
	source "$ACMECHANIC_HOME/lib/service.sh"
	maintenir_service_docker() { echo "$*"; }   # bouchon : pas de Docker
	DOCKER_PROJET=/p
	docker_standard beszel-agent editeur/agent:latest http://u /d a b
	echo "$BESZEL_AGENT_TAG"
	docker_standard app editeur/app:latest "" /d
' 2>/dev/null)"
check "docker_standard : arguments transmis" eq "$(sed -n 1p <<<"$out")" "/p beszel-agent http://u editeur/agent:latest oui /d a b"
check "docker_standard : tag exporte en <CONTENEUR>_TAG" eq "$(sed -n 2p <<<"$out")" "latest"
check "docker_standard : sans elements, pas de sauvegarde" eq "$(sed -n 3p <<<"$out")" "/p app  editeur/app:latest non /d"
for d in "$ROOT"/bibliotheque/*/; do
	n="$(basename "$d")"
	check "bibliotheque/$n : script nomme comme son dossier" test -x "$d/$n.sh"
	check "bibliotheque/$n : source lib/service.sh" grep -q 'lib/service.sh' "$d/$n.sh"
done

echo "sauvegardes : archive privee (0600), avec et sans TAR_CMD"
BK="$TMP/bk"; mkdir -p "$BK/src/conf"; echo secret >"$BK/src/conf/f"
for tc in "" "nice tar"; do
	rm -rf "$TMP/backups/bk"
	out="$(BACKUP_ROOT="$TMP/backups" TAR_CMD="$tc" bash -c 'source "$ACMECHANIC_HOME/lib/common.sh"; source "$ACMECHANIC_HOME/lib/backup.sh"
		umask 022; creer_sauvegarde bk "$1" conf >/dev/null 2>&1; echo "rc=$?"' _ "$BK/src")"
	a="$(find "$TMP/backups/bk" -name 'bk_*.tar.gz' 2>/dev/null | head -1)"
	check "sauvegarde [TAR_CMD=${tc:-defaut}] : succes" eq "$out" "rc=0"
	check "sauvegarde [TAR_CMD=${tc:-defaut}] : archive en 0600 meme sous umask 022" eq "$(stat -c %a "$a" 2>/dev/null)" "600"
	check "sauvegarde [TAR_CMD=${tc:-defaut}] : archive lisible, conf/f dedans" grep -qx 'conf/f' <(tar tzf "$a")
done
rm -rf "$TMP/backups/bk"
mkdir -p "$TMP/lien"; ln -s "$BK/src/conf" "$TMP/lien/conf"; ln -s "$TMP/disque-absent" "$TMP/lien/casse"
for v in conf conf/ casse; do
	out="$(BACKUP_ROOT="$TMP/backups" bash -c 'source "$ACMECHANIC_HOME/lib/common.sh"; source "$ACMECHANIC_HOME/lib/backup.sh"
		creer_sauvegarde lien "$1" "$2" 2>&1; echo "rc=$?"; _aucune_donnee "$1" "$2" || echo presentes' _ "$TMP/lien" "$v")"
	check "sauvegarde : lien symbolique ($v) => echec explique, aucune archive, pas pris pour vide" \
		eq "$(grep -c 'est un lien\|rc=1\|^presentes' <<<"$out")/$(find "$TMP/backups/lien" -type f | wc -l)" "3/0"
done
if [ "$(id -u)" -ne 0 ]; then
	mkdir -p "$TMP/illisible/conf"; echo x >"$TMP/illisible/conf/f"; echo x >"$TMP/illisible/conf/secret"; chmod 000 "$TMP/illisible/conf/secret"
	out="$(BACKUP_ROOT="$TMP/backups" bash -c 'source "$ACMECHANIC_HOME/lib/common.sh"; source "$ACMECHANIC_HOME/lib/backup.sh"
		creer_sauvegarde illisible "$1" conf 2>&1; echo "rc=$?"' _ "$TMP/illisible")"
	check "sauvegarde : fichier illisible => echec explique, aucune archive" \
		eq "$(grep -c 'rc=1\|<NOM>_SUDO=oui' <<<"$out")/$(find "$TMP/backups/illisible" -type f | wc -l)" "2/0"
fi
out="$(BACKUP_ROOT="$TMP/backups" TAR_CMD=false bash -c 'source "$ACMECHANIC_HOME/lib/common.sh"; source "$ACMECHANIC_HOME/lib/backup.sh"
	creer_sauvegarde bk "$1" conf >/dev/null 2>&1; echo "rc=$?"' _ "$BK/src")"
check "sauvegarde : echec de tar remonte malgre la redirection, archive retiree" \
	eq "$out/$(find "$TMP/backups/bk" -name '*.tar.gz' 2>/dev/null | wc -l)" "rc=1/0"

echo "adguardhome (bouchons docker, sudo, curl : ni vrai Docker ni reseau)"
A="$TMP/ag"; mkdir -p "$A/bin" "$A/proj/conf"
: >"$A/proj/docker-compose.yml"; echo "dns: {}" >"$A/proj/conf/AdGuardHome.yaml"
cat >"$A/bin/docker" <<'STUB'
#!/bin/bash
echo "docker[TAG=${ADGUARDHOME_TAG:-}] $*" >>"$AG_LOG"
case " $* " in *" ${AG_LENT:-aucune} "*) [ -e "$AG_LOG.lent" ] || { : >"$AG_LOG.lent"; exec sleep 37; } ;; esac
case "$1" in
ps) [ "${AG_ACTIF:-0}" = 1 ] && echo adguardhome ;;
inspect) case "$*" in
	*State.Health.Status*) echo "${AG_SANTE:-healthy}" ;;
	*State.Running*) echo true ;;
	*Config.Image*) echo "adguard/adguardhome:latest|sha256:ancien" ;;
	*) echo sha256:ancien ;;
	esac ;;
image) [ "$2" = inspect ] && case "${AG_IMAGE_LOCALE:-0}" in
	1) case "$*" in *RepoDigests*) echo "adguard/adguardhome@sha256:neuf" ;; *) echo sha256:neuf ;; esac ;;
	2) case "$*" in *RepoDigests*) echo "adguard/adguardhome@sha256:ancien" ;; *) echo sha256:ancien ;; esac ;;
	*) exit 1 ;;
	esac ;;
esac
exit 0
STUB
printf '#!/bin/bash\necho "sudo $*" >>"$AG_LOG"\n[ "${AG_SUDO_KO:-0}" = 1 ] && exit 1\n[ "$1" = -n ] && shift\n[ "$1" = true ] && exit 0\nexec "$@"\n' >"$A/bin/sudo"
printf '#!/bin/bash\necho "curl $*" >>"$AG_LOG"\ncase "$*" in *http_code*) echo "${AG_HTTP:-302}" ;; *) exit 22 ;; esac\n' >"$A/bin/curl"
chmod +x "$A/bin/docker" "$A/bin/sudo" "$A/bin/curl"
lancer_ag() {  # lancer_ag [VAR=valeur...] : un passage du service, journal des appels dans $A/log
	: >"$A/log"; rm -rf "$BACKUP_ROOT/adguardhome"
	env PATH="$A/bin:$PATH" AG_LOG="$A/log" ADGUARDHOME_PROJET="$A/proj" "$@" \
		"$ROOT/bibliotheque/adguardhome/adguardhome.sh" >/dev/null 2>&1
}
# Mise a jour normale : image tiree, conteneur actif sur l'ancienne.
lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=1; rc=$?
check "adguardhome : mise a jour sans echec" eq "$rc" "0"
check "adguardhome : arret, sauvegarde par sudo tar, puis redemarrage dans cet ordre" \
	eq "$(grep -oE ' (stop|down) adguardhome$|^sudo -n tar|up -d adguardhome$' "$A/log" | tr '\n' ' ' | xargs)" \
	"stop adguardhome sudo -n tar down adguardhome up -d adguardhome"
check "adguardhome : l'archive contient conf/ avec son fichier" \
	grep -qx 'conf/AdGuardHome.yaml' <(tar tzf "$BACKUP_ROOT"/adguardhome/adguardhome_*.tar.gz)
check "adguardhome : tag latest transmis au compose" grep -q 'docker\[TAG=latest\] compose up ' "$A/log"
check "adguardhome : sonde HTTP par defaut sur le port 3000" grep -q 'curl .*http://127.0.0.1:3000/$' "$A/log"
check "adguardhome : redirection 302 de l'interface = sain" \
	grep -q 'code HTTP 302' "$LOG_DIR/adguardhome.log"
# Garde DNS : image cible absente en local apres le pull, conteneur actif.
lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=0; rc=$?
check "adguardhome : image cible absente, conteneur actif jamais arrete" \
	not grep -qE ' (down|up) |sudo -n tar' "$A/log"
check "adguardhome : image cible absente, le pull a ete tente" grep -qE ' pull adguardhome$' "$A/log"
check "adguardhome : image cible absente, echec signale (code 5)" eq "$rc" "5"
# sudo sans mot de passe indisponible : rien n'est touche, echec propre.
lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=1 AG_SUDO_KO=1; rc=$?
check "adguardhome : sudo refuse, arret net (code 1)" eq "$rc" "1"
check "adguardhome : sudo refuse, ni pull ni arret ni sauvegarde" not grep -qE 'compose|tar' "$A/log"
check "adguardhome : sudo refuse, raison au journal" grep -q 'sudo demande un mot de passe' "$LOG_DIR/adguardhome.log"
# ADGUARDHOME_SUDO=non : tar direct, sudo jamais appele.
lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=1 ADGUARDHOME_SUDO=non; rc=$?
check "adguardhome : ADGUARDHOME_SUDO=non, sauvegarde sans sudo" eq "$rc/$(grep -c sudo "$A/log")" "0/0"
# Interruption pendant la sauvegarde : le conteneur arrete est relance.
printf '#!/bin/bash\necho "tar" >>"$AG_LOG"\nexec sleep 37\n' >"$A/bin/tar"; chmod +x "$A/bin/tar"
: >"$A/log"; rm -rf "$BACKUP_ROOT/adguardhome"
env PATH="$A/bin:$PATH" AG_LOG="$A/log" ADGUARDHOME_PROJET="$A/proj" AG_ACTIF=1 AG_IMAGE_LOCALE=1 ADGUARDHOME_SUDO=non \
	bash "$ROOT/bibliotheque/adguardhome/adguardhome.sh" >/dev/null 2>&1 &
p=$!; for _ in $(seq 300); do grep -qx tar "$A/log" && break; sleep 0.1; done
for _ in 1 2 3 4 5 6; do kill -TERM "$p" 2>/dev/null; sleep 0.02; done   # signal repete : `timeout` relaie le sien
wait "$p"; rc=$?
check "interruption pendant la sauvegarde : conteneur relance, aucune archive laissee de cote" \
	eq "$rc/$(grep -oE ' (stop|start|down|up) ' "$A/log" | xargs)/$(find "$BACKUP_ROOT/adguardhome" -name '*.tar.gz' | wc -l)" "143/stop start/0"
# Sauvegarde trop longue : tar arrete, rien ne reste, version actuelle relancee.
lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=1 ADGUARDHOME_SUDO=non DELAI_SAUVEGARDE=1; rc=$?
check "sauvegarde trop longue : tar arrete, ni archive ni reste, service relance" \
	eq "$rc/$(grep -oE ' (stop|start|down|up) ' "$A/log" | xargs)/$(find "$BACKUP_ROOT/adguardhome" -type f | wc -l)/$(pgrep -fc '^sleep 37$')" "5/stop start/0/0"
rm "$A/bin/tar"
# Donnees que ce compte ne peut pas voir : jamais prises pour une absence.
if [ "$(id -u)" -ne 0 ]; then
	mkdir -p "$TMP/ferme/data"; chmod 000 "$TMP/ferme"
	for v in "refuse|1|non vide" "accorde|0|non vide"; do
		IFS='|' read -r cas code attendu <<<"$v"
		out="$(SUDO_TEST=$code TAR_CMD="sudo -n tar" bash -c 'source "$ACMECHANIC_HOME/lib/common.sh"
			sudo() { return "$SUDO_TEST"; }; if _aucune_donnee "$1" data; then echo vide; else echo "non vide"; fi' _ "$TMP/ferme")"
		check "sauvegarde par sudo, dossier ferme, sudo test $cas => pas pris pour vide" eq "$out" "$attendu"
	done
	chmod 700 "$TMP/ferme"
fi
val="$(DELAI_SAUVEGARDE=700 DELAI_PULL=5400 bash -c 'source "$1/lib/common.sh"; surveiller_au_moins() { echo "$1"; }; source "$1/config.sh"; echo "$DELAI_SERVICE"' _ "$ROOT" | xargs)"
check "DELAI_SAUVEGARDE, DELAI_PULL : le delai du service et le seuil de surveillance suivent" eq "$val" "7900 7300"
printf '#!/usr/bin/env bash\nsource "%s/lib/common.sh"; surveiller_au_moins 10; printf "%%s " "$SEUIL_FIGE"; surveiller_au_moins 5000; echo "$SEUIL_FIGE"\n' "$ROOT" >"$TMP/seuil.sh"
check "seuil de surveillance : releve, jamais abaisse" eq "$(bash "$TMP/seuil.sh" | tail -1)" "3600 5000"
# Forgejo : une branche nommee tmp ou log fait partie des donnees.
mkdir -p "$TMP/fj/data/gitea/"{log,tmp} "$TMP/fj/data/git/repositories/a/b.git/refs/heads/fix"
touch "$TMP/fj/data/gitea/"{log,tmp}/x "$TMP/fj/data/git/repositories/a/b.git/refs/heads/"{main,tmp,fix/log}
val="$(BACKUP_ROOT="$TMP/fjb" bash -c 'source "$1/lib/common.sh"; source "$1/config.sh"; source "$1/lib/backup.sh"
	eval "$(grep "^BACKUP_EXCLURE=" "$1/bibliotheque/forgejo/forgejo.sh")"
	creer_sauvegarde forgejo "$2" data >/dev/null 2>&1; tar tzf "$BACKUP_ROOT"/forgejo/*.tar.gz' _ "$ROOT" "$TMP/fj")"
check "forgejo : branches tmp et fix/log sauvegardees, journaux et temporaires exclus" eq \
	"$(grep -c 'refs/heads/\(main\|tmp\|fix/log\)$' <<<"$val")/$(grep -c 'gitea/\(log\|tmp\)' <<<"$val")" "3/0"
# <NOM>_SUDO : celui du service, pour tous ses conteneurs.
out="$(SERVICE_NAME=beszel DOCKER_PROJET=/p BESZEL_SUDO=oui bash -c 'source "$ACMECHANIC_HOME/lib/service.sh"
	sudo_disponible() { :; }; choisir_tag() { echo latest; }
	maintenir_service_docker() { echo "$2=${TAR_CMD:-tar}"; }
	docker_standard beszel a:b "" /d x; docker_standard beszel-agent a:b "" /d y; echo "apres=${TAR_CMD:-}"' 2>/dev/null | grep '=')"
check "beszel : BESZEL_SUDO vaut pour le hub et pour l'agent" eq "$(xargs <<<"$out")" "beszel=sudo -n tar beszel-agent=sudo -n tar apres="
# Reglages : canal et URL.
lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=1 ADGUARDHOME_CANAL=edge ADGUARDHOME_URL=http://192.0.2.10:8080/
check "adguardhome : ADGUARDHOME_CANAL pilote le tag du compose" grep -q 'docker\[TAG=edge\] compose up ' "$A/log"
check "adguardhome : ADGUARDHOME_URL pilote la sonde" grep -q 'curl .*http://192.0.2.10:8080/$' "$A/log"
# Modele de compose et documentation.
C="$ROOT/bibliotheque/adguardhome/docker-compose.yml"
check "adguardhome : compose, image pilotee par ADGUARDHOME_TAG" grep -qx '    image: adguard/adguardhome:${ADGUARDHOME_TAG:-latest}' "$C"
check "adguardhome : compose, container_name et reseau hote" \
	eq "$(grep -cxE '    container_name: adguardhome|    network_mode: host' "$C")" "2"
check "adguardhome : compose, healthcheck avec start_interval" grep -q 'start_interval: 5s' "$C"
check "adguardhome : compose, sonde DNS (nslookup), pas de port web fige" \
	eq "$(grep -v '^#' "$C" | grep -c 'nslookup')/$(grep -v '^#' "$C" | grep -cE 'wget|:3000|:80/')" "1/0"
# Conteneur unhealthy sur la bonne image : la gate le recree (coupure DNS) ;
# sain, il reste intact.
lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=2 AG_SANTE=unhealthy
check "adguardhome : conteneur unhealthy, recreation (d'ou une sonde independante du port web)" grep -qE ' down adguardhome$' "$A/log"
lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=2 AG_SANTE=healthy
check "adguardhome : conteneur sain sur la bonne image, ni arret ni recreation" not grep -qE ' (down|up) ' "$A/log"
# ADGUARDHOME_SUDO : seulement oui ou non.
for v in peut-etre OUI "oui non"; do
	lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=1 "ADGUARDHOME_SUDO=$v"; rc=$?
	check "adguardhome : ADGUARDHOME_SUDO invalide [$v] refuse avant toute action" \
		eq "$rc/$(grep -cE 'compose|tar' "$A/log")" "2/0"
done
# ADGUARDHOME_ELEMENTS : sauvegarde de work/ en plus, valeurs validees.
mkdir -p "$A/proj/work"; echo stats >"$A/proj/work/stats.db"
lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=1 "ADGUARDHOME_ELEMENTS=conf work"
check "adguardhome : ADGUARDHOME_ELEMENTS ajoute work/ a l'archive" \
	eq "$(tar tzf "$BACKUP_ROOT"/adguardhome/adguardhome_*.tar.gz | grep -cE '^(conf/AdGuardHome.yaml|work/stats.db)$')" "2"
lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=1
check "adguardhome : par defaut, seul conf/ est sauvegarde" \
	eq "$(tar tzf "$BACKUP_ROOT"/adguardhome/adguardhome_*.tar.gz | grep -c '^work')" "0"
for v in '../etc' '/etc' 'conf;id' '.' 'conf ..'; do
	lancer_ag AG_ACTIF=1 AG_IMAGE_LOCALE=1 "ADGUARDHOME_ELEMENTS=$v"; rc=$?
	check "adguardhome : ADGUARDHOME_ELEMENTS invalide [$v] refuse avant toute action" \
		eq "$rc/$(grep -cE 'compose|tar' "$A/log")" "2/0"
done
check "adguardhome : icone du cadre" grep -q '\[adguardhome\]=' "$ROOT/lib/tableau.sh"
for v in ADGUARDHOME_PROJET ADGUARDHOME_DONNEES ADGUARDHOME_URL ADGUARDHOME_CANAL ADGUARDHOME_SUDO; do
	check "adguardhome : $v dans acmechanic.conf.example" grep -q "$v" "$ROOT/acmechanic.conf.example"
done
check "adguardhome : ligne du tableau des services du README" grep -q '^| \[`adguardhome`\](adguardhome/) |' "$ROOT/bibliotheque/README.md"
check "adguardhome : reglage specifique ADGUARDHOME_SUDO dans le README" grep -q 'ADGUARDHOME_SUDO' "$ROOT/bibliotheque/README.md"
# Acmechanic interrompu tue l'etape en cours, PUIS le script du service.
printf '#!/bin/bash\nexit 1\n' >"$A/bin/tar"; chmod +x "$A/bin/tar"
for v in "up|1|starting|oui|stop down up start" "start|1|starting|non|stop start start"; do
	IFS='|' read -r lent image sante tar attendu <<<"$v"
	: >"$A/log"; rm -rf "$A/log.lent" "$BACKUP_ROOT/adguardhome"
	[ "$tar" = non ] || mv "$A/bin/tar" "$A/tar-ko"
	env PATH="$A/bin:$PATH" AG_LOG="$A/log" ADGUARDHOME_PROJET="$A/proj" AG_ACTIF=1 AG_IMAGE_LOCALE="$image" AG_SANTE="$sante" \
		AG_LENT="$lent" ADGUARDHOME_SUDO=non bash "$ROOT/bibliotheque/adguardhome/adguardhome.sh" >/dev/null 2>&1 &
	p=$!; for _ in $(seq 300); do [ -e "$A/log.lent" ] && break; sleep 0.1; done
	bash -c 'source "$ACMECHANIC_HOME/lib/common.sh"; _maintenance_tuer_arbre "$1"; sleep 0.5; kill -TERM "$1"' _ "$p"
	wait "$p"
	[ "$tar" = non ] || mv "$A/tar-ko" "$A/bin/tar"
	check "passage interrompu pendant « $lent » ($sante, tar : $tar) : service relance" \
		eq "$(grep -oE ' (stop|start|down|up) ' "$A/log" | xargs)" "$attendu"
done
rm "$A/bin/tar"

echo "mises a jour git (auto-mise a jour, depots-git)"
# Copie du dossier de travail dans un depot jetable + un amont nu.
G="$TMP/git"; mkdir -p "$G"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
nouveau_depot() {  # nouveau_depot <nom> [source] : clone <nom> + amont <nom>.git
	local n="$1" src="${2:-}"
	mkdir -p "$G/$n.src"
	if [ -n "$src" ]; then (cd "$src" && tar cf - --exclude=.git . ) | tar xf - -C "$G/$n.src"
	else echo v1 >"$G/$n.src/f"; fi
	git -C "$G/$n.src" init -q -b main && git -C "$G/$n.src" add -A && git -C "$G/$n.src" commit -qm v1
	git clone -q --bare "$G/$n.src" "$G/$n.git" && git clone -q "$G/$n.git" "$G/$n"
	git -C "$G/$n.src" remote add origin "$G/$n.git"
}
publier() {  # publier <nom> : un commit de plus dans l'amont
	echo "$RANDOM" >>"$G/$1.src/f" && git -C "$G/$1.src" add -A &&
		git -C "$G/$1.src" commit -qm suite && git -C "$G/$1.src" push -q origin main
}
nouveau_depot acm "$ROOT"; publier acm
mkdir -p "$TMP/vide"
# Reglages de ces tests : fichier utilisateur d'un XDG jetable (rendu a la fin de la section).
XCONF="$G/xdg/acmechanic/acmechanic.conf"; mkdir -p "$G/xdg/acmechanic"; export XDG_CONFIG_HOME="$G/xdg"
( cd "$G/acm" && SERVICES_DIR="$TMP/vide" ORDRE_DIR="$TMP/vide" ./acmechanic.sh --services >/dev/null 2>&1 )
check "auto-mise a jour : avance rapide appliquee" eq "$(git -C "$G/acm" rev-parse HEAD)" "$(git -C "$G/acm.git" rev-parse HEAD)"
publier acm; echo local >>"$G/acm/README.md"
( cd "$G/acm" && SERVICES_DIR="$TMP/vide" ORDRE_DIR="$TMP/vide" ./acmechanic.sh --services >/dev/null 2>&1 )
check "auto-mise a jour : modifications locales preservees" not test "$(git -C "$G/acm" rev-parse HEAD)" = "$(git -C "$G/acm.git" rev-parse HEAD)"
git -C "$G/acm" checkout -q README.md
nouveau_depot outil; publier outil
nouveau_depot sale; publier sale; echo local >>"$G/sale/f"
printf 'DEPOTS_GIT=%s %s %s\nCHEZMOI_VERIFIER=non\n' "$G/outil" "$G/sale" "$G/acm" >"$XCONF"
env -u ACMECHANIC_HOME "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1; rc=$?
out="$(cat "$LOG_DIR/depots-git.log")"
check "depots-git : code 0" eq "$rc" "0"
check "depots-git : depot propre mis a jour" eq "$(git -C "$G/outil" rev-parse HEAD)" "$(git -C "$G/outil.git" rev-parse HEAD)"
check "depots-git : depot modifie laisse intact" grep -q 'sale : 1 commit(s) disponible(s), non appliques' <<<"$out"
check "depots-git : Acmechanic laisse a l'auto-mise a jour" grep -q 'se met a jour lui-meme' <<<"$out"
# Unite systemd en cours (oneshot : etat « activating », is-active rend 3) :
# avance rapide reportee, cle ecrite avec « / » final ; etat illisible :
# reportee ; unites inactives ou en echec : appliquee ; deux cles pour un
# meme depot : unites reunies ; cle sans depot, unite inconnue, timer :
# signales ; tableau non associatif : arret, rien n'avance.
nouveau_depot occupe; publier occupe
nouveau_depot muet; publier muet
publier outil
mkdir -p "$G/bin"
cat >"$G/bin/systemctl" <<'EOF'
#!/bin/sh
if [ "$1 $2 $3 $4 $5 $6" = "--user show -p LoadState --value --" ]; then
	case "$7" in inconnue.service) echo not-found ;; *) echo loaded ;; esac
	exit 0
fi
[ "$1 $2 $3" = "--user is-active --" ] || exit 1
case "$4" in
	occupe.service) echo activating ;;
	echec.service) echo failed ;;
	vide.service) ;;
	*) echo inactive ;;
esac
exit 3
EOF
chmod +x "$G/bin/systemctl"
{
	printf 'DEPOTS_GIT=%s %s %s\nCHEZMOI_VERIFIER=non\n' "$G/occupe" "$G/outil" "$G/muet"
	printf 'DEPOTS_GIT_UNITES[%s/]=libre.service\nDEPOTS_GIT_UNITES[%s]=occupe.service\nDEPOTS_GIT_UNITES[%s]=libre.service echec.service inconnue.service\nDEPOTS_GIT_UNITES[%s]=vide.service\nDEPOTS_GIT_UNITES[%s]=x.timer\n' \
		"$G/occupe" "$G/occupe" "$G/outil" "$G/muet" "$G/nulle/part"
} >"$XCONF"
PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1; rc=$?
out="$(cat "$LOG_DIR/depots-git.log")"
check "depots-git : code 0 avec unites" eq "$rc" "0"
check "depots-git : unite en cours, avance rapide reportee" not test "$(git -C "$G/occupe" rev-parse HEAD)" = "$(git -C "$G/occupe.git" rev-parse HEAD)"
check "depots-git : report dit au journal" grep -q 'occupe -- ignore : avance rapide reportee : occupe.service en cours (activating), 1 commit(s) en attente' <<<"$out"
check "depots-git : etat illisible, avance rapide reportee" grep -q 'muet -- ignore : avance rapide reportee : vide.service : etat illisible (systemctl --user injoignable ?)' <<<"$out"
check "depots-git : unites inactives ou en echec, avance rapide appliquee" eq "$(git -C "$G/outil" rev-parse HEAD)" "$(git -C "$G/outil.git" rev-parse HEAD)"
check "depots-git : cle sans depot signalee" grep -q "DEPOTS_GIT_UNITES : $G/nulle/part ne correspond a aucun depot" <<<"$out"
check "depots-git : unite inconnue signalee" grep -q 'DEPOTS_GIT_UNITES : unite inconnue.service inconnue de systemd --user' <<<"$out"
check "depots-git : timer signale" grep -q 'DEPOTS_GIT_UNITES : x.timer est un timer, toujours actif' <<<"$out"
# Une variable d'environnement (chaine, pas un tableau) ne fait pas une table.
printf 'DEPOTS_GIT=%s\nCHEZMOI_VERIFIER=non\n' "$G/occupe" >"$XCONF"
PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME DEPOTS_GIT_UNITES="$G/occupe=occupe.service" "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1; rc=$?
check "depots-git : tableau non associatif, arret" eq "$rc" "2"
check "depots-git : tableau non associatif, dit au journal" grep -q 'DEPOTS_GIT_UNITES doit etre un tableau associatif' "$LOG_DIR/depots-git.log"
check "depots-git : tableau non associatif, rien n'avance" not test "$(git -C "$G/occupe" rev-parse HEAD)" = "$(git -C "$G/occupe.git" rev-parse HEAD)"
# DEPOTS_GIT_RELANCER : apres une avance rapide (cle avec « / » final), ses
# unites sont redemarrees (try-restart) sur le nouveau code, un echec compte
# et propose une action ; depot a jour, avance reportee ou merge en echec
# (historique diverge) : aucun redemarrage ; cle sans depot, unite inconnue
# (try-restart rend 5, comme le vrai) : signalees ; tableau non associatif :
# arret.
nouveau_depot web; publier web
nouveau_depot statique
nouveau_depot diverge; publier diverge; echo local >>"$G/diverge/f"; git -C "$G/diverge" commit -qam local
cat >"$G/bin/systemctl" <<'EOF'
#!/bin/sh
if [ "$1 $2 $3 $4 $5 $6" = "--user show -p LoadState --value --" ]; then
	case "$7" in inconnue.service) echo not-found ;; *) echo loaded ;; esac
	exit 0
fi
if [ "$1 $2 $3" = "--user try-restart --" ]; then
	echo "$4" >>"$RELANCES"
	[ "$4" = web.service ] && git -C "$WEB_DEPOT" rev-parse HEAD >"$RELANCES.head"
	case "$4" in rate.service) exit 1 ;; inconnue.service) exit 5 ;; esac
	exit 0
fi
[ "$1 $2 $3" = "--user is-active --" ] || exit 1
case "$4" in occupe.service) echo activating ;; *) echo inactive ;; esac
exit 3
EOF
{
	printf 'DEPOTS_GIT=%s %s %s %s\nCHEZMOI_VERIFIER=non\n' "$G/web" "$G/statique" "$G/occupe" "$G/diverge"
	printf 'DEPOTS_GIT_UNITES[%s]=occupe.service\n' "$G/occupe"
	printf 'DEPOTS_GIT_RELANCER[%s/]=web.service rate.service inconnue.service\nDEPOTS_GIT_RELANCER[%s]=jamais.service\nDEPOTS_GIT_RELANCER[%s]=jamais.service\nDEPOTS_GIT_RELANCER[%s]=jamais.service\nDEPOTS_GIT_RELANCER[%s]=x.service\n' \
		"$G/web" "$G/statique" "$G/occupe" "$G/diverge" "$G/nulle/part"
} >"$XCONF"
export RELANCES="$G/relances" WEB_DEPOT="$G/web"; : >"$RELANCES"
PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1; rc=$?
out="$(cat "$LOG_DIR/depots-git.log")"
check "depots-git relancer : avance rapide appliquee" eq "$(git -C "$G/web" rev-parse HEAD)" "$(git -C "$G/web.git" rev-parse HEAD)"
check "depots-git relancer : unites redemarrees, rien d'autre" eq "$(tr '\n' ' ' <"$RELANCES")" "web.service rate.service inconnue.service "
check "depots-git relancer : redemarrage sur le nouveau code" eq "$(cat "$RELANCES.head")" "$(git -C "$G/web.git" rev-parse HEAD)"
check "depots-git relancer : echec du redemarrage compte" not test "$rc" -eq 0
check "depots-git relancer : echec dit au journal" grep -q 'web : redemarrage de rate.service -- echec' <<<"$out"
check "depots-git relancer : echec, action proposee" grep -q 'web : rate.service non redemarre apres l.avance rapide .* -> systemctl --user restart -- rate.service' <<<"$out"
check "depots-git relancer : cle sans depot signalee" grep -q "DEPOTS_GIT_RELANCER : $G/nulle/part ne correspond a aucun depot" <<<"$out"
check "depots-git relancer : unite inconnue signalee" grep -q 'DEPOTS_GIT_RELANCER : unite inconnue.service inconnue de systemd --user' <<<"$out"
printf 'DEPOTS_GIT=%s\nCHEZMOI_VERIFIER=non\n' "$G/web" >"$XCONF"
PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME DEPOTS_GIT_RELANCER="web.service" "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1; rc=$?
check "depots-git relancer : tableau non associatif, arret" eq "$rc" "2"
check "depots-git relancer : tableau non associatif, dit au journal" grep -q 'DEPOTS_GIT_RELANCER doit etre un tableau associatif' "$LOG_DIR/depots-git.log"
unset RELANCES WEB_DEPOT
# Branche extraite autre que la branche par defaut de l'amont (developpement en
# cours dans le clone) : pas d'avance rapide, meme si elle suit une branche amont.
nouveau_depot travail; git -C "$G/travail" checkout -q -b essai --track origin/main; publier travail
# Source chezmoi en retard : l'action proposee tire le depot sans rien appliquer
# (`chezmoi update` appliquerait tout et ecraserait les fichiers modifies a la main).
nouveau_depot cz; publier cz; mv "$G/cz" "$G/c z"
cat >"$G/bin/chezmoi" <<EOF2
#!/bin/sh
case "\$1" in source-path) echo "$G/c z" ;; status) ;; esac
EOF2
chmod +x "$G/bin/chezmoi"
printf 'DEPOTS_GIT=%s\nCHEZMOI_VERIFIER=oui\n' "$G/travail" >"$XCONF"
PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1
out="$(cat "$LOG_DIR/depots-git.log")"
check "depots-git : branche autre que celle par defaut, pas d'avance rapide" not test "$(git -C "$G/travail" rev-parse HEAD)" = "$(git -C "$G/travail.git" rev-parse HEAD)"
check "depots-git : branche autre que celle par defaut, dit au journal" grep -q "travail -- ignore : branche essai extraite, pas main" <<<"$out"
check "depots-git : chezmoi en retard, action sans apply, chemin cite" grep -qF "chezmoi : 1 commit(s) en attente dans le depot source -> git -C $(printf %q "$G/c z") pull --ff-only" <<<"$out"
check "depots-git : chezmoi update jamais propose" not grep -q 'chezmoi update' <<<"$out"
check "depots-git : chezmoi, source non modifiee" not test "$(git -C "$G/c z" rev-parse HEAD)" = "$(git -C "$G/cz.git" rev-parse HEAD)"
# Verrou par clone : un autre service (acmefrag met a jour son clone) qui tient
# deja le depot => pas de fetch ni d'avance rapide en parallele ; on attend au
# plus VERROU_DEPOT_ATTENTE s, puis l'etape est ignoree.
nouveau_depot pris; publier pris
verrou_pris="$(git -C "$G/pris" rev-parse --absolute-git-dir)/acmechanic-maj.lock"
flock -x "$verrou_pris" sleep 30 & tient=$!
for _ in $(seq 50); do flock -n "$verrou_pris" true || break; sleep 0.1; done  # attendre que le verrou soit tenu
printf 'DEPOTS_GIT=%s\nCHEZMOI_VERIFIER=non\nVERROU_DEPOT_ATTENTE=1\n' "$G/pris" >"$XCONF"
PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1
pkill -P "$tient" 2>/dev/null; kill "$tient" 2>/dev/null; wait "$tient" 2>/dev/null  # sleep, fils de flock, tient aussi le verrou
check "depots-git : clone tenu par un autre service, pas d'avance rapide" not test "$(git -C "$G/pris" rev-parse HEAD)" = "$(git -C "$G/pris.git" rev-parse HEAD)"
check "depots-git : clone tenu, dit au journal" grep -q "pris -- ignore : depot en cours de mise a jour par un autre service" "$LOG_DIR/depots-git.log"
PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1
check "depots-git : verrou libre, avance rapide" eq "$(git -C "$G/pris" rev-parse HEAD)" "$(git -C "$G/pris.git" rev-parse HEAD)"
# Le verrou d'un clone n'est pas herite par les processus lances par etape : un
# processus detache (maintenance automatique de git) le garderait apres le service.
out="$(bash -c 'SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"
verrou_depot "$1" || exit 9
run_etape "detache" 10 bash -c "setsid sleep 3 >/dev/null 2>&1 </dev/null &" >/dev/null 2>&1
liberer_depot
if flock -n "$2" true; then echo libre; else echo tenu; fi' _ "$G/pris" "$verrou_pris" 2>/dev/null)"
check "verrou d'un clone : pas herite par les fils d'une etape" eq "$out" "libre"
# Chemin qui n'est pas un depot git : dit tel quel (le verrou ne s'en mele pas).
mkdir -p "$G/pas-git"
printf 'DEPOTS_GIT=%s\nCHEZMOI_VERIFIER=non\n' "$G/pas-git" >"$XCONF"
PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1
check "depots-git : chemin non git, dit tel quel" grep -q "pas-git -- ignore : pas un depot git" "$LOG_DIR/depots-git.log"
# Attente du verrou non entiere : verrou impossible, dit au journal, rien n'avance.
publier pris
printf 'DEPOTS_GIT=%s\nCHEZMOI_VERIFIER=non\nVERROU_DEPOT_ATTENTE=dix\n' "$G/pris" >"$XCONF"
PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1
check "depots-git : attente non entiere, verrou impossible" grep -q "pris -- ignore : verrou du depot impossible a prendre" "$LOG_DIR/depots-git.log"
check "depots-git : attente non entiere, rien n'avance" not test "$(git -C "$G/pris" rev-parse HEAD)" = "$(git -C "$G/pris.git" rev-parse HEAD)"
# Branche qui suit une branche locale (amont « . ») : branche de travail, ignoree.
nouveau_depot local; git -C "$G/local" checkout -q -b loc --track main
printf 'DEPOTS_GIT=%s\nCHEZMOI_VERIFIER=non\n' "$G/local" >"$XCONF"
: >"$G/att-dg"
ACMECHANIC_ATTENTION_FICHIER="$G/att-dg" PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1
check "depots-git : amont local, branche de travail ignoree" grep -q "local -- ignore : branche loc suit une branche locale" "$LOG_DIR/depots-git.log"
check "depots-git : amont local, pas de point d'attention" not test -s "$G/att-dg"
# Amont sans branche par defaut connue : point d'attention (sinon il ne bougerait plus, en silence).
nouveau_depot sanshead; publier sanshead; git -C "$G/sanshead" remote set-head origin -d; mv "$G/sanshead" "$G/sans;head"
printf 'DEPOTS_GIT=%s\nCHEZMOI_VERIFIER=non\n' "$G/sans;head" >"$XCONF"
: >"$G/att-dg"
ACMECHANIC_ATTENTION_FICHIER="$G/att-dg" PATH="$G/bin:$PATH" env -u ACMECHANIC_HOME "$G/acm/bibliotheque/depots-git/depots-git.sh" >/dev/null 2>&1
check "depots-git : branche par defaut inconnue, point d'attention" grep -q "sans;head : branche par defaut de origin inconnue" "$G/att-dg"
check "depots-git : branche par defaut inconnue, commande citee" grep -qF "git -C $(printf %q "$G/sans;head") remote set-head origin --auto" "$G/att-dg"

export XDG_CONFIG_HOME="$TMP/xdg-vide"

echo "acmefrag (bouchons)"
B="$TMP/bouchons"; mkdir -p "$B"
out="$(ACMEFRAG_DOSSIER="$TMP/absent" "$ROOT/bibliotheque/acmefrag/acmefrag.sh" 2>&1)"; rc=$?
check "acmefrag : absent => ignore, code 0" eq "$rc" "0"
# Sante du disque : faux AcmeFrag ; --health rend AF_SANTE_RC et son bilan JSON (AF_BILAN)
AFD="$TMP/af"; mkdir -p "$AFD" "$TMP/mon disque"
cat >"$AFD/AcmeFrag.sh" <<'EOS'
#!/bin/sh
echo "$*" >>"$AF_LOG"
case "$*" in
*--version*) echo "acmefrag ${AF_VERSION:-5.0.0}" ;;
*--health*) sleep "${AF_SANTE_DUREE:-0}"; echo "   detail" >&2
	printf '{"health":"x","attributes":{"overall_assessment":"%s","reallocated_sectors":48,"pending_sectors":null},"exit":0}\n' "${AF_BILAN:-PASSED}"
	exit "${AF_SANTE_RC:-0}" ;;
*--dry-run*) exit "${AF_MESURE_RC:-0}" ;;
esac
exit 0
EOS
chmod +x "$AFD/AcmeFrag.sh"
# sudo bouchonne : AF_SUDO=non simule un sudo qui demande un mot de passe
mkdir -p "$TMP/af-bin"
printf '#!/bin/sh\n[ "${AF_SUDO:-oui}" = oui ]\n' >"$TMP/af-bin/sudo"; chmod +x "$TMP/af-bin/sudo"
# id bouchonne : AF_UID force « id -u » (cas root testable sans etre root)
printf '#!/bin/sh\n[ "$1" = -u ] && [ -n "${AF_UID:-}" ] && { echo "$AF_UID"; exit 0; }\nexec %s "$@"\n' "$(command -v id)" >"$TMP/af-bin/id"
chmod +x "$TMP/af-bin/id"
sante() { # sante <code de --health> [VAR=valeur...] : lance le service, renvoie son code
	local c="$1"; shift
	: >"$TMP/af.log"; : >"$TMP/att-af"; : >"$LOG_DIR/acmefrag.log"
	env PATH="$TMP/af-bin:$PATH" AF_SANTE_RC="$c" AF_LOG="$TMP/af.log" ACMEFRAG_DOSSIER="$AFD" ACMEFRAG_CIBLE= \
		ACMEFRAG_SANTE_CIBLE="$TMP/mon disque" ACMECHANIC_ATTENTION_FICHIER="$TMP/att-af" "$@" \
		"$ROOT/bibliotheque/acmefrag/acmefrag.sh" >"$TMP/af.out" 2>&1
}
# Clone AcmeFrag sur une branche de travail : pas de mise a jour automatique.
nouveau_depot af-git "$AFD"; git -C "$G/af-git" checkout -q -b essai --track origin/main; publier af-git
sante 0 ACMEFRAG_DOSSIER="$G/af-git"
check "acmefrag : branche de travail extraite, pas de mise a jour" not test "$(git -C "$G/af-git" rev-parse HEAD)" = "$(git -C "$G/af-git.git" rev-parse HEAD)"
check "acmefrag : branche de travail, dit au journal" grep -q "AcmeFrag : mise a jour -- ignore : branche essai extraite, pas main" "$LOG_DIR/acmefrag.log"
# Clone d'AcmeFrag tenu par un autre service (depots-git) : pas de mise a jour.
nouveau_depot af-v "$AFD"; publier af-v
verrou_af="$(git -C "$G/af-v" rev-parse --absolute-git-dir)/acmechanic-maj.lock"
flock -x "$verrou_af" sleep 30 & tient=$!
for _ in $(seq 50); do flock -n "$verrou_af" true || break; sleep 0.1; done
sante 0 ACMEFRAG_DOSSIER="$G/af-v" VERROU_DEPOT_ATTENTE=1
pkill -P "$tient" 2>/dev/null; kill "$tient" 2>/dev/null; wait "$tient" 2>/dev/null
check "acmefrag : clone tenu, pas de mise a jour" not test "$(git -C "$G/af-v" rev-parse HEAD)" = "$(git -C "$G/af-v.git" rev-parse HEAD)"
check "acmefrag : clone tenu, dit au journal" grep -q "AcmeFrag : mise a jour -- ignore : depot en cours de mise a jour par un autre service" "$LOG_DIR/acmefrag.log"
git -C "$G/af-git" checkout -q main; git -C "$G/af-git" remote set-head origin -d
sante 0 ACMEFRAG_DOSSIER="$G/af-git"
check "acmefrag : branche par defaut inconnue, point d'attention" grep -qF "git -C $G/af-git remote set-head origin --auto" "$TMP/att-af"
sante 12; rc=$?
check "acmefrag sante : alerte => point d'attention, pas un echec" eq "$rc" "0"
check "acmefrag sante : --health lance sur la cible" grep -q -- "$TMP/mon disque --health" "$TMP/af.log"
check "acmefrag sante : bilan, commande, pourquoi et attendu" \
	eq "$(awk -F '\037' '$2 ~ /realloues 48, en attente \?/ && $3 ~ /--health/ && $4 != "" && $5 != "" {n++} END {print n+0}' "$TMP/att-af")" "1"
cmd="$(awk -F '\037' 'NR == 1 {print $3}' "$TMP/att-af")"
check "acmefrag sante : commande proposee executable" \
	env AF_LOG=/dev/null bash -c '[ -n "$1" ] && eval "${1%--health}--version" | grep -q 5.0.0' _ "$cmd"
check "acmefrag sante : commande proposee, cible en un seul argument" \
	bash -c 'c=$1 e=$2; eval "set -- $c"; [ "$#/$2/$3" = "3/$e/--health" ]' _ "$cmd" "$TMP/mon disque"
sante 12 AF_BILAN='pi\u001fege\u001b[31m'; rc=$?
check "acmefrag sante : bilan hostile nettoye (5 champs, sans controle)" \
	eq "$(awk -F '\037' '{print NF}' "$TMP/att-af")/$(LC_ALL=C grep -c $'\033' "$TMP/att-af")" "5/0"
sante 0; rc=$?
check "acmefrag sante : disque sain => OK avec le bilan, rien a signaler" \
	eq "$rc/$(wc -c <"$TMP/att-af")/$(grep -c '^✓ AcmeFrag : sante du disque : bilan PASSED, secteurs realloues 48' "$TMP/af.out")" "0/0/1"
sante 0 ACMECHANIC_LANG=en; rc=$?
check "acmefrag sante : disque sain => OK aussi en anglais" \
	eq "$rc/$(grep -c '^✓ AcmeFrag: .*overall PASSED, reallocated sectors 48' "$TMP/af.out")" "0/1"
sante 0 AF_BILAN=FAILED; rc=$?
check "acmefrag sante : FAILED deja signale => journal seulement, jamais OK" \
	eq "$rc/$(wc -c <"$TMP/att-af")/$(grep -c 'INFO .*bilan FAILED' "$LOG_DIR/acmefrag.log")/$(grep -c 'FAILED' "$TMP/af.out")" "0/0/1/0"
sante 13; rc=$?
check "acmefrag sante : mesure impossible => ignoree avec la raison, code 0" \
	eq "$rc/$(wc -c <"$TMP/att-af")/$(grep -c 'sante du disque -- ignore : mesure impossible' "$LOG_DIR/acmefrag.log")" "0/0/1"
sante 0 AF_VERSION=4.2.0 ACMEFRAG_CIBLE="$TMP/mon disque"; rc=$?
check "acmefrag : version avant 5.0 => ignoree, ni mesure ni sante lancees" \
	eq "$rc/$(grep -c 'ignore : AcmeFrag 5.0 ou plus requis' "$LOG_DIR/acmefrag.log")/$(grep -c -e --dry-run -e --health "$TMP/af.log")" "0/1/0"
sante 2; rc=$?
check "acmefrag sante : code 2 (configuration) => echec" eq "$rc" "5"
sante 12 AF_BILAN="$(printf 'x%.0s' {1..400})"; rc=$?
check "acmefrag sante : bilan borne a 300 caracteres" \
	eq "$(awk -F '\037' '{m = $2; sub(/^AcmeFrag : sante du disque degradee : /, "", m); print length(m)}' "$TMP/att-af")" "300"
sante 12 AF_UID=1000 AF_SUDO=non; rc=$?
check "acmefrag sante : sudo avec mot de passe => ignoree, AcmeFrag non lance" \
	eq "$rc/$(grep -c -- --health "$TMP/af.log")/$(grep -c 'ignore : sudo demande un mot de passe' "$LOG_DIR/acmefrag.log")" "0/0/1"
sante 0 AF_UID=1000 AF_SUDO=non ACMEFRAG_CIBLE="$TMP/mon disque"; rc=$?
check "acmefrag mesure : sudo avec mot de passe => ignoree, AcmeFrag non lance" \
	eq "$rc/$(grep -c -e --dry-run -e --health "$TMP/af.log")/$(grep -c 'mesure -- ignore : sudo demande un mot de passe' "$LOG_DIR/acmefrag.log")/$(grep -c 'ignore : sudo demande un mot de passe' "$LOG_DIR/acmefrag.log")" "0/0/1/2"
sante 0 AF_UID=0 AF_SUDO=non ACMEFRAG_CIBLE="$TMP/mon disque"; rc=$?
check "acmefrag : en root, sudo non consulte, mesure et sante lancees" \
	eq "$rc/$(grep -c -e --dry-run -e --health "$TMP/af.log")" "0/2"
sante 0 ACMEFRAG_CIBLE="$TMP/mon disque"
check "acmefrag sante : apres la mesure --dry-run (disque deja reveille)" \
	eq "$(grep -n -e --dry-run -e --health "$TMP/af.log" | cut -d: -f2- | sed -E 's/.*(--dry-run|--health).*/\1/' | tr '\n' ' ')" "--dry-run --health "
sante 0 AF_SANTE_DUREE=3 ACMEFRAG_DELAI_SANTE=1; rc=$?
check "acmefrag sante : delai depasse => echec" eq "$([ "$rc" -ne 0 ] && echo echec)/$(grep -c 'trop longue' "$LOG_DIR/acmefrag.log")" "echec/1"
sante 1; rc=$?
check "acmefrag sante : erreur d'AcmeFrag => echec" not eq "$rc" "0"
sante 8; rc=$?
check "acmefrag sante : installation non sure (code 8) => echec explique" \
	eq "$([ "$rc" -ne 0 ] && echo echec)/$(grep -c 'sante du disque refusee : installation d.AcmeFrag non sure' "$LOG_DIR/acmefrag.log")" "echec/1"
sante 0 ACMEFRAG_CIBLE="$TMP/mon disque" AF_MESURE_RC=8; rc=$?
check "acmefrag mesure : installation non sure (code 8) => echec explique, pas ignoree" \
	eq "$([ "$rc" -ne 0 ] && echo echec)/$(grep -c 'mesure refusee : installation d.AcmeFrag non sure' "$LOG_DIR/acmefrag.log")/$(grep -c 'mesure -- ignore' "$LOG_DIR/acmefrag.log")" "echec/1/0"
sante 0 ACMEFRAG_CIBLE="$TMP/mon disque" AF_MESURE_RC=10; rc=$?
check "acmefrag mesure : refus de securite (code 10) => ignoree, code 0" \
	eq "$rc/$(grep -c 'mesure -- ignore : refus de securite' "$LOG_DIR/acmefrag.log")" "0/1"
sante 0 ACMEFRAG_CIBLE="$TMP/mon disque" AF_MESURE_RC=1; rc=$?
check "acmefrag mesure : echec generique (code 1) => etape en echec, pas ignoree" \
	eq "$([ "$rc" -ne 0 ] && echo echec)/$(grep -c 'mesure en echec' "$LOG_DIR/acmefrag.log")/$(grep -c 'mesure -- ignore' "$LOG_DIR/acmefrag.log")" "echec/1/0"
sante 0 ACMEFRAG_SANTE_CIBLE="$TMP/debranche"; rc=$?
check "acmefrag sante : cible absente => ignoree, code 0" eq "$rc/$(grep -c -- --health "$TMP/af.log")" "0/0"
: >"$TMP/af.log"
env -u ACMEFRAG_SANTE_CIBLE PATH="$TMP/af-bin:$PATH" AF_LOG="$TMP/af.log" ACMEFRAG_DOSSIER="$AFD" ACMEFRAG_CIBLE="$TMP/mon disque" \
	ACMECHANIC_ATTENTION_FICHIER="$TMP/att-af" "$ROOT/bibliotheque/acmefrag/acmefrag.sh" >/dev/null 2>&1
check "acmefrag sante : cible par defaut = ACMEFRAG_CIBLE" grep -q -- "$TMP/mon disque --health" "$TMP/af.log"
sante 0 ACMEFRAG_SANTE_CIBLE= ACMEFRAG_CIBLE="$TMP/mon disque"; rc=$?
check "acmefrag sante : desactivee si cible vide, meme avec ACMEFRAG_CIBLE" eq "$rc/$(grep -c -- --health "$TMP/af.log")" "0/0"

echo "espace reel, meme_fs, noter_bilan (lib/common.sh)"
H="$TMP/hl"; mkdir -p "$H/a" "$H/b"
head -c 1048576 /dev/zero >"$H/a/fichier"; ln "$H/a/fichier" "$H/b/lien"
out="$(bash -c 'SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"
	echo "$(espace_reel "$1/a/fichier") $(espace_reel "$1/a/fichier" "$1/b/lien") $(espace_reel "$1/b/lien" "$1/a/fichier") $(espace_reel) $(espace_reel "$1/absent")"
	echo "$(espace_reel_h "$1/a/fichier") $(meme_fs "$1/a" "$1/b" && echo meme) $(meme_fs / /proc || echo autre) $(meme_fs "$1" "$1/absent" || echo absent)"
	noter_bilan "cle" "valeur"; ACMECHANIC_VERBOSITE=2 RAPPORT_COMPACT=non rapport_final B | grep -c "^  cle .*info .*valeur"
	echo "$NB_OK$NB_ECHEC$NB_IGNORE$NB_INCHANGE"' _ "$H" 2>/dev/null)"
check "espace_reel : fichier + lien physique comptes une fois, meme sur deux chemins" \
	eq "$(sed -n 1p <<<"$out")" "1024 1024 1024 0 0"
check "espace_reel_h lisible ; meme_fs vrai sur le meme FS, faux sur /proc ou un chemin absent" \
	eq "$(sed -n 2p <<<"$out")" "1.0 Mio meme autre absent"
check "noter_bilan : ligne INFO du bilan, aucun compteur d'etape touche" eq "$(sed -n '3,4p' <<<"$out" | tr '\n' /)" "1/0000/"

echo "nettoyage : vignettes anciennes (bouchons)"
NH="$TMP/nh"; mkdir -p "$NH/.cache/thumbnails/sous-dossier" "$NH/logs/nettoyage"
echo v >"$NH/.cache/thumbnails/vieille.png"; echo v >"$NH/.cache/thumbnails/sous-dossier/vieille-2.png"; echo v >"$NH/.cache/thumbnails/recente.png"
touch -a -d '200 days ago' "$NH/.cache/thumbnails/vieille.png" "$NH/.cache/thumbnails/sous-dossier/vieille-2.png"
HOME="$NH" LOG_DIR="$NH/logs/nettoyage" NETTOYAGE_DOCKER=non NETTOYAGE_JOURNAL=non NETTOYAGE_PAQUETS=non \
	NETTOYAGE_VIGNETTES_JOURS=90 "$ROOT/bibliotheque/nettoyage/nettoyage.sh" >/dev/null 2>&1; rc=$?
check "nettoyage : vignettes anciennes supprimees (sous-dossier compris), recente gardee" \
	eq "$rc/$(test -e "$NH/.cache/thumbnails/vieille.png" && echo reste)/$(test -e "$NH/.cache/thumbnails/sous-dossier/vieille-2.png" && echo reste)/$(test -e "$NH/.cache/thumbnails/recente.png" && echo gardee)" "0///gardee"

echo "flatpak : coupure et relance controlee (bouchons)"
# Faux flatpak/systemctl/systemd-run : chaque appel est note dans $FK/journal.
# $FK/actif : nombre de `flatpak ps` qui voient encore le client ;
# $FK/lecteur : nombre de lectures « active » de l'unite de la minuterie.
FK="$TMP/fk"
mkdir -p "$FK/bin"
cat >"$FK/bin/flatpak" <<'EOS'
#!/bin/bash
echo "flatpak $*" >>"$FK/journal"
case "$1" in
remote-ls) [[ "$*" == *--user* ]] || exit 0
	printf 'Client\torg.exemple.Client\t2.0\n'
	[ "$FSC" = gros ] && seq 20000 | sed 's/^/runtime.Filler.Ligne/'
	exit 0 ;;
ps) n=$(cat "$FK/actif"); if [ "$n" -gt 0 ]; then echo org.exemple.Client; echo $((n - 1)) >"$FK/actif"; fi; exit 0 ;;
kill) [ "$FSC" = tenace ] || echo 0 >"$FK/actif"; exit 0 ;;
list) { [[ "$FSC" == systeme* ]] && [[ "$*" == *--user* ]]; } || echo org.exemple.Client; exit 0 ;;
uninstall) exit 0 ;;
update) [ "$FSC" = interrompu ] && [[ "$*" == *--user* ]] && kill -TERM "$(cat "$FK/pid")"; exit 0 ;;
*) exit 0 ;;
esac
EOS
cat >"$FK/bin/systemctl" <<'EOS'
#!/bin/bash
echo "systemctl $*" >>"$FK/journal"
case "$*" in
*"show -p LoadState --value lecteur.timer") [ "$FSC" = bus ] && exit 1; echo loaded ;;
*"show -p ActiveState --value lecteur.timer") [ "$FSC" = bus ] && exit 1
	if [ "$FSC" = arretee ]; then echo inactive; else echo active; fi ;;
*"show -p Unit --value lecteur.timer") echo lecteur.service ;;
*"show -p ActiveState --value lecteur.service")
	n=$(cat "$FK/lecteur"); if [ "$n" -gt 0 ]; then echo active; [ "$n" -lt 900 ] && echo $((n - 1)) >"$FK/lecteur"; else echo inactive; fi ;;
esac
exit 0
EOS
cat >"$FK/bin/systemd-run" <<'EOS'
#!/bin/bash
echo "systemd-run $*" >>"$FK/journal"
echo "ARGS $(printf '[%s]' "$@")" >>"$FK/journal"
for fd in 9; do [ -e "/proc/$$/fd/$fd" ] && echo "FD-HERITE $fd" >>"$FK/journal"; done
case "$*" in *--on-active*) exit 0 ;; esac
if [ "$FSC" = meurt ]; then echo 2 >"$FK/actif"; else echo 999 >"$FK/actif"; fi
exit 0
EOS
# sleep : instantane pour les attentes du service (< 60 s), reel pour les
# minuteries de run_etape (delais de ses etapes).
printf '#!/bin/sh\n[ "${1%%%%.*}" -ge 60 ] 2>/dev/null && exec %s "$1"\nexit 0\n' "$(command -v sleep)" >"$FK/bin/sleep"
printf '#!/bin/sh\nexit 1\n' >"$FK/bin/pgrep"
# sudo : refuse, sauf pour les scenarios « systeme* » et « reserve » (mise a jour --system).
printf '#!/bin/sh\ncase "$FSC" in systeme*|reserve) ;; *) exit 1 ;; esac\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$FK/bin/sudo"
chmod +x "$FK/bin/"*
flatpak_svc() {  # [LECTEUR=n] flatpak_svc <scenario> [ligne de conf...] : un passage du service, renvoie son code
	local sc="$1" maison="$FK/maison"; shift
	rm -rf "$maison" "$FK/logs"; mkdir -p "$maison/.var/app/org.exemple.Client/config/client" "$FK/logs"
	echo x >"$maison/.var/app/org.exemple.Client/config/client/client.conf"
	: >"$FK/journal"; : >"$FK/att"; echo 999 >"$FK/actif"; echo "${LECTEUR:-2}" >"$FK/lecteur"
	{
		echo 'FLATPAK_SAUVEGARDES=client:org.exemple.Client'
		[ -n "${SANS_PAUSE:-}" ] || echo 'FLATPAK_PAUSE[org.exemple.Client]=lecteur.timer'
		printf '%s\n' "$@"
	} >"$FK/conf"
	env HOME="$maison" PATH="$FK/bin:$PATH" FK="$FK" FSC="$sc" VERROU_DIR="$FK" LOG_DIR="$FK/logs" \
		ACMECHANIC_CONF_SYSTEME="$FK/conf" ACMECHANIC_ATTENTION_FICHIER="$FK/att" \
		ACMECHANIC_VERSIONS_FICHIER="$FK/versions" BACKUP_ROOT="$FK/sauvegardes" \
		bash -c 'echo $$ >"$1/pid"; exec bash "$2"' _ "$FK" "$ROOT/bibliotheque/flatpak/flatpak.sh" \
		</dev/null >"$FK/sortie" 2>&1
}
ordre() {  # ordre <debut de ligne>... : 0 si chaque appel est au journal, dans cet ordre
	local n=0 m
	for m in "$@"; do
		n="$(awk -v n="$n" -v m="$m" 'NR > n && index($0, m) == 1 {print NR; exit}' "$FK/journal")"
		[ -n "$n" ] || { echo "       appel absent ou hors d'ordre : $m"; return 1; }
	done
}
reprises() { grep -c '^systemctl --user start lecteur.timer' "$FK/journal"; }

flatpak_svc nominal; rc=$?
check "flatpak : minuterie suspendue, kill, mise a jour, relance, reprise" \
	ordre "systemctl --user stop lecteur.timer" "flatpak kill" "flatpak update -y --noninteractive --user" \
		"systemd-run --user --quiet --collect --unit=relance-client-" "systemctl --user start lecteur.timer"
check "flatpak : relance stable, code 0, aucun descripteur herite" \
	eq "$rc/$(grep -c 'client relancee' "$FK/logs/flatpak.log")/$(grep -c FD-HERITE "$FK/journal")" "0/1/0"
check "flatpak : filet de reprise arme puis desarme" \
	ordre "systemd-run --user --quiet --collect --unit=reprise-lecteur --on-active" "systemctl --user stop reprise-lecteur.timer"
check "flatpak : unite de la minuterie attendue avant la coupure" \
	eq "$(grep -c 'show -p ActiveState --value lecteur.service' "$FK/journal")" 3

TAR_CMD=false flatpak_svc nominal; rc=$?
check "flatpak : sauvegarde en echec => pas de mise a jour, application relancee" \
	eq "$rc/$(grep -c '^flatpak update -y' "$FK/journal")/$(grep -c '^systemd-run .*unit=relance-client-' "$FK/journal")/$(grep -c 'sauvegarde de client en echec' "$FK/logs/flatpak.log")/$(grep -c 'tout est deja a jour' "$FK/logs/flatpak.log")" "5/0/1/2/0"

flatpak_svc gros; rc=$?
check "flatpak : longue liste de mises a jour (> 64 Kio) : l'application declaree est vue" \
	eq "$rc/$(grep -c '^flatpak kill' "$FK/journal")" "0/1"

flatpak_svc meurt; rc=$?
check "flatpak : relance qui meurt : deux essais, puis echec et action proposee" \
	eq "$rc/$(grep -c '^systemd-run .*unit=relance-client-' "$FK/journal")/$(grep -c 'client ne redemarre pas' "$FK/att")" "5/2/1"
check "flatpak : relance qui meurt : l'essai 2 arrete l'unite de l'essai 1" \
	ordre "systemd-run --user --quiet --collect --unit=relance-client-" "systemctl --user stop relance-client-" \
		"flatpak kill org.exemple.Client"
check "flatpak : relance qui meurt : minuterie reprise" eq "$(reprises)" 1
check "flatpak : relance qui meurt : commande proposee par systemd-run" \
	grep -qF 'systemd-run --user --collect -- flatpak run org.exemple.Client' "$FK/att"

LECTEUR=900 flatpak_svc occupe 'FLATPAK_PAUSE_DELAI=0'; rc=$?
check "flatpak : passage de la minuterie en cours : report, rien de ferme, minuterie reprise" \
	eq "$rc/$(grep -c '^flatpak kill' "$FK/journal")/$(reprises)/$(grep -c 'mise a jour reportee' "$FK/att")" "0/0/1/1"

flatpak_svc arretee; rc=$?
check "flatpak : minuterie deja arretee : ni suspendue ni reprise, coupure faite" \
	eq "$rc/$(grep -cE '^systemctl --user (stop|start) lecteur.timer' "$FK/journal")/$(grep -c '^flatpak kill' "$FK/journal")" "0/0/1"

flatpak_svc tenace; rc=$?
check "flatpak : application qui ne se ferme pas : minuterie rendue avant la mise a jour" \
	ordre "flatpak kill" "systemctl --user start lecteur.timer" "flatpak update -y --noninteractive --user"

flatpak_svc budget 'DELAI_SERVICE=400'; rc=$?
check "flatpak : budget du service trop court : mise a jour utilisateur reportee, relance faite" \
	eq "$(grep -c 'update -y --noninteractive --user' "$FK/journal")/$(grep -q 'budget du passage epuise' "$FK/logs/flatpak.log" && echo dit)/$(grep -c '^systemd-run .*unit=relance-client-' "$FK/journal")" "0/dit/1"

flatpak_svc interrompu; rc=$?
check "flatpak : interruption pendant la mise a jour : relance sans controle, signalee, minuterie reprise" \
	eq "$(grep -c '^systemd-run .*unit=relance-client-.*-interruption' "$FK/journal")/$(grep -c 'relancee sans controle' "$FK/att")/$(reprises)" "1/1/1"

flatpak_svc lanceur 'FLATPAK_LANCEUR[org.exemple.Client]=/opt/mon lanceur'; rc=$?
check "flatpak : FLATPAK_LANCEUR remplace flatpak run, un seul argument jamais decoupe" \
	grep -qE '^ARGS .*\[--\]\[/opt/mon lanceur\]$' "$FK/journal"

flatpak_svc systeme 'DELAI_SERVICE=10000'; rc=$?
check "flatpak : application installee pour le systeme : relancee apres sa mise a jour, avant les nettoyages" \
	eq "$(ordre "flatpak update -y --noninteractive --user" "flatpak update -y --noninteractive --system" \
		"systemd-run --user --quiet --collect --unit=relance-client-" "flatpak uninstall --unused" && echo ordre)" "ordre"
check "flatpak : filet de reprise au-dela du budget du service (DELAI_SERVICE + attente + 600)" \
	grep -qF -- '--on-active=11500 ' "$FK/journal"

flatpak_svc systeme-budget 'DELAI_SERVICE=400'; rc=$?
check "flatpak : budget trop court : mise a jour systeme reportee aussi, relance faite" \
	eq "$(grep -c 'update -y --noninteractive --system' "$FK/journal")/$(grep -q 'applications systeme -- ignore : reportee : budget' "$FK/logs/flatpak.log" && echo dit)/$(grep -c '^systemd-run .*unit=relance-client-' "$FK/journal")" "0/dit/1"

# Relance deja faite apres l'etape utilisateur : plus de reserve pour elle,
# la mise a jour systeme garde tout le budget restant.
flatpak_svc reserve 'DELAI_SERVICE=400'; rc=$?
check "flatpak : relance deja faite : mise a jour systeme sans reserve de relance" \
	eq "$(grep -c 'update -y --noninteractive --user' "$FK/journal")/$(grep -c 'update -y --noninteractive --system' "$FK/journal")" "0/1"

flatpak_svc bus; rc=$?
check "flatpak : etat des minuteries illisible (bus utilisateur) : rien de ferme, report" \
	eq "$rc/$(grep -c '^flatpak kill' "$FK/journal")/$(grep -c 'mise a jour reportee' "$FK/att")" "0/0/1"

SANS_PAUSE=1 FLATPAK_PAUSE=lecteur.timer flatpak_svc tableau; rc=$?
check "flatpak : FLATPAK_PAUSE donne par l'environnement (pas une table) : arret explicite avant toute action" \
	eq "$rc/$(grep -cE '^flatpak (kill|update)' "$FK/journal")/$(grep -c 'tableau associatif' "$FK/logs/flatpak.log")" "2/0/1"

flatpak_svc delai 'FLATPAK_PAUSE_DELAI=15m'; rc=$?
check "flatpak : FLATPAK_PAUSE_DELAI invalide : arret avant toute action" \
	eq "$rc/$(grep -cE '^flatpak (kill|update)' "$FK/journal")/$(grep -c 'FLATPAK_PAUSE_DELAI invalide' "$FK/logs/flatpak.log")" "2/0/1"

flatpak_svc pause 'FLATPAK_PAUSE[org.exemple.Client]=lecteur.service *'; rc=$?
check "flatpak : FLATPAK_PAUSE sans .timer : ignore avec la raison, jamais arrete" \
	eq "$rc/$(grep -c 'systemctl --user stop' "$FK/journal")/$(grep -c "n'est pas une minuterie" "$FK/logs/flatpak.log")" "0/0/2"

echo "veille-depots : nouveautes de depots git suivis (vrai git, depots locaux)"
V="$TMP/veille"; mkdir -p "$V/bin" "$V/depots" "$V/tmp"
VRAI_GIT="$(command -v git)"
# Vrai git, dont https://depot.example/ designe des depots locaux : aucun
# reseau. GIT_ALLOW_PROTOCOL autorise file:// pour ce bouchon seulement.
cat >"$V/bin/git" <<EOS
#!/usr/bin/env bash
echo "git \$*" >>"$V/calls.log"
echo "HOME=\$HOME ASKPASS=\${GIT_ASKPASS-absent} DIFFERE=\${GIT_NO_LAZY_FETCH:-} INVITE=\${GIT_TERMINAL_PROMPT:-} CONF=\${GIT_CONFIG_GLOBAL:-}/\${GIT_CONFIG_NOSYSTEM:-} LIMITES=\$(ulimit -f)/\$(ulimit -v)" >>"$V/env.log"
# Comme le vrai : la lecture du reseau est faite par un enfant.
[ "\${FAKE_GIT_HANG:-non}" = oui ] && { sleep 31.4159 & wait; exit 1; }
case " \$* " in *" ls-tree "*) [ "\${FAKE_GIT_LS_TREE:-oui}" = oui ] || exit 128 ;; esac
[ -z "\${FAKE_GIT_ERREUR:-}" ] || printf '%s\n' "\$FAKE_GIT_ERREUR" >&2
export GIT_ALLOW_PROTOCOL=file
exec "$VRAI_GIT" "\${@/#https:\/\/depot.example\//file://$V/depots/}"
EOS
chmod +x "$V/bin/git"
# depot_ecrire <depot> <fichier> <texte> : un commit de plus dans ce depot.
depot_ecrire() {
	local d="$V/depots/$1"
	[ -d "$d" ] || "$VRAI_GIT" init -q -b main "$d"
	mkdir -p "$(dirname "$d/$2")"; printf '%s\n' "$3" >"$d/$2"
	"$VRAI_GIT" -C "$d" add -- "$2"
	"$VRAI_GIT" -C "$d" -c user.name=essai -c user.email=essai@example.com commit -q -m "$2"
}
# lancer_veille "<reglages>" [VAR=val...] : OUT, RC, JOURNAL et ATTENTION.
# <reglages> : affectations Bash posees dans le shell qui execute le module, pour
# donner au module des valeurs que le format CLE=valeur ne sait pas ecrire (espaces).
lancer_veille() {
	local reglages="$1"; shift
	: >"$V/calls.log"; : >"$V/env.log"; : >"$V/attention"; rm -f "$LOG_DIR/veille-depots.log"
	OUT="$(env PATH="$V/bin:$PATH" VEILLE_DEPOTS_ETAT="$V/etat" \
		ACMECHANIC_ATTENTION_FICHIER="$V/attention" TMPDIR="$V/tmp" "$@" \
		bash -c 'eval "$1"; source "$2"' _ "$reglages" "$ROOT/bibliotheque/veille-depots/veille-depots.sh" 2>&1)"
	RC=$?
	JOURNAL="$(cat "$LOG_DIR/veille-depots.log" 2>/dev/null)"
	# Code 5 (etape en echec) : le nombre d'etapes, lu au bilan, le suit (« 5:2 »).
	[ "$RC" -ne 5 ] || RC="5:$(grep -oE '[0-9]+ en echec' <<<"$JOURNAL" | tail -n 1 | cut -d' ' -f1)"
	ATTENTION="$(tr '\037' '|' <"$V/attention")"
}
depot_ecrire proto "Spec (v1) FR.md" un
depot_ecrire proto src/autre.c un
depot_ecrire outil lisez-moi un
SUIVIS='VEILLE_DEPOTS=("proto|https://depot.example/proto|Spec (v1) FR.md:docs" "outil|https://depot.example/outil")'

lancer_veille ''
check "veille-depots : sans reglage, code 0, rien n'est lance" eq "$RC/$(wc -l <"$V/calls.log")" "0/0"
check "veille-depots : sans reglage, message clair" grep -q "aucun reglage" <<<"$JOURNAL"

lancer_veille "$SUIVIS"
check "veille-depots : premier passage, code 0, seul le chemin absent est dit" \
	eq "$RC/$(cut -d'|' -f2 <<<"$ATTENTION")" "0/proto : absent du depot : docs"
check "veille-depots : ni compte, ni saisie, ni telechargement differe, ressources bornees" \
	eq "$(sed "s#HOME=$V/tmp/veille-depots-[^ ]*#HOME=jetable#" "$V/env.log" | sort -u)" \
	"HOME=jetable ASKPASS= DIFFERE=1 INVITE=0 CONF=/dev/null/1 LIMITES=204800/524288"
check "veille-depots : dossier temporaire efface" eq "$(find "$V/tmp" -name 'veille-depots-*')" ""
check "veille-depots : premier passage, reference dite" grep -q "proto : reference enregistree" <<<"$JOURNAL"
check "veille-depots : etat lisible par son seul compte" eq "$(stat -c %a "$V/etat" "$V/etat/proto" | tr '\n' ' ')" "700 600 "
check "veille-depots : jamais d'extraction ni de contenu telecharge" \
	eq "$(grep -c ' clone ' "$V/calls.log")/$(grep ' clone ' "$V/calls.log" | grep -c -- '--bare .*--depth 1 .*--filter=blob:none')" "2/2"
check "veille-depots : https seulement, sans identifiant enregistre" \
	eq "$(grep ' clone ' "$V/calls.log" | grep -c -- '-c protocol.allow=never -c protocol.https.allow=always -c credential.helper= ')" "2"

lancer_veille "$SUIVIS"
check "veille-depots : sans changement, aucune alerte" eq "$RC/$ATTENTION" "0/"
depot_ecrire proto src/autre.c deux
lancer_veille "$SUIVIS"
check "veille-depots : changement hors des chemins suivis, aucune alerte" eq "$RC/$ATTENTION" "0/"

depot_ecrire proto "Spec (v1) FR.md" deux
depot_ecrire outil lisez-moi deux
lancer_veille "$SUIVIS"
check "veille-depots : un changement n'est pas un echec" eq "$RC" "0"
check "veille-depots : chemin modifie nomme" grep -q '^veille-depots|proto : modifie : Spec (v1) FR.md|' <<<"$ATTENTION"
check "veille-depots : depot entier modifie" grep -q '^veille-depots|outil : modifie : depot entier|' <<<"$ATTENTION"
check "veille-depots : adresse du depot donnee" grep -q 'https://depot.example/proto' <<<"$ATTENTION"
check "veille-depots : aucune commande proposee" eq "$(cut -d'|' -f3 <<<"$ATTENTION" | tr -d '\n')" ""
lancer_veille "$SUIVIS"
check "veille-depots : pas de seconde alerte pour le meme changement" eq "$RC/$ATTENTION" "0/"

depot_ecrire proto docs/api.md un
lancer_veille "$SUIVIS"
check "veille-depots : chemin suivi qui apparait" grep -q 'proto : apparu : docs|' <<<"$ATTENTION"
"$VRAI_GIT" -C "$V/depots/proto" rm -rq docs
"$VRAI_GIT" -C "$V/depots/proto" -c user.name=essai -c user.email=essai@example.com commit -q -m retrait
lancer_veille "$SUIVIS"
check "veille-depots : chemin suivi qui disparait" grep -q 'proto : disparu : docs|' <<<"$ATTENTION"

mv "$V/depots/proto" "$V/depots/absent"
depot_ecrire outil lisez-moi trois
avant="$(cat "$V/etat/proto")"
lancer_veille "$SUIVIS"
check "veille-depots : depot injoignable, en echec" eq "$RC" "5:1"
check "veille-depots : depot injoignable dit non verifie" grep -q "proto : non verifie" <<<"$JOURNAL"
check "veille-depots : depot injoignable, reference gardee" eq "$(cat "$V/etat/proto")" "$avant"
check "veille-depots : les autres depots sont verifies" grep -q "outil : modifie" <<<"$ATTENTION"
mv "$V/depots/absent" "$V/depots/proto"
depot_ecrire proto "Spec (v1) FR.md" trois
lancer_veille "$SUIVIS"
check "veille-depots : changement vu au retour du depot" grep -q "proto : modifie" <<<"$ATTENTION"
lancer_veille "$SUIVIS; VEILLE_DEPOTS_DELAI=1" FAKE_GIT_HANG=oui
check "veille-depots : delai depasse, en echec sans alerte" eq "$RC/$ATTENTION" "5:2/"
check "veille-depots : delai depasse, ni dossier ni processus derriere" \
	eq "$(find "$V/tmp" -name 'veille-depots-*')/$(pgrep -fc '^sleep 31.4159$')" "/0"
lancer_veille "$SUIVIS" FAKE_GIT_LS_TREE=non
check "veille-depots : lecture en echec, jamais prise pour une disparition" eq "$RC/$ATTENTION" "5:1/"
lancer_veille "$SUIVIS" FAKE_GIT_ERREUR="veille : INJECTE    ECHEC     1s"
check "veille-depots : rien de ce que dit le serveur n'est repris" not grep -q INJECTE <<<"$OUT$JOURNAL$ATTENTION"
"$VRAI_GIT" init -q -b main "$V/depots/vide"
lancer_veille 'VEILLE_DEPOTS=("vide|https://depot.example/vide")'
check "veille-depots : depot vide, en echec, sans reference" eq "$RC/$(find "$V/etat" -name vide)" "5:1/"
lancer_veille 'VEILLE_DEPOTS=("b.tmp|https://depot.example/outil" "b|https://depot.example/proto")'
lancer_veille 'VEILLE_DEPOTS=("b.tmp|https://depot.example/outil" "b|https://depot.example/proto")'
check "veille-depots : nom en .tmp, reference gardee" eq "$(grep -c 'aucun changement' <<<"$JOURNAL")" "2"

lancer_veille 'VEILLE_DEPOTS=("proto|https://depot.example/proto|Spec (v1) FR.md:src" "outil|https://depot.example/proto")'
check "veille-depots : chemin ou adresse nouveaux dans les reglages, reference sans alerte" eq "$RC/$ATTENTION" "0/"
depot_ecrire proto src/autre.c trois
lancer_veille 'VEILLE_DEPOTS=("proto|https://depot.example/proto|Spec (v1) FR.md:src")'
check "veille-depots : chemin ajoute, suivi ensuite" grep -q "proto : modifie : src|" <<<"$ATTENTION"

chmod 500 "$V/etat"; depot_ecrire proto src/autre.c quatre
lancer_veille 'VEILLE_DEPOTS=("proto|https://depot.example/proto|src")'
chmod 700 "$V/etat"
if [ "$(id -u)" -ne 0 ]; then
	check "veille-depots : etat impossible a ecrire, en echec" eq "$RC" "5:1"
	check "veille-depots : etat impossible a ecrire, aucune alerte qui se repeterait" eq "$ATTENTION" ""
	check "veille-depots : etat impossible a ecrire, dit" grep -q "etat impossible a ecrire" <<<"$JOURNAL"
fi

for refuse in '../x|https://depot.example/outil' 'a|http://depot.example/outil' 'a|file:///etc' \
	'a|https://moi:secret@depot.example/outil' 'a|--upload-pack=x' 'a|ext::sh -c x' 'a' \
	'a|https://depot.example/outil|../x' 'a|https://depot.example/outil|-x' 'a|https://depot.example/outil|/x' \
	'a|https://depot.example/outil|./x' 'a|https://depot.example/outil|x/' 'a|https://depot.example/outil|x//y'; do
	lancer_veille "VEILLE_DEPOTS=(\"$refuse\" \"outil|https://depot.example/outil\")"
	check "veille-depots : refuse « $refuse », l'autre est verifie" \
		eq "$RC/$(grep -c ' clone ' "$V/calls.log")" "5:1/1"
done
check "veille-depots : adresse avec mot de passe, jamais journalisee" \
	not grep -rq "moi:secret" "$LOG_DIR/veille-depots.log" "$V/etat"
lancer_veille 'VEILLE_DEPOTS=("a|https://moi:secret@depot.example/outil")'
check "veille-depots : adresse avec mot de passe, jamais affichee" not grep -q "secret" <<<"$OUT$JOURNAL$ATTENTION"
lancer_veille 'VEILLE_DEPOTS=("outil|https://depot.example/outil" "outil|https://depot.example/proto")'
check "veille-depots : nom en double refuse" eq "$RC/$(grep -c ' clone ' "$V/calls.log")" "5:1/1"
lancer_veille 'VEILLE_DEPOTS=("outil|https://depot.example/outil" "outil|https://depot.example/outil" "../x|https://depot.example/outil")'
check "veille-depots : nom invalide, rang de l'entree" grep -q "entree n° 3 : nom invalide" <<<"$JOURNAL"
lancer_veille "$SUIVIS; VEILLE_DEPOTS_DELAI=abc"
check "veille-depots : delai invalide, arret sans rien lancer" eq "$RC/$(wc -l <"$V/calls.log")" "5:1/0"

echo "configuration (lecteur CLE=valeur, jamais source)"
# cfg <commande bash> : config.sh charge dans la copie du depot, puis la commande.
cfg() { ACMECHANIC_HOME="$ROOT" bash -c 'source "$ACMECHANIC_HOME/config.sh"; '"$1" 2>&1; }
CU="$TMP/xdg/acmechanic"; CS="$TMP/conf-systeme"; mkdir -p "$CU"
printf '# commentaire\n\nDELAI_SERVICE=42\n' >"$CU/acmechanic.conf"
val="$(XDG_CONFIG_HOME="$TMP/xdg" cfg 'echo "$DELAI_SERVICE $DELAI_SYSTEME"')"
check "fichier utilisateur (XDG) lu, defauts pour le reste" eq "$val" "42 1800"
printf 'DELAI_SYSTEME=77\nDELAI_SERVICE=99\n' >"$CS"
val="$(XDG_CONFIG_HOME="$TMP/xdg" ACMECHANIC_CONF_SYSTEME="$CS" cfg 'echo "$DELAI_SERVICE $DELAI_SYSTEME"')"
check "fichier systeme lu avant l'utilisateur : l'utilisateur prime" eq "$val" "42 77"
val="$(XDG_CONFIG_HOME="$TMP/xdg" DELAI_SERVICE=5 cfg 'echo "$DELAI_SERVICE"')"
check "variable d'environnement exportee > fichier" eq "$val" "5"
# Jamais source : ni $(...), ni ; ne s'executent, la valeur reste litterale.
printf 'ORDRE_DIR=$(touch %s/pwn)\nACMECHANIC_PROPOSER=1; touch %s/pwn2\n' "$TMP" "$TMP" >"$CU/acmechanic.conf"
val="$(XDG_CONFIG_HOME="$TMP/xdg" cfg 'echo "$ORDRE_DIR"')"
check "valeur litterale, rien d'execute" eq "$val/$(compgen -G "$TMP/pwn*" | wc -l)" '$(touch '"$TMP"'/pwn)/0'
printf 'DELAI_SERVICE=42\nFAUTE_DE_FRAPPE=1\nceci n est pas une ligne\n' >"$CU/acmechanic.conf"
out="$(XDG_CONFIG_HOME="$TMP/xdg" cfg 'echo "$DELAI_SERVICE"')"
check "cle inconnue : avertissement avec fichier:ligne, reste applique" \
	eq "$(grep -c "acmechanic.conf:2.*FAUTE_DE_FRAPPE" <<<"$out")/$(grep -c 'acmechanic.conf:3' <<<"$out")/$(tail -1 <<<"$out")" "1/1/42"
printf 'SERVICES_CONNUS=demo autre\nEXCLUS="x y"\nORDRE_DIR=~/sauv\nSERVICES_DIR=$HOME/v\n' >"$CU/acmechanic.conf"
val="$(HOME=/h XDG_CONFIG_HOME="$TMP/xdg" cfg 'echo "${#SERVICES_CONNUS[@]}:${SERVICES_CONNUS[1]} ${EXCLUS[*]} $ORDRE_DIR $SERVICES_DIR"')"
check "liste sur une ligne, guillemets retires, ~ et \$HOME developpes" eq "$val" "2:autre x y /h/sauv /h/v"
printf 'SERVICES_CONNUS=("demo" "autre")\n' >"$CU/acmechanic.conf"
out="$(XDG_CONFIG_HOME="$TMP/xdg" cfg 'echo "n=${#SERVICES_CONNUS[@]}"')"
check "liste a l'ancienne (parentheses) : refusee, avertissement" eq "$(grep -c 'SERVICES_CONNUS' <<<"$out")/$(tail -1 <<<"$out")" "1/n=0"
printf 'DELAI_SERVICE=42   # secondes\nDELAI_SYSTEME=  # vide : defaut\nORDRE_DIR="a #b"\nSERVICES_DIR=http://h/x#frag\n' >"$CU/acmechanic.conf"
val="$(XDG_CONFIG_HOME="$TMP/xdg" cfg 'echo "$DELAI_SERVICE|$DELAI_SYSTEME|$ORDRE_DIR|$SERVICES_DIR"')"
check "commentaire de fin de ligne (espace puis #) retire ; # colle ou entre guillemets garde" eq "$val" "42|1800|a #b|http://h/x#frag"
printf 'VERROU_DIR=/var/verrous\n' >"$CU/acmechanic.conf"
val="$(unset VERROU_DIR; XDG_CONFIG_HOME="$TMP/xdg" cfg 'bash -c "echo \$VERROU_DIR"')"
check "VERROU_DIR d'un fichier : exporte vers les services lances" eq "$val" "/var/verrous"
printf 'RESTAURATION[demo:type]=docker\nRESTAURATION[demo:projet]=/opt/mon app\nICONES_SERVICES[mon-app]=X\n' >"$CU/acmechanic.conf"
val="$(XDG_CONFIG_HOME="$TMP/xdg" cfg 'echo "$(config_service demo type)|$(config_service demo projet)|$(config_service demo url)|${ICONES_SERVICES[mon-app]}"')"
check "tableau NOM[cle]=valeur ; config_service lit RESTAURATION" eq "$val" "docker|/opt/mon app||X"
printf 'DELAI_SERVICE=3\n' >"$TMP/autre.conf"
val="$(XDG_CONFIG_HOME="$TMP/xdg" ACMECHANIC_CONFIG="$TMP/autre.conf" cfg 'echo "$DELAI_SERVICE ${#RESTAURATION[@]}"')"
check "ACMECHANIC_CONFIG remplace systeme et utilisateur" eq "$val" "3 0"
out="$(ACMECHANIC_CONFIG="$TMP/absent.conf" cfg 'echo suite')"
check "ACMECHANIC_CONFIG illisible : arret, pas de suite" eq "$(grep -c 'absent.conf' <<<"$out")/$(grep -c suite <<<"$out")" "1/0"
# Cles de module : declarees par des lignes « # acmechanic-cles/listes/tables: » (modules fournis ou en plus).
mkdir -p "$TMP/mx/mod"
printf '# acmechanic-cles: MOD_REGLAGE MOD_*_SRC\n# acmechanic-listes: MOD_LISTE\n# acmechanic-tables: MOD_TABLE\n' >"$TMP/mx/mod/mod.sh"
printf 'ACMECHANIC_MODULES_DIRS=%s\nMOD_REGLAGE=a b\nMOD_X_SRC=s\nMOD_LISTE=1 2 3\nMOD_TABLE[k]=v\nJELLYFIN_URL=http://u:pw@h/\nMOD_AUTRE=1\n' "$TMP/mx" >"$CU/acmechanic.conf"
out="$(XDG_CONFIG_HOME="$TMP/xdg" cfg 'echo "$MOD_REGLAGE|$MOD_X_SRC|${#MOD_LISTE[@]}|${MOD_TABLE[k]}|$JELLYFIN_URL"')"
check "cles d'un module en plus et de la bibliotheque : acceptees ; autre cle : une seule alerte" \
	eq "$(tail -1 <<<"$out")/$(grep -c 'MOD_AUTRE' <<<"$out")/$(grep -c "MOD_REGLAGE\|MOD_LISTE\|JELLYFIN_URL" <<<"$out")" "a b|s|3|v|http://u:pw@h//1/0"
for m in "$ROOT"/bibliotheque/*/*.sh; do
	manque="$(grep -oE '^: "\$\{[A-Z][A-Z0-9_]*[:]?=' "$m" | sed -E 's/^: "\$\{//; s/:?=$//' | grep -vx ACMECHANIC_HOME |
		while read -r k; do grep -qE "^# acmechanic-(cles|entiers|listes|tables):.* $k( |\$)" "$m" || echo "$k"; done)"
	check "$(basename "$m") : chaque reglage est declare (acmechanic-cles)" eq "$manque" ""
done
sed -E 's/^# ([A-Z][A-Za-z0-9_]*(\[[^]]*\])?=)/\1/' "$ROOT/acmechanic.conf.example" >"$TMP/exemple.conf"
out="$(ACMECHANIC_CONFIG="$TMP/exemple.conf" cfg 'echo ok')"
check "acmechanic.conf.example : lignes decommentees toutes acceptees" eq "$out" "ok"
# --print-config : valeur effective et provenance ; les identifiants d'une URL sont masques.
printf 'DELAI_SERVICE=42\nJELLYFIN_URL=http://u:pw@h/\nBESZEL_URL=https://pw@h/?a=1&token=pw&b=2\nAUCUNE_CLE=1\n' >"$CU/acmechanic.conf"
out="$(XDG_CONFIG_HOME="$TMP/xdg" DELAI_SYSTEME=9 "$ROOT/acmechanic.sh" --print-config 2>/dev/null)"; rc=$?
check "--print-config : code 0, fichier:ligne, env, defaut" eq "$rc/$(grep -c "^DELAI_SERVICE=42  # .*acmechanic.conf:1$" <<<"$out")/$(grep -c '^DELAI_SYSTEME=9  # env$' <<<"$out")/$(grep -c '^BACKUP_GARDER=5  # defaut$' <<<"$out")" "0/1/1/1"
check "--print-config : identifiants d'URL masques, aucun secret" eq "$(grep -c 'pw' <<<"$out")/$(grep -c '^JELLYFIN_URL=http://\*\*\*@h/' <<<"$out")" "0/1"
check "--print-config : jeton seul ou en parametre d'URL masque, le reste lisible" \
	eq "$(grep -cF 'BESZEL_URL=https://***@h/?a=1&token=***&b=2' <<<"$out")" "1"
# Nombres : un texte quelconque serait EVALUE par bash dans un calcul.
printf 'BACKUP_GARDER=X[$(touch %s/pwn4)]\nDELAI_SERVICE=dix\nDELAI_PULL=0600\nNETTOYAGE_VIGNETTES_JOURS=-1\n' "$TMP" >"$TMP/nombres.conf"
out="$(ACMECHANIC_CONFIG="$TMP/nombres.conf" cfg 'source "$ACMECHANIC_HOME/lib/common.sh"; echo "$BACKUP_GARDER $DELAI_SERVICE $DELAI_PULL ${NETTOYAGE_VIGNETTES_JOURS-absent}"')"
check "nombres : valeur refusee => alerte et defaut, rien d'execute ; 0600 = 600" \
	eq "$(tail -1 <<<"$out")/$(grep -c 'nombre entier' <<<"$out")/$(compgen -G "$TMP/pwn4" | wc -l)" "5 3000 600 absent/3/0"
printf 'DELAI_PULL=\n' >"$TMP/vide.conf"
val="$(ACMECHANIC_CONFIG="$TMP/vide.conf" DELAI_VERROU_PARTAGE=2m bash -c 'source "$1/lib/common.sh"; source "$1/config.sh"; echo "$DELAI_PULL $DELAI_VERROU_PARTAGE"' _ "$ROOT" 2>/dev/null)"
check "delai vide ou refuse, lib/common.sh deja charge : defaut retabli" eq "$val" "1200 120"
val="$(env -u DEPOTS_GIT DEPOTS_GIT="/a /b" bash -c 'source "$1/config.sh"; echo "${#DEPOTS_GIT[@]}"' _ "$ROOT" 2>&1)"
check "liste d'un module donnee par l'environnement, sans fichier : decoupee" eq "$val" "2"
check "--print-config sans aucun reglage : rien sur la sortie d'erreur" \
	eq "$(XDG_CONFIG_HOME="$TMP/vide" "$ROOT/acmechanic.sh" --print-config 2>&1 >/dev/null)" ""
printf 'BACKUP_GARDER=20\n' >"$TMP/garder.conf"
check "valeur d'environnement refusee : celle du fichier s'applique" \
	eq "$(ACMECHANIC_CONFIG="$TMP/garder.conf" BACKUP_GARDER=0 cfg 'echo "$BACKUP_GARDER"' | tail -1)" "20"
check "liste d'environnement sur plusieurs lignes : entiere" eq "$(EXCLUS=$'a\nb c' cfg 'echo "${EXCLUS[*]}"')" "a b c"
out="$(BACKUP_GARDER=0 cfg 'echo "$BACKUP_GARDER"')"
check "BACKUP_GARDER=0 dans l'environnement : refuse (effacerait tout)" eq "$(tail -1 <<<"$out")/$(grep -c 'BACKUP_GARDER attend un nombre entier (1 au moins)' <<<"$out")" "5/1"
printf 'ACMECHANIC_PROPOSER="/srv/x # y"  # note\nSERVICES_DIR=%s # note\nORDRE_DIR="/srv/x" suite\n' "'/srv/z'" >"$TMP/guillemets.conf"
out="$(ACMECHANIC_CONFIG="$TMP/guillemets.conf" cfg 'echo "$ACMECHANIC_PROPOSER|$SERVICES_DIR|$ORDRE_DIR"')"
check "guillemets puis commentaire : valeur juste ; texte apres le guillemet : ligne mal formee" \
	eq "$(tail -1 <<<"$out")/$(grep -c 'guillemets.conf:3 : ligne mal formee' <<<"$out")" "/srv/x # y|/srv/z|$ROOT/ordre.d/1"
printf 'ACMECHANIC_MODULES_DIRS=/x ~/mods\n' >"$TMP/mods.conf"
check "ACMECHANIC_MODULES_DIRS : chaque « ~ » developpe" \
	eq "$(HOME=/h ACMECHANIC_CONFIG="$TMP/mods.conf" cfg 'echo "${_MODULES_DIRS[*]}"')" "/x /h/mods"
check "ACMECHANIC_THEME : un chemin n'est jamais source" \
	eq "$(mkdir -p "$TMP/th"; echo 'echo PIRATE' >"$TMP/th/fr.sh"; ACMECHANIC_THEME="../../../../../../../../../..$TMP/th" cfg 'echo "[$I18N_THEME]"')" "[]"
val="$(for u in "$ROOT"/bibliotheque/*/*.sh; do grep -HoE '^: "\$\{[A-Z_]+_URL:=' "$u"; done)"
check "<NOM>_URL vide : respecte (healthcheck Docker seul)" eq "$val" ""
# Etat cree plus ouvert par une ancienne version : referme.
mkdir -p "$TMP/etat/acmechanic"; chmod 755 "$TMP/etat/acmechanic"
XDG_STATE_HOME="$TMP/etat" cfg 'source "$ACMECHANIC_HOME/lib/common.sh"'
check "dossier d'etat deja la en 755 : passe en 700" eq "$(stat -c %a "$TMP/etat/acmechanic")" "700"
out="$("$ROOT/acmechanic.sh" --config "$TMP/autre.conf" --print-config 2>&1)"
check "--config FICHIER --print-config : fichier donne seul" eq "$(grep -c '^DELAI_SERVICE=3  # .*autre.conf:1$' <<<"$out")" "1"
out="$(cd "$TMP" && "$ROOT/acmechanic.sh" --config autre.conf --print-config 2>&1)"
check "--config relatif : rendu absolu (les services changent de dossier)" eq "$(grep -c "^DELAI_SERVICE=3  # $TMP/autre.conf:1$" <<<"$out")" "1"
"$ROOT/acmechanic.sh" --config "$TMP/absent.conf" --liste >/dev/null 2>&1; rc=$?
check "--config sur un fichier absent => code 2" eq "$rc" "2"
rm -rf "$TMP/xdg/acmechanic"; mkdir -p "$TMP/xdg/acmechanic"
# Ancien local.conf et /etc/acmechanic.conf : plus sources, mais jamais un silence.
printf 'DELAI_SERVICE=42; SERVICES_CONNUS=(demo)\nSERVICES_EXTRA_DIRS=(/opt/m)\ntouch %s/pwn3\n' "$TMP" >"$ROOT/local.conf"
out="$(XDG_CONFIG_HOME="$TMP/xdg" cfg 'echo "$DELAI_SERVICE/${#SERVICES_CONNUS[@]}"')"
check "ancien local.conf : non source, avertissement (fichier, destination)" \
	eq "$(tail -1 <<<"$out")/$(grep -c "local.conf.*$TMP/xdg/acmechanic/acmechanic.conf" <<<"$out")/$(compgen -G "$TMP/pwn3" | wc -l)" "3000/0/1/0"
check "ancien local.conf : SERVICES_EXTRA_DIRS signale comme remplace" eq "$(grep -c 'SERVICES_EXTRA_DIRS.*ACMECHANIC_MODULES_DIRS' <<<"$out")" "1"
out="$(XDG_CONFIG_HOME="$TMP/xdg" "$ROOT/acmechanic.sh" --print-config 2>&1 >/dev/null)"
check "ancien local.conf : avertissement aussi a l'orchestrateur" eq "$(grep -c 'local.conf : ancien format' <<<"$out")" "1"
out="$(XDG_CONFIG_HOME="$TMP/xdg" ACMECHANIC_CONF_AVERTI=1 cfg 'echo ok')"
check "avertissements une seule fois par passage (ACMECHANIC_CONF_AVERTI)" eq "$out" "ok"
rm -f "$ROOT/local.conf"
printf 'DELAI_SERVICE=1\n' >"$TMP/ancien-etc"
out="$(XDG_CONFIG_HOME="$TMP/xdg" ACMECHANIC_CONF_ANCIEN="$TMP/ancien-etc" cfg 'echo "$DELAI_SERVICE"')"
check "ancien /etc/acmechanic.conf : non lu, avertissement" eq "$(grep -c 'ancien-etc' <<<"$out")/$(tail -1 <<<"$out")" "1/3000"

echo "console, journaux, codes de sortie, verrous"
# Copie sans depot git, sans sudo, Docker ni reseau (bouchons).
K="$TMP/console"; mkdir -p "$K/bin" "$K/services/svc" "$K/home"
printf '#!/bin/sh\nexit 1\n' >"$K/bin/sudo"; cp "$K/bin/sudo" "$K/bin/docker"; cp "$K/bin/sudo" "$K/bin/curl"; chmod +x "$K/bin/"*
cat >"$K/services/svc/svc.sh" <<'EOS'
#!/bin/bash
SERVICE_NAME=svc
source "${ACMECHANIC_HOME}/lib/service.sh"
echo "flatpaks=${FLATPAK_SAUVEGARDES[*]:-}"
run_etape "etape une" 5 true
[ "${SVC_KO:-non}" = non ] || run_etape "etape deux" 5 false
point_attention "a faire" "commande \"x\""
bilan_service "Bilan svc"
exit $?
EOS
chmod +x "$K/services/svc/svc.sh"
# acm [VAR=val...] -- options : passage reel dans un HOME vide, dossiers par defaut.
acm() {
	local -a e=()
	while [ "$1" != -- ]; do e+=("$1"); shift; done; shift
	env -u LOG_DIR -u VERROU_DIR -u NO_COLOR -u XDG_STATE_HOME PATH="$K/bin:$PATH" HOME="$K/home" SERVICES_DIR="$K/services" \
		ORDRE_DIR="$TMP/vide" ACMECHANIC_AUTO_MAJ=non "${e[@]}" "$ROOT/acmechanic.sh" "$@" </dev/null
}
E="$K/home/.local/state/acmechanic"
acm -- --services >"$K/out" 2>"$K/err"; rc=$?
check "passage sans terminal : code 0, ni couleur ni effacement" eq "$rc/$(cat "$K/out" "$K/err" | grep -c $'\033')" "0/0"
check "console : une ligne par service, verdict et chemin du journal" \
	eq "$(grep -c '^✓ svc -- ' "$K/err")/$(grep -c '^✓ Bilan .* 0 en echec$' "$K/out")/$(grep -cF "Journal : $E/acmechanic.log" "$K/out")" "1/1/1"
check "console : pas de detail sans -v" not grep -q 'lancement' "$K/out" "$K/err"
check "journaux sous XDG_STATE_HOME, dossier prive" \
	eq "$(stat -c %a "$E")/$(test -s "$E/services/svc.log" && echo svc)/$(test -s "$E/services/svc.sortie" && echo sortie)" "700/svc/sortie"
check "journal : date ISO 8601 et niveau stable sur chaque ligne datee" \
	eq "$(grep -v '^    ' "$E/services/svc.log" | grep -vcE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}[+-][0-9]{4} (INFO |WARN |ERROR) ')" "0"
check "verrous dans le dossier d'etat, prive, rien dans /tmp" \
	eq "$(stat -c %a "$E/verrous")/$(test -e "$E/verrous/maintenance-svc.lock" && echo oui)" "700/oui"
acm SVC_KO=oui -- --services >"$K/out" 2>"$K/err"; rc=$?
check "service en echec : code 5, verdict en echec, restauration indiquee" \
	eq "$rc/$(grep -c '^✗ Bilan ' "$K/out")/$(grep -c 'restore.sh' "$K/out")" "5/1/1"
acm FLATPAK_SAUVEGARDES="a:org.a b:org.b" -- --lang en --services >"$K/out" 2>"$K/err"
check "liste donnee par l'environnement : transmise aux services" grep -qx 'flatpaks=a:org.a b:org.b' "$E/services/svc.sortie"
check "statut d'un service : traduit" grep -q '^✓ svc -- unchanged in ' "$K/err"
acm SVC_KO=oui -- --services -q >"$K/out" 2>"$K/err"
check "-q : points d'attention gardes, versions tues" eq "$(grep -c 'commande "x"' "$K/out")/$(grep -c -- '--- Versions' "$K/out")" "1/0"
check "-q : erreurs et verdict seulement" eq "$(cat "$K/out" "$K/err" | grep -c '^[✓!]')/$(grep -c '^✗ svc -- echec' "$K/err")/$(grep -c '^✗ Bilan ' "$K/out")" "0/1/1"
acm -- -v --services >"$K/out" 2>"$K/err"
check "-v : etapes en cours et tableau des resultats" eq "$(grep -c 'svc : lancement' "$K/err")/$(grep -cE '^  svc +inchang' "$K/out")" "1/1"
acm SVC_KO=oui -- --services --format json >"$K/out" 2>"$K/err"; rc=$?
check "--format json : un seul objet sur la sortie standard, meme code" \
	eq "$rc/$(wc -l <"$K/out")/$(jq -r '"\(.exit) \(.steps.ok) \(.steps.failed) \(.results[0].name) \(.results[0].status) \(.attention[0].command)"' "$K/out")" '5/1/5 1 1 svc failed commande "x"'
for o in "--format xml" "--lang de" "--config" "-q --services --systeme"; do
	# shellcheck disable=SC2086  # decoupage voulu
	acm -- $o >/dev/null 2>&1; rc=$?
	check "usage invalide [$o] : code 2" eq "$rc" "2"
done
acm -- -n >"$K/out" 2>/dev/null; rc=$?
check "--dry-run : liste les etapes, n'execute rien" eq "$rc/$(grep -c 'svc .*detecte' "$K/out")" "0/1"
rm "$K/bin/curl"; mkdir -p "$K/sans-jq"
for c in bash env dirname readlink basename cat mkdir stat date sed grep sort find pgrep kill rm mktemp tr cut head uname sleep touch; do ln -sf "$(command -v "$c")" "$K/sans-jq/$c"; done
acm PATH="$K/sans-jq" -- --format json --services >/dev/null 2>&1; rc=$?
check "--format json sans jq : code 3" eq "$rc" "3"
# Rotation : 1 Mio x 5, le plus ancien sort.
rm -rf "$K/rot"; mkdir -p "$K/rot"
for i in 1 2 3 4 5 6 7; do
	LOG_DIR="$K/rot" JOURNAL_TAILLE_MAX=10 bash -c 'SERVICE_NAME=rot; source "$ACMECHANIC_HOME/lib/common.sh"; prendre_verrou; log "passage $1"' _ "$i" >/dev/null 2>&1
done
check "rotation : journal courant et 5 archives, la plus ancienne ecartee" \
	eq "$(find "$K/rot" -name 'rot.log*' | wc -l)/$(sed 's/.* //' "$K/rot/rot.log")/$(sed 's/.* //' "$K/rot/rot.log.5")" "6/7/2"
# Interruption : 143 sur TERM, 130 sur INT.
for sig in TERM:143 INT:130; do
	printf '#!/bin/bash\nSERVICE_NAME=sig\nsource "%s/lib/common.sh"\nkill -%s $$\nsleep 5\n' "$ROOT" "${sig%:*}" >"$K/sig.sh"
	bash "$K/sig.sh" >/dev/null 2>&1; rc=$?
	check "signal ${sig%:*} : code ${sig#*:}" eq "$rc" "${sig#*:}"
done
# Sauvegardes : dossier et manifeste prives, quel que soit l'umask.
mkdir -p "$K/src"; echo x >"$K/src/f"
( umask 022; BACKUP_ROOT="$K/sauv" bash -c 'SERVICE_NAME=sv; source "$ACMECHANIC_HOME/lib/common.sh"; source "$ACMECHANIC_HOME/lib/backup.sh"; creer_sauvegarde sv "$1" f' _ "$K/src" ) >/dev/null 2>&1
check "sauvegarde : dossiers 0700, archive et manifeste 0600" \
	eq "$(stat -c %a "$K/sauv" "$K/sauv/sv" "$K/sauv/sv/"* | tr '\n' ' ')" "700 700 600 600 "

echo "affichage (lib/tableau.sh)"
# shellcheck source=../lib/tableau.sh
source "$ROOT/lib/tableau.sh"
_tableau_disposition 4 24 80
check "80x24, 4 services : 1 colonne, 6 lignes minimum, ascenseur" eq "$_NCOL/$_NRANG/$_K/$_DEFIL" "1/4/6/oui"
ACMECHANIC_LIGNES_MIN=2 _tableau_disposition 4 24 80
check "ACMECHANIC_LIGNES_MIN=2 : tout tient" eq "$_K/$_DEFIL" "3/non"
_tableau_disposition 9 50 200
check "200x50, 9 services : 3 colonnes, detail plafonne a 12" eq "$_NCOL/$_NRANG/$_K/$_DEFIL" "3/3/12/non"
_DEFIL_AUTO=12 _DEFIL_VUE=10 _DEFIL_MAN=""
_tableau_touche "[<65;40;12M"
check "molette vers le bas : +3 lignes depuis la position automatique" eq "$_DEFIL_MAN" "15"
_tableau_touche "[<64;40;12M"; _tableau_touche "[<64;40;12M"
check "molette vers le haut : -3 lignes par cran" eq "$_DEFIL_MAN" "9"
_tableau_touche "[5~"
check "Page precedente : une hauteur d'ecran" eq "$_DEFIL_MAN" "-1"
_tableau_touche "[F"
check "Fin : retour au suivi automatique" eq "$_DEFIL_MAN" ""
_tableau_touche "[<35;1;1M"
check "mouvement de souris sans bouton : ignore" eq "$_DEFIL_MAN" ""
D_ANT="$TMP/anticipe"; mkdir -p "$D_ANT"
printf '\x1fETAPE\x1fAnticipé pendant les services : nala update\nFetched 42 kB\n' >"$D_ANT/systeme.anticipe"
( TABLEAU_DOSSIER="$D_ANT" TABLEAU_SORTIES="$D_ANT" _K=4 _LARG=60 _BRUIT=""
  _tableau_cadre systeme 0; printf '%s\n' "${_CADRE_L[@]}" ) >"$TMP/cadre-anticipe" 2>&1
check "tache anticipee visible dans une case en attente" grep -q 'Fetched 42 kB' "$TMP/cadre-anticipe"
check "tache anticipee : son etape affichee" grep -q 'nala update' "$TMP/cadre-anticipe"
_tableau_cadrer "école" 8
check "cadrage en caracteres (accents)" eq "${#_CADRE}" "8"
_tableau_duree 125
check "duree 125 s" eq "$_DUREE" "2m05s"
_tableau_duree 42s
check "duree 42 s" eq "$_DUREE" "42s"

_version_diff "Exemple v1.2.3+3851.g4569bb8 (2026.1.1)" "Exemple v1.2.3+4533.g39faafb (2026.1.1)"
check "versions : partie commune (facon nala)" eq "$_VC" "Exemple v1.2.3"
check "versions : partie qui change, avant" eq "$_VA" "+3851.g4569bb8 (2026.1.1)"
check "versions : partie qui change, apres" eq "$_VB" "+4533.g39faafb (2026.1.1)"
_version_diff "img:unstable (build 2026-09-21)" "img:unstable (build 2026-09-28)"
check "versions : date de build" eq "$_VA/$_VB" "21)/28)"
_version_diff "5.2.3" "5.2.10"
check "versions : dernier nombre seulement" eq "$_VC|$_VA|$_VB" "5.2.|3|10"
printf 'lent 300\nrapide 5\nmoyen 40\n' >"$TMP/durees"
check "ordre des cadres : du plus rapide au plus lent, inconnus a la fin" \
	eq "$(tableau_ordonner "$TMP/durees" lent inconnu rapide moyen | tr '\n' ' ')" "rapide moyen lent inconnu "
mkdir -p "$TMP/etat"; echo "MAJ|12s" >"$TMP/etat/lent.fin"; echo "IGNORE|-" >"$TMP/etat/moyen.fin"
TABLEAU_DOSSIER="$TMP/etat" tableau_memoriser_durees "$TMP/durees"
check "durees memorisees (mesuree, gardee, ignoree)" eq "$(tr '\n' ' ' <"$TMP/durees")" "lent 12 moyen 40 rapide 5 "

echo "langues (lib/i18n.sh, locale/)"
cles() { bash -c 'declare -A MSG=(); source "$1"; printf "%s\n" "${!MSG[@]}" | sort' _ "$1"; }
for c in "$ROOT"/locale/*.sh; do
	[ "$(basename "$c")" = fr.sh ] && continue
	check "locale/$(basename "$c") : memes cles que fr.sh" eq "$(cles "$c" | tr '\n' ' ')" "$(cles "$ROOT/locale/fr.sh" | tr '\n' ' ')"
done
langue_de() { env -u ACMECHANIC_LANG -u LC_ALL -u LC_MESSAGES -u LANG "$@" bash -c 'source "$1/lib/i18n.sh"; echo "$I18N_LANGUE"' _ "$ROOT"; }
check "langue : francais sous C, POSIX, une autre langue, ou sans rien" \
	eq "$(langue_de LC_ALL=C) $(langue_de LANG=POSIX) $(langue_de LANG=de_DE.UTF-8) $(langue_de)" "fr fr fr fr"
check "langue : anglais sous en_*" eq "$(langue_de LANG=en_GB.UTF-8) $(langue_de LC_ALL=en_US.UTF-8 LANG=fr_FR.UTF-8)" "en en"
check "langue : ACMECHANIC_LANG l'emporte sur le systeme" eq "$(langue_de ACMECHANIC_LANG=en LC_ALL=fr_FR.UTF-8)" "en"
check "langue : LC_ALL, puis LC_MESSAGES, puis LANG" eq "$(langue_de LC_MESSAGES=en_US.UTF-8 LANG=fr_FR.UTF-8) $(langue_de LC_ALL=fr_FR.UTF-8 LC_MESSAGES=en_US.UTF-8)" "en fr"
# Phrases du code : chacune a sa traduction, avec les memes %s ; aucune
# traduction orpheline. Les phrases sont des litteraux, premier argument des
# fonctions ci-dessous (ou de tf, trad).
FONCTIONS='tf|trad \w+|log|ok|warn|err|step|dire|usage|titre|titre_ecran|run_etape|etape|ignorer_etape|inchanger_etape|noter_bilan|point_attention|bilan_service|rapport_final|_config_avertir|_config_arreter'
{
	grep -hvE '^\s*#' "$ROOT"/{acmechanic,restore,config}.sh "$ROOT"/lib/*.sh "$ROOT"/bibliotheque/*/*.sh |
		grep -oP "(?<![\\w-])($FONCTIONS) \"\\K(\\\\.|[^\"\\\\\$])+(?=\")"
	printf '%s\n' Bilan "deja a jour"   # valeurs par defaut
} | sed 's/\\\(["$`]\)/\1/g' | sort -u >"$TMP/phrases"
bash -c 'declare -A TRAD=(); source "$1"; printf "%s\n" "${!TRAD[@]}"' _ "$ROOT/locale/messages/en.sh" | sort -u >"$TMP/traduites"
check "messages : les phrases du code sont bien relevees" test "$(wc -l <"$TMP/phrases")" -gt 400
check "messages/en.sh : aucune phrase sans traduction" eq "$(comm -23 "$TMP/phrases" "$TMP/traduites")" ""
check "messages/en.sh : aucune traduction orpheline" eq "$(comm -13 "$TMP/phrases" "$TMP/traduites")" ""
check "messages/en.sh : memes %s dans le meme ordre" eq "$(bash -c 'declare -A TRAD=(); source "$1"
	for k in "${!TRAD[@]}"; do
		[ "$(grep -o "%." <<<"$k")" = "$(grep -o "%." <<<"${TRAD[$k]}")" ] || echo "$k"
	done' _ "$ROOT/locale/messages/en.sh")" ""
check "aide : une version par langue" eq "$("$ROOT/acmechanic.sh" --lang en --help | sed -n 3p)/$("$ROOT/acmechanic.sh" --help --lang=fr | sed -n 3p)" "USAGE/UTILISATION"
check "aide : memes options dans les deux langues" eq "$(grep -oE '^ +-[^ ]+.*--[a-z-]+' "$ROOT/locale/aide.en.txt" | grep -oE -- '--?[a-z-]+' | sort -u)" \
	"$(grep -oE '^ +-[^ ]+.*--[a-z-]+' "$ROOT/locale/aide.fr.txt" | grep -oE -- '--?[a-z-]+' | sort -u)"
check "erreur d'usage dans la langue de --lang, meme place apres" grep -q 'Unknown option: --zorglub' <("$ROOT/acmechanic.sh" --zorglub --lang en 2>&1)
check "configuration : avertissement en anglais" grep -q 'unknown key CLE_INCONNUE, ignored' \
	<(echo CLE_INCONNUE=1 >"$TMP/en.conf"; env -u ACMECHANIC_CONF_AVERTI "$ROOT/acmechanic.sh" --lang en --config "$TMP/en.conf" --print-config 2>&1)
out="$(ACMECHANIC_LANG=en LOG_FILE="$TMP/en.log" bash -c 'SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"
	run_etape "Mise a jour du systeme" 5 true; ignorer_etape "100 % perso" "raison perso"; log "50 % de %s"; rapport_final Bilan' 2>&1)"
check "journal en anglais : etape, raison, verdict" eq "$(sed -E 's/^\S+ //; s/ in [0-9]+s$//' "$TMP/en.log" | head -5 | tr '\n' '|')" \
	"INFO  System update|INFO  System update -- done|WARN  100 % perso -- skipped: raison perso|INFO  50 % de %s|INFO  --- Summary: 1 succeeded, 1 skipped, 0 unchanged, 0 failed|"
check "ACMECHANIC_LANG=fr" eq "$(ACMECHANIC_LANG=fr bash -c 'source "$1/lib/i18n.sh"; t fin_echec 2' _ "$ROOT")" "Patatras ! 2 étape(s) en échec."
check "ACMECHANIC_LANG sans catalogue : francais" eq "$(langue_de ACMECHANIC_LANG=de)" "fr"

echo "documentation"
for doc in README bibliotheque/README docs/acmechanic docs/restore; do
	check "$doc : memes cles, options et commandes en francais et en anglais" \
		eq "$(sed -nE 's/^\| (`[^|]*`.*) \|.*/\1/p' "$ROOT/$doc.md" | sed 's/`KEY/`CLE/' | grep -oE '`(--?[a-z-]+|[A-Z][A-Z_]+)' | sort -u)" \
		"$(sed -nE 's/^\| (`[^|]*`.*) \|.*/\1/p' "$ROOT/$doc.fr.md" | grep -oE '`(--?[a-z-]+|[A-Z][A-Z_]+)' | sort -u)"
	for f in "$ROOT/$doc.md" "$ROOT/$doc.fr.md"; do
		morts=""
		while IFS= read -r lien; do
			[ -e "$(dirname "$f")/${lien%%#*}" ] || morts+="$lien "
		done < <(grep -oP '\]\(\K(?!https?:|#)[^)]+' "$f")
		check "${f#"$ROOT"/} : aucun lien mort" eq "$morts" ""
	done
done
# Chaque cle acceptee dans un fichier de reglages est documentee.
# shellcheck disable=SC2016
bash -c 'source "$ACMECHANIC_HOME/config.sh"; _config_lire_marqueurs; printf "%s\n" "${!CONFIG_TYPE[@]}"' 2>/dev/null |
	grep -vE '^MON_APP_|_(PROJET|DONNEES|URL|CANAL|SUDO)$' | sort -u >"$TMP/cles"
check "documentation : liste des cles lue" test "$(wc -l <"$TMP/cles")" -gt 50
for l in "" .fr; do
	oubliees="$(while read -r cle; do
		cat "$ROOT/docs/acmechanic$l.md" "$ROOT/bibliotheque/README$l.md" | grep -q "\`$cle" || echo "$cle"
	done <"$TMP/cles")"
	check "documentation$l : toutes les cles de configuration y sont" eq "$oubliees" ""
	check "README$l : version a jour" grep -q "version-$("$ROOT/acmechanic.sh" --version | cut -d' ' -f2)-green" "$ROOT/README$l.md"
done

echo "themes (locale/themes)"
for d in "$ROOT"/locale/themes/*/; do
	th="$(basename "$d")"
	n="$(bash -c 'source "$1/style.sh"; echo "${#THEME_ARC[@]}/${#THEME_ICONE}"' _ "$d" 2>/dev/null)"
	check "theme $th : style (10 couleurs, une icone)" eq "$n" "10/1"
	for c in fr en; do
		check "theme $th : $c.sh present" test -r "$d/$c.sh"
		extra="$(comm -23 <(cles "$d/$c.sh") <(cles "$ROOT/locale/fr.sh"))"
		check "theme $th/$c : seulement des cles connues" eq "$extra" ""
		check "theme $th/$c : %d garde dans fin_echec" grep -q 'fin_echec\]=".*%d' "$d/$c.sh"
	done
done
check "theme applique par-dessus la langue" eq "$(ACMECHANIC_LANG=fr ACMECHANIC_THEME=godzilla bash -c 'source "$1/lib/i18n.sh"; echo "${MSG[bruit_maj]}|${MSG[journal]}|${#THEME_ARC[@]}"' _ "$ROOT")" "Souffle atomique !|Journal complet : %s|10"
check "theme inconnu : sans effet" eq "$(ACMECHANIC_LANG=fr ACMECHANIC_THEME=nimporte bash -c 'source "$1/lib/i18n.sh"; t fin_ok' _ "$ROOT")" "Rideau ! Tout est en ordre."
check "--themes liste les themes" grep -q 'enterprise' <("$ROOT/acmechanic.sh" --themes)
out="$(for i in $(seq 1 40); do ACMECHANIC_LANG=fr ACMECHANIC_THEME=hasard bash -c 'source "$1/lib/i18n.sh"; echo "$ACMECHANIC_THEME"' _ "$ROOT"; done | sort -u)"
check "theme au hasard : plusieurs themes tires" test "$(wc -l <<<"$out")" -ge 3
check "theme au hasard : seulement des themes existants" eq "$(grep -vxF -f <(ACMECHANIC_THEME='' bash -c 'source "$1/lib/i18n.sh"; i18n_themes' _ "$ROOT") <<<"$out")" ""
check "theme au hasard : tirage stable (rechargement)" eq "$(ACMECHANIC_LANG=fr ACMECHANIC_THEME=hasard bash -c 'source "$1/lib/i18n.sh"; a=$ACMECHANIC_THEME; i18n_charger; i18n_charger; [ "$a" = "$ACMECHANIC_THEME" ] && echo stable' _ "$ROOT")" "stable"
out="$(for i in $(seq 1 30); do ACMECHANIC_LANG=hasard bash -c 'source "$1/lib/i18n.sh"; echo "$I18N_LANGUE"' _ "$ROOT"; done | sort -u | tr '\n' ' ')"
check "langue au hasard : fr et en tirees" eq "$out" "en fr "

echo "points d'attention"
out="$(bash -c '
	SERVICE_NAME=att; source "$ACMECHANIC_HOME/lib/common.sh"
	export ACMECHANIC_ATTENTION_FICHIER="'"$TMP"'/att"
	point_attention "BIOS a mettre a jour" "sudo fwupdmgr update" "correctifs non appliques" "flash au prochain demarrage"
	cat "$ACMECHANIC_ATTENTION_FICHIER"
' 2>/dev/null | tail -1)"
check "point_attention : fichier partage (service, message, commande, pourquoi, attendu)" eq "$(tr '\037' '|' <<<"$out")" "att|BIOS a mettre a jour|sudo fwupdmgr update|correctifs non appliques|flash au prochain demarrage"
out="$(bash -c 'SERVICE_NAME=att; source "$ACMECHANIC_HOME/lib/common.sh"; point_attention "A faire" "curl x | sh" >/dev/null; rapport_attention ""' 2>/dev/null)"
check "rapport_attention : message et commande" grep -q 'A faire' <<<"$out"
check "rapport_attention : commande avec | intacte" grep -qF 'curl x | sh' <<<"$out"
out="$(bash -c 'SERVICE_NAME=att; source "$ACMECHANIC_HOME/lib/common.sh"; point_attention "A faire" "cmd-x" "risque-y" "effet-z" >/dev/null; rapport_attention ""' 2>/dev/null)"
check "rapport_attention : commande seule, sans pourquoi ni attendu" \
	eq "$(grep -c 'cmd-x' <<<"$out")/$(grep -c 'risque-y\|effet-z' <<<"$out")" "1/0"

A="$TMP/actions"
{
	printf 'svc\x1fRedemarrage requis\x1fsudo reboot\n'
	printf 'svc\x1fA faire\x1ftouch %s/fait1\n' "$TMP"
	printf 'svc\x1fAutre\x1ftouch %s/fait2\n' "$TMP"
	printf 'svc\x1fDoublon\x1ftouch %s/fait1\n' "$TMP"
	printf 'svc\x1fSans commande\x1f\n'
} >"$A"
out="$(printf 'o\nn\nn\n' | ACMECHANIC_PROPOSER=force ACMECHANIC_LANG=fr bash -c 'SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"; proposer_actions "$1"' _ "$A" 2>/dev/null)"
check "actions : acceptee => lancee" test -e "$TMP/fait1"
check "actions : refusee => rien" not test -e "$TMP/fait2"
check "actions : redemarrage propose en dernier" eq "$(grep -o 'Lancer « [^»]*»' <<<"$out" | tr '\n' ';')" "Lancer « touch $TMP/fait1 »;Lancer « touch $TMP/fait2 »;Lancer « sudo reboot »;"
out="$(ACMECHANIC_PROPOSER=oui bash -c 'SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"; proposer_actions "$1"' _ "$A" </dev/null 2>&1)"
check "actions : rien demande hors terminal" eq "$out" ""
printf 'svc\x1fLent\x1ftouch %s/fait3\n' "$TMP" >"$A"
out="$(sleep 2 | ACMECHANIC_DELAI_REPONSE=1 ACMECHANIC_PROPOSER=force ACMECHANIC_LANG=fr bash -c 'SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"; proposer_actions "$1"' _ "$A" 2>/dev/null)"
check "actions : delai ecoule => reponse par defaut (non)" not test -e "$TMP/fait3"
check "actions : delai ecoule annonce" grep -q 'Délai écoulé' <<<"$out"
check "actions : decompte affiche dans la question" grep -qF '[  1 s]' <<<"$out"
# Pourquoi et attendu : montres avant la question, sous l'en-tete
# (rang, service, constat) ; absents, aucune ligne vide a leur place.
{
	printf 'svc\x1fConstat-un\x1ftrue\x1fRisque-un\x1fEffet-un\n'
	printf 'svc\x1fConstat-deux\x1ftrue --deux\x1f\x1f\n'
	printf 'autre\x1fConstat-trois\x1ftrue\x1fRisque-trois\x1fEffet-trois\n'
} >"$A"
out="$(printf 'n\nn\n' | ACMECHANIC_DELAI_REPONSE=0 ACMECHANIC_PROPOSER=force ACMECHANIC_LANG=fr bash -c 'SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"; proposer_actions "$1"' _ "$A" 2>/dev/null)"
check "actions : en-tete avec rang, service et constat" grep -qF '1/2  svc — Constat-un' <<<"$out"
check "actions : pourquoi puis attendu, avant la question" \
	eq "$(grep -oE 'Pourquoi : Risque-un|Attendu  : Effet-un|Lancer « true »' <<<"$out" | tr '\n' ';')" \
	"Pourquoi : Risque-un;Attendu  : Effet-un;Lancer « true »;"
check "actions : meme commande, autre pourquoi => proposee une fois" not grep -q 'Constat-trois' <<<"$out"
check "actions : sans pourquoi ni attendu, rien a leur place" \
	eq "$(grep -A1 'Constat-deux' <<<"$out" | tail -1 | grep -c 'Lancer « true --deux »')" "1"

echo "sauvegardes (lib/backup.sh)"
out="$(bash -c '
	SERVICE_NAME=test
	source "$ACMECHANIC_HOME/lib/common.sh"
	source "$ACMECHANIC_HOME/lib/backup.sh"
	src="'"$TMP"'/src"; mkdir -p "$src/config"; echo secret-de-test >"$src/config/a.txt"
	BACKUP_GARDER=2
	for i in 1 2 3; do creer_sauvegarde demo "$src" config >/dev/null 2>&1 || exit 1; sleep 1; done
	n=$(find "$BACKUP_ROOT/demo" -name "demo_*.tar.gz" | wc -l)
	a=$(find "$BACKUP_ROOT/demo" -name "demo_*.tar.gz" | sort | tail -1)
	verifier_sauvegarde "$a" >/dev/null 2>&1 && echo "$n ok" || echo "$n ko"
')"
check "rotation (garder 2) + verification SHA-256" eq "$out" "2 ok"

echo "Docker : pulls et prune en parallele"
unset DELAI_VERROU_EXCLUSIF DELAI_VERROU_PARTAGE
# Les detenteurs du verrou posent un temoin SOUS le verrou : on attend
# le temoin (10 s au plus) plutot qu'un delai fixe (machine chargee).
ATTENDRE='attendre() {
	local i
	for i in $(seq 200); do [ -e "$1" ] && return 0; sleep 0.05; done
	echo "temoin absent : $1" >&2; exit 1
}'
rm -f "$TMP/tient" "$TMP/prune-lance" "$TMP/docker-reel"
out="$(bash -c "$ATTENDRE"'
	SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"
	avec_verrou_images partage bash -c "touch \"\$1/tient\"; sleep 2; echo pull" _ "$1" &
	attendre "$1/tient"
	DELAI_VERROU_EXCLUSIF=30 avec_verrou_images exclusif echo prune
	wait
' _ "$TMP" 2>/dev/null)"
check "prune (exclusif) attend la fin du pull en cours (partage)" eq "$out" $'pull\nprune'
rm -f "$TMP/tient"
out="$(bash -c "$ATTENDRE"'
	SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"
	t="$1"; docker() { echo "docker $*" >>"$t/docker-reel"; }   # jamais le vrai Docker
	avec_verrou_images partage bash -c "touch \"\$1/tient\"; sleep 2" _ "$1" &
	attendre "$1/tient"
	DELAI_VERROU_PARTAGE=0 avec_verrou_images partage true; echo "partage=$?"
	DELAI_VERROU_EXCLUSIF=0 avec_verrou_images exclusif touch "$1/prune-lance"; echo "exclusif=$?"
	DELAI_VERROU_EXCLUSIF=0 nettoyer_images; echo "prune-reporte=$?"
	wait
	DELAI_VERROU_EXCLUSIF=0 avec_verrou_images exclusif true; echo "libere=$?"
	avec_verrou_images partage bash -c "sleep 2 &"
	DELAI_VERROU_EXCLUSIF=0 avec_verrou_images exclusif true; echo "non-legue=$?"
	avec_verrou_images exclusive true; echo "mode=$?"
' _ "$TMP" 2>/dev/null)"
check "un second pull (partage) passe pendant un pull" grep -qx 'partage=0' <<<"$out"
check "un prune (exclusif) ne passe pas pendant un pull (code 75)" grep -qx 'exclusif=75' <<<"$out"
check "commande non lancee sans le verrou" not test -e "$TMP/prune-lance"
check "prune reporte sans echec quand des pulls tournent" grep -qx 'prune-reporte=0' <<<"$out"
check "prune reporte : Docker jamais appele" not test -e "$TMP/docker-reel"
check "verrou libere a la fin de la commande" grep -qx 'libere=0' <<<"$out"
check "verrou non legue aux processus laisses derriere (8>&-)" grep -qx 'non-legue=0' <<<"$out"
check "mode de verrou invalide refuse (code 2)" grep -qx 'mode=2' <<<"$out"
# Delais d'etape = attente du verrou + delai de l'operation (sinon
# run_etape couperait une etape qui attend encore le verrou).
out="$(DELAI_VERROU_PARTAGE=7 DELAI_PULL=100 bash -c 'SERVICE_NAME=t
	source "$ACMECHANIC_HOME/lib/common.sh"
	echo "$(delai_etape_pull) $(delai_etape_up) $(delai_etape_prune) $(delai_etape_prune 5)"
	DELAI_VERROU_EXCLUSIF=11; delai_etape_prune')"
check "delais d'etape : attente du verrou comprise" eq "$out" $'107 187 400 305\n311'
out="$(bash -c 'SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"
	docker() { return 3; }; nettoyer_images 2>/dev/null; echo "rc=$?"')"
check "prune en echec (verrou obtenu) : code de Docker remonte" eq "$out" "rc=3"
# Bouchons : conteneur actif sur une autre image que celle du tag cible
# (changement de tag), registre joignable. etat_verrou : vu de dehors.
MSD_BOUCHONS="$ATTENDRE"'
	SERVICE_NAME=t; source "$ACMECHANIC_HOME/lib/common.sh"; source "$ACMECHANIC_HOME/lib/backup.sh"
	conteneur_actif() { return 0; }; conteneur_a_jour() { return 1; }
	version_docker() { echo v1; }; digest_image() { echo; }
	digest_registre() { echo sha256:neuf; }; etat_sante() { echo healthy; }
	config_a_jour() { return 0; }
	etat_verrou() {   # libre | partage | exclusif
		local f="$VERROU_DIR/maintenance-docker-prune.lock" x=0 s=0
		flock -n -x "$f" true || x=$?
		flock -n -s "$f" true || s=$?
		if [ "$x" -eq 0 ]; then echo libre
		elif [ "$x" -eq 1 ] && [ "$s" -eq 0 ]; then echo partage
		elif [ "$x" -eq 1 ] && [ "$s" -eq 1 ]; then echo exclusif
		else echo "erreur $x/$s"; fi
	}'
rm -f "$TMP/compose.log"
out="$(bash -c "$MSD_BOUCHONS"'
	docker() { return 1; }   # image cible absente en local
	compose() { echo "$*" >>"$1/compose.log"; [ "$2" != pull ]; }
	maintenir_service_docker "$1" svc "" editeur/app:latest non /d >/dev/null 2>&1
	echo "echecs=$NB_ECHEC"' _ "$TMP")"
check "pull en echec : un seul echec compte" eq "$out" "echecs=1"
check "pull en echec : le pull a bien ete tente" grep -qE ' pull svc$' "$TMP/compose.log"
check "pull en echec, image cible absente : conteneur actif jamais arrete" \
	not grep -qE ' (down|up) ' "$TMP/compose.log"
# Conteneur deja arrete : la garde ne s'applique pas, on tente la creation.
rm -f "$TMP/compose.log"
bash -c "$MSD_BOUCHONS"'
	conteneur_actif() { return 1; }
	docker() { return 1; }
	compose() { echo "$*" >>"$1/compose.log"; [ "$2" != pull ]; }
	maintenir_service_docker "$1" svc "" editeur/app:latest non /d' _ "$TMP" >/dev/null 2>&1
check "conteneur arrete : creation tentee malgre le pull en echec" \
	grep -qE ' up -d svc$' "$TMP/compose.log"
rm -f "$TMP/compose.log"
out="$(bash -c "$MSD_BOUCHONS"'
	docker() { [ "$1 $2" = "image prune" ]; }   # image absente ; prune OK
	compose() { echo "$*" >>"$1/compose.log"; }   # pull « reussi »
	maintenir_service_docker "$1" svc "" editeur/app:latest non /d >/dev/null 2>&1
	echo "echecs=$NB_ECHEC"' _ "$TMP")"
check "pull reussi mais image absente : echec signale" eq "$out" "echecs=1"
check "pull reussi mais image absente : conteneur jamais arrete" \
	not grep -qE ' (down|up) ' "$TMP/compose.log"
rm -f "$TMP/compose.log"
bash -c "$MSD_BOUCHONS"'
	docker() {   # image cible tiree ; le prune note l etat du verrou
		case "$1 $2" in
		"image prune") echo "image prune [$(etat_verrou)]" >>"$VERROU_DIR/compose.log" ;;
		esac
		return 0
	}
	compose() { echo "$* [$(etat_verrou)]" >>"$1/compose.log"; }
	maintenir_service_docker "$1" svc "" editeur/app:latest non /d' _ "$TMP" >/dev/null 2>&1
out="$(cat "$TMP/compose.log" 2>/dev/null)"
check "pull reussi : arret puis recreation" grep -qE ' down svc \[libre\]' <<<"$out"
check "pull sous verrou partage" grep -qE ' pull svc \[partage\]' <<<"$out"
check "up sous verrou partage (pull implicite des dependances)" grep -qE ' up -d .*svc \[partage\]' <<<"$out"
check "prune sous verrou exclusif" grep -qx 'image prune \[exclusif\]' <<<"$out"
# Redemarrage en echec : l'image precedente (devenue orpheline apres le pull)
# n'est pas purgee, elle sert de retour arriere ; nominal : purge inchangee.
for mode in echec ok; do
	rm -f "$TMP/compose.log"
	MODE=$mode bash -c "$MSD_BOUCHONS"'
		docker() { echo "docker $*" >>"$VERROU_DIR/compose.log"; return 0; }
		compose() { echo "$*" >>"$1/compose.log"; [ "$MODE" = ok ] || [ "$2" != up ]; }
		maintenir_service_docker "$1" svc "" editeur/app:latest non /d' _ "$TMP" >/dev/null 2>&1
	n="$(grep -c 'docker image prune' "$TMP/compose.log")"
	if [ "$mode" = echec ]; then check "redemarrage en echec : images non purgees" eq "$n" "0"
	else check "redemarrage reussi : images purgees" eq "$n" "1"; fi
done
# Sauvegarde en echec : pas de mise a jour, la version actuelle est relancee.
sauvegarde_msd() { # sauvegarde_msd <actif : 0|1> <creer_sauvegarde : code> <source>
	rm -f "$TMP/compose.log"
	bash -c "$MSD_BOUCHONS"'
		docker() { echo "docker $*" >>"$VERROU_DIR/compose.log"; return 0; }
		compose() { echo "$*" >>"$1/compose.log"; }
		creer_sauvegarde() { echo "sauvegarde" >>"$VERROU_DIR/compose.log"; return '"$2"'; }
		conteneur_actif() { return '"$1"'; }
		maintenir_service_docker "$1" svc "" editeur/app:latest oui "$2" conf' _ "$TMP" "$3" >/dev/null 2>&1
	grep -oE ' (stop|start|down|up) |^sauvegarde|image prune' "$TMP/compose.log" | xargs
}
mkdir -p "$TMP/msd/conf"
check "sauvegarde en echec : version actuelle relancee, rien de recree ni purge" eq "$(sauvegarde_msd 0 1 "$TMP/msd")" "stop sauvegarde start"
check "sauvegarde en echec, service deja arrete : il le reste" eq "$(sauvegarde_msd 1 1 "$TMP/msd")" "stop sauvegarde"
check "sauvegarde reussie : mise a jour" eq "$(sauvegarde_msd 0 0 "$TMP/msd")" "stop sauvegarde down up image prune"
check "premiere installation, aucune donnee : creation sans sauvegarde" eq "$(sauvegarde_msd 1 1 "$TMP/absent")" "stop down up image prune"
# Compose lance comme a la main, depuis le dossier du projet.
mkdir -p "$TMP/bin-pwd" "$TMP/proj"; printf '#!/bin/sh\necho "$PWD|$*"\n' >"$TMP/bin-pwd/docker"; chmod +x "$TMP/bin-pwd/docker"
val="$(PATH="$TMP/bin-pwd:$PATH" bash -c 'source "$ACMECHANIC_HOME/lib/common.sh"; compose "$1" ps; COMPOSE_FICHIER=/x.yml compose "$1" ps' _ "$TMP/proj" | xargs)"
check "compose : depuis le projet sans -f (override et .env lus), COMPOSE_FICHIER sinon" eq "$val" "$TMP/proj|compose ps $PWD|compose --project-directory $TMP/proj -f /x.yml ps"
# Image jamais tiree, registre joignable : memes regles.
for v in "msd|stop sauvegarde down up image prune" "absent|stop down up image prune"; do
	val="$(MSD_BOUCHONS="$MSD_BOUCHONS"'
		digest_registre() { echo sha256:neuf; }; digest_image() { :; }; version_docker() { return 1; }' sauvegarde_msd 1 0 "$TMP/${v%%|*}")"
	check "image jamais tiree, donnees : ${v%%|*} => ${v#*|}" eq "$val" "${v#*|}"
done
val="$(bash -c 'source "$ACMECHANIC_HOME/lib/common.sh"
	tag_date() { case "$2" in latest) echo 2026-12-01 ;; *) echo 2026-01-01 ;; esac; }
	for t in 1 lts 2.3.4 edge unstable latest; do choisir_tag "editeur/app:$t"; done' | xargs)"
check "etiquette choisie suivie telle quelle, canal de pointe compare a latest" eq "$val" "1 lts 2.3.4 latest latest latest"
# Un echec ANTERIEUR au redemarrage (NB_ECHEC deja a 1) ne bloque pas la purge :
# seul l'ecart pendant le redemarrage compte.
rm -f "$TMP/compose.log"
MODE=ok bash -c "$MSD_BOUCHONS"'
	docker() { echo "docker $*" >>"$VERROU_DIR/compose.log"; return 0; }
	compose() { echo "$*" >>"$1/compose.log"; }
	NB_ECHEC=1
	maintenir_service_docker "$1" svc "" editeur/app:latest non /d' _ "$TMP" >/dev/null 2>&1
check "echec anterieur, redemarrage reussi : images purgees" eq "$(grep -c 'docker image prune' "$TMP/compose.log")" "1"
# Delais passes a run_etape, a chaque appel : l'attente du verrou y est
# comprise (delai_etape_*), sinon l'etape serait coupee pendant qu'elle
# attend encore un prune. Le faux run_etape note <libelle>|<delai>.
ETAPES_BOUCHON='
	run_etape() { echo "$1|$2" >>"$ETAPES"; shift 2; "$@"; }
	docker() { return 0; }
	compose() { :; }'
delais_etapes() {  # delais_etapes <bouchons en plus> : etapes d un passage de maintenir_service_docker
	rm -f "$TMP/etapes.log"
	ETAPES="$TMP/etapes.log" DELAI_VERROU_PARTAGE=7 DELAI_PULL=100 ATTENTE_PRUNE_SERVICE=5 \
		bash -c "$MSD_BOUCHONS$ETAPES_BOUCHON$1"'
		maintenir_service_docker "$1" svc "" editeur/app:latest non /d' _ "$TMP" >/dev/null 2>&1
	cat "$TMP/etapes.log" 2>/dev/null
}
out="$(delais_etapes '')"
check "mise a jour : delai du pull, attente du verrou comprise" grep -qx "svc : pull de l'image|107" <<<"$out"
check "mise a jour : delai du redemarrage, attente du verrou comprise" grep -qx 'svc : redemarrage|187' <<<"$out"
check "mise a jour : delai du prune, attente courte comprise" \
	grep -qx 'svc : nettoyage images orphelines|305' <<<"$out"
out="$(delais_etapes '
	conteneur_a_jour() { return 0; }; digest_image() { echo sha256:neuf; }
	config_a_jour() { return 1; }')"
check "recreation : delai du up, attente du verrou comprise" grep -qx 'svc : recreation|187' <<<"$out"
out="$(delais_etapes '
	conteneur_actif() { return 1; }; version_docker() { return 1; }')"
check "conteneur absent : delai du pull, attente du verrou comprise" grep -qx "svc : pull de l'image|107" <<<"$out"
check "conteneur absent : delai du redemarrage, attente du verrou comprise" \
	grep -qx 'svc : redemarrage|187' <<<"$out"
# Des prune tiennent l'exclusif au-dela de DELAI_VERROU_PARTAGE : le
# redemarrage qui suit un arret part quand meme (service jamais coupe).
rm -f "$TMP/compose.log" "$TMP/tient" "$TMP/liberer"
bash -c "$MSD_BOUCHONS"'
	docker() { return 0; }
	compose() { echo "$* [$(etat_verrou)]" >>"$1/compose.log"; }
	trap '\''touch "$1/liberer"'\'' EXIT   # le detenteur part toujours
	avec_verrou_images exclusif bash -c "touch \"\$1/tient\"
		for i in \$(seq 600); do [ -e \"\$1/liberer\" ] && break; sleep 0.05; done" _ "$1" &
	attendre "$1/tient"
	d=$SECONDS
	DELAI_VERROU_PARTAGE=0 DELAI_VERROU_EXCLUSIF=30 ATTENTE_PRUNE_SERVICE=0 \
		maintenir_service_docker "$1" svc "" editeur/app:latest non /d
	echo "duree=$((SECONDS - d))" >>"$1/compose.log"
	touch "$1/liberer"; wait' _ "$TMP" >/dev/null 2>&1
out="$(cat "$TMP/compose.log" 2>/dev/null)"
check "prune apres mise a jour : attente courte, pas DELAI_VERROU_EXCLUSIF" \
	test "$(sed -n 's/^duree=//p' <<<"$out")" -lt 15
check "prune en cours : arret puis redemarrage quand meme" \
	grep -qE ' down svc \[' <<<"$out"
check "prune en cours : le service est relance sans verrou" \
	grep -qE ' up -d svc \[exclusif\]' <<<"$out"
# Recreation (configuration modifiee, image a jour) : sous verrou partage.
rm -f "$TMP/compose.log"
bash -c "$MSD_BOUCHONS"'
	conteneur_a_jour() { return 0; }; digest_image() { echo sha256:neuf; }
	config_a_jour() { return 1; }   # configuration modifiee : recreation
	docker() { return 0; }
	compose() { echo "$* [$(etat_verrou)]" >>"$1/compose.log"; }
	maintenir_service_docker "$1" svc "" editeur/app:latest non /d' _ "$TMP" >/dev/null 2>&1
check "recreation (configuration modifiee) sous verrou partage" \
	grep -qE ' up -d --force-recreate svc \[partage\]' "$TMP/compose.log"
# Fichier de verrou illisible (autre compte) : « non obtenu », jamais
# un redemarrage abandonne. Sans objet en root (lecture toujours permise).
if [ "$(id -u)" -ne 0 ]; then
	rm -f "$TMP/compose.log"
	out="$(VERROU_DIR="$TMP/illisible" bash -c "$MSD_BOUCHONS"'
		mkdir -p "$VERROU_DIR"; : >"$VERROU_DIR/maintenance-docker-prune.lock"
		chmod 000 "$VERROU_DIR/maintenance-docker-prune.lock"
		avec_verrou_images partage true 2>/dev/null; echo "rc=$?"
		compose() { echo "$*" >>"$1/compose.log"; }
		demarrer_service "$1" svc >/dev/null 2>&1; echo "redemarrage=$?"' _ "$TMP")"
	check "verrou illisible : code 75" grep -qx 'rc=75' <<<"$out"
	check "verrou illisible : redemarrage reussi" grep -qx 'redemarrage=0' <<<"$out"
	check "verrou illisible : le redemarrage part sans verrou" \
		grep -qE ' up -d svc$' "$TMP/compose.log"
fi

echo "systeme : fichiers de configuration modifies (dpkg)"
# Passage --systeme de bout en bout, avec un PATH reduit a un dossier de
# liens : le sudo et le gestionnaire de paquets y sont des bouchons (le
# faux sudo note ses arguments et n'execute rien), les vrais sont hors
# d'atteinte. Lance depuis une copie sans local.conf ni depot git : les
# reglages de la machine ne priment pas sur ceux du test.
C="$TMP/copie-systeme"
mkdir -p "$C"
cp -r "$ROOT/acmechanic.sh" "$ROOT/config.sh" "$ROOT/lib" "$ROOT/locale" "$C"/
P="$TMP/path-systeme"
mkdir -p "$P"
IFS=: read -ra dossiers_path <<<"$PATH"
for d in "${dossiers_path[@]}"; do cp -s "$d"/* "$P"/ 2>/dev/null; done
rm -f "$P/sudo" "$P/nala" "$P/apt-get"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"$SUDO_TEMOIN"\n' >"$P/sudo"
chmod +x "$P/sudo"
passage_systeme() {  # passage_systeme <gestionnaire> : affiche la ligne de mise a jour vue par sudo
	printf '#!/bin/sh\n' >"$P/$1"
	chmod +x "$P/$1"
	SUDO_TEMOIN="$TMP/sudo-$1" PATH="$P" SERVICES_DIR="$TMP/vide" ORDRE_DIR="$TMP/vide" \
		ACMECHANIC_AUTO_MAJ=non "$C/acmechanic.sh" --systeme </dev/null >/dev/null 2>&1
	rm -f "$P/$1"
	grep -E " $1 .*upgrade" "$TMP/sudo-$1"
}
for gest in nala apt-get; do
	ligne="$(passage_systeme "$gest")"
	check "$gest : mise a jour lancee, sans question (noninteractive, -y)" \
		grep -qE "^-n env DEBIAN_FRONTEND=noninteractive $gest .*-y" <<<"$ligne"
	check "$gest : fichier de configuration modifie garde (--force-confold)" \
		grep -q -- ' -o Dpkg::Options::=--force-confold' <<<"$ligne"
	check "$gest : choix par defaut de dpkg quand il existe (--force-confdef)" \
		grep -q -- ' -o Dpkg::Options::=--force-confdef' <<<"$ligne"
done

echo "verrou des images : ouverture en echec apres le controle"
# Le fichier est lisible, mais son ouverture sur le descripteur 8 echoue
# (limite de descripteurs) : meme classe que le fichier qui disparait
# entre le controle et l'ouverture. Attendu : « non obtenu » (75), donc
# un redemarrage qui part quand meme, sans verrou.
rm -f "$TMP/compose.log"
out="$(bash -c '
	SERVICE_NAME=test-ouverture
	source "$ACMECHANIC_HOME/lib/common.sh"
	: >"$VERROU_DIR/maintenance-docker-prune.lock"
	compose() { echo "$*" >>"$1/compose.log"; }
	exec 3>&- 4>&- 5>&- 6>&- 7>&-   # descripteurs legues par le lanceur
	ulimit -n 8
	avec_verrou_images partage true 2>/dev/null; echo "rc=$?"
	demarrer_service "$1" svc >/dev/null 2>&1; echo "demarrage=$?"' _ "$TMP")"
check "ouverture du verrou en echec : code 75" grep -qx 'rc=75' <<<"$out"
check "ouverture du verrou en echec : le service est relance" grep -qx 'demarrage=0' <<<"$out"
check "ouverture du verrou en echec : relance sans verrou" \
	grep -qE ' up -d svc$' "$TMP/compose.log"

echo "verrou : execution deja en cours"
# Le verrou est tenu par un autre processus : arret, et un conseil qui ne
# fait pas supprimer le fichier (un processus qui le tient encore
# garderait son verrou sur l'ancien fichier : exclusion rompue).
mkdir -p "$TMP/verrou-tenu"
# flock -o : le detenteur ne legue pas son descripteur au script refuse.
flock -x -o "$TMP/verrou-tenu/maintenance-test-tenu.lock" \
	env VERROU_DIR="$TMP/verrou-tenu" bash -c '
	SERVICE_NAME=test-tenu
	source "$ACMECHANIC_HOME/lib/common.sh"
	prendre_verrou
	echo "suite sans verrou" >"$VERROU_DIR/suite"' >/dev/null 2>&1
check "verrou tenu : arret, code 4" eq "$?" 4
check "verrou tenu : rien ne tourne sans verrou" not test -e "$TMP/verrou-tenu/suite"
check "verrou tenu : conseil de chercher le processus" \
	grep -q 'ERROR .*fuser -v' "$LOG_DIR/test-tenu.log"
check "verrou tenu : ne conseille plus de supprimer le verrou" \
	not grep -q 'ou supprimez le verrou' "$LOG_DIR/test-tenu.log"
if command -v fuser >/dev/null 2>&1; then
	check "verrou tenu : seul le detenteur est liste, pas le script refuse" \
		grep -qE '\(PID [0-9]+\)$' "$LOG_DIR/test-tenu.log"
fi

echo "verrou : dossier des verrous absent"
out="$(VERROU_DIR="$TMP/absent" bash -c '
	SERVICE_NAME=test-verrou
	source "$ACMECHANIC_HOME/lib/common.sh"
	prendre_verrou
	echo "suite sans verrou"' 2>&1)"
rc=$?
check "dossier des verrous absent : arret, code 1" eq "$rc" 1
check "dossier des verrous absent : rien ne tourne sans verrou" not grep -q 'suite sans verrou' <<<"$out"
check "dossier des verrous absent : VERROU_DIR nomme au journal" \
	grep -q 'ERROR .*VERROU_DIR' "$LOG_DIR/test-verrou.log"
# Fichier de verrou d'un autre compte (ici : sans droit d'ecriture), dans
# un dossier correct. Sans objet en root (ecriture toujours permise).
if [ "$(id -u)" -ne 0 ]; then
	mkdir -p "$TMP/verrou-autre" && : >"$TMP/verrou-autre/maintenance-test-autre.lock"
	chmod 444 "$TMP/verrou-autre/maintenance-test-autre.lock"
	VERROU_DIR="$TMP/verrou-autre" bash -c '
		SERVICE_NAME=test-autre
		source "$ACMECHANIC_HOME/lib/common.sh"
		prendre_verrou
		echo "suite sans verrou" >"$VERROU_DIR/suite"' >/dev/null 2>&1
	check "fichier de verrou d'un autre compte : arret, code 1" eq "$?" 1
	check "fichier de verrou d'un autre compte : rien ne tourne sans verrou" \
		not test -e "$TMP/verrou-autre/suite"
	check "fichier de verrou d'un autre compte : cause nommee au journal" \
		grep -q 'ERROR .*autre compte' "$LOG_DIR/test-autre.log"
fi

echo "journal : sorties lisibles"
# Tache anticipee d'un passage --systeme : au journal, le marqueur
# d'etape est separe de son texte.
passage_systeme apt-get >/dev/null
check "tache anticipee : marqueur separe du texte au journal" \
	not grep -qE '^(ETAPE|OK|ERREUR)[^ ]' "$LOG_DIR/acmechanic.log"
check "tache anticipee : son etape est au journal" \
	grep -qE '^ETAPE : .*apt-get update' "$LOG_DIR/acmechanic.log"
# Service en echec : la fin de sa sortie est gardee au journal (le
# fichier <service>.sortie est ecrase au passage suivant).
SK="$TMP/services-ko"
mkdir -p "$SK/enpanne"
printf '#!/bin/bash\nSERVICE_NAME=enpanne\nsource "${ACMECHANIC_HOME}/lib/common.sh"\necho "${DELAI_SERVICE:-absent}" >"$DELAI_VU"\nprintf "\\037ERREUR\\037etape-en-panne\\n"\nfor i in $(seq 25); do echo "remplissage-$i"; done\nprintf "\\033]0;titre\\007\\033[31mtrace-de-la-panne\\033(B\\033[0m\\n"\nprintf "octet\\0nul\\n"\nexit 1\n' \
	>"$SK/enpanne/enpanne.sh"
chmod +x "$SK/enpanne/enpanne.sh"
# Bouchons en tete du PATH : ni sudo, ni Docker, ni reseau (un passage
# avec un service detecte prechauffe le cache du registre).
BK="$TMP/bouchons-ko"
mkdir -p "$BK"
for c in sudo docker curl; do
	printf '#!/bin/sh\necho "$0 $*" >>"%s/appels"\n' "$BK" >"$BK/$c"
	chmod +x "$BK/$c"
done
# Sous fr_FR.UTF-8 quand elle existe (la CI la genere) : les plages de
# sed dependent de la collation, et celle-ci refuse [0-?].
locale_reelle="$(locale -a 2>/dev/null | grep -iE '^fr_FR\.utf-?8$' | head -n 1)"
# DELAI_SERVICE pose par un fichier de reglages, pas par l'environnement :
# sinon le service en heriterait sans qu'Acmechanic le transmette.
echo 'DELAI_SERVICE=777' >"$TMP/conf-delai"
LC_ALL="${locale_reelle:-$LC_ALL}" PATH="$BK:$PATH" SERVICES_DIR="$SK" ORDRE_DIR="$TMP/vide" \
	ACMECHANIC_CONF_SYSTEME="$TMP/conf-delai" DELAI_VU="$TMP/delai-vu" \
	ACMECHANIC_AUTO_MAJ=non "$C/acmechanic.sh" --services </dev/null >/dev/null 2>"$TMP/enpanne.err"
check "service en echec : passage en echec partiel (code 5)" eq "$?" 5
# Un script prive ne relit pas config.sh : il recoit le budget du passage.
check "DELAI_SERVICE transmis au service" eq "$(cat "$TMP/delai-vu")" 777
check "service en echec : le sudo appele est le bouchon" grep -q "^$BK/sudo " "$BK/appels"
check "service en echec : le docker appele est le bouchon" grep -q "^$BK/docker " "$BK/appels"
check "service en echec : fin de sa sortie au journal, sans sequences de terminal" \
	grep -q '^    trace-de-la-panne$' "$LOG_DIR/acmechanic.log"
# L'etape en echec, loin de la fin (25 lignes apres elle), reste dans
# l'extrait ; les lignes sautees sont marquees.
check "service en echec : etape en echec gardee, loin de la fin" \
	grep -q '^    ERREUR : etape-en-panne$' "$LOG_DIR/acmechanic.log"
check "service en echec : saut marque" grep -q '^    \[\.\.\.\]$' "$LOG_DIR/acmechanic.log"
check "service en echec : lignes hors des 20 dernieres sautees" \
	not grep -q '^    remplissage-7$' "$LOG_DIR/acmechanic.log"
check "service en echec : 20 dernieres lignes gardees" \
	grep -q '^    remplissage-8$' "$LOG_DIR/acmechanic.log"
check "service en echec : octet nul retire" grep -q '^    octetnul$' "$LOG_DIR/acmechanic.log"
check "service en echec : octet nul retire avant bash, sans avertissement" \
	not grep -qiE 'null byte|octet nul' "$TMP/enpanne.err"

echo "restore.sh : redemarrage sous le verrou des images"
# Restauration de bout en bout d'un service Docker, depuis une copie avec
# son propre fichier de reglages ; le faux docker (en tete du PATH) note chaque
# appel et l'etat du verrou des images vu de dehors.
R="$TMP/restore"
mkdir -p "$R/acm" "$R/bin" "$R/projet" "$R/donnees" "$R/source" "$R/sauvegardes/appli" "$R/verrou"
cp -r "$ROOT/restore.sh" "$ROOT/config.sh" "$ROOT/lib" "$ROOT/locale" "$R/acm"/
cat >"$R/acmechanic.conf" <<FIN
SERVICES_CONNUS=appli
RESTAURATION[appli:type]=docker
RESTAURATION[appli:cible]=$R/donnees
RESTAURATION[appli:projet]=$R/projet
RESTAURATION[appli:conteneur]=appli
FIN
echo ancien >"$R/donnees/fichier"
echo restaure >"$R/source/fichier"
tar czf "$R/sauvegardes/appli/appli_2026-01-01_00-00-00.tar.gz" -C "$R/source" fichier
cat >"$R/bin/docker" <<'FIN'
#!/usr/bin/env bash
f="$VERROU_DIR/maintenance-docker-prune.lock" etat=libre
if [ -e "$f" ] && ! flock -n -x "$f" true; then
	etat=exclusif
	flock -n -s "$f" true && etat=partage
fi
echo "$* [$etat]${APPLI_TAG:+ tag=$APPLI_TAG}" >>"$DOCKER_TEMOIN"
[ -z "${KO:-}" ] || exit 1
[ -z "${ABSENT:-}" ] || exit 0
case "$*" in *" ps -"*) echo abc ;; *" ${COUPE:-aucune} "*) [ -e "$DOCKER_TEMOIN.coupe" ] || { : >"$DOCKER_TEMOIN.coupe"; pkill -TERM -o -f "${VERROU_DIR%/verrou}/acm/restore.sh"; sleep 0.5; } ;; esac
FIN
chmod +x "$R/bin/docker"
DOCKER_TEMOIN="$R/docker.log" PATH="$R/bin:$PATH" BACKUP_ROOT="$R/sauvegardes" VERROU_DIR="$R/verrou" \
	ACMECHANIC_CONFIG="$R/acmechanic.conf" ABSENT=1 "$R/acm/restore.sh" appli 1 <<<oui >/dev/null 2>&1
check "restore.sh : donnees restaurees" eq "$(cat "$R/donnees/fichier" 2>/dev/null)" restaure
check "restore.sh : conteneur arrete avant la restauration" \
	grep -qE '^compose stop appli \[' "$R/docker.log"
check "restore.sh : redemarrage sous verrou partage, sans rien retirer" \
	grep -qE '^compose up -d appli \[partage\]$' "$R/docker.log"
# Un prune en cours (verrou exclusif) : l'attente est dite a l'ecran. Le
# faux prune ne rend le verrou qu'une fois cette annonce vue (30 s au plus).
rm -f "$R/docker.log"
: >"$R/ecran"
flock -x "$R/verrou/maintenance-docker-prune.lock" timeout 30 bash -c '
	until grep -q "En attente du verrou" "$1"; do sleep 0.2; done' _ "$R/ecran" &
for _ in $(seq 100); do   # 10 s au plus : le faux prune tient le verrou
	flock -n -x "$R/verrou/maintenance-docker-prune.lock" true || break
	sleep 0.1
done
DOCKER_TEMOIN="$R/docker.log" PATH="$R/bin:$PATH" BACKUP_ROOT="$R/sauvegardes" VERROU_DIR="$R/verrou" \
	ACMECHANIC_CONFIG="$R/acmechanic.conf" ABSENT=1 "$R/acm/restore.sh" appli 1 <<<oui >"$R/ecran" 2>&1
wait
check "restore.sh : attente du verrou annoncee a l'ecran" grep -q 'En attente du verrou' "$R/ecran"
check "restore.sh : redemarrage une fois le prune fini" \
	grep -qE '^compose up -d appli \[partage\]$' "$R/docker.log"
# Service Docker : jamais laisse arrete quand rien n'a change.
rest_docker() { # rest_docker <numero> [VAR=valeur...]
	local n="$1"; shift; : >"$R/docker.log"
	env DOCKER_TEMOIN="$R/docker.log" BACKUP_ROOT="$R/sauvegardes" VERROU_DIR="$R/verrou" PATH="$R/bin:$PATH" \
		ACMECHANIC_CONFIG="$R/acmechanic.conf" "$@" "$R/acm/restore.sh" appli "$n" <<<oui >"$R/ecran" 2>&1
}
echo casse >"$R/sauvegardes/appli/appli_2026-01-02_00-00-00.tar.gz"
rest_docker 1; rc=$?
check "restore.sh : archive illisible => le service n'est pas arrete" eq "$rc/$(grep -c ' stop ' "$R/docker.log")" "1/0"
mkdir -p "$R/faux"; printf '#!/bin/sh\nexit 1\n' >"$R/faux/mv"; chmod +x "$R/faux/mv"
rest_docker 2 PATH="$R/faux:$R/bin:$PATH"; rc=$?
check "restore.sh : echec sans changement => service relance" \
	eq "$rc/$(grep -c ' stop appli ' "$R/docker.log")/$(grep -c ' start appli ' "$R/docker.log")" "1/1/1"
rm "$R/faux/mv"
rest_docker 2; rc=$?
check "restore.sh : le conteneur d'avant est relance, jamais recree" \
	eq "$rc/$(grep -c ' start appli ' "$R/docker.log")/$(grep -c ' up ' "$R/docker.log")" "0/1/0"
rest_docker 2 ABSENT=1 APPLI_CANAL=unstable
check "restore.sh : conteneur disparu => recree sur le canal regle" grep -q ' up -d appli .* tag=unstable$' "$R/docker.log"
rm -f "$R/docker.log.coupe"; rest_docker 2 COUPE=stop; rc=$?
check "restore.sh : interrompu pendant l'arret => service relance, rien de restaure" \
	eq "$rc/$(grep -c ' start appli ' "$R/docker.log")/$(grep -c "rien n'a ete restaure" "$R/ecran")" "143/1/1"
rm -f "$R/docker.log.coupe"; rest_docker 2 COUPE=start; rc=$?
check "restore.sh : interrompu pendant le redemarrage => relance retentee avant de quitter" \
	eq "$rc/$(grep -c ' start appli ' "$R/docker.log")" "143/2"
rest_docker 2 ABSENT=1 APPLI_CANAL=14 KO=1
check "restore.sh : echec du redemarrage => commande de secours avec le canal regle" \
	grep -qF "(cd $R/projet && APPLI_TAG=14 docker compose up -d appli)" "$R/ecran"
# Restauration de fichiers : rien n'est perdu, quoi qu'il arrive.
cat >"$R/fichiers.conf" <<FIN
SERVICES_CONNUS=notes
RESTAURATION[notes:type]=fichiers
RESTAURATION[notes:cible]=$R/notes
FIN
mkdir -p "$R/src2/é" "$R/src2/b" "$R/src2/neuf" "$R/sauvegardes/notes" "$R/faux"
echo ARCHIVE | tee "$R/src2/é/f" "$R/src2/b/f" "$R/src2/neuf/f" >/dev/null
tar czf "$R/sauvegardes/notes/notes_2026-01-01_00-00-00.tar.gz" -C "$R/src2" é b neuf
restaurer() { # restaurer [VAR=valeur...] : remet un etat ACTUEL, puis restaure
	rm -rf "$R/notes"; mkdir -p "$R/notes/é" "$R/notes/b"
	echo ACTUEL | tee "$R/notes/é/f" "$R/notes/b/f" >/dev/null
	env BACKUP_ROOT="$R/sauvegardes" VERROU_DIR="$R/verrou" ACMECHANIC_CONFIG="$R/fichiers.conf" "$@" \
		"$R/acm/restore.sh" notes 01 <<<oui >"$R/ecran" 2>&1
}
etat_notes() { cat "$R/notes/é/f" "$R/notes/b/f" 2>&1 | tr '\n' ' '; find "$R/notes" -name '.avant-*' | wc -l; [ -e "$R/notes/neuf" ] && echo neuf; }
restaurer LC_ALL=C; rc=$?
check "restore.sh : nom accentue sous LC_ALL=C, l'etat precedent est garde (choix « 01 »)" \
	eq "$rc/$(cat "$R/notes/é/f")/$(cat "$R"/notes/.avant-*/é/f)" "0/ARCHIVE/ACTUEL"
printf '#!/bin/sh\ncase "$*" in *"notes/é "*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v mv)" >"$R/faux/mv"; chmod +x "$R/faux/mv"
restaurer PATH="$R/faux:$PATH"; rc=$?
check "restore.sh : mise de cote refusee en route => tout est remis en place" eq "$rc/$(etat_notes)" "1/ACTUEL ACTUEL 0"
rm "$R/faux/mv"
printf '#!/bin/sh\n%s "$@" || exit\ncase "$1" in xzf) kill -TERM $PPID ;; esac\n' "$(command -v tar)" >"$R/faux/tar"; chmod +x "$R/faux/tar"
restaurer PATH="$R/faux:$PATH"; rc=$?
check "restore.sh : interrompu pendant l'extraction => retour a l'etat precedent" eq "$rc/$(etat_notes)" "1/ACTUEL ACTUEL 0"
printf '#!/bin/sh\n%s "$@" || exit\ncase "$1" in xzf) sleep 1; kill -TERM $PPID ;; esac\n' "$(command -v tar)" >"$R/faux/tar"
rm -rf "$R/notes"; mkdir -p "$R/notes/é" "$R/notes/b"; echo ACTUEL | tee "$R/notes/é/f" "$R/notes/b/f" >/dev/null
PATH="$R/faux:$PATH" BACKUP_ROOT="$R/sauvegardes" VERROU_DIR="$R/verrou" ACMECHANIC_CONFIG="$R/fichiers.conf" \
	"$R/acm/restore.sh" notes 1 <<<oui 2>&1 | head -n 1 >/dev/null
check "restore.sh : interrompu, sortie dans un tube ferme => retour quand meme" eq "$(etat_notes)" "ACTUEL ACTUEL 0"
rm "$R/faux/tar"
printf '#!/bin/sh\ncase "$*" in *"notes/b "*) %s "$@"; exit 1 ;; esac\nexec %s "$@"\n' "$(command -v mv)" "$(command -v mv)" >"$R/faux/mv"; chmod +x "$R/faux/mv"
restaurer PATH="$R/faux:$PATH"; rc=$?
check "restore.sh : mv en erreur apres coup => element remis en place aussi" eq "$rc/$(etat_notes)" "1/ACTUEL ACTUEL 0"
rm "$R/faux/mv"
# Nom contenant un saut de ligne, au premier niveau.
nl=$'a\nb'; mkdir -p "$R/src3" "$R/sauvegardes/bis"; echo ARCHIVE >"$R/src3/$nl"
tar czf "$R/sauvegardes/bis/bis_2026-01-01_00-00-00.tar.gz" -C "$R/src3" "$nl"
sed 's/notes/bis/g' "$R/fichiers.conf" >"$R/bis.conf"; mkdir "$R/bis"; echo ACTUEL >"$R/bis/$nl"
BACKUP_ROOT="$R/sauvegardes" VERROU_DIR="$R/verrou" ACMECHANIC_CONFIG="$R/bis.conf" "$R/acm/restore.sh" bis 1 <<<oui >/dev/null 2>&1
check "restore.sh : saut de ligne dans un nom, l'etat precedent est garde" \
	eq "$(cat "$R/bis/$nl")/$(cat "$R"/bis/.avant-*/"$nl")" "ARCHIVE/ACTUEL"
for v in acmechanic notes; do
	flock -x "$R/verrou/maintenance-$v.lock" sleep 30 & tient=$!
	for _ in $(seq 50); do flock -n "$R/verrou/maintenance-$v.lock" true || break; sleep 0.1; done
	restaurer; rc=$?
	pkill -P "$tient" 2>/dev/null; kill "$tient" 2>/dev/null; wait "$tient" 2>/dev/null
	check "restore.sh : verrou « $v » tenu => code 4, rien n'a change" eq "$rc/$(etat_notes)" "4/ACTUEL ACTUEL 0"
done

echo
echo "Resultat : $PASS ok, $FAIL echec(s)"
[ "$FAIL" -eq 0 ]
