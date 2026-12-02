#!/bin/bash
# Tests de bout en bout de l'application (make test).
# Mécanique (copie, port de test, expect, contains, mime, finish) : framework/test/harness.sh
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/framework/test/harness.sh"

echo "== fichiers statiques"
expect "page d'accueil"                 200 "$URL/"
expect "page du livre d'or"             200 "$URL/livre"
expect "fichier absent"                 404 "$URL/nope"
expect "remontée de dossier refusée"    404 --path-as-is "$URL/../server.c"
expect "query string ignorée"           200 "$URL/?fbclid=x"
mime "type HTML"                        "text/html"        "$URL/doc"
mime "type CSS"                         "text/css"         "$URL/css/style.css"
mime "type JS"                          "text/javascript"  "$URL/js/api.js"
mime "type JPEG (.jpeg)"                "image/jpeg"       "$URL/img/btw.jpeg"
mime "type SVG"                         "image/svg+xml"    "$URL/favicon.svg"

head -c 2000000 /dev/urandom > "$TMP/app/public/gros.bin"
curl -s --max-time 20 --limit-rate 1M -o "$TMP/recu.bin" "$URL/gros.bin"
if cmp -s "$TMP/app/public/gros.bin" "$TMP/recu.bin"; then ok "gros fichier reçu en entier (client lent)"
else fail "gros fichier : $(stat -c %s "$TMP/recu.bin" 2>/dev/null || echo 0) octets reçus sur 2000000"; fi

echo "== adresses sans .html"
expect "page statique sans .html"       200 "$URL/doc"
expect "page.html redirigée"            301 "$URL/doc.html"
header "vers /page"                     "Location: /doc" "$URL/doc.html"
header "query string gardée"            "Location: /doc?x=1" "$URL/doc.html?x=1"
mkdir -p "$TMP/app/public/blog"
echo "index du blog" > "$TMP/app/public/blog/index.html"
expect "dossier avec /"                 200 "$URL/blog/"
contains "son index.html"               "index du blog"
header "dossier sans / redirigé"        "Location: /blog/" "$URL/blog"
header "dossier/index.html redirigé"    "Location: /blog/" "$URL/blog/index.html"
expect "// : pas de redirection"        200 --path-as-is "$URL//doc.html"
expect "fichier sans .html ni route"    404 "$URL/inconnu"
expect "route hors de /api/"            401 "$URL/admin"

echo "== pages envoyées par une route (pages/)"
for PAGE in / /livre /compte /connexion /inscription /about; do
    expect "page $PAGE"                 200 "$URL$PAGE"
done
mime "  en HTML"                        "text/html; charset=utf-8" "$URL/livre"
header "  Last-Modified"                "Last-Modified:" "$URL/livre"
MODIF=$(curl -sI "$URL/livre" | grep -i '^Last-Modified:' | cut -d' ' -f2- | tr -d '\r')
expect "  304 si déjà en cache"         304 -H "If-Modified-Since: $MODIF" "$URL/livre"
expect "  ancienne adresse .html"       404 "$URL/livre.html"
expect "  pages/ non servi par le C"    404 "$URL/pages/livre.html"
expect "  POST sur une page"            405 -d 'x=1' "$URL/livre"

echo "== chemins encodés (%XX)"
echo espace > "$TMP/app/public/mon fichier.txt"
echo plus > "$TMP/app/public/a+b.txt"
echo accent > "$TMP/app/public/café.txt"
expect "espace encodé (%20)"            200 "$URL/mon%20fichier.txt"
contains "bon fichier servi"            "espace"
expect "accent encodé (%C3%A9)"         200 "$URL/caf%C3%A9.txt"
expect "+ gardé tel quel"               200 "$URL/a+b.txt"
expect "+ encodé (%2B)"                 200 "$URL/a%2Bb.txt"
expect "point encodé (%2e)"             200 "$URL/doc%2ehtml"
expect "remontée encodée (%2e%2e)"      404 --path-as-is "$URL/%2e%2e/%2e%2e/etc/passwd"
expect "remontée encodée (%2E%2E%2F)"   404 --path-as-is "$URL/%2E%2E%2Fapp.lua"
expect "octet nul (%00) refusé"         400 "$URL/index.html%00.jpg"
expect "% mal formé refusé"             400 "$URL/index%zzhtml"
expect "% tronqué refusé"               400 "$URL/index.html%4"
expect "/api/ non décodé par le C"      404 "$URL/api/messages%2F1"

