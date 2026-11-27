#ifndef LUA_BRIDGE_H
#define LUA_BRIDGE_H

#include<stddef.h>
#include<lua.h>

// Au démarrage : package.path et lignes des sources C (cserver.source_lines)
void lua_bridge_init(const char *framework_dir);

lua_State *new_lua_state(void);

// Appelle init() de app.lua au démarrage. -1 : le serveur ne doit pas démarrer.
int init_lua(void);

// handle(req) de app.lua ; req = { method, path, query, headers, body, ip }
void handle_lua(int client, const char *ip, const char *method, const char *path,
                const char *query, const char *headers, const char *body, size_t body_len);

#endif
