#include<stdio.h>
#include<string.h>
#include<unistd.h>
#include<lua.h>
#include<lauxlib.h>

#include "config.h"
#include "lua_bridge.h"

struct config cfg = { 8080, "127.0.0.1", 100, 65536, 5, 10, "public", 2, 100, 10 };

// Lit l'entier key de la table au sommet de la pile. Absent : out est gardé.
static int config_int(lua_State *L, const char *key, int *out, int min, int max){
	int ok = 0;
	lua_getfield(L, -1, key);
	if (lua_isnil(L, -1)){
		ok = 1;
	} else if (lua_isinteger(L, -1)){
		lua_Integer v = lua_tointeger(L, -1);
		if (v >= min && v <= max){ *out = (int)v; ok = 1; }
	}
	if (!ok) fprintf(stderr, "config.lua : %s doit être un entier entre %d et %d\n", key, min, max);
	lua_pop(L, 1);
	return ok ? 0 : -1;
}

static int config_string(lua_State *L, const char *key, char *out, size_t size){
	int ok = 0;
	lua_getfield(L, -1, key);
	if (lua_isnil(L, -1)){
		ok = 1;
	} else if (lua_type(L, -1) == LUA_TSTRING){
		size_t len;
		const char *s = lua_tolstring(L, -1, &len);
		if (len > 0 && len < size){ memcpy(out, s, len + 1); ok = 1; }
	}
	if (!ok) fprintf(stderr, "config.lua : %s doit être une chaîne non vide de moins de %zu caractères\n", key, size);
	lua_pop(L, 1);
	return ok ? 0 : -1;
}

int load_config(void){
	if (access("config.lua", F_OK) != 0) return 0;

	lua_State *L = new_lua_state();
	if (luaL_dofile(L, "config.lua") != LUA_OK){
		fprintf(stderr, "config.lua : %s\n", lua_tostring(L, -1));
		lua_close(L);
		return -1;
	}
	if (!lua_istable(L, -1)){
		fprintf(stderr, "config.lua doit renvoyer une table : return { ... }\n");
		lua_close(L);
		return -1;
	}

	int err = 0;
	err |= config_int(L, "port", &cfg.port, 1, 65535);
	err |= config_string(L, "bind_address", cfg.bind_address, sizeof(cfg.bind_address));
	err |= config_int(L, "max_clients", &cfg.max_clients, 1, 100000);
	err |= config_int(L, "max_request", &cfg.max_request, 1024, 64 * 1024 * 1024);
	err |= config_int(L, "timeout", &cfg.timeout, 1, 3600);
	err |= config_int(L, "backlog", &cfg.backlog, 1, 65535);
	err |= config_string(L, "webmedia", cfg.webmedia, sizeof(cfg.webmedia));
	err |= config_int(L, "keepalive_timeout", &cfg.keepalive_timeout, 1, 3600);
	err |= config_int(L, "keepalive_max", &cfg.keepalive_max, 1, 100000);
	err |= config_int(L, "lua_timeout", &cfg.lua_timeout, 1, 3600);
	lua_close(L);
	return err ? -1 : 0;
}

int print_config(const char *key){
	if (strcmp(key, "port") == 0)              printf("%d\n", cfg.port);
	else if (strcmp(key, "bind_address") == 0) printf("%s\n", cfg.bind_address);
	else if (strcmp(key, "max_clients") == 0)  printf("%d\n", cfg.max_clients);
	else if (strcmp(key, "max_request") == 0)  printf("%d\n", cfg.max_request);
	else if (strcmp(key, "timeout") == 0)      printf("%d\n", cfg.timeout);
	else if (strcmp(key, "backlog") == 0)      printf("%d\n", cfg.backlog);
	else if (strcmp(key, "webmedia") == 0)     printf("%s\n", cfg.webmedia);
	else if (strcmp(key, "keepalive_timeout") == 0) printf("%d\n", cfg.keepalive_timeout);
	else if (strcmp(key, "keepalive_max") == 0)     printf("%d\n", cfg.keepalive_max);
	else if (strcmp(key, "lua_timeout") == 0)       printf("%d\n", cfg.lua_timeout);
	else {
		fprintf(stderr, "clé inconnue : %s\n", key);
		return -1;
	}
	return 0;
}
