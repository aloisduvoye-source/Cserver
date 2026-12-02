# Cserver

Un petit serveur HTTP écrit en C qui sert les fichiers de `public/` et délègue les routes `/api/` à un script Lua (`app.lua`) adossé à SQLite.

## Organisation

```
framework/       réutilisable d'un projet à l'autre
  src/           moteur C : main.c (accept, fork), http.c (requête, réponses), static.c (fichiers),
                 lua_bridge.c (appel de Lua), config.c (config.lua), log.c (journal)
  lib/           framework Lua : routeur, db, auth, upload, config, json, check, http, util
  lib/schema/    tables du framework (comptes, sessions), créées au démarrage
  test/          mécanique des tests de bout en bout (harness.sh)
  template/      application minimale utilisée par make new
  new.sh         crée un nouveau projet (make new)
app/             l'application (un autre projet = un autre dossier comme celui-ci)
  app.lua        init() au démarrage, handle(req) pour chaque requête /api/, accept_upload(req)
                 avant un envoi de fichier
  routes/        une fonction par route
  util/          modules propres à l'application, partagés par les routes (ex. util/roles.lua)
  public/        fichiers statiques, servis par le C à tout le monde (CSS, JS, images, doc.html)
  config.lua     réglages (port, adresse, limites, base, sessions...), lus au démarrage
  db/schema.sql  schéma appliqué au démarrage (db/data.db est créé à côté, non suivi par git)
  db/migrations/ 001.sql, 002.sql... : modifications des tables existantes, appliquées une fois
  pages/         pages HTML envoyées par une route Lua (routes/pages.lua : /livre -> livre.html),
                 jamais par le C ; une route peut vérifier avant (ex. /admin, routes/admin.lua)
  uploads/       fichiers envoyés par les visiteurs (ex. uploads/avatars/), non suivi par git
tests/run.sh     tests de bout en bout sur une copie de app/
```

Le serveur se lance avec `./server [dossier_app]` (`app` par défaut) : il trouve `framework/lib/` à côté de son binaire, puis se place dans le dossier de l'application.

## Dépendances

```sh
sudo apt install build-essential                          # gcc
sudo apt install liblua5.4-dev luarocks libsqlite3-dev    # Lua + SQLite
sudo luarocks --lua-version 5.4 install lsqlite3          # SQLite depuis Lua
sudo apt install libargon2-dev                            # hachage des mots de passe
sudo luarocks --lua-version 5.4 install argon2            # Argon2 depuis Lua
```

## Compiler et lancer

```sh
make          # compile le serveur
make run      # compile puis lance app/ : http://localhost:8080 (make run APP=autre)
make test     # tests de bout en bout sur une copie du projet, sur le port 18080
make free     # arrête le serveur qui occupe le port configuré
make new DIR=~/nouveauProjet   # nouveau projet : framework + application minimale
```

## Configuration

Modules du framework : le noyau (`router`, `http`, `json`, `util`, `config`) est toujours chargé ; `check` et `db` (SQLite) seulement si une route ou `init()` les utilise ; `auth` (comptes, sessions, Argon2) seulement avec `auth = true` dans `config.lua`, qui crée aussi ses tables au démarrage.

Les réglages sont dans `app/config.lua` (une clé absente prend sa valeur par défaut, une clé inconnue empêche le démarrage). Il suffit de redémarrer le serveur après une modification, sans recompiler. `./server --get port` affiche la valeur réellement utilisée.

## Envoi de fichiers

Un corps jusqu'à `max_request` (64 Ko) est lu en mémoire. Au-delà, et jusqu'à `max_upload`, le C l'écrit au fur et à mesure dans `uploads/.tmp/`, sans jamais le garder entier en mémoire, avec un délai de `timeout + taille / upload_min_rate` secondes (un client lent passe, un slowloris est coupé). Il ne le fait que vers une route qui le déclare, et seulement après avoir demandé à Lua, **avant de recevoir le corps** (`accept_upload` dans `app.lua`) :

```lua
["/api/me/avatar"] = {
    POST = avatars.set,
    upload = { max_size = 2 * 1024 * 1024, check = function(req) req:require_user() end },
},
```

Un anonyme reçoit donc 401 sans avoir rien envoyé (avec `Expect: 100-continue`, le client attend même ce feu vert pour envoyer). Dans la route, `req.files` contient les fichiers d'un formulaire `multipart/form-data` et `req.file` un corps brut ; `upload.store(file, "avatars", upload.IMAGES)` vérifie le vrai type d'après les premiers octets (415 sinon) et range le fichier sous un nom aléatoire. `http.file(chemin)` le renvoie : c'est le C qui l'envoie par morceaux, avec `Last-Modified` et 304. Voir `framework/lib/upload.lua` et `app/routes/avatars.lua`.

En production, `preload = true` charge `app.lua` et les modules une seule fois, avant les `fork()` : une route `/api/` passe d'environ 2,4 ms à 0,6 ms de traitement, mais une modification du code Lua demande alors un redémarrage (`systemctl restart`, sans coupure grâce à l'arrêt propre).
