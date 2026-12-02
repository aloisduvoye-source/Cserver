#include<stdio.h>
#include<stdlib.h>
#include<string.h>
#include<strings.h>
#include<unistd.h>
#include<errno.h>
#include<ctype.h>
#include<limits.h>
#include<dirent.h>
#include<sys/stat.h>
#include<sys/socket.h>
#include<sys/time.h>
#include<time.h>

#include "http.h"
#include "config.h"
#include "log.h"
#include "lua_bridge.h"
#include "static.h"

// Envoyés avec toutes les réponses ; une route Lua peut en remplacer un. nosniff : Content-Type
// respecté ; X-Frame-Options : pas de clickjacking ; CSP : ressources du site seulement.
const struct header security_headers[SECURITY_COUNT] = {
	{ "X-Content-Type-Options", "nosniff" },
	{ "X-Frame-Options", "DENY" },
	{ "Referrer-Policy", "same-origin" },
	{ "Content-Security-Policy", "default-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'" },
};

char security_block[1024];

void init_security_block(void){
	size_t len = 0;
	for (size_t i = 0; i < SECURITY_COUNT; i++){
		len += snprintf(security_block + len, sizeof(security_block) - len, "%s: %s\r\n",
		                security_headers[i].name, security_headers[i].value);
	}
}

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

const char *status_text(int status){
	switch (status){
		case 200: return "OK";
		case 201: return "Created";
		case 204: return "No Content";
		case 301: return "Moved Permanently";
		case 302: return "Found";
		case 303: return "See Other";
		case 304: return "Not Modified";
		case 400: return "Bad Request";
		case 401: return "Unauthorized";
		case 403: return "Forbidden";
		case 404: return "Not Found";
		case 405: return "Method Not Allowed";
		case 408: return "Request Timeout";
		case 413: return "Payload Too Large";
		case 429: return "Too Many Requests";
		case 501: return "Not Implemented";
		case 503: return "Service Unavailable";
		default:  return status < 500 ? "Error" : "Internal Server Error";
	}
}

// Refuse les retours à la ligne : ils permettraient d'injecter de faux en-têtes
int append_header(char *out, size_t size, size_t *len, const char *name, const char *value){
	if (name[0] == '\0' || strpbrk(name, "\r\n:") != NULL || strpbrk(value, "\r\n") != NULL) return -1;
	int n = snprintf(out + *len, size - *len, "%s: %s\r\n", name, value);
	if (n < 0 || (size_t)n >= size - *len) return -1;
	*len += n;
	return 0;
}

// État de la connexion du processus enfant (un enfant = une connexion)
static int keep_alive = 0;
char connection_block[96] = "Connection: close\r\n";
int head_request = 0;

static void set_keep_alive(int on){
	keep_alive = on;
	if (on){
		snprintf(connection_block, sizeof(connection_block),
		         "Connection: keep-alive\r\nKeep-Alive: timeout=%d\r\n", cfg.keepalive_timeout);
	} else {
		snprintf(connection_block, sizeof(connection_block), "Connection: close\r\n");
	}
}

// Content-Length est indispensable en keep-alive : il dit au client où s'arrête la réponse
static int format_response(char *buf, size_t size, int status, const char *type, const char *extra, const char *body){
	int len = snprintf(buf, size, "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %zu\r\n%s%s%s\r\n%s",
	                   status, status_text(status), type, strlen(body), extra, security_block, connection_block, body);
	return len < (int)size ? len : (int)size - 1;
}

void send_response(int client, int status, const char *type, const char *extra, const char *body){
	journal.status = status;
	char buf[2048];
	int len = format_response(buf, sizeof(buf), status, type, extra, body);
	write_all(client, buf, head_request ? len - strlen(body) : (size_t)len);
}

void send_error(int client, int status){
	char body[64];
	snprintf(body, sizeof(body), "%d %s\n", status, status_text(status));
	send_response(client, status, "text/plain", "", body);
}

// Par le parent (connection_block y reste « close ») ; MSG_DONTWAIT : il ne doit jamais bloquer
void send_busy(int client){
	char buf[2048];
	int len = format_response(buf, sizeof(buf), 503, "text/plain", "Retry-After: 1\r\n",
	                          "503 serveur occupé, réessaie dans un instant\n");
	send(client, buf, len, MSG_DONTWAIT);
}

