#include<stdio.h>
#include<stdlib.h>
#include<sys/socket.h>
#include<unistd.h>
#include<limits.h>
#include<libgen.h>
#include<netinet/in.h>
#include<string.h>
#include<sys/stat.h>
#include<fcntl.h>
#include<signal.h>
#include<errno.h>
#include<sys/wait.h>
#include<time.h>
#include<sys/time.h>
#include<strings.h>
#include<ctype.h>
#include<arpa/inet.h>
#include<lua.h>
#include<lauxlib.h>
#include<lualib.h>

#define DEFAULT_APP "app"   // dossier de l'application si aucun n'est donné : ./server [dossier]

// Réglages du serveur, lus au démarrage dans config.lua (dossier de l'application).
// Les valeurs ci-dessous servent quand une clé est absente.
static struct {
	int port;
	char bind_address[64];
	int max_clients;      // processus enfants simultanés, au-delà on répond 503
	int max_request;      // en-têtes + corps en octets, au-delà on refuse
	int timeout;          // secondes sans activité avant d'abandonner un client
	int backlog;          // connexions en attente d'accept()
	char webmedia[256];   // dossier des fichiers statiques, relatif au dossier de l'application
} cfg = { 8080, "127.0.0.1", 100, 65536, 5, 10, "www" };

// package.path des états Lua : d'abord le framework (framework/lib/ à côté du binaire),
// puis l'application (dossier courant), puis les chemins par défaut de Lua
static char lua_path[PATH_MAX * 2];

lua_State *new_lua_state(void){
	lua_State *L = luaL_newstate();
	luaL_openlibs(L);
	lua_getglobal(L, "package");
	lua_getfield(L, -1, "path");
	lua_pushfstring(L, "%s;%s", lua_path, lua_tostring(L, -1));
	lua_setfield(L, -3, "path");
	lua_pop(L, 2);
	return L;
}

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

// Charge config.lua s'il existe. -1 : le serveur ne doit pas démarrer.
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
	lua_close(L);
	return err ? -1 : 0;
}

// ./server --get KEY [dossier] : affiche la valeur utilisée (pour make free, les tests...)
int print_config(const char *key){
	if (strcmp(key, "port") == 0)              printf("%d\n", cfg.port);
	else if (strcmp(key, "bind_address") == 0) printf("%s\n", cfg.bind_address);
	else if (strcmp(key, "max_clients") == 0)  printf("%d\n", cfg.max_clients);
	else if (strcmp(key, "max_request") == 0)  printf("%d\n", cfg.max_request);
	else if (strcmp(key, "timeout") == 0)      printf("%d\n", cfg.timeout);
	else if (strcmp(key, "backlog") == 0)      printf("%d\n", cfg.backlog);
	else if (strcmp(key, "webmedia") == 0)     printf("%s\n", cfg.webmedia);
	else {
		fprintf(stderr, "clé inconnue : %s\n", key);
		return -1;
	}
	return 0;
}

char *content_type(char* filename){
	char *dot =strrchr(filename, '.');
	if (dot == NULL) return "text/plain";
	// strcasecmp : ".JPG" est reconnu comme ".jpg"
	if (strcasecmp(dot, ".html") == 0) return "text/html";
	if (strcasecmp(dot, ".css") == 0) return "text/css";
	if (strcasecmp(dot, ".js") == 0) return "text/javascript";
	if (strcasecmp(dot, ".json") == 0) return "application/json";
	if (strcasecmp(dot, ".txt") == 0) return "text/plain; charset=utf-8";
	if (strcasecmp(dot, ".png") == 0) return "image/png";
	if (strcasecmp(dot, ".jpg") == 0) return "image/jpeg";
	if (strcasecmp(dot, ".jpeg") == 0) return "image/jpeg";
	if (strcasecmp(dot, ".gif") == 0) return "image/gif";
	if (strcasecmp(dot, ".webp") == 0) return "image/webp";
	if (strcasecmp(dot, ".svg") == 0) return "image/svg+xml";
	if (strcasecmp(dot, ".ico") == 0) return "image/x-icon";
	if (strcasecmp(dot, ".woff2") == 0) return "font/woff2";
	return "text/plain";
}

