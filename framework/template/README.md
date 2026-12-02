# Nouveau projet

Site construit sur le framework Cserver : un serveur HTTP en C qui sert `app/public/` et délègue les routes `/api/` à Lua.

## Organisation

```
framework/       serveur C, framework Lua, modèle de projet (ne pas modifier ici, de préférence)
app/             le site
  app.lua        liste des modules de routes
  config.lua     réglages (port, adresse, limites, base, sessions...)
  routes/        une fonction par route ; exemple : routes/hello.lua
  public/        fichiers statiques, servis par le C à tout le monde
  pages/         (à créer) pages HTML envoyées par une route Lua (http.page), après vérification si besoin
  db/schema.sql  tables du site (comptes et sessions : fournis par le framework si auth = true
                 dans config.lua, puis req:user() et req:require_user() dans les routes)
tests/run.sh     tests de bout en bout
```

## Commandes

```sh
make          # compile le serveur
make run      # lance le site : http://localhost:8080
make test     # tests sur une copie du site, sur le port 18080
make free     # arrête le serveur qui occupe le port configuré
make new DIR=~/autreProjet   # crée un autre projet à partir de celui-ci
```

## Dépendances

```sh
sudo apt install build-essential liblua5.4-dev luarocks libsqlite3-dev libargon2-dev
sudo luarocks --lua-version 5.4 install lsqlite3
sudo luarocks --lua-version 5.4 install argon2
```