// Décode les %XX sur place ('+' reste '+' dans un chemin). -1 si % mal formé ou %00 :
// open() s'arrêterait au \0 et "/page.html%00.jpg" servirait page.html.
static int url_decode(char *s){
	char *out = s;
	for (const char *in = s; *in != '\0'; out++){
		if (*in != '%'){
			*out = *in++;
			continue;
		}
		if (!isxdigit((unsigned char)in[1]) || !isxdigit((unsigned char)in[2])) return -1;
		char hex[3] = { in[1], in[2], '\0' };
		*out = (char)strtol(hex, NULL, 16);
		if (*out == '\0') return -1;
		in += 3;
	}
	*out = '\0';
	return 0;
}

const char *find_header(const char *headers, const char *name, size_t *len){
	size_t name_len = strlen(name);
	const char *line = headers;
	while (line != NULL && *line != '\0'){
		const char *eol = strstr(line, "\r\n");
		if (strncasecmp(line, name, name_len) == 0 && line[name_len] == ':'){
			const char *value = line + name_len + 1;
			while (*value == ' ' || *value == '\t') value++;
			*len = eol ? (size_t)(eol - value) : strlen(value);
			return value;
		}
		line = eol ? eol + 2 : NULL;
	}
	return NULL;
}

static int has_token(const char *value, size_t len, const char *token){
	size_t token_len = strlen(token);
	for (size_t i = 0; i + token_len <= len; i++){
		if (strncasecmp(value + i, token, token_len) == 0) return 1;
	}
	return 0;
}

// Échéance de la requête entière : un délai par read() laisserait un client envoyer un octet
// de temps en temps et bloquer un processus indéfiniment (slowloris)
static struct timespec deadline;

static void set_deadline(int seconds){
	clock_gettime(CLOCK_MONOTONIC, &deadline);
	deadline.tv_sec += seconds;
}

// -2 : échéance dépassée
static ssize_t read_before_deadline(int client, char *dst, size_t len){
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	long ms = (deadline.tv_sec - now.tv_sec) * 1000 + (deadline.tv_nsec - now.tv_nsec) / 1000000;
	if (ms <= 0) return -2;
	struct timeval tv = { .tv_sec = ms / 1000, .tv_usec = (ms % 1000) * 1000 };
	setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	ssize_t n = read(client, dst, len);
	if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return -2;
	return n;
}

// Avant de fermer sans avoir lu le corps : le noyau répondrait au reste par un RST, qui peut
// effacer chez le client la réponse d'erreur pas encore lue. Jette ce qui arrive, 1 s au plus.
static void drain(int client){
	shutdown(client, SHUT_WR);
	set_deadline(1);
	char chunk[16384];
	while (read_before_deadline(client, chunk, sizeof(chunk)) > 0){}
}

// Corps trop gros pour le tampon : écrit au fur et à mesure dans upload_dir/.tmp (chemin dans
// path). 0, un status d'erreur (408, 500), ou -1 si le client est parti.
static int receive_to_file(int client, const char *already, size_t already_len, size_t length,
                           char *path, size_t path_size){
	snprintf(path, path_size, "%s/.tmp", cfg.upload_dir);
	mkdir(cfg.upload_dir, 0750);   // échoue sans conséquence s'ils existent déjà
	mkdir(path, 0750);
	snprintf(path, path_size, "%s/.tmp/upload-XXXXXX", cfg.upload_dir);
	int fd = mkstemp(path);   // nom unique, créé en exclusivité : pas de collision entre enfants
	if (fd < 0){
		perror("envoi de fichier : mkstemp");
		return 500;
	}

	int status = 0;
	if (write_all(fd, already, already_len) < 0) status = 500;
	size_t received = already_len;
	char chunk[65536];
	while (status == 0 && received < length){
		size_t want = length - received < sizeof(chunk) ? length - received : sizeof(chunk);
		ssize_t n = read_before_deadline(client, chunk, want);   // jamais au-delà du corps
		if (n == -2) status = 408;
		else if (n <= 0) status = -1;
		else if (write_all(fd, chunk, n) < 0) status = 500;
		else received += n;
	}
	if (status == 500) perror("envoi de fichier : écriture");
	close(fd);
	if (status != 0) unlink(path);
	return status;
}

