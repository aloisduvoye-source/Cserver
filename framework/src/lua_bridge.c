#include<stdio.h>
#include<errno.h>
#include<string.h>
#include<strings.h>
#include<ctype.h>
#include<limits.h>
#include<dirent.h>
#include<time.h>
#include<sys/stat.h>
#include<lua.h>
#include<lauxlib.h>
#include<lualib.h>

#include "lua_bridge.h"
#include "http.h"
#include "log.h"
#include "config.h"
#include "static.h"

// framework/, puis l'application (dossier courant), puis les chemins par défaut de Lua
static char lua_path[PATH_MAX * 2];

// Lignes des .c et .h de framework/src (Lua ne sait pas lister un dossier)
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

// cserver.mkdir(path) : crée le dossier s'il n'existe pas (Lua seul ne sait pas le faire).
// true, ou nil et le message d'erreur.
static int lua_mkdir(lua_State *L){
	const char *path = luaL_checkstring(L, 1);
	if (mkdir(path, 0750) == 0 || errno == EEXIST){
		lua_pushboolean(L, 1);
		return 1;
	}
	lua_pushnil(L);
	lua_pushfstring(L, "%s : %s", path, strerror(errno));
	return 2;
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
	lua_pushcfunction(L, lua_mkdir);
	lua_setfield(L, -2, "mkdir");
	lua_setglobal(L, "cserver");
	return L;
}

// req.headers : noms en minuscules, valeurs d'un en-tête répété jointes par ", "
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

// Valeur de l'en-tête name (casse ignorée) dans la table d'en-têtes à idx, ou NULL
static const char *lua_header(lua_State *L, int idx, const char *name){
	const char *found = NULL;
	lua_pushnil(L);
	while (lua_next(L, idx) != 0){
		if (lua_type(L, -2) == LUA_TSTRING && strcasecmp(lua_tostring(L, -2), name) == 0
		    && lua_type(L, -1) == LUA_TSTRING){
			found = lua_tostring(L, -1);   // reste valide : la chaîne est encore dans la table
		}
		lua_pop(L, 1);
	}
	return found;
}

// Une valeur peut être une liste de chaînes (plusieurs Set-Cookie). extra : lignes ajoutées par
// le C ("Nom: valeur\r\n...") ; body_len < 0 : pas de Content-Length (304)
static int build_headers(lua_State *L, int idx, int status, long body_len, const char *extra,
                         char *out, size_t size, size_t *len){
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
		    || strcasecmp(name, "Keep-Alive") == 0 || strcasecmp(name, "X-Send-File") == 0){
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

	if (body_len >= 0) n = snprintf(out + *len, size - *len, "%s%sContent-Length: %ld\r\n\r\n", extra, connection_block, body_len);
	else n = snprintf(out + *len, size - *len, "%s%s\r\n", extra, connection_block);
	if (n < 0 || (size_t)n >= size - *len) return -1;
	*len += n;
	return 0;
}

static struct timespec lua_deadline;

// Toutes les 10 000 instructions : au-delà de lua_timeout, erreur (500). Reste actif, contre
// un pcall qui rattraperait l'erreur ; ne coupe pas une fonction C (SQLite, Argon2).
static void lua_time_hook(lua_State *L, lua_Debug *ar){
	(void)ar;
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	if (now.tv_sec > lua_deadline.tv_sec
	    || (now.tv_sec == lua_deadline.tv_sec && now.tv_nsec >= lua_deadline.tv_nsec)){
		luaL_error(L, "route interrompue : plus de %d s d'exécution (lua_timeout)", cfg.lua_timeout);
	}
}

// preload = true : état préparé par le parent avant les fork() (app.lua, modules, init()),
// hérité par chaque enfant. Sinon NULL : un état neuf par requête, code rechargé à chaque fois.
static lua_State *preloaded = NULL;

// Fin de requête : l'état préchargé est gardé (pile vidée), un état neuf est fermé
static void release(lua_State *L){
	if (L == preloaded) lua_settop(L, 0);
	else lua_close(L);
}

// État prêt pour un appel (app.lua chargé, lua_timeout armé), ou NULL après une 500
static lua_State *acquire(int client){
	lua_State *L = preloaded ? preloaded : new_lua_state();
	clock_gettime(CLOCK_MONOTONIC, &lua_deadline);
	lua_deadline.tv_sec += cfg.lua_timeout;
	lua_sethook(L, lua_time_hook, LUA_MASKCOUNT, 10000);

	if (!preloaded && luaL_dofile(L, "app.lua") != LUA_OK){
		fprintf(stderr, "app.lua: %s\n", lua_tostring(L, -1));
		send_error(client, 500);
		release(L);
		return NULL;
	}
	return L;
}

static void push_request(lua_State *L, const char *ip, const char *method, const char *path,
                         const char *query, const char *headers, const char *body, size_t body_len){
	lua_newtable(L);
	lua_pushstring(L, method);           lua_setfield(L, -2, "method");
	lua_pushstring(L, path);             lua_setfield(L, -2, "path");
	lua_pushstring(L, query);            lua_setfield(L, -2, "query");
	lua_pushstring(L, ip);               lua_setfield(L, -2, "ip");
	lua_pushlstring(L, body, body_len);  lua_setfield(L, -2, "body");
	push_headers(L, headers);            lua_setfield(L, -2, "headers");
}