echo "== en-têtes de sécurité"
header "fichier statique : nosniff"     "X-Content-Type-Options: nosniff" "$URL/"
header "fichier statique : CSP"         "Content-Security-Policy: default-src 'self'" "$URL/"
header "fichier statique : cadres"      "X-Frame-Options: DENY" "$URL/"
header "fichier statique : referrer"    "Referrer-Policy: same-origin" "$URL/"
header "404 : nosniff"                  "X-Content-Type-Options: nosniff" "$URL/nope"
header "route Lua : nosniff"            "X-Content-Type-Options: nosniff" "$URL/api/messages"
header "route Lua : CSP"                "Content-Security-Policy:" "$URL/api/messages"
header "erreur du serveur : nosniff"    "X-Content-Type-Options: nosniff" -X PUT "$URL/api/messages"

echo "== liens des pages (href et src locaux)"
PAGES=("$TMP"/app/public/*.html "$TMP"/app/pages/*.html)
# Sans cette garde, un dossier renommé ferait sauter tous ces tests sans rien signaler
[ "${#PAGES[@]}" -ge 8 ] && ok "${#PAGES[@]} pages HTML trouvées" || fail "${#PAGES[@]} pages HTML dans app/public/ et app/pages/ (8 attendues) : liens pas tous testés"
for page in "${PAGES[@]}"; do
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

echo "== protection CSRF (en-tête Origin)"
expect "POST depuis un autre site"      403 -b "$JAR" -H "Origin: https://pirate.example" -d 'message=x' "$URL/api/messages"
expect "DELETE depuis un autre site"    403 -b "$JAR" -H "Origin: https://pirate.example" -X DELETE "$URL/api/messages/1"
expect "Origin illisible"               403 -b "$JAR" -H "Origin: null" -d 'message=x' "$URL/api/messages"
expect "POST depuis le site lui-même"   201 -b "$JAR" -H "Origin: http://localhost:$PORT" -d 'message=x' "$URL/api/messages"
expect "GET depuis un autre site (lecture)" 200 -H "Origin: https://pirate.example" "$URL/api/messages"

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

echo "== limitation des inscriptions (IP fictive via X-Forwarded-For)"
for i in $(seq 5); do
    curl -s -o /dev/null -H 'X-Forwarded-For: 198.51.100.20' -d "username=spam$i&password=motdepasse1" "$URL/api/register"
done
expect "6e compte depuis la même IP"    429 -H 'X-Forwarded-For: 198.51.100.20' -d 'username=spam6&password=motdepasse1' "$URL/api/register"
expect "autre IP non bloquée"           201 -H 'X-Forwarded-For: 198.51.100.21' -d 'username=autre&password=motdepasse1' "$URL/api/register"

echo "== keep-alive (plusieurs requêtes par connexion)"
# num_connects : 1 si curl a ouvert une connexion pour cette requête, 0 s'il a réutilisé la précédente
CONNEXIONS=$(curl -s -o /dev/null -o /dev/null -w '%{num_connects}' "$URL/" "$URL/css/style.css")
[ "$CONNEXIONS" = "10" ] && ok "2e requête sur la même connexion" || fail "connexion non réutilisée (num_connects : $CONNEXIONS)"
CONNEXIONS=$(curl -s -o /dev/null -o /dev/null -w '%{num_connects}' -H 'Connection: close' "$URL/" "$URL/css/style.css")
[ "$CONNEXIONS" = "11" ] && ok "Connection: close respecté" || fail "Connection: close ignoré (num_connects : $CONNEXIONS)"
CONNEXIONS=$(curl -s --http1.0 -o /dev/null -o /dev/null -w '%{num_connects}' "$URL/" "$URL/css/style.css")
[ "$CONNEXIONS" = "11" ] && ok "HTTP/1.0 : une connexion par requête" || fail "HTTP/1.0 gardé ouvert (num_connects : $CONNEXIONS)"
header "réponse HTTP/1.1 : keep-alive"   "Connection: keep-alive" "$URL/"
header "réponse HTTP/1.0 : close"       "Connection: close" --http1.0 "$URL/"
header "erreur Lua : keep-alive"        "Connection: keep-alive" "$URL/api/zzz"
RESULTATS=$(curl -s -o /dev/null -w '%{num_connects} %{http_code};' -b "$JAR" -d 'message=keepalive' "$URL/api/messages" \
    --next -s -o /dev/null -w '%{num_connects} %{http_code}' "$URL/api/stats")
[ "$RESULTATS" = "1 201;0 200" ] && ok "corps lu puis requête suivante sur la même connexion" || fail "POST puis GET : $RESULTATS"
expect "corps en morceaux (chunked) refusé" 501 -H 'Transfer-Encoding: chunked' --data-binary 'x' "$URL/api/messages"

# Pipelining : trois requêtes envoyées d'un coup, sans attendre les réponses
REPONSES=$(timeout 5 bash -c "exec 3<>/dev/tcp/127.0.0.1/$PORT
printf 'GET / HTTP/1.1\r\nHost: x\r\n\r\nGET /nope HTTP/1.1\r\nHost: x\r\n\r\nGET /css/style.css HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n' >&3
cat <&3" | grep -ao 'HTTP/1.1 [0-9]*' | cut -d' ' -f2 | tr '\n' ' ')
[ "$REPONSES" = "200 404 200 " ] && ok "pipelining : 3 réponses dans l'ordre" || fail "pipelining : réponses « $REPONSES »"

# Limite de requêtes par connexion : la dernière autorisée annonce la fermeture
N=$((KEEPALIVE_MAX + 5))
REQUETES=$(for _ in $(seq "$N"); do printf 'GET /nope HTTP/1.1\r\nHost: x\r\n\r\n'; done)
SERVIES=$(timeout 10 bash -c "exec 3<>/dev/tcp/127.0.0.1/$PORT; printf '%s' \"\$1\" >&3; cat <&3" _ "$REQUETES" | grep -ao 'HTTP/1.1 [0-9]*' | wc -l)
[ "$SERVIES" = "$KEEPALIVE_MAX" ] && ok "au plus $KEEPALIVE_MAX requêtes par connexion" || fail "limite keepalive_max : $SERVIES réponses sur $N requêtes"

# Connexion inactive : fermée après keepalive_timeout, pas après le timeout général
DEBUT=$(date +%s.%N)
timeout 15 bash -c "exec 3<>/dev/tcp/127.0.0.1/$PORT; printf 'GET / HTTP/1.1\r\nHost: x\r\n\r\n' >&3; cat <&3 > /dev/null"
DUREE=$(echo "$(date +%s.%N) - $DEBUT" | bc)
if [ "$(echo "$DUREE < $KEEPALIVE_TIMEOUT + 1.5 && $DUREE >= $KEEPALIVE_TIMEOUT - 0.5" | bc)" = 1 ]; then ok "connexion inactive fermée après ${KEEPALIVE_TIMEOUT} s"
else fail "connexion inactive fermée après ${DUREE} s (keepalive_timeout = ${KEEPALIVE_TIMEOUT})"; fi

echo "== statistiques"
expect "GET /api/stats"                 200 "$URL/api/stats"
contains "lignes de C comptées"         "\"lignes_c\":$(cat "$ROOT"/framework/src/*.[ch] | wc -l)"
contains "modules Lua comptés"          '"modules_lua":'
contains "comptes comptés (alice, bob, 5 spam, autre)" '"comptes":8'
expect "méthode non prévue"             405 -X POST "$URL/api/stats"

echo "== rôles et page admin"
DB=$TMP/app/db/data.db
MIGRATION=$(python3 -I -c 'import sqlite3, sys; db = sqlite3.connect(sys.argv[1]); cols = [r[1] for r in db.execute("PRAGMA table_info(users)")]; print(db.execute("PRAGMA user_version").fetchone()[0], "role" in cols, "avatar" in cols)' "$DB")
[ "$MIGRATION" = "2 True True" ] && ok "migrations 001 et 002 appliquées (user_version 2, colonnes role et avatar)" || fail "migration : $MIGRATION"
expect "page admin : anonyme"           401 "$URL/admin"
expect "page admin : compte normal"     403 -b "$JAR" "$URL/admin"
expect "rôle d'un compte normal"        200 -b "$JAR" "$URL/api/me"
contains "role user"                    '"role":"user"'
JAR_ADMIN=$TMP/cookies_admin
expect "inscription du compte admin"    201 -c "$JAR_ADMIN" -d 'username=admin_test&password=motdepasse1' "$URL/api/register"
# Rôle admin donné directement dans la base de test, comme en production
python3 -I -c 'import sqlite3, sys; db = sqlite3.connect(sys.argv[1]); db.execute("UPDATE users SET role = ? WHERE username = ?", ("admin", "admin_test")); db.commit()' "$TMP/app/db/data.db"
expect "rôle du compte admin"           200 -b "$JAR_ADMIN" "$URL/api/me"
contains "role admin (donné en base)"   '"role":"admin"'
expect "page admin : admin"             200 -b "$JAR_ADMIN" "$URL/admin"
contains "contenu de la page"           "Espace admin"
mime "page admin en HTML"               "text/html; charset=utf-8" -b "$JAR_ADMIN" "$URL/admin"
header "page admin jamais mise en cache" "Cache-Control: no-store" -b "$JAR_ADMIN" "$URL/admin"
expect "pas de copie statique (admin.html)" 404 "$URL/admin.html"
expect "dossier pages/ non servi"       404 "$URL/pages/admin.html"

echo "== envoi de fichiers (framework)"
UP=$TMP/app/$(get upload_dir)
# Route de test ajoutée à la copie : renvoie ce que le routeur a décodé
cat > "$TMP/app/routes/test_upload.lua" <<'EOF'
return { routes = { ["/api/test_upload"] = {
    POST = function(req)
        local f = req.files.f or req.file
        return { champ = req.form.champ, taille = f and f.size, nom = f and f.filename,
                 type = f and f.type, debut = f and f:read(4), fin = f and f:read():sub(-4) }
    end,
    upload = { max_size = 5 * 1024 * 1024 },
}, ["/api/test_upload/ranger"] = {
    -- Range le corps brut dans le sous-dossier ?dir= et renvoie son chemin
    POST = function(req)
        local upload = require("lib.upload")
        local name = upload.store(req.file, req.query.dir, upload.IMAGES)
        return upload.path(req.query.dir, name)
    end,
    upload = {},
} } }
EOF
sed -i 's|^local routes = router.merge($|&\n    require("routes.test_upload").routes,|' "$TMP/app/app.lua"
# multipart TAILLE : corps écrit à la main (frontière connue) dans $TMP/mp.bin, un champ texte
# puis un fichier de TAILLE octets "aaa…FINZ"
multipart() {
    { printf -- '--XyZ\r\nContent-Disposition: form-data; name="champ"\r\n\r\nbonjour\r\n'
      printf -- '--XyZ\r\nContent-Disposition: form-data; name="f"; filename="dossier/a.txt"\r\nContent-Type: text/plain\r\n\r\n'
      head -c $(($1 - 4)) /dev/zero | tr '\0' a; printf 'FINZ'
      printf -- '\r\n--XyZ--\r\n'; } > "$TMP/mp.bin"
}
envoi() { expect "$1" 200 -H 'Content-Type: multipart/form-data; boundary=XyZ' --data-binary @"$TMP/mp.bin" "$URL/api/test_upload"; }
multipart 1000;  envoi "multipart en mémoire"
contains "champ texte"                  '"champ":"bonjour"'
contains "taille du fichier"            '"taille":1000'
contains "nom sans dossier"             '"nom":"a.txt"'
contains "fin exacte du fichier"        '"fin":"FINZ"'
# Frontière (7 octets) lue par morceaux de 64 Ko : à cheval sur deux morceaux, juste avant, juste après
for N in 65533 65529 65536 200000; do
    multipart $N; envoi "multipart reçu dans un fichier ($N octets)"
    contains "  taille $N et fin exacte"  "\"taille\":$N"
    contains "  dernier octet"              '"fin":"FINZ"'
done
head -c 300000 /dev/zero | tr '\0' b > "$TMP/brut.bin"
expect "corps brut (req.file)"          200 -H 'Content-Type: application/octet-stream' --data-binary @"$TMP/brut.bin" "$URL/api/test_upload"
contains "taille du corps brut"         '"taille":300000'
printf '\211PNG\r\n\032\nabc' > "$TMP/mini.png"
ranger() { expect "$1" "$2" -H 'Content-Type: image/png' --data-binary @"$TMP/mini.png" "$URL/api/test_upload/ranger?dir=$3"; }
ranger "sous-dossier sur deux niveaux"  200 associations/12
[ -f "$TMP/app/$(cat "$BODY")" ] && ok "  fichier rangé dans $(cat "$BODY")" || fail "fichier absent : $(cat "$BODY")"
ranger "sous-dossier sur un niveau"     200 logos
for DIR in "a/../b" "a//b" "/etc" "a/" ".tmp" "a/.x" "$(printf 'n/%.0s' $(seq 9))n"; do
    ranger "sous-dossier refusé : $DIR"  500 "$DIR"
done
expect "multipart sans frontière"       400 -H 'Content-Type: multipart/form-data' --data-binary 'x' "$URL/api/test_upload"
expect "multipart tronqué"              400 -H 'Content-Type: multipart/form-data; boundary=XyZ' --data-binary $'--XyZ\r\nContent-Disposition: form-data; name="a"\r\n\r\nsans fin' "$URL/api/test_upload"
head -c 6000000 /dev/zero > "$TMP/6mo.bin"
expect "au-delà de max_size de la route" 413 --data-binary @"$TMP/6mo.bin" "$URL/api/test_upload"
head -c 11000000 /dev/zero > "$TMP/11mo.bin"
expect "au-delà de max_upload : 413 sans Lua" 413 --data-binary @"$TMP/11mo.bin" "$URL/api/test_upload"
expect "gros corps vers une route sans upload" 413 --data-binary @"$TMP/brut.bin" "$URL/api/messages"
expect "gros corps vers un fichier statique" 413 --data-binary @"$TMP/brut.bin" "$URL/css/style.css"
DEBUT=$(date +%s%N)
expect "Expect: 100-continue"           200 -H 'Expect: 100-continue' --expect100-timeout 3 -H 'Content-Type: application/octet-stream' --data-binary @"$TMP/brut.bin" "$URL/api/test_upload"
MS=$(( ($(date +%s%N) - DEBUT) / 1000000 ))
[ "$MS" -lt 2000 ] && ok "  100 Continue envoyé (${MS} ms)" || fail "100 Continue : curl a attendu (${MS} ms)"
# Envoi qui s'arrête en route : coupé (408) après timeout + taille / upload_min_rate
DEBUT=$(date +%s)
REPONSE=$(timeout $((TIMEOUT + 8)) bash -c "exec 3<>/dev/tcp/localhost/$PORT
{ printf 'POST /api/test_upload HTTP/1.1\r\nHost: x\r\nContent-Length: 200000\r\n\r\n'; head -c 100000 /dev/zero; } >&3
cat <&3" 2>/dev/null | head -1 | cut -d' ' -f2)
DUREE=$(( $(date +%s) - DEBUT ))
[ "$REPONSE" = "408" ] && ok "envoi interrompu coupé (408 après ${DUREE} s)" || fail "envoi interrompu : « $REPONSE » après ${DUREE} s"
[ -z "$(ls -A "$UP/.tmp" 2>/dev/null)" ] && ok "aucun corps temporaire laissé" || fail "corps temporaires restés : $(ls "$UP/.tmp")"

echo "== image de profil"
png() { { printf '\211PNG\r\n\032\n'; head -c $(($1 - 8)) /dev/urandom; } > "$2"; }
png 2000 "$TMP/petit.png"; png 300000 "$TMP/moyen.png"; png 3000000 "$TMP/trop.png"
printf 'pas une image\n' > "$TMP/texte.png"
printf '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>' > "$TMP/image.svg"
AV=$URL/api/me/avatar
avatar_url() { grep -o '/api/avatars/[0-9a-f]*\.png' "$BODY" | head -1; }
expect "anonyme (petite image)"         401 -F "avatar=@$TMP/petit.png" "$AV"
ENVOI=$(curl -s -o /dev/null -w '%{http_code} %{size_upload}' -H 'Expect: 100-continue' --expect100-timeout 3 -F "avatar=@$TMP/moyen.png" "$AV")
[ "$ENVOI" = "401 0" ] && ok "anonyme, gros envoi : 401 avant que curl envoie le corps" || fail "anonyme, gros envoi : code et octets envoyés « $ENVOI »"
expect "anonyme, sans Expect : 401 lisible" 401 -H 'Expect:' -F "avatar=@$TMP/moyen.png" "$AV"
expect "envoi depuis un autre site"     403 -b "$JAR" -H 'Origin: http://evil.example' -F "avatar=@$TMP/moyen.png" "$AV"
expect "petite image (en mémoire)"      200 -b "$JAR" -F "avatar=@$TMP/petit.png" "$AV"
AVATAR1=$(avatar_url)
curl -s -o "$TMP/recu.png" "$URL$AVATAR1"
cmp -s "$TMP/petit.png" "$TMP/recu.png" && ok "  servie à l'identique ($AVATAR1)" || fail "image servie différente"
mime "  type image/png"                 "image/png" "$URL$AVATAR1"
header "  en cache longue durée"        "Cache-Control: public, max-age=31536000, immutable" "$URL$AVATAR1"
expect "image de 300 Ko (reçue dans un fichier)" 200 -b "$JAR" -F "avatar=@$TMP/moyen.png" "$AV"
AVATAR2=$(avatar_url)
curl -s -o "$TMP/recu.png" "$URL$AVATAR2"
cmp -s "$TMP/moyen.png" "$TMP/recu.png" && ok "  servie à l'identique" || fail "image de 300 Ko servie différente"
expect "ancienne image plus servie"     404 "$URL$AVATAR1"
[ "$(ls "$UP/avatars" | wc -l)" = 1 ] && ok "  ancien fichier supprimé" || fail "fichiers d'images : $(ls "$UP/avatars")"
header "HEAD : taille du fichier"       "Content-Length: 300000" -I "$URL$AVATAR2"
LM=$(curl -s -D - -o /dev/null "$URL$AVATAR2" | tr -d '\r' | grep -i '^Last-Modified:' | cut -d' ' -f2-)
expect "If-Modified-Since : 304"        304 -H "If-Modified-Since: $LM" "$URL$AVATAR2"
expect "au-delà de 2 Mo"                413 -b "$JAR" -F "avatar=@$TMP/trop.png" "$AV"
contains "  limite indiquée"            "2 Mo au plus"
expect "texte déguisé en PNG"           415 -b "$JAR" -F "avatar=@$TMP/texte.png;type=image/png" "$AV"
expect "SVG refusé"                     415 -b "$JAR" -F "avatar=@$TMP/image.svg" "$AV"
expect "aucun fichier"                  400 -b "$JAR" -F "autre=x" "$AV"
expect "nom inconnu"                    404 "$URL/api/avatars/0123456789abcdef.png"
expect "chemin qui sort du dossier"     404 "$URL/api/avatars/..%2F..%2Fdb%2Fdata.db"
expect "/api/me"                        200 -b "$JAR" "$URL/api/me"
contains "  image dans /api/me"         "$AVATAR2"
expect "message avec image"             201 -b "$JAR" -d 'message=avec image' "$URL/api/messages"
expect "liste des messages"             200 "$URL/api/messages"
contains "  image de l'auteur"          "$AVATAR2"
expect "retirer l'image"                204 -b "$JAR" -X DELETE "$AV"
expect "image retirée plus servie"      404 "$URL$AVATAR2"
[ -z "$(ls -A "$UP/avatars")" ] && ok "  fichier supprimé" || fail "fichier resté : $(ls "$UP/avatars")"
[ -z "$(ls -A "$UP/.tmp" 2>/dev/null)" ] && ok "aucun corps temporaire laissé" || fail "corps temporaires restés : $(ls "$UP/.tmp")"

echo "== documentation du framework"
expect "GET /api/doc"                   200 "$URL/api/doc"
contains "  fonction publique"          '"id":"router.handle"'
contains "  méthode"                    '"id":"Request:user"'
contains "  fonction interne"           '"id":"router/finish"'
contains "  appel dans le code -> lien" 'href=\"#router/resolve\"'
contains "  appel vers un autre module" 'href=\"#util.random_hex\"'
contains "  code échappé"               '&lt;'
contains "  toutes les fonctions décrites dans DOC.md" '"non_documentees":[]'
for f in "$ROOT"/framework/lib/*.lua; do
    m=$(basename "$f" .lua)
    grep -qE "^## $m( \(.*\))?$" "$ROOT/framework/DOC.md" && ok "  DOC.md : section $m" || fail "DOC.md : section « ## $m » absente"
done

echo "== corrections de l'audit"
# Requête brute (octets exacts) sur une connexion : affiche toute la réponse
raw() { timeout 10 bash -c "exec 3<>/dev/tcp/127.0.0.1/$PORT; printf '%s' \"\$1\" >&3; cat <&3" _ "$1"; }
# La réponse se termine-t-elle juste après les en-têtes (aucun corps) ?
sans_corps() { [ "$(tail -c 4 | od -An -c | tr -d ' ')" = '\r\n\r\n' ]; }

# Cible sans / initial : "public" + "_old/..." donnait un dossier voisin
mkdir -p "$TMP/app/public_old" && echo "secret" > "$TMP/app/public_old/secret.txt"
CODE=$(raw $'GET _old/secret.txt HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n' | head -1 | cut -d' ' -f2)
[ "$CODE" = "400" ] && ok "cible sans / refusée (dossier voisin inaccessible)" || fail "cible sans / : $CODE"

# HEAD : mêmes en-têtes que GET, sans le corps
expect "HEAD sur un fichier"            200 -I "$URL/css/style.css"
raw $'HEAD /css/style.css HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n' > "$TMP/head"
grep -qa "Content-Length: $(stat -c %s "$TMP/app/public/css/style.css")" "$TMP/head" && ok "HEAD : taille du fichier annoncée" || fail "HEAD : Content-Length absent ou faux"
sans_corps < "$TMP/head" && ok "HEAD fichier : aucun corps envoyé" || fail "HEAD fichier : corps envoyé ($(wc -c < "$TMP/head") octets)"
raw $'HEAD /api/stats HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n' | sans_corps && ok "HEAD route Lua : aucun corps envoyé" || fail "HEAD route Lua : corps envoyé"
raw $'HEAD /nope HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n' | sans_corps && ok "HEAD 404 : aucun corps envoyé" || fail "HEAD 404 : corps envoyé"
REPONSES=$(raw $'HEAD /css/style.css HTTP/1.1\r\nHost: x\r\n\r\nGET /nope HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n' | grep -a '^HTTP/1.1' | cut -d' ' -f2 | tr '\n' ' ')
[ "$REPONSES" = "200 404 " ] && ok "HEAD puis GET sur la même connexion" || fail "HEAD puis GET : « $REPONSES »"

# Fichiers statiques : seulement GET et HEAD
expect "POST sur un fichier statique"   405 -d 'x=1' "$URL/css/style.css"
header "405 : méthodes permises"        "Allow: GET, HEAD" -X DELETE "$URL/css/style.css"

# Client lent : un octet par seconde, la requête entière doit arriver en $TIMEOUT s
DEBUT=$(date +%s)
# La réponse est lue en arrière-plan pendant l'envoi : une fois la connexion fermée par le
# serveur, l'octet suivant provoque un RST qui effacerait une réponse pas encore lue
REPONSE=$(timeout $((TIMEOUT + 10)) bash -c "exec 3<>/dev/tcp/127.0.0.1/$PORT
cat <&3 & LECTEUR=\$!
for c in G E T ' ' / ' ' H T T P / 1 . 1; do printf '%s' \"\$c\" >&3 2>/dev/null || break; sleep 1; done
wait \$LECTEUR" 2>/dev/null | head -1 | cut -d' ' -f2)
DUREE=$(( $(date +%s) - DEBUT ))
[ "$REPONSE" = "408" ] && [ "$DUREE" -le $((TIMEOUT + 3)) ] && ok "client lent coupé (408 après ${DUREE} s)" || fail "client lent : réponse « $REPONSE » après ${DUREE} s"

# Route Lua sans fin : interrompue après lua_timeout (route ajoutée à la copie de test)
LUA_TIMEOUT=$(get lua_timeout)
cat > "$TMP/app/routes/test_boucle.lua" <<'EOF'
return { routes = { ["/api/test_boucle"] = { GET = function() while true do end end } } }
EOF
sed -i 's|^local routes = router.merge($|&\n    require("routes.test_boucle").routes,|' "$TMP/app/app.lua"
IGNORED_ERRORS='lua_timeout|sous-dossier invalide'
expect "route sans fin interrompue (500)" 500 -m $((LUA_TIMEOUT + 5)) "$URL/api/test_boucle"
expect "le serveur répond toujours"     200 "$URL/"

# Arrêt propre : un second serveur, une connexion en cours, puis SIGTERM au parent
command cp -r "$TMP/app" "$TMP/app2" && rm -f "$TMP"/app2/db/*.db*
PORT2=$((PORT + 1))
sed -i "s/^config.port = .*/config.port = $PORT2/" "$TMP/app2/config.lua"
"$SERVER" "$TMP/app2" > "$TMP/server2.log" 2>&1 &
PID2=$!
for _ in $(seq 50); do ss -ltn | grep -q ":$PORT2 " && break; sleep 0.1; done
nc -d localhost "$PORT2" > /dev/null 2>&1 &
NC=$!
sleep 0.5
ENFANT=$(pgrep -P "$PID2" | head -1)
DEBUT=$(date +%s.%N)
kill -TERM "$PID2"
wait "$PID2" 2>/dev/null
DUREE=$(echo "$(date +%s.%N) - $DEBUT" | bc)
kill "$NC" 2>/dev/null; wait "$NC" 2>/dev/null
[ -n "$ENFANT" ] && ! kill -0 "$ENFANT" 2>/dev/null && ok "arrêt : processus enfant terminé" || fail "arrêt : enfant ${ENFANT:-introuvable} encore actif"
grep -q "serveur arrêté" "$TMP/server2.log" && ok "arrêt propre en ${DUREE%.*} s" || fail "arrêt : « serveur arrêté » absent du journal"

echo "== cache"
F=$URL/css/style.css
LM=$(curl -s -D - -o /dev/null "$F" | tr -d '\r' | grep -i '^Last-Modified:' | cut -d' ' -f2-)
[ -n "$LM" ] && ok "Last-Modified envoyé ($LM)" || fail "Last-Modified absent"
rm -f "$BODY"   # curl ne réécrit pas le fichier de sortie pour une réponse sans corps
expect "même date : 304"                304 -H "If-Modified-Since: $LM" "$F"
[ ! -s "$BODY" ] && ok "304 : aucun corps" || fail "304 : corps envoyé ($(wc -c < "$BODY") octets)"
expect "date plus ancienne : 200"       200 -H "If-Modified-Since: Thu, 01 Jan 2015 00:00:00 GMT" "$F"
expect "date illisible : 200"           200 -H "If-Modified-Since: hier" "$F"
REPONSES=$(raw $'GET /css/style.css HTTP/1.1\r\nHost: x\r\nIf-Modified-Since: '"$LM"$'\r\n\r\nGET /nope HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n' | grep -a '^HTTP/1.1' | cut -d' ' -f2 | tr '\n' ' ')
[ "$REPONSES" = "304 404 " ] && ok "304 puis requête suivante sur la même connexion" || fail "304 puis GET : « $REPONSES »"
touch -d "@$(( $(date +%s) + 60 ))" "$TMP/app/public/css/style.css"
expect "fichier modifié depuis : 200"   200 -H "If-Modified-Since: $LM" "$F"
header "réponse personnelle : no-store" "Cache-Control: no-store" -b "$JAR" "$URL/api/me"
header "pose d'un cookie : no-store"    "Cache-Control: no-store" -d 'username=alice&password=motdepasse1' "$URL/api/login"
curl -s -D - -o /dev/null "$URL/api/stats" | grep -qi '^Cache-Control' && fail "/api/stats (public) marqué no-store" || ok "réponse publique : pas de no-store"

echo "== preload (Lua chargé une fois avant les fork)"
command cp -r "$TMP/app" "$TMP/app3" && rm -f "$TMP"/app3/db/*.db*
PORT3=$((PORT + 2)); URL3=http://localhost:$PORT3
sed -i "s/^config.port = .*/config.port = $PORT3\nconfig.preload = true/" "$TMP/app3/config.lua"
mkdir -p "$TMP/app3/uploads/.tmp" && touch "$TMP/app3/uploads/.tmp/upload-abandonne"
"$SERVER" "$TMP/app3" > "$TMP/server3.log" 2>&1 &
PID3=$!
for _ in $(seq 50); do ss -ltn | grep -q ":$PORT3 " && break; sleep 0.1; done
[ "$("$SERVER" --get preload "$TMP/app3")" = "true" ] && ok "preload activé" || fail "preload non activé"
expect "preload : route publique"       200 "$URL3/api/stats"
JAR3=$TMP/cookies3
expect "preload : inscription"          201 -c "$JAR3" -d 'username=prechargee&password=motdepasse1' "$URL3/api/register"
expect "preload : session"              200 -b "$JAR3" "$URL3/api/me"
[ ! -e "$TMP/app3/uploads/.tmp/upload-abandonne" ] && ok "preload : corps abandonné supprimé au démarrage" || fail "corps abandonné toujours là"
expect "preload : gros envoi accepté"   200 -b "$JAR3" -F "avatar=@$TMP/moyen.png" "$URL3/api/me/avatar"
expect "preload : gros envoi anonyme"   401 -H 'Expect: 100-continue' -F "avatar=@$TMP/moyen.png" "$URL3/api/me/avatar"
N=$(for i in $(seq 20); do curl -s -o /dev/null -w '%{http_code}\n' -b "$JAR3" -d "message=p$i" "$URL3/api/messages" & done; wait)
[ "$(grep -c '^201$' <<< "$N")" = 20 ] && ok "preload : 20 écritures simultanées" || fail "preload : écritures simultanées ($(grep -c '^201$' <<< "$N")/20)"
echo 'return { routes = {} }' > "$TMP/app3/routes/stats.lua"
expect "preload : code chargé une fois (route modifiée ignorée)" 200 "$URL3/api/stats"
kill -TERM "$PID3"; wait "$PID3" 2>/dev/null
grep -E '^(handle\(\)|init\(\)|app\.lua|preload):' "$TMP/server3.log" && fail "preload : erreurs dans le journal" || ok "preload : journal sans erreur"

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

echo "== journal des requêtes"
LOG=$TMP/server.log
DATE='[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}'
if grep -qE "^$DATE 127\.0\.0\.1 GET / 200 [0-9.]+ms$" "$LOG"; then ok "ligne de journal complète"; else fail "aucune ligne « date ip GET / 200 durée »"; fi
grep -qE " GET /nope 404 " "$LOG" && ok "404 journalisé" || fail "404 absent du journal"
grep -qE " POST /api/messages 201 " "$LOG" && ok "route Lua journalisée" || fail "POST /api/messages 201 absent du journal"
grep -qE " - - 503 " "$LOG" && ok "503 du plafond journalisé" || fail "503 absent du journal"
curl -s -o /dev/null "$URL/?jeton=secret123"
sleep 0.2
grep -q "secret123" "$LOG" && fail "la query string apparaît dans le journal" || ok "query string absente du journal"
bash -c "exec 3<>/dev/tcp/127.0.0.1/$PORT; printf 'GET /\033[31mrouge HTTP/1.0\r\n\r\n' >&3; cat <&3 > /dev/null" 2>/dev/null
sleep 0.2
if grep -q $'\033' "$LOG"; then fail "caractère d'échappement écrit dans le journal"
elif grep -q 'GET /?\[31mrouge 404' "$LOG"; then ok "caractères de contrôle remplacés par ?"
else fail "requête avec caractère de contrôle absente du journal"; fi

finish