void clean_upload_tmp(void){
	char dir[PATH_MAX];
	snprintf(dir, sizeof(dir), "%s/.tmp", cfg.upload_dir);
	DIR *d = opendir(dir);
	if (d == NULL) return;
	struct dirent *entry;
	while ((entry = readdir(d)) != NULL){
		if (strncmp(entry->d_name, "upload-", 7) != 0) continue;
		char file[PATH_MAX + 256];
		snprintf(file, sizeof(file), "%s/%s", dir, entry->d_name);
		unlink(file);
	}
	closedir(d);
}

static const char CONTINUE[] = "HTTP/1.1 100 Continue\r\n\r\n";

// Lit le corps, répond, et met dans *consumed la taille de la requête (la suite du tampon est
// déjà la requête suivante). -1 : fermer la connexion.
static int process_request(int client, const char *ip, char *buf, size_t *total, size_t max,
                           char *headers_end, size_t *consumed, int last){
	char method[8], target[256], version[16];
	if (sscanf(buf, "%7s %255s %15s", method, target, version) != 3 || strncmp(version, "HTTP/1.", 7) != 0){
		send_error(client, 400);
		return -1;
	}
	snprintf(journal.method, sizeof(journal.method), "%s", method);
	// HEAD : réponse de GET sans le corps (en keep-alive, un corps en trop décalerait la suivante)
	head_request = strcmp(method, "HEAD") == 0;

	// Sinon "public" + "_old/x" donnerait "public_old/x", un dossier voisin
	if (target[0] != '/'){
		send_error(client, 400);
		return -1;
	}

	*headers_end = '\0';
	char *eol = strstr(buf, "\r\n");
	const char *headers = eol ? eol + 2 : headers_end;
	char *body = headers_end + 4;
	size_t header_size = body - buf;
	size_t value_len;

	// chunked non géré : refusé plutôt que mal lu
	if (find_header(headers, "Transfer-Encoding", &value_len) != NULL){
		send_error(client, 501);
		return -1;
	}

	size_t content_length = 0;
	const char *cl = find_header(headers, "Content-Length", &value_len);
	if (cl != NULL){
		char *end;
		content_length = strtoul(cl, &end, 10);
		if (end == cl){
			send_error(client, 400);
			return -1;
		}
	}

	// Sépare la query string : "/page?x=1" -> path "/page", query "x=1"
	char path[256];
	snprintf(path, sizeof(path), "%s", target);
	const char *query = "";
	char *question = strchr(path, '?');
	if (question != NULL){
		*question = '\0';
		query = question + 1;
	}
	snprintf(journal.path, sizeof(journal.path), "%s", path);

	// Décodé pour chercher le fichier ; une route Lua reçoit le chemin brut (le routeur décode
	// les paramètres). % mal formé : connexion fermée, le corps n'a pas été lu
	char decoded[256];
	snprintf(decoded, sizeof(decoded), "%s", path);
	if (url_decode(decoded) < 0){
		set_keep_alive(0);
		send_error(client, 400);
		return -1;
	}
	// « .. » cherché après décodage, sinon /%2e%2e/ deviendrait /../
	int traversal = strstr(decoded, "..") != NULL;

	// Un fichier de webmedia est servi par le C ; tout autre chemin part vers Lua
	char filename[PATH_MAX], location[512];
	enum static_kind kind = traversal ? STATIC_NONE
		: resolve_static(path, decoded, query, filename, sizeof(filename), location, sizeof(location));

	// Expect: 100-continue : le client attend notre feu vert avant d'envoyer le corps
	// (curl le fait au-delà de 1 Mo, et attend 1 s sans réponse)
	const char *expect = find_header(headers, "Expect", &value_len);
	int wants_continue = expect != NULL && has_token(expect, value_len, "100-continue")
	                     && strcmp(version, "HTTP/1.1") == 0;
	size_t already = *total - header_size;   // octets du corps arrivés avec les en-têtes

	char body_file[PATH_MAX] = "";
	if (content_length > max - header_size){
		// Seulement vers une route Lua dont la garde (accept_upload) accepte, avant le corps
		if (kind != STATIC_NONE || traversal || content_length > (size_t)cfg.max_upload){
			send_error(client, 413);
			if (!wants_continue) drain(client);
			return -1;
		}
		if (lua_accept_upload(client, ip, method, path, query, headers, content_length) != 1){
			if (!wants_continue) drain(client);
			return -1;
		}
		if (wants_continue) write_all(client, CONTINUE, sizeof(CONTINUE) - 1);
		// Client lent mais honnête accepté, slowloris toujours coupé
		size_t transfer = content_length / cfg.upload_min_rate;
		set_deadline(cfg.timeout + (transfer > 86400 ? 86400 : (int)transfer));
		int status = receive_to_file(client, body, already, content_length, body_file, sizeof(body_file));
		if (status != 0){
			if (status > 0) send_error(client, status);
			return -1;
		}
		*consumed = *total;
	} else {
		if (wants_continue && already < content_length) write_all(client, CONTINUE, sizeof(CONTINUE) - 1);
		// Lu même pour un fichier statique, sinon il serait pris pour la requête suivante
		while (*total - header_size < content_length){
			ssize_t n = read_before_deadline(client, buf + *total, header_size + content_length - *total);
			if (n == -2){
				send_error(client, 408);
				return -1;
			}
			if (n <= 0) return -1;
			*total += n;
		}
		*consumed = header_size + content_length;
	}

	// Gardée par défaut en HTTP/1.1, fermée par défaut en HTTP/1.0
	const char *conn = find_header(headers, "Connection", &value_len);
	int wanted = strcmp(version, "HTTP/1.1") == 0
		? !(conn != NULL && has_token(conn, value_len, "close"))
		: (conn != NULL && has_token(conn, value_len, "keep-alive"));
	set_keep_alive(wanted && !last);

	if (traversal){
		send_error(client, 404);
		return 0;
	}

	if (kind == STATIC_NONE){
		if (body_file[0] != '\0'){
			handle_lua(client, ip, method, path, query, headers, "", 0, body_file);
			unlink(body_file);   // sans effet si la route l'a déjà déplacé
		} else {
			handle_lua(client, ip, head_request ? "GET" : method, path, query, headers, body, content_length, NULL);
		}
		return 0;
	}

	if (!head_request && strcmp(method, "GET") != 0){
		send_response(client, 405, "text/plain", "Allow: GET, HEAD\r\n", "405 Method Not Allowed\n");
		return 0;
	}
	if (kind == STATIC_REDIRECT){
		send_redirect(client, location);
	} else {
		serve_static(client, filename, headers);
	}
	return 0;
}