// Réponse d'une route avec X-Send-File : le C envoie ce fichier (chemin relatif à
// l'application) par morceaux, comme un fichier statique : Last-Modified, 304, HEAD.
static void send_lua_file(lua_State *L, int client, int headers_idx, int status, const char *file,
                          const char *request_headers){
	struct stat info;
	if (stat(file, &info) < 0 || !S_ISREG(info.st_mode)){
		send_error(client, 404);
		return;
	}
	char extra[256], modified[64];
	http_date(modified, sizeof(modified), info.st_mtime);
	int not_modified = status == 200 && is_not_modified(request_headers, info.st_mtime);
	int n = snprintf(extra, sizeof(extra), "Last-Modified: %s\r\n", modified);
	if (lua_header(L, headers_idx, "Content-Type") == NULL){
		snprintf(extra + n, sizeof(extra) - n, "Content-Type: %s\r\n", content_type(file));
	}
	if (not_modified) status = 304;

	char header[8192];
	size_t hlen;
	if (build_headers(L, headers_idx, status, not_modified ? -1 : (long)info.st_size, extra,
	                  header, sizeof(header), &hlen) < 0){
		fprintf(stderr, "handle(): en-têtes invalides (nom vide, retour à la ligne ou trop longs)\n");
		send_error(client, 500);
		return;
	}
	journal.status = status;
	if (write_all(client, header, hlen) == 0 && !head_request && !not_modified){
		send_file_content(client, file);
	}
}

// Envoie les trois valeurs au sommet de la pile : status, en-têtes (table), corps (chaîne/nil)
static void send_lua_response(lua_State *L, int client, const char *request_headers){
	int top = lua_gettop(L);
	int status_idx = top - 2, headers_idx = top - 1, body_idx = top;

	if (!lua_isinteger(L, status_idx) || !lua_istable(L, headers_idx)
	    || !(lua_isstring(L, body_idx) || lua_isnil(L, body_idx))){
		fprintf(stderr, "handle() doit renvoyer status (entier), en-têtes (table), corps (chaîne)\n");
		send_error(client, 500);
		return;
	}

	int status = (int)lua_tointeger(L, status_idx);
	const char *file = lua_header(L, headers_idx, "X-Send-File");
	if (file != NULL){
		send_lua_file(L, client, headers_idx, status, file, request_headers);
		return;
	}

	journal.status = status;
	size_t len = 0;
	const char *resp = lua_isnil(L, body_idx) ? "" : lua_tolstring(L, body_idx, &len);

	char header[8192];
	size_t hlen;
	if (build_headers(L, headers_idx, status, (long)len, "", header, sizeof(header), &hlen) < 0){
		fprintf(stderr, "handle(): en-têtes invalides (nom vide, retour à la ligne ou trop longs)\n");
		send_error(client, 500);
		return;
	}

	if (write_all(client, header, hlen) == 0 && !head_request){
		write_all(client, resp, len);
	}
}

void handle_lua(int client, const char *ip, const char *method, const char *path,
                const char *query, const char *headers, const char *body, size_t body_len,
                const char *body_file){
	lua_State *L = acquire(client);
	if (L == NULL) return;

	lua_getglobal(L, "handle");
	push_request(L, ip, method, path, query, headers, body, body_len);
	if (body_file != NULL){
		lua_pushstring(L, body_file);
		lua_setfield(L, -2, "body_file");
	}

	if (lua_pcall(L, 1, 3, 0) != LUA_OK){
		fprintf(stderr, "handle(): %s\n", lua_tostring(L, -1));
		send_error(client, 500);
	} else {
		send_lua_response(L, client, headers);
	}
	release(L);
}

int lua_accept_upload(int client, const char *ip, const char *method, const char *path,
                      const char *query, const char *headers, size_t body_size){
	lua_State *L = acquire(client);
	if (L == NULL) return 0;

	int accepted = 0;
	lua_getglobal(L, "accept_upload");
	if (!lua_isfunction(L, -1)){
		// Application sans garde : aucun gros envoi accepté
		send_error(client, 413);
		release(L);
		return 0;
	}
	push_request(L, ip, method, path, query, headers, "", 0);
	lua_pushinteger(L, (lua_Integer)body_size);
	lua_setfield(L, -2, "body_size");

	if (lua_pcall(L, 1, 3, 0) != LUA_OK){
		fprintf(stderr, "accept_upload(): %s\n", lua_tostring(L, -1));
		send_error(client, 500);
	} else if (lua_isboolean(L, -3) && lua_toboolean(L, -3)){
		accepted = 1;   // true : la suite de la requête peut arriver
	} else {
		send_lua_response(L, client, headers);
	}
	release(L);
	return accepted;
}

int init_lua(void){
	lua_State *L = new_lua_state();

	if (luaL_dofile(L, "app.lua") != LUA_OK){
		fprintf(stderr, "app.lua: %s\n", lua_tostring(L, -1));
		lua_close(L);
		return -1;
	}

	lua_getglobal(L, "init");   // facultative
	if (lua_isfunction(L, -1) && lua_pcall(L, 0, 0, 0) != LUA_OK){
		fprintf(stderr, "init(): %s\n", lua_tostring(L, -1));
		lua_close(L);
		return -1;
	}

	if (!cfg.preload){
		lua_close(L);
		return 0;
	}
	// Aucune connexion SQLite ne doit passer le fork() : partagée entre processus, elle
	// corromprait la base. Chaque enfant ouvrira la sienne.
	if (luaL_dostring(L, "local db = package.loaded['lib.db'] if db then db.close() end") != LUA_OK){
		fprintf(stderr, "preload: %s\n", lua_tostring(L, -1));
		lua_close(L);
		return -1;
	}
	lua_settop(L, 0);
	preloaded = L;
	return 0;
}