// write() peut n'envoyer qu'une partie des données (client lent, timeout, signal) :
// on boucle jusqu'à tout envoyer. Renvoie -1 si la connexion est perdue.
int write_all(int fd, const void *data, size_t len){
	const char *p = data;
	while (len > 0){
		ssize_t n = write(fd, p, len);
		if (n < 0){
			if (errno == EINTR) continue;
			return -1;
		}
		p += n;
		len -= n;
	}
	return 0;
}

// En-têtes de sécurité envoyés avec toutes les réponses :
//   nosniff         : le navigateur respecte Content-Type (pas de script deviné dans un .txt)
//   X-Frame-Options : le site ne peut pas être affiché dans un cadre d'un autre site (clickjacking)
//   Referrer-Policy : l'adresse des pages n'est pas transmise aux autres sites
//   CSP             : scripts, styles, images... seulement depuis le site, pas de code en ligne
// Une route Lua peut remplacer l'un d'eux en le définissant dans ses en-têtes.
static const struct { const char *name, *value; } security_headers[] = {
	{ "X-Content-Type-Options", "nosniff" },
	{ "X-Frame-Options", "DENY" },
	{ "Referrer-Policy", "same-origin" },
	{ "Content-Security-Policy", "default-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'" },
};
#define SECURITY_COUNT (sizeof(security_headers) / sizeof(security_headers[0]))

// Les mêmes, sous forme de texte "Nom: valeur\r\n...", construit une fois au démarrage
static char security_block[1024];

void init_security_block(void){
	size_t len = 0;
	for (size_t i = 0; i < SECURITY_COUNT; i++){
		len += snprintf(security_block + len, sizeof(security_block) - len, "%s: %s\r\n",
		                security_headers[i].name, security_headers[i].value);
	}
}

// Ce que le processus enfant retient de sa requête, pour sa ligne de journal
static struct {
	char method[8];
	char path[256];   // sans la query string, qui peut contenir des données personnelles
	int status;       // 0 : aucune réponse envoyée (client parti, timeout...)
} journal;

// Une ligne par requête : date, IP, méthode, chemin, statut, durée. Les caractères de
// contrôle du chemin deviennent '?' : un chemin forgé ne doit pas pouvoir envoyer de
// séquences d'échappement au terminal qui affiche le journal.
void log_request(const char *ip, const char *method, const char *path, int status, double ms){
	char date[32];
	time_t now = time(NULL);
	strftime(date, sizeof(date), "%Y-%m-%d %H:%M:%S", localtime(&now));

	char safe[256];
	size_t i = 0;
	for (; path[i] != '\0' && i < sizeof(safe) - 1; i++){
		unsigned char c = path[i];
		safe[i] = (c < 0x20 || c == 0x7f) ? '?' : c;
	}
	safe[i] = '\0';

	char code[12] = "-";
	if (status > 0) snprintf(code, sizeof(code), "%d", status);

	printf("%s %s %s %s %s %.1fms\n", date, ip, method[0] ? method : "-", safe[0] ? safe : "-", code, ms);
}

void send_404(int client){
	journal.status = 404;
	char response[1536];
	int len = snprintf(response, sizeof(response),
		"HTTP/1.0 404 not found\r\n"
		"Content-Type: text/html\r\n"
		"%s"
		"\r\n"
		"<h1>404 btw.</h1>\n",
		security_block
	);
	write_all(client, response, len);
}

void send_error(int client, int status, const char *text){
	journal.status = status;
	char response[1536];
	int len = snprintf(response, sizeof(response),
		"HTTP/1.0 %d %s\r\n"
		"Content-Type: text/plain\r\n"
		"%s"
		"\r\n"
		"%d %s\n",
		status, text, security_block, status, text
	);
	write_all(client, response, len);
}

