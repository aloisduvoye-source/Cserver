#include<stdio.h>
#include<string.h>
#include<strings.h>
#include<ctype.h>
#include<limits.h>
#include<dirent.h>
#include<time.h>
#include<lua.h>
#include<lauxlib.h>
#include<lualib.h>

#include "lua_bridge.h"
#include "http.h"
#include "log.h"
#include "config.h"

// package.path des états Lua : d'abord le framework (framework/lib/), puis l'application
// (dossier courant), puis les chemins par défaut de Lua
static char lua_path[PATH_MAX * 2];

// Lignes des fichiers .c et .h de framework/src, comptées au démarrage (Lua ne sait pas
// lister un dossier, le C si : opendir/readdir)
static long source_lines = 0;

static long count_source_lines(const char *dir){
	DIR *d = opendir(dir);
	if (d == NULL) return 0;
	long lines = 0;
	struct dirent *entry;
	while ((entry = readdir(d)) != NULL){
		const char *dot = strrchr(entry->d_name, '.');
		if (dot == NULL || (strcmp(dot, ".c") != 0 && strcmp(dot, ".h") != 0)) continue;

		char file_path[PATH_MAX];
		int n = snprintf(file_path, sizeof(file_path), "%s/%s", dir, entry->d_name);
		if (n < 0 || (size_t)n >= sizeof(file_path)) continue;   // chemin trop long : ignoré
		FILE *f = fopen(file_path, "r");
		if (f == NULL) continue;
		int c;
		while ((c = fgetc(f)) != EOF){
			if (c == '\n') lines++;
		}
		fclose(f);
	}
	closedir(d);
	return lines;
}

void lua_bridge_init(const char *framework_dir){
	snprintf(lua_path, sizeof(lua_path), "%s/?.lua;./?.lua", framework_dir);
	char src[PATH_MAX];
	snprintf(src, sizeof(src), "%s/src", framework_dir);
	source_lines = count_source_lines(src);
}

lua_State *new_lua_state(void){
	lua_State *L = luaL_newstate();
	luaL_openlibs(L);
	lua_getglobal(L, "package");
	lua_getfield(L, -1, "path");
	lua_pushfstring(L, "%s;%s", lua_path, lua_tostring(L, -1));
	lua_setfield(L, -3, "path");
	lua_pop(L, 2);

	lua_newtable(L);
	lua_pushinteger(L, source_lines);
	lua_setfield(L, -2, "source_lines");
	lua_setglobal(L, "cserver");
	return L;
}

// Ajoute les en-têtes de la requête dans la table au sommet de la pile Lua.
// Les noms sont mis en minuscules (req.headers["cookie"]), un en-tête répété
// voit ses valeurs jointes par ", ".
static void push_headers(lua_State *L, const char *headers){
	lua_newtable(L);
	const char *line = headers;
	while (*line != '\0'){
		const char *eol = strstr(line, "\r\n");
		size_t line_len = eol ? (size_t)(eol - line) : strlen(line);
		const char *colon = memchr(line, ':', line_len);

		if (colon != NULL && colon > line && colon - line < 128){
			char name[128];
			size_t name_len = colon - line;
			for (size_t i = 0; i < name_len; i++) name[i] = tolower((unsigned char)line[i]);
			name[name_len] = '\0';

			const char *value = colon + 1;
			const char *end = line + line_len;
			while (value < end && (*value == ' ' || *value == '\t')) value++;

			lua_getfield(L, -1, name);
			if (lua_isstring(L, -1)){
				lua_pushstring(L, ", ");
				lua_pushlstring(L, value, end - value);
				lua_concat(L, 3);   // ancienne valeur .. ", " .. nouvelle
			} else {
				lua_pop(L, 1);
				lua_pushlstring(L, value, end - value);
			}
			lua_setfield(L, -2, name);
		}

		if (eol == NULL) break;
		line = eol + 2;
	}
}

// Construit la ligne de statut et les en-têtes à partir de la table Lua à l'index idx.
// Une valeur peut être une chaîne ou une liste de chaînes (plusieurs Set-Cookie).
static int build_headers(lua_State *L, int idx, int status, size_t body_len, char *out, size_t size, size_t *len){
	int n = snprintf(out, size, "HTTP/1.1 %d %s\r\n", status, status_text(status));
	if (n < 0 || (size_t)n >= size) return -1;
	*len = n;

	int overridden[SECURITY_COUNT] = { 0 };
	lua_pushnil(L);
	while (lua_next(L, idx) != 0){
		if (lua_type(L, -2) != LUA_TSTRING){ lua_pop(L, 2); return -1; }
		const char *name = lua_tostring(L, -2);
		for (size_t i = 0; i < SECURITY_COUNT; i++){
			if (strcasecmp(name, security_headers[i].name) == 0) overridden[i] = 1;
		}

		if (strcasecmp(name, "Content-Length") == 0 || strcasecmp(name, "Connection") == 0
		    || strcasecmp(name, "Keep-Alive") == 0){
			// gérés par le serveur
		} else if (lua_type(L, -1) == LUA_TSTRING || lua_type(L, -1) == LUA_TNUMBER){
			if (append_header(out, size, len, name, lua_tostring(L, -1)) < 0){ lua_pop(L, 2); return -1; }
		} else if (lua_type(L, -1) == LUA_TTABLE){
			lua_Integer count = luaL_len(L, -1);
			for (lua_Integer i = 1; i <= count; i++){
				lua_rawgeti(L, -1, i);
				const char *value = lua_tostring(L, -1);
				if (value == NULL || append_header(out, size, len, name, value) < 0){ lua_pop(L, 3); return -1; }
				lua_pop(L, 1);
			}
		} else {
			lua_pop(L, 2);
			return -1;
		}
		lua_pop(L, 1);
	}

	for (size_t i = 0; i < SECURITY_COUNT; i++){
		if (!overridden[i] && append_header(out, size, len, security_headers[i].name, security_headers[i].value) < 0) return -1;
	}

	n = snprintf(out + *len, size - *len, "%sContent-Length: %zu\r\n\r\n", connection_block, body_len);
	if (n < 0 || (size_t)n >= size - *len) return -1;
	*len += n;
	return 0;
}

