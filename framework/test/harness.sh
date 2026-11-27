# Mécanique commune des tests de bout en bout, à charger depuis tests/run.sh :
#   ROOT=$(cd "$(dirname "$0")/.." && pwd)
#   . "$ROOT/framework/test/harness.sh"
#   expect "page d'accueil" 200 "$URL/"
#   finish
#
# Lance le serveur sur une COPIE de l'application, avec une base neuve, dans un dossier
# temporaire, sur un port de test : la vraie base n'est jamais touchée, et le serveur
# habituel peut rester lancé.
#   APP=autre tests/run.sh       pour tester un autre dossier d'application
#   TEST_PORT=19000 tests/run.sh pour choisir le port de test
set -u

SERVER=${SERVER:-$ROOT/server}
TEST_PORT=${TEST_PORT:-18080}

if [ ! -x "$SERVER" ]; then
    echo "binaire introuvable : $SERVER (lance make)" >&2
    exit 2
fi

TMP=$(mktemp -d)
PID=""
cleanup() {
    if [ -n "$PID" ]; then kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; fi
    if [ -n "$TMP" ] && [ -d "$TMP" ]; then rm -rf -- "$TMP"; fi
}
trap cleanup EXIT

# Copie de l'application, sans la base (framework/ est lu à côté du binaire)
APP=${APP:-app}
cp -r "$ROOT/$APP" "$TMP/app"
rm -f "$TMP"/app/db/*.db*

# Config de test : la copie charge la config de l'application, puis la complète avec
# tests/config_test.lua (valeurs imposées aux tests, s'il existe) et le port de test.
# Les tests ne dépendent ainsi pas des réglages de l'application (limites, délais...).
CONF=$TMP/app/config.lua
CONF_TEST=$ROOT/tests/config_test.lua
[ -f "$CONF" ] && mv "$CONF" "$TMP/app/config.base.lua"
{
    echo "-- Généré par framework/test/harness.sh pour la copie de test"
    if [ -f "$TMP/app/config.base.lua" ]; then
        echo 'local config = dofile("config.base.lua")'
    else
        echo 'local config = {}'
    fi
    if [ -f "$CONF_TEST" ]; then
        echo "for k, v in pairs(dofile([==[$CONF_TEST]==])) do config[k] = v end"
    fi
    echo "config.port = $TEST_PORT"
    echo "return config"
} > "$CONF"

# Valeurs réellement utilisées par le serveur (config + valeurs par défaut)
get() { "$SERVER" --get "$1" "$TMP/app"; }
PORT=$(get port) || { echo "config.lua invalide" >&2; exit 2; }
rm -rf -- "$TMP/app/$(get upload_dir)"   # fichiers envoyés : la copie part de zéro, comme la base
MAX_CLIENTS=$(get max_clients)
TIMEOUT=$(get timeout)
MAX_REQUEST=$(get max_request)
KEEPALIVE_TIMEOUT=$(get keepalive_timeout)
KEEPALIVE_MAX=$(get keepalive_max)
URL=http://localhost:$PORT

if ss -ltn | grep -q ":$PORT "; then
    echo "le port de test $PORT est occupé (TEST_PORT=... pour en choisir un autre)" >&2
    exit 2
fi

"$SERVER" "$TMP/app" > "$TMP/server.log" 2>&1 &
PID=$!

for _ in $(seq 50); do
    ss -ltn | grep -q ":$PORT " && break
    sleep 0.1
done
OWNER=$(ss -ltnp | grep ":$PORT " | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2)
if [ "$OWNER" != "$PID" ]; then
    echo "le port $PORT n'est pas tenu par le serveur de test, arrêt" >&2
    cat "$TMP/server.log" >&2
    exit 2
fi

PASS=0
FAIL=0
BODY=$TMP/body
JAR=$TMP/cookies

ok()   { PASS=$((PASS + 1)); printf '  ok     %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  ÉCHEC  %s\n' "$1"; }

# expect "description" CODE [arguments curl...]
expect() {
    local desc=$1 expected=$2
    shift 2
    local got
    got=$(curl -s -o "$BODY" -w '%{http_code}' --max-time 10 "$@")
    if [ "$got" = "$expected" ]; then ok "$desc"
    else fail "$desc : attendu $expected, reçu $got — $(head -c 200 "$BODY")"; fi
}

# contains "description" "texte" : vérifie le corps de la dernière réponse
contains() {
    if grep -qF -- "$2" "$BODY"; then ok "$1"
    else fail "$1 : « $2 » absent de — $(head -c 200 "$BODY")"; fi
}

# mime "description" "type attendu" [arguments curl...]
mime() {
    local desc=$1 expected=$2
    shift 2
    local got
    got=$(curl -s -o /dev/null -w '%{content_type}' --max-time 10 "$@")
    if [ "$got" = "$expected" ]; then ok "$desc"; else fail "$desc : type attendu $expected, reçu $got"; fi
}

# header "description" "Nom: début de la valeur" [arguments curl...] : en-tête présent dans la réponse
header() {
    local desc=$1 expected=$2
    shift 2
    if curl -s -o /dev/null -D - --max-time 10 "$@" | tr -d '\r' | grep -qiF -- "$expected"; then ok "$desc"
    else fail "$desc : en-tête « $expected » absent"; fi
}

# Dernière étape : vérifie le journal du serveur, affiche le bilan, code de sortie
# IGNORED_ERRORS : expression régulière des erreurs provoquées exprès par les tests
finish() {
    echo "== journal du serveur"
    local erreurs
    erreurs=$(grep -E '^(handle\(\)|accept_upload\(\)|init\(\)|app\.lua):' "$TMP/server.log" | grep -Ev "${IGNORED_ERRORS:-^$}")
    if [ -n "$erreurs" ]; then
        fail "erreurs Lua dans le journal :"
        echo "$erreurs" | sed 's/^/         /'
    else
        ok "aucune erreur Lua inattendue"
    fi
    echo
    echo "$PASS réussis, $FAIL échoués"
    [ "$FAIL" = 0 ]
}
