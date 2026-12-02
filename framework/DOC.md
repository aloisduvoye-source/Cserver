# Documentation du framework

Le framework Lua est dans `framework/lib/`. Chaque module se charge avec `require` depuis une route ou depuis `app.lua` :

```lua
local db = require("lib.db")
local http = require("lib.http")
```

Le serveur C sert lui-même les fichiers de `public/` et confie toute autre requête à Lua : il appelle `handle(req)` dans `app.lua`, qui la passe au routeur. Une route est une simple fonction qui reçoit `req` et renvoie une réponse.

Le **noyau** (`router`, `http`, `json`, `util`, `config`) est chargé à chaque requête. Les modules **optionnels** (`check`, `db`, `upload`, `auth`) ne sont chargés que si une route ou `init()` s'en sert : un site sans base n'a pas besoin de SQLite, un site sans comptes pas d'Argon2.

Sur cette page, les textes viennent de `framework/DOC.md` et le code est lu en direct dans `framework/lib/` : il est toujours celui qui tourne. Dans le code, un appel à une autre fonction du framework est un lien.

La page se lit en deux temps : d'abord les **guides** (démarrer, cycle d'une requête, premier site, comptes, comportements automatiques, production), à lire dans l'ordre ; puis la **référence**, un module par section, à consulter.

## Démarrer

De zéro à une page qui répond : installer, créer un projet, le lancer, le tester.

### Dépendances

```sh
sudo apt install build-essential pkg-config liblua5.4-dev luarocks libsqlite3-dev libargon2-dev
sudo luarocks --lua-version 5.4 install lsqlite3
sudo luarocks --lua-version 5.4 install argon2
```

`build-essential`, `pkg-config` et `liblua5.4-dev` suffisent pour compiler le serveur et faire tourner des routes. Le reste ne sert qu'aux modules optionnels : `libsqlite3-dev` et `lsqlite3` pour `db`, `libargon2-dev` et `argon2` pour `auth`.

### Créer un projet

```sh
make new DIR=~/monProjet
cd ~/monProjet
make run
```

Le site répond sur http://localhost:8080. `make new` copie `framework/`, le `Makefile` et `.gitignore`, puis une application minimale (`framework/template/`) : une page, une route `/api/hello` et ses tests. Le dossier de destination doit être absent ou vide, et en dehors du projet d'origine.

### Lancer et tester

- `make` : compile le serveur (`./server`).
- `make run` : compile puis lance le site du dossier `app/` (`make run APP=autre` pour un autre dossier). Le journal s'affiche dans le terminal : une ligne par requête, et la traceback de chaque erreur Lua.
- `make test` : lance `tests/run.sh` sur une **copie** de l'application, avec une base neuve, sur le port 18080. La vraie base n'est jamais touchée, et le serveur habituel peut rester lancé.
- `make free` : arrête le serveur qui occupe le port de `config.lua`, seulement si c'est bien ce binaire.

Un test s'écrit en une ligne : `expect` vérifie le status d'une URL (les arguments en plus sont passés à curl), `contains` cherche un texte dans la réponse qu'il vient de recevoir.

```sh
expect "liste des notes"   200 "$URL/api/notes"
contains "  en JSON"       '"texte":'
expect "note sans texte"   400 -X POST -d "texte=" "$URL/api/notes"
```

### Organisation d'un projet

```text
framework/        le framework : serveur C (src/), modules Lua (lib/), modèle de projet
app/
  app.lua         liste des modules de routes, fonctions appelées par le C
  config.lua      réglages (voir config)
  routes/         les routes, un fichier par sujet
  public/         fichiers statiques, servis par le C à tout le monde (CSS, JS, images, pages fixes)
  pages/          pages HTML envoyées par une route (http.page), à l'adresse de la route (à créer)
  db/schema.sql   tables de l'application
  db/migrations/  modifications des tables : 001.sql, 002.sql... (à créer)
  uploads/        fichiers envoyés par les visiteurs (créé au premier envoi)
tests/run.sh      tests de bout en bout
```

`framework/` est le même dans tous les projets : on n'y touche pas. Ce qui est propre au site va dans `app/`, y compris ses modules utilitaires (`app/util/roles.lua`, chargé avec `require("util.roles")`).

## Cycle d'une requête

Ce qui se passe entre le clic dans le navigateur et l'affichage de la réponse, en suivant un message posté dans le livre d'or.

### La requête HTTP

Le navigateur ouvre une connexion TCP vers le serveur et envoie du texte :

```http
POST /api/messages HTTP/1.1
Host: monsite.fr
Origin: https://monsite.fr
Cookie: session=3f9a0c…
Content-Type: application/x-www-form-urlencoded
Content-Length: 22

message=Bonjour+%C3%A0
```

