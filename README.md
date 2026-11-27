# Cserver

Un petit serveur HTTP écrit en C qui sert les fichiers de `public/` et délègue les routes `/api/` à un script Lua (`app.lua`) adossé à SQLite.

## Organisation

```
framework/       réutilisable d'un projet à l'autre
  src/           moteur C : main.c (accept, fork), http.c (requête, réponses), static.c (fichiers),
                 lua_bridge.c (appel de Lua), config.c (config.lua), log.c (journal)
  lib/           framework Lua : routeur, db, auth, config, json, check, http, util
  lib/schema/    tables du framework (comptes, sessions), créées au démarrage
  test/          mécanique des tests de bout en bout (harness.sh)
  template/      application minimale utilisée par make new
  new.sh         crée un nouveau projet (make new)
app/             l'application (un autre projet = un autre dossier comme celui-ci)
  app.lua        init() au démarrage, handle(req) pour chaque requête /api/
  routes/        une fonction par route
  util/          modules propres à l'application, partagés par les routes (ex. util/roles.lua)
  public/        fichiers statiques, servis par le C à tout le monde (pages, CSS, JS, images)
  config.lua     réglages (port, adresse, limites, base, sessions...), lus au démarrage
  db/schema.sql  schéma appliqué au démarrage (db/data.db est créé à côté, non suivi par git)
  db/migrations/ 001.sql, 002.sql... : modifications des tables existantes, appliquées une fois
  private/       pages protégées : jamais servies par le C, seulement par une route Lua après
                 vérification (ex. private/admin.html, servie par GET /api/admin)
tests/run.sh     tests de bout en bout sur une copie de app/
```

Le serveur se lance avec `./server [dossier_app]` (`app` par défaut) : il trouve `framework/lib/` à côté de son binaire, puis se place dans le dossier de l'application.

## Dépendances

```sh
sudo apt install build-essential                          # gcc
sudo apt install caddy                                    # HTTPS (reverse proxy)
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

En production, `preload = true` charge `app.lua` et les modules une seule fois, avant les `fork()` : une route `/api/` passe d'environ 2,4 ms à 0,6 ms de traitement, mais une modification du code Lua demande alors un redémarrage (`systemctl restart`, sans coupure grâce à l'arrêt propre).
