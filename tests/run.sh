#!/bin/bash
# Tests de bout en bout : lance le serveur sur une COPIE du projet, avec une base
# neuve, dans un dossier temporaire. La vraie base n'est jamais touchée.
#   tests/run.sh            (ou : make test)
#   APP=autre tests/run.sh  pour tester un autre dossier d'application
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SERVER=${SERVER:-$ROOT/server}
TEST_PORT=${TEST_PORT:-18080}   # différent du port habituel : ton serveur peut rester lancé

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

# Copie de l'application, sans la base (le framework lib/ est lu à côté du binaire)
APP=${APP:-app}
cp -r "$ROOT/$APP" "$TMP/app"
rm -f "$TMP"/app/db/*.db*

# Port de test dans la config de la copie (créée ou complétée si besoin)
CONF=$TMP/app/config.lua
if [ ! -f "$CONF" ]; then
    echo "return { port = $TEST_PORT }" > "$CONF"
elif grep -qE '^[[:space:]]*port[[:space:]]*=' "$CONF"; then
    sed -i -E "s/^([[:space:]]*port[[:space:]]*=[[:space:]]*)[0-9]+/\1$TEST_PORT/" "$CONF"
else
    sed -i -E "0,/return[[:space:]]*\{/s//return { port = $TEST_PORT,/" "$CONF"
fi

# Valeurs réellement utilisées par le serveur (config + valeurs par défaut)
get() { "$SERVER" --get "$1" "$TMP/app"; }
PORT=$(get port) || { echo "config.lua invalide" >&2; exit 2; }
MAX_CLIENTS=$(get max_clients)
TIMEOUT=$(get timeout)
MAX_REQUEST=$(get max_request)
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

# mime "description" "type attendu" URL
mime() {
    local got
    got=$(curl -s -o /dev/null -w '%{content_type}' --max-time 10 "$3")
    if [ "$got" = "$2" ]; then ok "$1"; else fail "$1 : type attendu $2, reçu $got"; fi
}

echo "== fichiers statiques"
expect "page d'accueil"                 200 "$URL/"
expect "page du livre d'or"             200 "$URL/livre.html"
expect "fichier absent"                 404 "$URL/nope"
expect "remontée de dossier refusée"    404 --path-as-is "$URL/../server.c"
expect "query string ignorée"           200 "$URL/index.html?fbclid=x"
mime "type HTML"                        "text/html"        "$URL/index.html"
mime "type CSS"                         "text/css"         "$URL/css/style.css"
mime "type JS"                          "text/javascript"  "$URL/js/api.js"
mime "type JPEG (.jpeg)"                "image/jpeg"       "$URL/img/btw.jpeg"
mime "type SVG"                         "image/svg+xml"    "$URL/favicon.svg"

head -c 2000000 /dev/urandom > "$TMP/app/www/gros.bin"
curl -s --max-time 20 --limit-rate 1M -o "$TMP/recu.bin" "$URL/gros.bin"
if cmp -s "$TMP/app/www/gros.bin" "$TMP/recu.bin"; then ok "gros fichier reçu en entier (client lent)"
else fail "gros fichier : $(stat -c %s "$TMP/recu.bin" 2>/dev/null || echo 0) octets reçus sur 2000000"; fi

echo "== liens des pages (href et src locaux)"
for page in "$TMP"/app/www/*.html; do
    for link in $(grep -o '\(href\|src\)="/[^"]*"' "$page" | cut -d'"' -f2 | sort -u); do
        [ "$link" = "/nope" ] && continue   # lien volontairement cassé (démo 404)
        expect "$(basename "$page") -> $link" 200 "$URL$link"
    done
done

echo "== routage"
expect "route inconnue"                 404 "$URL/api/zzz"
expect "méthode non autorisée"          405 -X PUT "$URL/api/messages"
expect "liste vide"                     200 "$URL/api/messages"
contains "liste vide en JSON"           "[]"
expect "corps trop gros"                413 --data-binary @<(head -c $((MAX_REQUEST + 1000)) /dev/zero | tr '\0' a) "$URL/api/messages"

echo "== inscription / connexion"
expect "anonyme : /api/me"              401 "$URL/api/me"
expect "nom trop court"                 400 -d 'username=ab&password=motdepasse1' "$URL/api/register"
expect "mot de passe trop court"        400 -d 'username=alice&password=123' "$URL/api/register"
expect "inscription"                    201 -c "$JAR" -d 'username=Alice&password=motdepasse1' "$URL/api/register"
expect "nom déjà pris (casse ignorée)"  409 -d 'username=alice&password=autrechose' "$URL/api/register"
expect "connecté : /api/me"             200 -b "$JAR" "$URL/api/me"
contains "nom renvoyé"                  '"username":"Alice"'
expect "déconnexion"                    204 -b "$JAR" -c "$JAR" -X POST "$URL/api/logout"
expect "après déconnexion : /api/me"    401 -b "$JAR" "$URL/api/me"
expect "mauvais mot de passe"           401 -d 'username=alice&password=mauvais123' "$URL/api/login"
expect "compte inconnu"                 401 -d 'username=bob&password=mauvais123' "$URL/api/login"
expect "connexion"                      200 -c "$JAR" -d 'username=ALICE&password=motdepasse1' "$URL/api/login"
expect "jeton forgé refusé"             401 -H "Cookie: session=$(printf 'a%.0s' $(seq 64))" "$URL/api/me"

echo "== livre d'or"
expect "poster sans être connecté"      401 -d 'message=x' "$URL/api/messages"
expect "message vide"                   400 -b "$JAR" -d 'message=' "$URL/api/messages"
expect "poster"                         201 -b "$JAR" --data-urlencode 'message=<script>alert(1)</script> ça va ?' "$URL/api/messages"
expect "liste"                          200 "$URL/api/messages"
contains "message signé du compte"      '"nom":"Alice"'
contains "HTML stocké comme du texte"   '<script>alert(1)</script> ça va ?'
ID=$(grep -o '"id":[0-9]*' "$BODY" | head -1 | cut -d: -f2)
expect "un message par son id"          200 "$URL/api/messages/$ID"
contains "bon message renvoyé"          "\"id\":$ID"
expect "id inexistant"                  404 "$URL/api/messages/999999"
expect "id non numérique"               400 "$URL/api/messages/abc"
expect "segment en trop"                404 "$URL/api/messages/$ID/x"
expect "méthode non prévue sur :id"     405 -X PUT "$URL/api/messages/$ID"

echo "== suppression d'un message"
JAR2=$TMP/cookies2
expect "deuxième compte"                201 -c "$JAR2" -d 'username=bob&password=motdepasse2' "$URL/api/register"
expect "supprimer sans être connecté"   401 -X DELETE "$URL/api/messages/$ID"
expect "supprimer le message d'un autre" 403 -b "$JAR2" -X DELETE "$URL/api/messages/$ID"
expect "supprimer un id invalide"       400 -b "$JAR" -X DELETE "$URL/api/messages/abc"
expect "supprimer un id inexistant"     404 -b "$JAR" -X DELETE "$URL/api/messages/999999"
expect "supprimer son propre message"   204 -b "$JAR" -X DELETE "$URL/api/messages/$ID"
expect "message bien supprimé"          404 "$URL/api/messages/$ID"

echo "== écritures simultanées"
CODES=$(for i in $(seq 20); do
    curl -s -o /dev/null -w '%{http_code}\n' -b "$JAR" -d "message=m$i" "$URL/api/messages" &
done; wait)
N=$(grep -c '^201$' <<< "$CODES")
if [ "$N" = 20 ]; then ok "20 messages postés en même temps"; else fail "20 messages simultanés : $N réussis"; fi

echo "== limitation des essais (IP fictive via X-Forwarded-For)"
for _ in $(seq 10); do
    curl -s -o /dev/null -H 'X-Forwarded-For: 198.51.100.7' -d 'username=alice&password=mauvais' "$URL/api/login"
done
expect "11e essai bloqué"               429 -H 'X-Forwarded-For: 198.51.100.7' -d 'username=alice&password=motdepasse1' "$URL/api/login"
expect "autre IP non bloquée"           200 -H 'X-Forwarded-For: 198.51.100.8' -d 'username=alice&password=motdepasse1' "$URL/api/login"

echo "== plafond de clients simultanés ($MAX_CLIENTS connexions muettes, ~$((TIMEOUT + 1)) s)"
IDLE=()
for _ in $(seq "$MAX_CLIENTS"); do
    nc -d localhost "$PORT" > /dev/null 2>&1 &
    IDLE+=($!)
done
sleep 1
expect "client en trop : serveur occupé" 503 "$URL/"
sleep "$TIMEOUT"   # après le timeout, les enfants muets se terminent
expect "places libérées après timeout"  200 "$URL/"
kill "${IDLE[@]}" 2>/dev/null
wait "${IDLE[@]}" 2>/dev/null

echo "== journal du serveur"
if grep -q 'handle()\|init()\|app.lua:' "$TMP/server.log"; then
    fail "erreurs Lua dans le journal :"
    grep -A5 'handle()\|init()\|app.lua:' "$TMP/server.log" | sed 's/^/         /'
else
    ok "aucune erreur Lua"
fi

echo
echo "$PASS réussis, $FAIL échoués"
[ "$FAIL" = 0 ]