const char *status_text(int status){
	switch (status){
		case 200: return "OK";
		case 201: return "Created";
		case 204: return "No Content";
		case 301: return "Moved Permanently";
		case 302: return "Found";
		case 303: return "See Other";
		case 400: return "Bad Request";
		case 401: return "Unauthorized";
		case 403: return "Forbidden";
		case 404: return "Not Found";
		case 405: return "Method Not Allowed";
		case 413: return "Payload Too Large";
		case 429: return "Too Many Requests";
		default:  return status < 500 ? "Error" : "Internal Server Error";
	}
}

// Ajoute les en-têtes de la requête dans la table au sommet de la pile Lua.
// Les noms sont mis en minuscules (req.headers["cookie"]), un en-tête répété
// voit ses valeurs jointes par ", ".
void push_headers(lua_State *L, const char *headers){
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

// Ajoute "Nom: valeur\r\n" à out. Refuse les retours à la ligne, qui
// permettraient d'injecter de faux en-têtes (HTTP response splitting).
int append_header(char *out, size_t size, size_t *len, const char *name, const char *value){
	if (name[0] == '\0' || strpbrk(name, "\r\n:") != NULL || strpbrk(value, "\r\n") != NULL) return -1;
	int n = snprintf(out + *len, size - *len, "%s: %s\r\n", name, value);
	if (n < 0 || (size_t)n >= size - *len) return -1;
	*len += n;
	return 0;
}

// Une valeur peut être une chaîne ou une liste de chaînes (plusieurs Set-Cookie).
int build_headers(lua_State *L, int idx, int status, size_t body_len, char *out, size_t size, size_t *len){
	int n = snprintf(out, size, "HTTP/1.0 %d %s\r\n", status, status_text(status));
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

		if (strcasecmp(name, "Content-Length") == 0){
			// calculé par le serveur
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

	n = snprintf(out + *len, size - *len, "Content-Length: %zu\r\n\r\n", body_len);
	if (n < 0 || (size_t)n >= size - *len) return -1;
	*len += n;
	return 0;
}

// Appelle handle(req) dans app.lua, avec req = { method, path, query, headers, body, ip },
// puis envoie ce qu'elle renvoie : status, table d'en-têtes, corps
void handle_lua(int client, const char *ip, const char *method, const char *path,
                const char *query, const char *headers, const char *body, size_t body_len){
	lua_State *L = new_lua_state();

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

	if (write_all(client, header, hlen) == 0){
		write_all(client, resp, len);
	}

	lua_close(L);
}

// Appelle init() de app.lua au démarrage. -1 : le serveur ne doit pas démarrer.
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

void handle_client(int client, const char *ip){
	// Lit jusqu'à la fin des en-têtes (ligne vide), qui peut arriver en plusieurs morceaux
	static char *request = NULL;
	size_t max = (size_t)cfg.max_request;
	if (request == NULL && (request = malloc(max + 1)) == NULL) return;
	size_t total = 0;
	char *headers_end = NULL;

	while (headers_end == NULL){
		if (total >= max){
			send_error(client, 413, "Payload Too Large");
			return;
		}
		ssize_t n = read(client, request + total, max - total);
		if (n <= 0) return;   // client parti ou timeout
		total += n;
		request[total] = '\0';
		headers_end = strstr(request, "\r\n\r\n");
	}

	char method[8], path[256];
	if (sscanf(request, "%7s %255s", method, path) != 2) return;

	// Sépare la query string : "/page?x=1" -> path "/page", query "x=1"
	const char *query = "";
	char *question = strchr(path, '?');
	if (question != NULL){
		*question = '\0';
		query = question + 1;
	}
	snprintf(journal.method, sizeof(journal.method), "%s", method);
	snprintf(journal.path, sizeof(journal.path), "%s", path);

	if (strstr(path, "..") != NULL){
		send_404(client);
		return;
	}

	if (strncmp(path, "/api/", 5) == 0){
		// Isole le bloc d'en-têtes : de la fin de la ligne de requête jusqu'à la ligne vide
		*headers_end = '\0';
		char *eol = strstr(request, "\r\n");
		const char *headers = eol ? eol + 2 : headers_end;

		size_t content_length = 0;
		const char *line = headers;
		while (line != NULL && *line != '\0'){
			if (strncasecmp(line, "Content-Length:", 15) == 0){
				content_length = strtoul(line + 15, NULL, 10);
			}
			line = strstr(line, "\r\n");
			if (line) line += 2;
		}

		char *body = headers_end + 4;
		size_t header_size = body - request;
		if (content_length > max - header_size){
			send_error(client, 413, "Payload Too Large");
			return;
		}

		// Le corps peut ne pas être arrivé en entier avec les en-têtes
		while (total - header_size < content_length){
			ssize_t n = read(client, request + total, header_size + content_length - total);
			if (n <= 0) return;
			total += n;
		}

		handle_lua(client, ip, method, path, query, headers, body, content_length);
		return;
	}

	char filename[512];
	snprintf(
		filename,
		sizeof(filename),
		"%s%s",
		cfg.webmedia,
		strcmp(path, "/") == 0 ? "/index.html" : path
	);

	struct stat info;
	int file = -1;

	if (stat(filename, &info) <0 || !S_ISREG(info.st_mode) || (file = open(filename, O_RDONLY)) < 0){
		send_404(client);
		return;
	}

	char header[1536];
	int lenght = snprintf(header, sizeof(header),
		"HTTP/1.0 200 OK\r\n"
		"Content-Type: %s\r\n"
		"Content-Length: %ld\r\n"
		"%s"
		"\r\n",
		content_type(filename),(long)info.st_size, security_block
	);
	char buffer[4096];
	ssize_t count;

	journal.status = 200;
	if (write_all(client, header, lenght) == 0){
		while ((count = read(file, buffer, sizeof(buffer))) >0){
			if (write_all(client, buffer, count) < 0) break;
		}
	}
	close(file);
}

// Nombre de processus enfants en cours. Modifié par le gestionnaire de SIGCHLD :
// volatile pour que le compilateur relise toujours la vraie valeur.
static volatile sig_atomic_t active_children = 0;

// Appelé quand un enfant se termine : on le récupère (pas de zombie) et on le décompte.
// waitpid en boucle, car plusieurs fins d'enfants peuvent n'envoyer qu'un seul signal.
void on_child_exit(int sig){
	(void)sig;
	int saved_errno = errno;   // waitpid peut modifier errno, que le code interrompu utilise peut-être
	while (waitpid(-1, NULL, WNOHANG) > 0){
		active_children--;
	}
	errno = saved_errno;
}

// MSG_DONTWAIT : le parent ne doit jamais rester bloqué sur un client.
void send_busy(int client){
	char response[1536];
	int len = snprintf(response, sizeof(response),
		"HTTP/1.0 503 Service Unavailable\r\n"
		"Content-Type: text/plain\r\n"
		"Retry-After: 1\r\n"
		"%s"
		"\r\n"
		"503 serveur occupé, réessaie dans un instant\n",
		security_block
	);
	send(client, response, len, MSG_DONTWAIT);
}

int main(int argc, char **argv){
	// SA_RESTART : accept() reprend tout seul quand SIGCHLD l'interrompt
	// SA_NOCLDSTOP : pas de signal quand un enfant est seulement mis en pause
	struct sigaction sa;
	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = on_child_exit;
	sigemptyset(&sa.sa_mask);
	sa.sa_flags = SA_RESTART | SA_NOCLDSTOP;
	sigaction(SIGCHLD, &sa, NULL);

	// Pour modifier active_children sans que le gestionnaire s'exécute au milieu
	sigset_t chld;
	sigemptyset(&chld);
	sigaddset(&chld, SIGCHLD);
	// Écrire vers un client qui a fermé la connexion ne doit pas tuer le processus :
	// write() renvoie alors une erreur (EPIPE), gérée par write_all
	signal(SIGPIPE, SIG_IGN);

	// Journal ligne par ligne, même redirigé vers un fichier (sinon tamponné par blocs de 4 Ko)
	setvbuf(stdout, NULL, _IOLBF, 0);

	// Le framework Lua (framework/lib/) est à côté du binaire, quel que soit le dossier de lancement
	char exe[PATH_MAX];
	if (realpath("/proc/self/exe", exe) == NULL){
		perror("realpath /proc/self/exe");
		exit(1);
	}
	snprintf(lua_path, sizeof(lua_path), "%s/framework/?.lua;./?.lua", dirname(exe));

	// On se place dans le dossier de l'application : www/, db/ et app.lua y sont relatifs
	// ./server [--get KEY] [dossier]
	const char *get_key = NULL;
	int argi = 1;
	if (argc > 2 && strcmp(argv[1], "--get") == 0){
		get_key = argv[2];
		argi = 3;
	}
	const char *app_dir = argc > argi ? argv[argi] : DEFAULT_APP;
	if (chdir(app_dir) < 0){
		fprintf(stderr, "dossier d'application introuvable : %s\n", app_dir);
		exit(1);
	}

	init_security_block();

	if (load_config() < 0){
		fprintf(stderr, "configuration invalide, arrêt\n");
		exit(1);
	}
	if (get_key != NULL){
		exit(print_config(get_key) == 0 ? 0 : 1);
	}

	if (init_lua() < 0){
		fprintf(stderr, "échec de l'initialisation, arrêt\n");
		exit(1);
	}

	int server = socket(AF_INET, SOCK_STREAM, 0);
	if (server <0 ){
		perror("socket");
		exit(1);
	}

	struct sockaddr_in address;
	memset(&address, 0, sizeof(address));
	address.sin_family = AF_INET;
	address.sin_port = htons(cfg.port);
	if (inet_pton(AF_INET, cfg.bind_address, &address.sin_addr) != 1){
		fprintf(stderr, "adresse d'écoute invalide : %s\n", cfg.bind_address);
		exit(1);
	}

	int yes = 1;
	setsockopt(server, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

	if (bind(server, (struct sockaddr *)&address, sizeof(address)) <0){
		perror("bind");
		exit(1);
	}

	if(listen(server, cfg.backlog)<0){
		perror("listen");
		exit(1);
	}

	printf("listening on %s:%d\n", cfg.bind_address, cfg.port);
	while (1){

		struct sockaddr_in client_addr;
		socklen_t addr_len = sizeof(client_addr);
		int client = accept(server, (struct sockaddr *)&client_addr, &addr_len);
		if (client <0 ){
			perror("accept");
			continue;
		}

		char ip[INET_ADDRSTRLEN];
		inet_ntop(AF_INET, &client_addr.sin_addr, ip, sizeof(ip));

		if (active_children >= cfg.max_clients){
			send_busy(client);
			close(client);
			log_request(ip, "", "", 503, 0);
			continue;
		}

		fflush(stdout);   // sinon un reste de tampon serait écrit deux fois (parent et enfant)

		// SIGCHLD bloqué pendant fork + incrément : sinon un enfant très rapide pourrait
		// être décompté au milieu de active_children++ et le compteur serait faux
		sigprocmask(SIG_BLOCK, &chld, NULL);
		pid_t pid = fork();

		if (pid < 0){
			sigprocmask(SIG_UNBLOCK, &chld, NULL);
			perror("fork");
			close(client);
			continue;
		}

		if (pid > 0){
			active_children++;
			sigprocmask(SIG_UNBLOCK, &chld, NULL);
		}

		if (pid == 0){
			// L'enfant n'a pas d'enfants : il remet SIGCHLD par défaut et le débloque
			signal(SIGCHLD, SIG_DFL);
			sigprocmask(SIG_UNBLOCK, &chld, NULL);
			close(server);

			// Un client qui n'envoie rien (ou ne lit rien) pendant cfg.timeout secondes est abandonné
			struct timeval tv = { .tv_sec = cfg.timeout, .tv_usec = 0 };
			setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
			setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

			struct timespec debut, fin;
			clock_gettime(CLOCK_MONOTONIC, &debut);
			handle_client(client, ip);
			close(client);
			clock_gettime(CLOCK_MONOTONIC, &fin);
			log_request(ip, journal.method, journal.path, journal.status,
			            (fin.tv_sec - debut.tv_sec) * 1e3 + (fin.tv_nsec - debut.tv_nsec) / 1e6);
			exit(0);
		}

		close(client);
	}

	return 0;
}