void handle_connection(int client, const char *ip){
	static char *buf = NULL;
	size_t max = (size_t)cfg.max_request;
	if (buf == NULL && (buf = malloc(max + 1)) == NULL) return;
	size_t total = 0;   // octets lus et pas encore traités
	buf[0] = '\0';

	for (int served = 0; served < cfg.keepalive_max; served++){
		memset(&journal, 0, sizeof(journal));
		set_keep_alive(0);
		head_request = 0;

		// Entre deux requêtes : keepalive_timeout pour commencer, puis timeout pour arriver en entier
		int waiting_next = served > 0 && total == 0;
		set_deadline(waiting_next ? cfg.keepalive_timeout : cfg.timeout);

		char *headers_end;
		while ((headers_end = strstr(buf, "\r\n\r\n")) == NULL){
			if (total >= max){
				send_error(client, 413);
				log_request(ip, "", "", 413, 0);
				return;
			}
			ssize_t n = read_before_deadline(client, buf + total, max - total);
			if (n == -2 && total > 0){
				send_error(client, 408);
				log_request(ip, "", "", 408, 0);
				return;
			}
			if (n <= 0){
				// Client parti ; entre deux requêtes, fin normale d'une connexion keep-alive
				if (!waiting_next) log_request(ip, "", "", 0, 0);
				return;
			}
			if (waiting_next){
				waiting_next = 0;
				set_deadline(cfg.timeout);
			}
			total += n;
			buf[total] = '\0';
		}

		struct timespec debut, fin;
		clock_gettime(CLOCK_MONOTONIC, &debut);
		size_t consumed = 0;
		int result = process_request(client, ip, buf, &total, max, headers_end, &consumed,
		                             served + 1 >= cfg.keepalive_max);
		clock_gettime(CLOCK_MONOTONIC, &fin);
		log_request(ip, journal.method, journal.path, journal.status,
		            (fin.tv_sec - debut.tv_sec) * 1e3 + (fin.tv_nsec - debut.tv_nsec) / 1e6);

		if (result < 0 || !keep_alive) return;

		// Début de la requête suivante (pipelining) ramené au début du tampon
		memmove(buf, buf + consumed, total - consumed);
		total -= consumed;
		buf[total] = '\0';
	}
}
