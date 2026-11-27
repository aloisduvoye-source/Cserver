#include<stdio.h>
#include<string.h>
#include<unistd.h>
#include<limits.h>
#include<lua.h>
#include<lauxlib.h>

#include "config.h"
#include "lua_bridge.h"

struct config cfg = { 8080, "127.0.0.1", 100, 65536, 5, 10, "public", 2, 100, 10, 0,
                      10 * 1024 * 1024, 16 * 1024, "uploads" };

// Clés lues dans config.lua : entier borné, chaîne (size = taille du tampon) ou booléen
enum kind { INT, STR, BOOL };
static const struct option {
	const char *name;
	void *value;
	enum kind kind;
	size_t size;
	int min, max;
} options[] = {
	{ "port",              &cfg.port,              INT, 0, 1, 65535 },
	{ "bind_address",      cfg.bind_address,       STR, sizeof(cfg.bind_address), 0, 0 },
	{ "max_clients",       &cfg.max_clients,       INT, 0, 1, 100000 },
	{ "max_request",       &cfg.max_request,       INT, 0, 1024, 64 * 1024 * 1024 },
	{ "timeout",           &cfg.timeout,           INT, 0, 1, 3600 },
	{ "backlog",           &cfg.backlog,           INT, 0, 1, 65535 },
	{ "webmedia",          cfg.webmedia,           STR, sizeof(cfg.webmedia), 0, 0 },
	{ "keepalive_timeout", &cfg.keepalive_timeout, INT, 0, 1, 3600 },
	{ "keepalive_max",     &cfg.keepalive_max,     INT, 0, 1, 100000 },
	{ "lua_timeout",       &cfg.lua_timeout,       INT, 0, 1, 3600 },
	{ "preload",           &cfg.preload,           BOOL, 0, 0, 0 },
	{ "max_upload",        &cfg.max_upload,        INT, 0, 0, INT_MAX },
	{ "upload_min_rate",   &cfg.upload_min_rate,   INT, 0, 1, INT_MAX },
	{ "upload_dir",        cfg.upload_dir,         STR, sizeof(cfg.upload_dir), 0, 0 },
};
#define OPTION_COUNT (sizeof(options) / sizeof(options[0]))

// Lit l'option o dans la table au sommet de la pile. Absente : la valeur par défaut reste.
static int read_option(lua_State *L, const struct option *o){
	int ok = 0;
	lua_getfield(L, -1, o->name);
	if (lua_isnil(L, -1)){
		ok = 1;
	} else if (o->kind == INT && lua_isinteger(L, -1)){
		lua_Integer v = lua_tointeger(L, -1);
		if (v >= o->min && v <= o->max){ *(int *)o->value = (int)v; ok = 1; }
	} else if (o->kind == STR && lua_type(L, -1) == LUA_TSTRING){
		size_t len;
		const char *s = lua_tolstring(L, -1, &len);
		if (len > 0 && len < o->size){ memcpy(o->value, s, len + 1); ok = 1; }
	} else if (o->kind == BOOL && lua_isboolean(L, -1)){
		*(int *)o->value = lua_toboolean(L, -1);
		ok = 1;
	}
	if (!ok && o->kind == INT)  fprintf(stderr, "config.lua : %s doit être un entier entre %d et %d\n", o->name, o->min, o->max);
	if (!ok && o->kind == STR)  fprintf(stderr, "config.lua : %s doit être une chaîne de 1 à %zu caractères\n", o->name, o->size - 1);
	if (!ok && o->kind == BOOL) fprintf(stderr, "config.lua : %s doit valoir true ou false\n", o->name);
	lua_pop(L, 1);
	return ok ? 0 : -1;
}

int load_config(void){
	if (access("config.lua", F_OK) != 0) return 0;

	lua_State *L = new_lua_state();
	int err = luaL_dofile(L, "config.lua") != LUA_OK || !lua_istable(L, -1);
	if (err){
		fprintf(stderr, "config.lua doit renvoyer une table : %s\n", lua_isstring(L, -1) ? lua_tostring(L, -1) : "return { ... }");
	} else {
		for (size_t i = 0; i < OPTION_COUNT; i++) err |= read_option(L, &options[i]);
	}
	lua_close(L);
	return err ? -1 : 0;
}

int print_config(const char *key){
	for (size_t i = 0; i < OPTION_COUNT; i++){
		if (strcmp(key, options[i].name) != 0) continue;
		if (options[i].kind == STR) printf("%s\n", (char *)options[i].value);
		else if (options[i].kind == BOOL) printf("%s\n", *(int *)options[i].value ? "true" : "false");
		else printf("%d\n", *(int *)options[i].value);
		return 0;
	}
	fprintf(stderr, "clé inconnue : %s\n", key);
	return -1;
}
