#!/bin/bash
# Tests de bout en bout de l'application (make test), à compléter au fil des routes.
# Mécanique (copie, port de test, expect, contains, mime, finish) : framework/test/harness.sh
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/framework/test/harness.sh"

echo "== fichiers statiques"
expect "page d'accueil"                 200 "$URL/"
mime "type HTML"                        "text/html" "$URL/index.html"
expect "fichier absent"                 404 "$URL/nope"

echo "== routes"
expect "route d'exemple"                200 "$URL/api/hello"
contains "réponse JSON"                 '"message":"bonjour visiteur"'
expect "route avec paramètre"           200 "$URL/api/hello/alice"
contains "paramètre lu"                 '"message":"bonjour alice"'
expect "route inconnue"                 404 "$URL/api/zzz"

finish
