#ifndef LUA_BRIDGE_H
#define LUA_BRIDGE_H

#include<stddef.h>
#include<lua.h>

// Au démarrage : package.path et lignes des sources C (cserver.source_lines)
void lua_bridge_init(const char *framework_dir);

lua_State *new_lua_state(void);

// Appelle init() de app.lua au démarrage. -1 : le serveur ne doit pas démarrer.
int init_lua(void);

// handle(req) de app.lua ; req = { method, path, query, headers, body, ip, body_file }.
// body_file : chemin du corps reçu dans un fichier (gros envoi), sinon NULL et corps dans body.
void handle_lua(int client, const char *ip, const char *method, const char *path,
                const char *query, const char *headers, const char *body, size_t body_len,
                const char *body_file);

// Avant de recevoir un gros corps : accept_upload(req) de app.lua, avec les en-têtes seulement
// (req.body_size : taille annoncée). 1 : accepté ; 0 : refusé, réponse déjà envoyée.
int lua_accept_upload(int client, const char *ip, const char *method, const char *path,
                      const char *query, const char *headers, size_t body_size);

#endif
