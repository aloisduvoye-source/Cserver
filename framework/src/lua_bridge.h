#ifndef LUA_BRIDGE_H
#define LUA_BRIDGE_H

#include<stddef.h>
#include<lua.h>

// À appeler une fois au démarrage avec le dossier du framework (framework/ à côté du
// binaire) : règle package.path et compte les lignes des sources C pour Lua.
void lua_bridge_init(const char *framework_dir);

// Nouvel état Lua avec les bibliothèques standard, le bon package.path et la table
// globale cserver (cserver.source_lines : lignes des sources C du serveur)
lua_State *new_lua_state(void);

// Appelle init() de app.lua au démarrage. -1 : le serveur ne doit pas démarrer.
int init_lua(void);

// Appelle handle(req) dans app.lua, avec req = { method, path, query, headers, body, ip },
// puis envoie ce qu'elle renvoie : status, table d'en-têtes, corps
void handle_lua(int client, const char *ip, const char *method, const char *path,
                const char *query, const char *headers, const char *body, size_t body_len);

#endif
