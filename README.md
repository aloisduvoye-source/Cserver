# Cserver

Un petit serveur HTTP écrit en C qui sert les fichiers de `www/` et délègue les routes `/api/` à un script Lua (`app.lua`) adossé à SQLite.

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
gcc -Wall -o server server.c $(pkg-config --cflags --libs lua5.4)
./server   # depuis la racine du projet : http://localhost:8080
```