- la **ligne de requête** : méthode, cible (chemin et éventuelle query string `?page=2`), version ;
- les **en-têtes**, un par ligne (`Nom: valeur`), jusqu'à une ligne vide ;
- le **corps**, dont `Content-Length` donne la taille exacte en octets (ici un formulaire encodé : `+` pour l'espace, `%C3%A0` pour « à »).

Derrière un reverse proxy (Caddy, nginx), c'est lui qui reçoit la connexion HTTPS, déchiffre, et renvoie la même requête en HTTP au serveur, avec `X-Forwarded-For` en plus.

### Côté C : accepter et lire

1. **Accepter** (`main.c`) : le processus parent accepte la connexion. Au-delà de `max_clients` connexions en cours, il répond lui-même 503 et ferme. Sinon il crée un processus enfant (`fork`) qui s'occupera de toute cette connexion, et retourne attendre la suivante.
2. **Lire les en-têtes** (`http.c`) : l'enfant lit jusqu'à la ligne vide, dans un tampon de `max_request` octets (413 au-delà), et en `timeout` secondes au plus pour la requête entière (408 sinon : un client qui enverrait un octet de temps en temps ne bloque pas le processus).
3. **Vérifier** : ligne de requête mal formée ou cible sans `/` initial : 400 ; `Transfer-Encoding` (corps en morceaux) : 501.
4. **Lire le corps** : exactement `Content-Length` octets. S'il tient dans le tampon, il reste en mémoire. Sinon, seulement vers une route qui l'accepte, et jusqu'à `max_upload` : le C demande d'abord à Lua (`router.accept_upload`), puis écrit le corps dans un fichier temporaire au fur et à mesure.
Avant de lire le corps, le C décode les `%XX` du chemin (400 si mal formé) et cherche s'il désigne un fichier de `webmedia` (voir « Fichier statique »).
5. **Aiguiller** : un chemin contenant `..`, même encodé (`%2e%2e`), donne 404. Un chemin qui désigne un fichier est servi par le C ; tout autre chemin part vers Lua, qui répond 404 si aucune route ne correspond. Un fichier passe donc avant une route de même adresse.

### Fichier statique

Les pages s'écrivent sans `.html` : le fichier `doc.html` répond à `/doc`. Pour un chemin, le C cherche dans `webmedia`, dans l'ordre :

- `/x/` (finit par `/`) : `x/index.html`, donc `/` -> `index.html` ;
- `/x` : le fichier `x` s'il existe. Si c'est une page (`/doc.html`, `/blog/index.html`), il répond 301 vers son adresse sans `.html` (`/doc`, `/blog/`), query string comprise : une page n'a qu'une adresse ;
- sinon `x.html` ;
- sinon, si `x` est un dossier avec un `index.html` : 301 vers `/x/` (les liens relatifs de la page partent du dossier) ;
- sinon ce n'est pas un fichier : la requête part vers Lua.

Un 301 est gardé en cache par le navigateur : une redirection mise par erreur continue de s'appliquer après correction, jusqu'à ce qu'on vide le cache.

Seulement GET et HEAD (405 sinon). Le C envoie le fichier avec un `Content-Type` déduit de l'extension et `Last-Modified`. Si le navigateur a déjà cette version (`If-Modified-Since`), il répond 304 sans corps. Lua n'est pas du tout sollicité.

### Côté Lua : la route

1. Le C prépare Lua (`lua_bridge.c`) : un état neuf qui charge `app.lua`, ou celui déjà chargé avant le `fork` avec `preload = true`. Une route qui dépasse `lua_timeout` secondes est interrompue (500).
2. Il construit la table `req` (méthode, chemin, query, en-têtes en minuscules, corps, IP ; voir « Champs de req ») et appelle `handle(req)` de `app.lua`, qui la passe à `router.handle`.
3. Le routeur trouve la route (404, 405, ou 403 si l'écriture vient d'un autre site), complète `req` (`req.form`, `req.cookies`, `req.params`...), puis appelle la route :

```lua
function messages.create(req)
    local user = req:require_user()                                  -- 401 sans session
    local text = check.text(req.form.message, "message", 1, 2000)    -- 400 si invalide
    db.exec("INSERT INTO messages(nom, texte) VALUES (?, ?)", user.username, text)
    return 201, "ok"
end
```

4. Le routeur met la réponse au format du C : status, en-têtes, corps (une table devient du JSON), ou la réponse d'un `http.fail`. Une erreur imprévue donne 500, avec sa traceback dans le journal. La connexion à la base est refermée.

### La réponse

Le C assemble la réponse : la ligne de status, les en-têtes choisis par la route, les en-têtes de sécurité (qu'une route peut remplacer), ceux de la connexion, puis `Content-Length` et le corps.

```http
HTTP/1.1 201 Created
Content-Type: text/plain; charset=utf-8
Cache-Control: no-store
X-Content-Type-Options: nosniff
X-Frame-Options: DENY
Referrer-Policy: same-origin
Content-Security-Policy: default-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'
Connection: keep-alive
Keep-Alive: timeout=2
Content-Length: 2

ok
```

`Cache-Control: no-store` vient de `req:require_user()` : la réponse dépend du visiteur (`private_cache`). Avec `http.file`, le C envoie un fichier à la place du corps. Pour une requête HEAD, il n'envoie que les en-têtes.

Une ligne est ajoutée au journal : date, IP, méthode, chemin, status et durée.

### La suite de la connexion

En HTTP/1.1, la connexion reste ouverte (keep-alive) : le même processus enfant attend la requête suivante pendant `keepalive_timeout` secondes, jusqu'à `keepalive_max` requêtes. Les requêtes envoyées d'un coup sans attendre les réponses (pipelining) sont traitées dans l'ordre. Ensuite, le processus enfant se termine et le parent le libère.

### Codes d'erreur produits par le serveur

- 400 : requête mal formée, `%XX` invalide dans le chemin, ou valeur refusée par `check` ;
- 401, 403 : `req:require_user()`, protection CSRF, `http.fail` d'une route ;
- 404 : fichier ou route inconnue, chemin avec `..` ;
- 405 : méthode non prévue (POST sur un fichier statique, PUT sur une route sans PUT) ;
- 408 : requête pas reçue entièrement à temps ;
- 413 : requête plus grosse que `max_request`, ou envoi de fichier refusé ou trop gros ;
- 415 : fichier d'un type refusé (`upload.store`) ;
- 500 : erreur Lua, route trop longue (`lua_timeout`), `app.lua` qui ne se charge pas ;
- 501 : `Transfer-Encoding` non géré ;
- 503 : plus de `max_clients` connexions en cours.

## Premier site

Un carnet de notes, construit étape par étape. Chaque étape montre l'essentiel et renvoie à la référence pour le détail.

### Une route

Une route est une fonction qui reçoit `req` et renvoie la réponse. Un module de routes les déclare dans une table `chemin -> méthodes` :

```lua
-- app/routes/notes.lua
local notes = {}

function notes.list(req)
    return { { texte = "première note" } }
end

notes.routes = {
    ["/api/notes"] = { GET = notes.list },
}

return notes
```

Le module doit ensuite être ajouté dans `app.lua`. Un module oublié ne provoque aucune erreur : ses chemins répondent simplement 404.

```lua
local routes = router.merge(
    require("routes.hello").routes,
    require("routes.notes").routes
)
```

`GET /api/notes` renvoie `[{"texte":"première note"}]` : une table renvoyée devient du JSON. Les autres façons de répondre (status, en-têtes, redirection, fichier) sont décrites dans `router`. Côté navigateur :

```js
const notes = await (await fetch("/api/notes")).json();
```

Sans `preload`, le code Lua est relu à chaque requête : une route modifiée est prise en compte sans redémarrer le serveur.

### Lire et vérifier ce qu'envoie le client

La route lit ce qu'envoie le client dans `req` : `req.form` pour un formulaire, `req.params` pour un morceau du chemin (`/api/notes/:id`), `req.query` pour la query string (`?page=2`). Ce sont toujours des chaînes, ou nil, et rien n'est vérifié : n'importe qui peut envoyer n'importe quoi, sans passer par la page.

`check` vérifie une valeur et la renvoie ; si elle est invalide, la route s'arrête avec une 400 et un message lisible.

```lua
local check = require("lib.check")

function notes.create(req)
    local texte = check.text(req.form.texte, "texte", 1, 500)
    return 201, { texte = texte }
end

notes.routes = {
    ["/api/notes"] = { GET = notes.list, POST = notes.create },
}
```

Côté navigateur, `URLSearchParams` envoie un formulaire classique, `FormData` un formulaire multipart (obligatoire s'il contient un fichier) : les deux arrivent dans `req.form`.

```js
const res = await fetch("/api/notes", { method: "POST", body: new URLSearchParams({ texte }) });
if (!res.ok) afficher(await res.text());      // message de check ou de http.fail
```

### Une table

Les tables de l'application vont dans `app/db/schema.sql` :

```sql
CREATE TABLE IF NOT EXISTS notes (
    id    INTEGER PRIMARY KEY AUTOINCREMENT,
    texte TEXT NOT NULL
);
```

`db.init()`, appelé dans `init()` de `app.lua` (c'est déjà le cas dans le modèle), crée la base si besoin et applique ce fichier **au démarrage** : redémarrer le serveur après l'avoir modifié. `IF NOT EXISTS` permet de le rejouer à chaque démarrage sans effet.

```lua
local db = require("lib.db")
local http = require("lib.http")

function notes.list(req)
    return db.query("SELECT id, texte FROM notes ORDER BY id DESC")
end

function notes.create(req)
    local texte = check.text(req.form.texte, "texte", 1, 500)
    local _, id = db.exec("INSERT INTO notes(texte) VALUES (?)", texte)
    return 201, { id = id, texte = texte }
end

function notes.get(req)
    local id = check.integer(req.params.id, "id", 1)
    return db.query_one("SELECT id, texte FROM notes WHERE id = ?", id) or http.fail(404, "note introuvable")
end
```

Les valeurs sont toujours passées à part, avec `?`, jamais collées dans le SQL. `db.query` renvoie une liste, que la route peut renvoyer telle quelle (`[]` si elle est vide).

**Modifier une table existante.** `CREATE TABLE IF NOT EXISTS` ne fait rien si la table existe déjà : ajouter une colonne dans `schema.sql` n'a aucun effet sur une base qui a déjà des données. Il faut une migration, un fichier numéroté dans `app/db/migrations/` :

```sql
-- app/db/migrations/001.sql
ALTER TABLE notes ADD COLUMN user_id INTEGER REFERENCES users(id);
```

Chaque migration est appliquée une seule fois, au démarrage, dans une transaction (pas de `BEGIN` ni `COMMIT` dans le fichier). Les numéros se suivent sans trou : `001.sql`, `002.sql`... La modification ne se reporte pas dans `schema.sql` : une base neuve applique `schema.sql` puis toutes les migrations, et l'`ALTER TABLE` échouerait sur une colonne déjà là. Voir `db.init` et `migrate`.

### Protéger une route

Avec `auth = true` dans `config.lua` (et un redémarrage, pour créer les tables des comptes), `req:require_user()` donne l'utilisateur connecté, ou arrête la route avec une 401 :

```lua
function notes.create(req)
    local user = req:require_user()
    local texte = check.text(req.form.texte, "texte", 1, 500)
    local _, id = db.exec("INSERT INTO notes(texte, user_id) VALUES (?, ?)", texte, user.id)
    return 201, { id = id, texte = texte }
end

function notes.delete(req)
    local user = req:require_user()
    local id = check.integer(req.params.id, "id", 1)
    -- user_id dans la condition : on ne supprime que ses propres notes
    local count = db.exec("DELETE FROM notes WHERE id = ? AND user_id = ?", id, user.id)
    if count == 0 then http.fail(404, "note introuvable") end
    return 204
end
```

La vérification se fait toujours dans la route : cacher un bouton dans la page ne protège rien, puisqu'on peut appeler l'API sans la page. Pour une route publique dont la réponse change selon le visiteur, `req:user()` renvoie l'utilisateur ou nil, sans erreur.

Il faut aussi des routes pour créer un compte et se connecter : voir [Comptes](#guide-comptes).

### Recevoir un fichier

Une route qui reçoit des fichiers le déclare avec la clé `upload`. La garde `check` est appelée **avant** que le fichier arrive : un anonyme est refusé sans avoir envoyé un seul octet.

```lua
local upload = require("lib.upload")

function notes.set_image(req)
    local user = req:require_user()
    local id = check.integer(req.params.id, "id", 1)
    local file = req.files.image or http.fail(400, "aucune image (champ image)")
    local name = upload.store(file, "notes", upload.IMAGES)       -- 415 si ce n'est pas une image
    local count = db.exec("UPDATE notes SET image = ? WHERE id = ? AND user_id = ?", name, id, user.id)
    if count == 0 then
        upload.remove("notes", name)
        http.fail(404, "note introuvable")
    end
    return { image = "/api/images/" .. name }
end

function notes.image(req)
    local path = upload.path("notes", req.params.name) or http.fail(404, "image introuvable")
    return http.file(path)
end

notes.routes = {
    ["/api/notes/:id/image"] = {
        POST = notes.set_image,
        upload = { max_size = 2 * 1024 * 1024, check = function(req) req:require_user() end },
    },
    ["/api/images/:name"] = { GET = notes.image },
}
```

- `upload.store` vérifie le vrai type d'après le contenu, pas d'après le nom, et range le fichier sous un nom aléatoire : c'est ce nom qu'on garde en base.
- Les fichiers reçus ne sont pas dans `public/` : ils sont servis par une route, qui peut vérifier qui les demande. `upload.path` refuse un nom qui sortirait du dossier (`..`, `/`).
- Sans clé `upload`, un corps plus gros que `max_request` (64 Ko par défaut) est refusé (413).

Côté navigateur :

```js
const form = new FormData();
form.append("image", input.files[0]);
await fetch(`/api/notes/${id}/image`, { method: "POST", body: form });
```

## Comptes

Le framework fournit les briques (`auth`) : hachage des mots de passe, sessions, limitation des essais. Les routes d'inscription et de connexion appartiennent à l'application, qui choisit ses règles (longueur des noms, messages, ce qu'on renvoie). Les exemples ci-dessous viennent de `app/routes/auth.lua`.

Il faut `auth = true` dans `config.lua` : la table `users` (`id`, `username`, `password_hash`, `created`) et celle des sessions sont alors créées au démarrage. Une colonne propre à l'application (un rôle, une image) s'ajoute à `users` par une migration.

### Inscription

```lua
function account.register(req)
    local ip = util.client_ip(req)
    if auth.too_many_registrations(ip) then
        http.fail(429, "trop de comptes créés depuis cette adresse, réessaie plus tard")
    end

    local username = check.match(req.form.username, "username", "^[%w_%-]+$", "lettres, chiffres, _ et -")
    if #username < 3 or #username > 32 then http.fail(400, "nom d'utilisateur : 3 à 32 caractères") end
    local password = check.text(req.form.password, "mot de passe", 8, 128)

    local created, user_id = db.try_exec("INSERT INTO users(username, password_hash) VALUES (?, ?)",
                                         username, auth.hash_password(password))
    if not created then http.fail(409, "nom d'utilisateur déjà pris") end
    auth.record_registration(ip)

    return 201, { username = username }, { ["Set-Cookie"] = auth.create_session(user_id) }
end
```

1. Limiter les inscriptions par adresse, avant tout calcul coûteux.
2. Vérifier le nom et le mot de passe. Une longueur maximale pour le mot de passe évite de faire hacher des mégaoctets.
3. Insérer avec `db.try_exec` : la contrainte `UNIQUE` sur `username` dit si le nom est pris. Vérifier avant d'insérer ne suffirait pas : deux inscriptions simultanées passeraient la vérification toutes les deux.
4. Ouvrir la session tout de suite : l'en-tête `Set-Cookie` renvoyé par `auth.create_session` connecte le nouveau compte.

### Connexion

```lua
local BAD_CREDENTIALS = "nom d'utilisateur ou mot de passe incorrect"

function account.login(req)
    local ip = util.client_ip(req)
    if auth.too_many_failures(ip) then
        http.fail(429, "trop d'essais, réessaie dans quelques minutes")
    end

    local username, password = req.form.username or "", req.form.password or ""
    if #password > 128 then http.fail(401, BAD_CREDENTIALS) end

    local user = db.query_one("SELECT id, username, password_hash FROM users WHERE username = ?", username)
    local valid = user and auth.verify_password(user.password_hash, password)
    if not user then auth.dummy_verify(password) end
    if not valid then
        auth.record_failure(ip)
        http.fail(401, BAD_CREDENTIALS)
    end

    return { username = user.username }, { ["Set-Cookie"] = auth.create_session(user.id) }
end
```

- Même message pour un compte inconnu et un mauvais mot de passe, et même durée grâce à `auth.dummy_verify` : on ne peut pas savoir quels comptes existent.
- Les échecs sont comptés par adresse (`auth.record_failure`) et bloquent au-delà de `login_max_failures`.
- Pas de `check` ici : une valeur invalide est simplement un mauvais identifiant.

### Déconnexion et utilisateur courant

```lua
function account.logout(req)
    return 204, nil, { ["Set-Cookie"] = auth.destroy_session(req) }
end

function account.me(req)
    local user = req:user() or http.fail(401, "non connecté")
    return { username = user.username }
end

account.routes = {
    ["/api/register"] = { POST = account.register },
    ["/api/login"]    = { POST = account.login },
    ["/api/logout"]   = { POST = account.logout },
    ["/api/me"]       = { GET = account.me },
}
```

Le cookie de session est `HttpOnly` : le JavaScript de la page ne peut pas le lire. Pour savoir qui est connecté, la page appelle `/api/me`. La déconnexion est un POST : un simple lien (GET) vers `/api/logout` pourrait être déclenché par une image d'un autre site.

### Pages réservées

Une page de `public/` est servie par le C à tout le monde. Une page de `pages/` (`pages_dir`) n'est jamais servie par le C lui-même : une route l'envoie avec `http.page`, à l'adresse de son choix. Pour une page ordinaire, la route ne fait que ça :

```lua
["/livre"] = { GET = function() return http.page("livre.html") end },
```

Toutes les pages du site sont ainsi déclarées dans les routes, et une page réservée vérifie d'abord le visiteur (ici `/admin`) :

```lua
function admin.page(req)
    roles.require(req, "admin")                        -- 401 ou 403, sinon continue
    return http.page("admin.html", { ["Cache-Control"] = "no-store" })
end
```

Toute adresse qui ne désigne pas un fichier arrive au routeur : une route n'a pas besoin de commencer par `/api/`. Ce préfixe reste une convention, pour distinguer les routes qui renvoient des données des pages.

Le framework ne connaît pas les rôles : c'est une colonne ajoutée par l'application (`ALTER TABLE users ADD COLUMN role ...` dans une migration) et une fonction à elle, comme `app/util/roles.lua` :

```lua
function roles.require(req, role)
    local user = req:require_user()
    local row = db.query_one("SELECT role FROM users WHERE id = ?", user.id)
    if row.role ~= role then http.fail(403, "réservé au rôle " .. role) end
    return user
end
```

401 veut dire « qui es-tu ? » (pas connecté), 403 « je sais qui tu es, et c'est non ».

## Comportements automatiques

Ce que le framework fait sans qu'on le demande. Utile à connaître avant de chercher pourquoi une requête est refusée ou une page ne marche pas ; chaque point est détaillé dans la référence.

### Sécurité

- **Requête venant d'un autre site** : un POST, PUT, PATCH ou DELETE dont l'en-tête `Origin` désigne un autre site que `Host` est refusé (403, `cross_site`). Un client sans `Origin` (curl, script) passe.
- **En-têtes de sécurité** sur toutes les réponses, fichiers statiques compris (voir « La réponse »). Le plus visible : `Content-Security-Policy: default-src 'self'` interdit les scripts et styles écrits dans le HTML (`<script>...</script>`, `onclick="..."`, `style="..."`) et les ressources d'autres sites (CDN, polices). Le JavaScript va dans des fichiers `.js`, le CSS dans des `.css`. Une route peut remplacer un de ces en-têtes.
- **Réponses personnelles** : une route qui appelle `req:user()` ou pose un cookie reçoit `Cache-Control: no-store` (`private_cache`), pour qu'aucun cache ne la serve à quelqu'un d'autre.
- **Cookie de session** : `HttpOnly`, `SameSite=Lax`, et `Secure` (HTTPS seulement, sauf `http://localhost`) tant que `cookie_secure` vaut true (`auth.session_cookie`).

### Erreurs

- **Bug dans une route** (erreur Lua, erreur SQL) : le client reçoit une 500 sans détail, et la traceback est écrite dans le journal du serveur. C'est là qu'il faut regarder.
- **Route sans `return`** : 500, « la route n'a rien renvoyé ».
- **Route trop longue** : 500 au-delà de `lua_timeout` secondes.
- **`app.lua` qui ne se charge pas** (faute de syntaxe, module introuvable, chemin déclaré deux fois dans `router.merge`) : toutes les routes répondent 500 (et les adresses inconnues aussi), les fichiers statiques continuent d'être servis.
- **Config invalide** (clé inconnue, mauvais type) **ou erreur dans `db.init`** (schéma, migration) : le serveur refuse de démarrer, avec un message qui dit pourquoi.
- **Erreur voulue** : `http.fail(status, message)` envoie exactement ce status et ce message, en texte.

### Requêtes et réponses

- **HEAD** est traité comme un GET, sans envoyer le corps.
- **Taille** : une requête plus grosse que `max_request` (64 Ko) est refusée (413), sauf vers une route qui déclare `upload`, jusqu'à `max_upload`.
- **JSON** : une table avec les clés 1..n devient un tableau, les autres un objet. Une table vide devient `[]` : `json.object()` pour obtenir `{}`. Une clé qui n'est pas une chaîne (une liste avec un trou, par exemple) est une erreur.
- **Rechargement** : sans `preload`, `app.lua`, les routes et les réglages Lua de `config.lua` sont relus à chaque requête. `schema.sql`, les migrations et les réglages lus par le C demandent un redémarrage.

## Mettre en production

Passer d'un site qui tourne sur sa machine à un site en ligne : le serveur écoute en local, un reverse proxy reçoit les visiteurs en HTTPS et lui transmet les requêtes.

### Réglages

```lua
return {
    port = 8080,
    bind_address = "127.0.0.1",   -- joignable seulement par le proxy, sur la même machine
    preload = true,               -- plus rapide ; redémarrer après chaque modification du Lua
    cookie_secure = true,         -- le proxy fait le HTTPS
    auth = true,
}
```

Avec `preload = true`, le Lua est chargé une fois au démarrage, avant les `fork()` : une route passe d'environ 2,4 ms à 0,6 ms, mais une modification du code n'est prise en compte qu'au redémarrage.

### Reverse proxy

Le proxy reçoit la connexion HTTPS, la déchiffre et transmet la requête en HTTP à `127.0.0.1:8080`. Il doit transmettre l'en-tête `Host` d'origine (sinon toutes les écritures venant d'un navigateur sont refusées en 403 par `cross_site`) et ajouter l'adresse du visiteur à `X-Forwarded-For` (lue par `util.client_ip`).

Caddy fait tout cela par défaut, et obtient le certificat HTTPS tout seul :

```text
monsite.fr {
    reverse_proxy 127.0.0.1:8080
}
```

Avec nginx, il faut le demander, et relever sa limite de corps (1 Mo par défaut) pour les envois de fichiers :

```text
location / {
    proxy_pass http://127.0.0.1:8080;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    client_max_body_size 10m;
}
```

### Lancer le serveur en service

Pour qu'il démarre avec la machine et redémarre s'il s'arrête, un service systemd (`/etc/systemd/system/monsite.service`) :

```text
[Unit]
Description=monsite
After=network.target

[Service]
WorkingDirectory=/srv/monsite
ExecStart=/srv/monsite/server app
Restart=on-failure
User=monsite

[Install]
WantedBy=multi-user.target
```

`sudo systemctl enable --now monsite` le lance ; `journalctl -u monsite` affiche le journal (requêtes et tracebacks). L'utilisateur `monsite` doit pouvoir écrire dans `app/db/` et `app/uploads/`, et seulement là.

### Mettre à jour le site

1. Récupérer le nouveau code, puis `make` si le C a changé.
2. Redémarrer : `sudo systemctl restart monsite`. Les nouvelles migrations sont appliquées à ce moment. Si l'une échoue, le serveur ne démarre pas, et la base reste telle qu'avant cette migration.

À sauvegarder : la base et `app/uploads/`. Pour la base, `sqlite3 app/db/data.db ".backup sauvegarde.db"` donne une copie cohérente même si le serveur tourne ; un `cp` pendant une écriture peut donner une copie abîmée.

## router

Trouve la route qui correspond à la requête, prépare `req`, appelle la route et met sa réponse au format attendu par le C (status, en-têtes, corps).

Les routes sont déclarées dans des tables `chemin -> méthodes`, rassemblées dans `app.lua` avec `router.merge` :

```lua
-- app/routes/notes.lua
local notes = {}

function notes.list(req)
    return db.query("SELECT * FROM notes")          -- table -> JSON
end

function notes.get(req)
    local id = check.integer(req.params.id, "id", 1)
    return db.query_one("SELECT * FROM notes WHERE id = ?", id) or http.fail(404, "note introuvable")
end

notes.routes = {
    ["/api/notes"]     = { GET = notes.list, POST = notes.create },
    ["/api/notes/:id"] = { GET = notes.get },
}
return notes
```

Une route peut répondre de plusieurs façons :

- `return valeur` : status 200 ; une table devient du JSON, une chaîne du texte ;
- `return status, corps, en_tetes` : par exemple `return 201, { id = id }` ou `return 204` ;
- `return http.redirect(...)`, `http.text(...)`, `http.json(...)`, `http.file(...)` ou `http.response(...)` ;
- `http.fail(status, message)` interrompt la route depuis n'importe où, même depuis une fonction appelée par la route.

Une erreur Lua imprévue (bug) donne une 500, et sa traceback est écrite dans le journal du serveur.

Une route qui accepte des fichiers le déclare avec la clé `upload`, à côté de ses méthodes (voir `router.accept_upload`).

### router.merge

Rassemble plusieurs tables de routes en une seule, celle que reçoit `router.handle`. Un chemin déclaré deux fois est une erreur (au chargement de `app.lua`), pour qu'une route n'en cache jamais une autre sans qu'on le voie.

```lua
local routes = router.merge(
    require("routes.messages").routes,
    require("routes.auth").routes
)
```

### router.handle

Point d'entrée de chaque requête qui ne vise pas un fichier de `public/`, appelé depuis `handle(req)` dans `app.lua`. Dans l'ordre :

1. cherche la route (`resolve`) : 404 si aucun chemin ne correspond, 405 si la méthode n'est pas prévue, 403 si une écriture vient d'un autre site (`cross_site`) ;
2. complète `req` (`prepare`) : `req.query`, `req.cookies`, `req.params`...
3. dans une exécution protégée (`run`) : vérifie la garde d'envoi de fichier si la route en a une (`check_upload`), lit le corps (`parse_body`), puis appelle la route ;
4. referme le corps reçu dans un fichier, et met la réponse au format du C (`respond`).

Renvoie trois valeurs : status (entier), en-têtes (table) et corps (chaîne ou nil).

### router.accept_upload

Garde des gros envois, appelée par le C (via `accept_upload(req)` dans `app.lua`) quand un corps dépasse `max_request` : le C n'a lu que les en-têtes, et attend la réponse avant de recevoir le corps.

La route doit déclarer qu'elle accepte des fichiers :

```lua
["/api/me/avatar"] = {
    POST = avatars.set,
    upload = { max_size = 2 * 1024 * 1024, check = function(req) req:require_user() end },
},
```

Renvoie `true` si le corps peut arriver ; sinon une réponse d'erreur (413 sans clé `upload` ou au-delà de `max_size`, ou celle de `check`, par exemple 401). Un anonyme est ainsi refusé avant d'avoir envoyé le moindre octet du fichier. `req.body_size` contient la taille annoncée par le client.

### Champs de req

La table `req` reçue par chaque route :

- `req.method` : `"GET"`, `"POST"`... (une requête HEAD arrive comme un GET ; le C ne renvoie pas le corps) ;
- `req.path` : chemin sans la query string, encore encodé (`/api/messages/12`) ;
- `req.params` : paramètres du chemin, décodés (`/api/messages/:id` -> `req.params.id`) ;
- `req.query` : query string décodée (`?page=2` -> `req.query.page == "2"`) ; `req.query_string` : la chaîne brute ;
- `req.form` : champs d'un formulaire (urlencoded ou multipart) ;
- `req.files` : fichiers d'un formulaire multipart, par nom de champ (voir « Objets fichier » dans `upload`) ;
- `req.file` : le corps entier vu comme un fichier, quand ce n'est ni un formulaire ni vide (par exemple `fetch(url, { body: fichier })`) ;
- `req.cookies` : cookies envoyés (`req.cookies.session`) ;
- `req.headers` : en-têtes, noms en minuscules (`req.headers["content-type"]`) ;
- `req.ip` : adresse de la connexion ; derrière un reverse proxy, utiliser `util.client_ip` ;
- `req.body` : corps brut (vide si le corps a été reçu dans un fichier) ; `req.body_size` : sa taille ; `req.body_file` : chemin du fichier temporaire d'un gros envoi.

Toutes les valeurs venant du client sont des chaînes non vérifiées : passer par `check` avant de s'en servir.

### Request:user

Utilisateur connecté, `{ id = ..., username = ... }`, ou nil. La session est cherchée une seule fois par requête, à la première demande : une route qui ne s'en sert pas ne charge même pas `lib.auth`.

Demande `auth = true` dans `config.lua`. Une route qui appelle `req:user()` reçoit automatiquement `Cache-Control: no-store` (sa réponse dépend du visiteur : `private_cache`).

### Request:require_user

Comme `req:user()`, mais interrompt la route avec une 401 « connexion requise » si personne n'est connecté. C'est la façon habituelle de protéger une route :

```lua
function messages.create(req)
    local user = req:require_user()
    ...
end
```

### prepare

Complète `req` avec tout ce qui ne dépend pas du corps : `params`, `query`, `query_string`, `cookies`, `body_size`, des tables `form` et `files` vides, et la métatable qui donne `req:user()`. Utilisée aussi par `router.accept_upload`, avant que le corps soit reçu.

### parse_body

Lit le corps selon son `Content-Type` : un formulaire urlencoded (ou un corps sans type) va dans `req.form` ; tout autre corps non vide est confié à `upload.parse` (formulaire multipart, ou fichier brut). `lib.upload` n'est chargé que dans ce second cas.

### size_text

Taille lisible pour les messages d'erreur : `2097152` -> `"2 Mo"`.

### check_upload

Garde d'une route qui accepte des fichiers : 413 si la route n'a pas de clé `upload` ou si `req.body_size` dépasse `max_size`, puis appelle `check(req)` s'il existe. Appelée avant de recevoir un gros corps (`router.accept_upload`), et aussi pour les petits (`router.handle`), pour que la règle soit la même quelle que soit la taille.

### finish

Transforme tous les styles de retour d'une route (voir le haut de la section) en trois valeurs : status, en-têtes, corps. Une table devient du JSON (`json.encode`) avec `Content-Type: application/json`, une autre valeur du texte, sauf si la route a choisi son propre `Content-Type`. Une route qui ne renvoie rien est une erreur (oubli de `return`).

### on_error

Gestionnaire d'erreur de `xpcall` : une erreur `http.fail` passe telle quelle (ce sera une réponse normale) ; un vrai bug reçoit sa traceback, affichée dans le journal par le C.

### compile

Transforme un chemin déclaré en motif Lua : `"/api/messages/:id"` -> `"^/api/messages/([^/]+)$"` et la liste des noms `{ "id" }`. Les caractères spéciaux des segments fixes sont échappés.

### find

Cherche la route d'un chemin : d'abord un chemin fixe identique, puis les chemins à paramètres, en essayant d'abord ceux qui en ont le moins. Ainsi `/api/x/recent` passe avant `/api/x/:id`, quel que soit l'ordre de déclaration.

### cross_site

Protection CSRF, en plus du cookie `SameSite=Lax` : une écriture (POST, PUT, PATCH, DELETE) est refusée si l'en-tête `Origin` désigne un autre site que `Host`. Sans `Origin`, ce n'est pas un navigateur (curl, script) : la requête passe, puisqu'un tel client n'envoie pas les cookies d'un autre site.

### private_cache

Ajoute `Cache-Control: no-store` à une réponse personnelle (la route a appelé `req:user()`, ou pose un cookie), pour qu'aucun cache ne la serve à un autre visiteur. Une route qui choisit son propre `Cache-Control` garde le sien.

### resolve

Route et paramètres pour `req`, ou la réponse d'erreur à renvoyer (404, 405 ou 403). Partagée par `router.handle` et `router.accept_upload`.

### run

Exécute `fn(req)` en mode protégé (`xpcall` avec `on_error`), puis referme la connexion à la base si `lib.db` a été chargé.

### respond

Résultat de `run` -> status, en-têtes, corps : `finish` pour un succès ou une erreur `http.fail` ; un vrai bug est relancé (500 et traceback dans le journal). Ajoute `Cache-Control` si besoin (`private_cache`).

## http

Construire des réponses, et interrompre une route avec un status d'erreur.

### http.response

Réponse complète : `http.response(status, corps, en_tetes)`. Les autres fonctions du module (`http.text`, `http.redirect`...) en sont des raccourcis.

```lua
return http.response(200, html, { ["Content-Type"] = "text/html; charset=utf-8" })
```

### http.is_response

Vrai si la valeur a été créée par `http.response` : c'est ainsi que le routeur la distingue d'une table à envoyer en JSON.

### http.redirect

Redirection vers `location`, avec le status 303 par défaut (« va voir là-bas, en GET ») : après un formulaire, le navigateur ne renverra pas le POST en rechargeant la page.

```lua
return http.redirect("/compte")
```

### http.text

Réponse en texte brut (`text/plain; charset=utf-8`), avec des en-têtes en plus facultatifs.

### http.json

Réponse JSON avec un corps **déjà encodé**. Pour une table, inutile : `return { ... }` l'encode tout seul.

### http.file

Fait envoyer un fichier par le C : `return http.file(chemin, en_tetes)`. Le C le lit par morceaux (jamais entier en mémoire), avec `Last-Modified`, réponse 304 si le navigateur a déjà cette version, et HEAD. Le type vient de l'extension, sauf `Content-Type` donné dans `en_tetes`. 404 si le fichier n'existe pas.

Le chemin est relatif au dossier de l'application. Ne jamais le construire avec une valeur du client non vérifiée : passer par `upload.path`, qui refuse `..` et `/`.

```lua
local path = upload.path("photos", req.params.name) or http.fail(404, "introuvable")
return http.file(path)
```

### http.page

Envoie une page HTML de `pages_dir` : `http.file` avec `Content-Type: text/html; charset=utf-8`. Le nom est fixé dans le code, jamais venu du client. `en_tetes` complète ou remplace ceux par défaut.

```lua
return http.page("admin.html", { ["Cache-Control"] = "no-store" })
```

### http.fail

Interrompt la route : le client reçoit `status` et `message` en texte. Fonctionne depuis n'importe quelle profondeur (une fonction de `check`, une transaction...), sans `return`.

```lua
local note = db.query_one("SELECT * FROM notes WHERE id = ?", id) or http.fail(404, "note introuvable")
```

Techniquement, c'est une erreur Lua (`error`) contenant une table spéciale, que le routeur reconnaît (`http.is_error`).

### http.is_error

Vrai si une erreur vient de `http.fail`. Utile pour qui rattrape des erreurs avec `pcall` et veut laisser passer celles-là.

### typed

Raccourci commun à `http.text` et `http.json` : réponse avec un `Content-Type` imposé et d'éventuels en-têtes en plus.

## check (optionnel)

Chargé seulement par une route qui l'utilise.

Vérifier une valeur venant du client. Chaque fonction renvoie la valeur si elle est valide, sinon interrompt la route avec une 400 et un message lisible, qui commence par le nom donné.

```lua
local text = check.text(req.form.message, "message", 1, 2000)
local id = check.integer(req.params.id, "id", 1)
```

### check.text

Texte de `min` à `max` caractères (par défaut 1 et illimité). Absent ou vide : 400 « nom obligatoire », sauf si `min` vaut 0 (renvoie alors `""`). Refuse aussi l'UTF-8 invalide. Les longueurs se comptent en caractères : « é » compte pour 1, alors que `#texte` compterait 2 octets.

### check.integer

Nombre entier, entre `min` et `max` s'ils sont donnés. Renvoie un vrai entier Lua (`"12"` -> `12`) ; `"3.5"`, `"abc"` ou une valeur absente donnent une 400.

### check.match

Valeur qui correspond au motif Lua `pattern`, sinon 400 avec `message` (ou « nom invalide »). Penser à ancrer le motif avec `^` et `$`, sinon une partie seulement de la valeur suffit :

```lua
check.match(req.form.username, "username", "^[%w_%-]+$", "lettres, chiffres, _ et - seulement")
```

## db (optionnel)

Chargé seulement si une route ou `init()` l'utilise ; demande le module LuaRocks `lsqlite3`. Un site sans base n'a besoin ni de l'un ni de l'autre.

Base SQLite. Une connexion par requête HTTP : ouverte au premier appel, refermée par le routeur à la fin de la route. Toutes les requêtes sont préparées : les valeurs sont passées à part (`?`), jamais collées dans le SQL, ce qui rend l'injection SQL impossible.

```lua
db.query("SELECT * FROM messages WHERE nom = ?", nom)
```

Réglages lus dans `config.lua` : `db_path`, `schema_path`, `migrations_dir`, `db_busy_timeout`. Une erreur SQL (table inconnue, faute de syntaxe) donne une 500, avec le message de SQLite et la requête dans le journal.

### db.query

Toutes les lignes du résultat, sous forme de liste de tables `{ colonne = valeur }` : liste vide si aucune ligne. Renvoyée telle quelle par une route, elle devient un tableau JSON.

### db.query_one

Première ligne du résultat, ou nil. Pratique avec `or http.fail(404, ...)`.

### db.exec

Pour INSERT, UPDATE, DELETE... Renvoie le nombre de lignes touchées et l'id de la dernière ligne insérée. Toute erreur, contrainte violée comprise, donne une 500 : utiliser `db.try_exec` quand une contrainte peut être violée normalement.

```lua
local _, id = db.exec("INSERT INTO notes(texte) VALUES (?)", texte)
```

### db.try_exec

Comme `db.exec`, mais une contrainte violée (UNIQUE, NOT NULL, CHECK, clé étrangère) renvoie `nil, message` au lieu d'une erreur. C'est plus sûr que de vérifier avant d'insérer : deux requêtes simultanées pourraient passer la vérification toutes les deux.

```lua
local ok, user_id = db.try_exec("INSERT INTO users(username, password_hash) VALUES (?, ?)", nom, hash)
if not ok then http.fail(409, "nom d'utilisateur déjà pris") end
```

### db.transaction

Exécute `fn` en tout ou rien : si `fn` lève une erreur (`http.fail` compris), tout ce qu'elle a écrit est annulé, puis l'erreur continue son chemin. Sinon, renvoie ce que renvoie `fn`. `BEGIN IMMEDIATE` réserve l'écriture dès le début : deux transactions ne peuvent pas se bloquer mutuellement.

```lua
db.transaction(function()
    db.exec("UPDATE comptes SET solde = solde - ? WHERE id = ?", montant, de)
    db.exec("UPDATE comptes SET solde = solde + ? WHERE id = ?", montant, vers)
end)
```

### db.open

Ouvre une nouvelle connexion à `db_path`, avec le délai d'attente `db_busy_timeout` (si un autre processus écrit) et les clés étrangères activées. Les routes n'en ont pas besoin : `db.query` et les autres ouvrent la connexion de la requête toutes seules.

### db.close

Referme la connexion de la requête. Le routeur l'appelle après chaque route ; à appeler soi-même seulement hors du routeur (dans `init()`, par exemple).

### db.init

À appeler une fois au démarrage, dans `init()` de `app.lua`. Crée la base si elle n'existe pas, applique les tables du framework (comptes et sessions si `auth = true`), puis `schema_path` (des `CREATE TABLE IF NOT EXISTS`, rejoués sans effet à chaque démarrage), puis les migrations (`migrate`). Une erreur arrête le démarrage du serveur.

### read_file

Contenu d'un fichier (schéma ou migration).

### conn

Connexion de la requête en cours, ouverte au premier appel.

### prepare

Prépare une requête et lie ses paramètres. En cas d'erreur, le message indique la ligne de la route qui a appelé `db.query` ou `db.exec` (niveau 4 de `error` : `prepare`, `fetch` ou `write`, la fonction publique, puis la route), pas une ligne de `db.lua`. C'est pourquoi les fonctions publiques ne font pas `return fetch(...)` : un appel terminal retirerait leur niveau de la pile.

### fetch

Lignes du résultat d'une requête, `limit` au plus. Partagée par `db.query` (sans limite) et `db.query_one` (une ligne).

### write

Exécute une écriture et renvoie le nombre de lignes touchées et l'id inséré. Une contrainte violée renvoie `nil, message` si `tolerant` (`db.try_exec`), sinon c'est une erreur comme une autre (`db.exec`).

### exec_script

Exécute un fichier SQL entier (schéma ou migration). En cas d'erreur, annule la transaction en cours s'il y en a une, ferme la connexion et lève une erreur qui nomme le fichier : le serveur ne démarre pas.

### file_exists

Vrai si le fichier existe (prochaine migration à appliquer ?).

### migrate

Applique les migrations `001.sql`, `002.sql`... de `migrations_dir` qui ne l'ont pas encore été. Le numéro de la dernière appliquée est gardé dans la base (`PRAGMA user_version`). Chaque fichier est appliqué dans une transaction, avec la mise à jour du numéro : une migration qui échoue n'est pas appliquée à moitié. Sert aux modifications que `IF NOT EXISTS` ne sait pas faire, comme `ALTER TABLE`.

## auth (optionnel)

Chargé seulement par une route qui l'utilise (ou par `req:user()`) ; demande `auth = true` dans `config.lua`, le module LuaRocks `argon2`, et `db`.

Comptes et sessions : hachage des mots de passe (Argon2id), cookie de session, limitation des essais par IP. Demande `auth = true` dans `config.lua`, qui crée aussi ses tables (`framework/lib/schema/auth.sql`) au démarrage ; sans ce réglage, charger le module est une erreur.

Les routes utilisent surtout `req:user()` et `req:require_user()`. Les fonctions ci-dessous servent à écrire les routes d'inscription, de connexion et de déconnexion : voir le guide [Comptes](#guide-comptes).

### auth.hash_password

Hache un mot de passe avec Argon2id et un sel aléatoire. Renvoie une chaîne à stocker telle quelle en base : elle contient l'algorithme, ses paramètres, le sel et le hachage. Volontairement lent et gourmand en mémoire (19 Mo), pour qu'essayer des milliards de mots de passe sur une base volée coûte très cher.

### auth.verify_password

Vrai si `password` correspond au hachage stocké (`hash`), faux sinon.

### auth.dummy_verify

Calcule un hachage pour rien. À appeler quand le compte n'existe pas : la réponse prend alors autant de temps que pour un mauvais mot de passe, et on ne peut pas deviner quels comptes existent en chronométrant.

### auth.create_session

Crée une session pour `user_id` (jeton aléatoire de 64 caractères, valable `session_duration` secondes) et renvoie l'en-tête `Set-Cookie` à envoyer. Supprime au passage les sessions expirées.

```lua
return { username = nom }, { ["Set-Cookie"] = auth.create_session(user_id) }
```

### auth.session_cookie

Texte de l'en-tête `Set-Cookie` pour un jeton. `HttpOnly` : invisible pour le JavaScript de la page (un script injecté ne peut pas le voler) ; `SameSite=Lax` : pas envoyé avec un POST venant d'un autre site ; `Secure` (si `cookie_secure`) : seulement en HTTPS.

### auth.current_user

Utilisateur de la session de `req`, `{ id, username }`, ou nil (pas de cookie, jeton mal formé, session expirée). Les routes passent plutôt par `req:user()`, qui garde le résultat pour la requête.

### auth.destroy_session

Déconnexion : supprime la session de `req` en base et renvoie un `Set-Cookie` qui efface le cookie.

### auth.too_many_failures

Vrai si l'adresse `ip` a dépassé `login_max_failures` échecs de connexion pendant les `login_failure_window` dernières secondes. À tester avant de vérifier le mot de passe, avec `util.client_ip(req)`.

### auth.record_failure

Enregistre un échec de connexion pour `ip`.

### auth.too_many_registrations

Vrai si l'adresse `ip` a créé `register_max_per_ip` comptes pendant les `register_window` dernières secondes.

### auth.record_registration

Enregistre une création de compte pour `ip`.

### session_token

Jeton de session lu dans le cookie de `req`, seulement s'il a la bonne forme (64 caractères hexadécimaux) : un cookie fantaisiste ne va même pas jusqu'à la base.

### too_many

Compte les événements récents d'une IP dans une table de limitation (`login_failures`, `registrations`). Le nom de table est collé dans le SQL : il vient toujours du code, jamais d'un visiteur.

### record

Enregistre un événement pour une IP et supprime ceux qui sont trop vieux pour compter.

## upload (optionnel)

Chargé seulement quand une requête envoie autre chose qu'un formulaire simple (multipart, fichier brut), ou par une route qui l'utilise. Aucune dépendance.

Fichiers envoyés par les visiteurs : lecture du corps (formulaire multipart ou corps brut), vérification du vrai type, rangement sous `upload_dir`.

Un corps jusqu'à `max_request` arrive en mémoire ; au-delà (jusqu'à `max_upload`), le C l'écrit dans un fichier temporaire, et seulement vers une route qui le déclare (`router.accept_upload`). Dans les deux cas, la route voit les mêmes objets fichier.

```lua
function photos.create(req)
    req:require_user()
    local file = req.files.photo or http.fail(400, "aucune photo")
    local name = upload.store(file, "photos", upload.IMAGES)      -- 415 si ce n'est pas une image
    return { url = "/api/photos/" .. name }
end

function photos.get(req)
    local path = upload.path("photos", req.params.name) or http.fail(404, "introuvable")
    return http.file(path)
end
```

### Objets fichier

Ce que contiennent `req.files.nom` et `req.file` :

- `file.filename`, `file.type` : nom et type **annoncés** par le client ; jamais fiables (un `.exe` peut s'appeler `chat.png`) ;
- `file.size` : taille en octets ;
- `file:read(n)` : contenu, ou ses `n` premiers octets ;
- `file:save(chemin)` : copie vers un fichier.

Le fichier n'est pas recopié en mémoire : l'objet désigne une partie du corps reçu, lue à la demande.

### upload.IMAGES

Liste des types d'images acceptés par `upload.store` : PNG, JPEG, GIF et WebP. Pas de SVG : c'est du XML qui peut contenir du JavaScript, exécuté si quelqu'un ouvre l'image directement.

### upload.store

Range `file` dans `upload_dir/subdir` et renvoie son nouveau nom et son type. Dans l'ordre :

1. vérifie le **vrai** type d'après les premiers octets (`upload.sniff`) : 415 s'il n'est pas dans `allowed` ;
2. crée les dossiers manquants (`subdir` peut avoir plusieurs niveaux : `"associations/12"`) ;
3. donne au fichier un nom aléatoire avec l'extension de son vrai type (`3f9a….png`) : jamais le nom du client, qui pourrait contenir `../` ou écraser le fichier de quelqu'un d'autre.

`subdir` doit venir du code (un nom fixe, un id), pas d'un visiteur : un sous-dossier invalide est une erreur du programme (500).

### upload.path

Chemin du fichier `name` dans `upload_dir/subdir`, ou nil si l'un des deux n'est pas un nom sûr (`safe`, `safe_dir`). `name` vient souvent de l'URL : c'est cette vérification qui empêche `/api/photos/..%2F..%2Fdb%2Fdata.db` de sortir du dossier.

### upload.remove

Supprime le fichier `name` de `upload_dir/subdir` (sans erreur s'il n'existe pas). Par exemple, l'ancienne image quand l'utilisateur en envoie une nouvelle.

### upload.sniff

Vrai type d'un fichier d'après ses premiers octets (sa « signature »), et l'extension correspondante : `"image/png", ".png"`. nil si le format n'est pas reconnu.

### upload.parse

Appelée par le routeur (`parse_body`) pour un corps qui n'est pas un formulaire urlencoded : formulaire multipart -> `req.form` et `req.files` ; autre corps -> `req.file`. Renvoie la fonction qui referme le corps en fin de requête.

### File:read

Contenu du fichier, ou ses `n` premiers octets.

### File:save

Copie le fichier vers `path`, par morceaux. Écrit d'abord `path.part`, renommé à la fin : on ne trouve jamais un fichier à moitié écrit sous son vrai nom, même si le disque est plein ou le serveur arrêté pendant la copie.

### string_source

Corps reçu en mémoire, vu à travers les mêmes opérations qu'un corps reçu dans un fichier (`file_source`) : `size`, `sub(i, j)`, `find(texte, init)`, `close()`. Le reste du module ne fait pas la différence.

### file_source

Corps reçu dans un fichier. `find` le lit par morceaux de 64 Ko qui se chevauchent un peu : une frontière multipart à cheval sur deux morceaux est quand même trouvée.

### new_file

Crée un objet fichier qui désigne les octets `first` à `first + size - 1` du corps, sans les copier.

### param

Valeur d'un paramètre d'en-tête : `param('form-data; name="photo"; filename="a.png"', "filename")` -> `"a.png"`.

### parse_multipart

Découpe un corps `multipart/form-data`. Les parties sont séparées par `--frontière` ; chacune a ses en-têtes (dont `Content-Disposition`, qui donne le nom du champ et, pour un fichier, son nom), une ligne vide, puis son contenu. Les champs texte vont dans `form`, les fichiers dans `files`. Limites : 100 parties, 8 Ko d'en-têtes par partie, 64 Ko par champ texte.

### safe

Vrai pour un nom de fichier ou de dossier sans danger : lettres, chiffres, `_`, `-` et `.`, sans `..`, et ne commençant pas par un point (ni fichier caché, ni `.tmp`, où le C reçoit les corps en cours).

### safe_dir

Vrai pour un sous-dossier fait d'un ou plusieurs noms sûrs (`safe`) séparés par `/`, sur 8 niveaux au plus. `"a//b"`, `"/a"`, `"a/"` et `"a/../b"` sont refusés.

## config

Les réglages de l'application : `app/config.lua` renvoie une table, et ce module la complète avec les valeurs par défaut.

```lua
-- app/config.lua
return {
    port = 8080,
    auth = true,
}
```

```lua
-- dans une route
local config = require("lib.config")
config.db_path        -- "db/data.db" : valeur par défaut, config.lua ne la donne pas
```

### Fonctionnement

- **Clé absente** : elle prend sa valeur par défaut (indiquée pour chaque clé ci-dessous).
- **Clé inconnue** (faute de frappe) ou **mauvais type** : le serveur refuse de démarrer, avec un message qui nomme la clé. Une valeur hors des bornes d'une clé du C aussi. Conséquence : `config.lua` ne contient que les réglages du framework ; ceux propres à l'application vont dans ses propres modules (constantes d'une route, `app/util/...`).
- **Qui lit quoi** : les clés « serveur » sont lues par le C au démarrage (`framework/src/config.c`) et ne sont **pas** dans la table `config` (`config.port` vaut nil). Les autres sont lues par Lua. `upload_dir` est lue par les deux.
- **Prise en compte** : clés du C au redémarrage. Clés Lua dès la requête suivante, sauf avec `preload = true` (redémarrage), et sauf `schema_path` (appliqué au démarrage par `db.init`).
- **Valeur réelle** : `./server --get <clé> [dossier_app]` affiche la valeur utilisée, défaut compris, pour n'importe quelle clé du C.
- **Chemins** : relatifs au dossier de l'application (le serveur s'y place au démarrage) ; les dossiers parents doivent exister.
- **Tests** : `tests/config_test.lua` remplace certaines valeurs dans la copie de test, pour que `make test` vérifie toujours le même comportement.

### Connexions (lu par le C)

- `port` (8080, de 1 à 65535) : port d'écoute ; celui vers lequel pointe le reverse proxy.
- `bind_address` (`"127.0.0.1"`) : adresse d'écoute. `127.0.0.1` : joignable seulement depuis la machine (derrière un proxy) ; `"0.0.0.0"` : depuis le réseau.
- `backlog` (10) : connexions en attente d'être acceptées par le noyau.
- `max_clients` (100, de 1 à 100 000) : connexions traitées en même temps (un processus chacune) ; au-delà, 503 immédiat.
- `max_request` (65 536 octets, de 1 024 à 64 Mo) : taille maximale d'une requête gardée en mémoire, en-têtes et corps compris ; au-delà, 413 (sauf envoi de fichier accepté).
- `timeout` (5 s) : temps pour recevoir une requête entière ; au-delà, 408. Aussi le temps laissé à un client qui ne lit pas la réponse.
- `keepalive_timeout` (2 s) : attente de la requête suivante sur une connexion gardée ouverte.
- `keepalive_max` (100) : requêtes servies au plus sur une même connexion.

### Lua (lu par le C)

- `lua_timeout` (10 s) : durée maximale d'une route ; au-delà, 500. Ne coupe pas une fonction C en cours (requête SQLite, hachage Argon2).
- `preload` (false) : `true` en production. `app.lua`, les modules et `init()` sont chargés une seule fois, avant les `fork()` : une route passe d'environ 2,4 ms à 0,6 ms. Une modification du code Lua demande alors un redémarrage.

### Fichiers

- `webmedia` (`"public"`, lu par le C) : fichiers statiques, servis à tout le monde.
- `pages_dir` (`"pages"`) : pages HTML envoyées par une route (`http.page`), jamais servies par le C directement.
- `upload_dir` (`"uploads"`, lu par le C et par `upload`) : fichiers envoyés par les visiteurs ; le C y reçoit les gros corps dans `.tmp/`.
- `max_upload` (10 Mo, lu par le C ; 0 : aucun envoi au-delà de `max_request`) : taille maximale d'un corps reçu dans un fichier.
- `upload_min_rate` (16 Ko/s, lu par le C) : un envoi a `timeout + taille / upload_min_rate` secondes pour arriver. Un client lent mais régulier passe ; un client qui bloque la connexion est coupé (408).

### Base de données

- `db_path` (`"db/data.db"`) : fichier SQLite, créé au premier démarrage.
- `schema_path` (`"db/schema.sql"`) : tables de l'application, appliquées à chaque démarrage (`CREATE TABLE IF NOT EXISTS`).
- `migrations_dir` (`"db/migrations"`) : `001.sql`, `002.sql`... appliqués une fois chacun, dans l'ordre (voir `migrate`).
- `db_busy_timeout` (2 000 ms) : attente quand un autre processus écrit dans la base, avant d'abandonner.

### Comptes et sessions

- `auth` (false) : `true` pour utiliser `auth` (et `req:user()`) ; crée les tables des comptes et des sessions au démarrage.
- `session_duration` (7 jours, en secondes) : durée de vie d'une session.
- `cookie_secure` (true) : cookie de session envoyé seulement en HTTPS (et sur `http://localhost`). `false` seulement pour tester en HTTP depuis une autre machine.
- `login_max_failures` (10) et `login_failure_window` (15 min, en secondes) : échecs de connexion permis par IP sur cette durée (`auth.too_many_failures`).
- `register_max_per_ip` (5) et `register_window` (1 h, en secondes) : comptes créés par IP sur cette durée (`auth.too_many_registrations`).

### Exemple de production

Voir le guide [Mettre en production](#guide-mettre-en-production).

## json

Encodage JSON des réponses (le routeur s'en sert pour toute table renvoyée par une route).

### json.encode

Encode une valeur Lua en JSON. Une table dont les clés sont 1, 2... n devient un tableau, une autre un objet ; une table vide devient `[]` (utiliser `json.object` pour `{}`). Les clés d'un objet sont triées : la même table donne toujours le même texte. nil devient `null`. Erreur pour une clé non textuelle, une table trop profonde ou cyclique, un nombre infini ou NaN.

### json.object

Marque une table comme objet JSON : `json.object()` s'encode `{}` au lieu de `[]`.

```lua
return { tags = json.object() }      -- {"tags":{}}
```

### encode_string

Chaîne JSON entre guillemets : échappe `"`, `\` et les caractères de contrôle (`\n`, `\u0001`...). Les lettres accentuées (UTF-8) passent telles quelles.

### is_array

Vrai si la table a exactement les clés 1 à n (et n'a pas été marquée par `json.object`).

### encode_table

Encode une table en tableau ou en objet. `depth` compte les niveaux d'imbrication : au-delà de 32, la table est sans doute cyclique (elle se contient elle-même), et l'encodage s'arrête au lieu de boucler.

### encode

Encode une valeur de n'importe quel type, appelée récursivement par `encode_table`. Déclarée avant `encode_table` (`local encode`) parce que les deux s'appellent mutuellement.

## util

Petits outils utilisés par le reste du framework et par les routes.

### util.percent_decode

Décode les `%XX` d'une chaîne. `+` reste `+` : dans un chemin, ce n'est pas un espace. Le routeur s'en sert pour les paramètres de chemin (`/api/messages/:id`).

### util.url_decode

Décode une valeur de formulaire ou de query string : `+` devient un espace, puis `%XX` le caractère correspondant (`util.percent_decode`).

### util.parse_form

`"nom=a&message=b%20c"` -> `{ nom = "a", message = "b c" }`. Sert pour les formulaires urlencoded et les query strings. Une clé répétée garde sa dernière valeur.

### util.parse_cookies

`"a=1; session=abc"` (en-tête `Cookie`) -> `{ a = "1", session = "abc" }`.

### util.random_hex

`n` octets aléatoires lus dans `/dev/urandom` (le générateur du noyau, fait pour la sécurité), en hexadécimal : `2n` caractères. Jetons de session, sels, noms de fichiers. Ne pas utiliser `math.random`, prévisible.

### util.client_ip

Adresse du visiteur. Derrière un reverse proxy (Caddy, nginx), la connexion vient de `127.0.0.1` et la vraie adresse est la dernière entrée de `X-Forwarded-For`. Cet en-tête n'est lu que pour une connexion locale : un client qui se connecte directement pourrait l'inventer.