// Échéance de la route en cours (cfg.lua_timeout secondes après son début)
static struct timespec lua_deadline;

// Appelé par Lua toutes les 10 000 instructions : au-delà de l'échéance, interrompt la
// route par une erreur, donc une réponse 500. Le hook reste actif : une route qui
// rattraperait l'erreur avec pcall serait de nouveau interrompue. Il ne peut pas couper
// une fonction C en cours (requête SQLite, Argon2), qui reste bornée par ailleurs.
static void lua_time_hook(lua_State *L, lua_Debug *ar){
	(void)ar;
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	if (now.tv_sec > lua_deadline.tv_sec
	    || (now.tv_sec == lua_deadline.tv_sec && now.tv_nsec >= lua_deadline.tv_nsec)){
		luaL_error(L, "route interrompue : plus de %d s d'exécution (lua_timeout)", cfg.lua_timeout);
	}
}

void handle_lua(int client, const char *ip, const char *method, const char *path,
                const char *query, const char *headers, const char *body, size_t body_len){
	lua_State *L = new_lua_state();
	clock_gettime(CLOCK_MONOTONIC, &lua_deadline);
	lua_deadline.tv_sec += cfg.lua_timeout;
	lua_sethook(L, lua_time_hook, LUA_MASKCOUNT, 10000);

	if (luaL_dofile(L, "app.lua") != LUA_OK){
		fprintf(stderr, "app.lua: %s\n", lua_tostring(L, -1));
		send_error(client, 500, "Internal Server Error");
		lua_close(L);
		return;
	}

	lua_getglobal(L, "handle");

	lua_newtable(L);
	lua_pushstring(L, method);           lua_setfield(L, -2, "method");
	lua_pushstring(L, path);             lua_setfield(L, -2, "path");
	lua_pushstring(L, query);            lua_setfield(L, -2, "query");
	lua_pushstring(L, ip);               lua_setfield(L, -2, "ip");
	lua_pushlstring(L, body, body_len);  lua_setfield(L, -2, "body");
	push_headers(L, headers);            lua_setfield(L, -2, "headers");

	if (lua_pcall(L, 1, 3, 0) != LUA_OK){
		fprintf(stderr, "handle(): %s\n", lua_tostring(L, -1));
		send_error(client, 500, "Internal Server Error");
		lua_close(L);
		return;
	}

	int top = lua_gettop(L);
	int status_idx = top - 2, headers_idx = top - 1, body_idx = top;

	if (!lua_isinteger(L, status_idx) || !lua_istable(L, headers_idx)
	    || !(lua_isstring(L, body_idx) || lua_isnil(L, body_idx))){
		fprintf(stderr, "handle() doit renvoyer status (entier), en-têtes (table), corps (chaîne)\n");
		send_error(client, 500, "Internal Server Error");
		lua_close(L);
		return;
	}

	int status = (int)lua_tointeger(L, status_idx);
	journal.status = status;
	size_t len = 0;
	const char *resp = lua_isnil(L, body_idx) ? "" : lua_tolstring(L, body_idx, &len);

	char header[8192];
	size_t hlen;
	if (build_headers(L, headers_idx, status, len, header, sizeof(header), &hlen) < 0){
		fprintf(stderr, "handle(): en-têtes invalides (nom vide, retour à la ligne ou trop longs)\n");
		send_error(client, 500, "Internal Server Error");
		lua_close(L);
		return;
	}

	if (write_all(client, header, hlen) == 0 && !head_request){
		write_all(client, resp, len);
	}

	lua_close(L);
}

int init_lua(void){
	lua_State *L = new_lua_state();

	if (luaL_dofile(L, "app.lua") != LUA_OK){
		fprintf(stderr, "app.lua: %s\n", lua_tostring(L, -1));
		lua_close(L);
		return -1;
	}

	lua_getglobal(L, "init");
	if (!lua_isfunction(L, -1)){
		lua_close(L);   // init() est facultative
		return 0;
	}

	if (lua_pcall(L, 0, 0, 0) != LUA_OK){
		fprintf(stderr, "init(): %s\n", lua_tostring(L, -1));
		lua_close(L);
		return -1;
	}

	lua_close(L);
	return 0;
}
