#include<stdio.h>
#include<stdlib.h>
#include<string.h>
#include<strings.h>
#include<unistd.h>
#include<errno.h>
#include<ctype.h>
#include<sys/socket.h>
#include<sys/time.h>
#include<time.h>

#include "http.h"
#include "config.h"
#include "log.h"
#include "lua_bridge.h"
#include "static.h"

// En-têtes de sécurité envoyés avec toutes les réponses :
//   nosniff         : le navigateur respecte Content-Type (pas de script deviné dans un .txt)
//   X-Frame-Options : le site ne peut pas être affiché dans un cadre d'un autre site (clickjacking)
//   Referrer-Policy : l'adresse des pages n'est pas transmise aux autres sites
//   CSP             : scripts, styles, images... seulement depuis le site, pas de code en ligne
// Une route Lua peut remplacer l'un d'eux en le définissant dans ses en-têtes.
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

// Refuse les retours à la ligne, qui permettraient d'injecter de faux en-têtes
// (HTTP response splitting).
int append_header(char *out, size_t size, size_t *len, const char *name, const char *value){
	if (name[0] == '\0' || strpbrk(name, "\r\n:") != NULL || strpbrk(value, "\r\n") != NULL) return -1;
	int n = snprintf(out + *len, size - *len, "%s: %s\r\n", name, value);
	if (n < 0 || (size_t)n >= size - *len) return -1;
	*len += n;
	return 0;
}

// État de la connexion en cours : chaque processus enfant ne gère qu'une connexion.
// connection_block est ajouté à toutes les réponses ("Connection: keep-alive" ou "close").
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

// Content-Length est indispensable en keep-alive : c'est lui qui dit au client où
// s'arrête la réponse, puisque la fermeture de la connexion ne le dit plus.
void send_404(int client){
	journal.status = 404;
	const char *body = "<h1>404 btw.</h1>\n";
	char response[1536];
	int len = snprintf(response, sizeof(response),
		"HTTP/1.1 404 Not Found\r\n"
		"Content-Type: text/html\r\n"
		"Content-Length: %zu\r\n"
		"%s%s"
		"\r\n"
		"%s",
		strlen(body), security_block, connection_block, body
	);
	write_all(client, response, head_request ? len - (int)strlen(body) : len);
}

void send_error(int client, int status, const char *text){
	journal.status = status;
	char body[128];
	int body_len = snprintf(body, sizeof(body), "%d %s\n", status, text);
	char response[1536];
	int len = snprintf(response, sizeof(response),
		"HTTP/1.1 %d %s\r\n"
		"Content-Type: text/plain\r\n"
		"Content-Length: %d\r\n"
		"%s%s"
		"\r\n"
		"%s",
		status, text, body_len, security_block, connection_block, body
	);
	write_all(client, response, head_request ? len - body_len : len);
}

// Fichiers statiques : seules GET et HEAD ont un sens. Allow indique au client lesquelles.
static void send_405_static(int client){
	journal.status = 405;
	const char *body = "405 Method Not Allowed\n";
	char response[1536];
	int len = snprintf(response, sizeof(response),
		"HTTP/1.1 405 Method Not Allowed\r\n"
		"Allow: GET, HEAD\r\n"
		"Content-Type: text/plain\r\n"
		"Content-Length: %zu\r\n"
		"%s%s"
		"\r\n"
		"%s",
		strlen(body), security_block, connection_block, body
	);
	write_all(client, response, len);
}

// MSG_DONTWAIT : le parent ne doit jamais rester bloqué sur un client.
void send_busy(int client){
	const char *body = "503 serveur occupé, réessaie dans un instant\n";
	char response[1536];
	int len = snprintf(response, sizeof(response),
		"HTTP/1.1 503 Service Unavailable\r\n"
		"Content-Type: text/plain\r\n"
		"Content-Length: %zu\r\n"
		"Retry-After: 1\r\n"
		"Connection: close\r\n"
		"%s"
		"\r\n"
		"%s",
		strlen(body), security_block, body
	);
	send(client, response, len, MSG_DONTWAIT);
}

// Décode les %XX d'un chemin, sur place : "/mon%20fichier.txt" -> "/mon fichier.txt".
// Le résultat est toujours plus court que l'entrée, donc pas de dépassement possible.
// Contrairement aux formulaires, '+' reste un '+' : dans un chemin, c'est un caractère normal.
// -1 si un % n'est pas suivi de deux chiffres hexadécimaux, ou si le résultat contient un
// octet nul (%00) : stat() et open() s'arrêteraient au premier \0 et "/page.html%00.jpg"
// servirait page.html.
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

// Valeur de l'en-tête name (insensible à la casse) dans le bloc d'en-têtes, ou NULL.
// *len reçoit la longueur de la valeur (jusqu'à la fin de la ligne).
static const char *find_header(const char *headers, const char *name, size_t *len){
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

// Le mot token apparaît-il dans la valeur (ex. "keep-alive" dans "Keep-Alive, Upgrade") ?
static int has_token(const char *value, size_t len, const char *token){
	size_t token_len = strlen(token);
	for (size_t i = 0; i + token_len <= len; i++){
		if (strncasecmp(value + i, token, token_len) == 0) return 1;
	}
	return 0;
}

// Échéance de la requête en cours : en-têtes et corps doivent être arrivés avant.
// Un délai par read() ne suffit pas : un client qui envoie un octet toutes les quelques
// secondes ne serait jamais coupé et bloquerait un processus indéfiniment (slowloris).
static struct timespec deadline;

static void set_deadline(int seconds){
	clock_gettime(CLOCK_MONOTONIC, &deadline);
	deadline.tv_sec += seconds;
}

// read() limité au temps qui reste avant l'échéance. -2 : échéance dépassée.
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

// Traite une requête dont les en-têtes sont complets dans buf (jusqu'à headers_end).
// Lit le corps s'il manque, répond, et indique dans *consumed la taille de la requête :
// les octets suivants appartiennent déjà à la requête suivante (pipelining).
// last : dernière requête autorisée sur cette connexion (keepalive_max).
// -1 : la connexion doit être fermée sans attendre (erreur, client parti).
static int process_request(int client, const char *ip, char *buf, size_t *total, size_t max,
                           char *headers_end, size_t *consumed, int last){
	char method[8], target[256], version[16];
	if (sscanf(buf, "%7s %255s %15s", method, target, version) != 3 || strncmp(version, "HTTP/1.", 7) != 0){
		send_error(client, 400, "Bad Request");
		return -1;
	}
	snprintf(journal.method, sizeof(journal.method), "%s", method);
	// HEAD : même réponse que GET, sans le corps (le client n'en attend pas, et en
	// keep-alive un corps en trop serait pris pour le début de la réponse suivante)
	head_request = strcmp(method, "HEAD") == 0;

	// La cible doit être un chemin absolu : sinon "public" + "_old/x" donnerait
	// "public_old/x", un dossier voisin hors de webmedia
	if (target[0] != '/'){
		send_error(client, 400, "Bad Request");
		return -1;
	}

	// Isole le bloc d'en-têtes : de la fin de la ligne de requête jusqu'à la ligne vide
	*headers_end = '\0';
	char *eol = strstr(buf, "\r\n");
	const char *headers = eol ? eol + 2 : headers_end;
	char *body = headers_end + 4;
	size_t header_size = body - buf;
	size_t value_len;

	// Corps en morceaux (chunked) non géré : on refuse plutôt que de mal le lire
	if (find_header(headers, "Transfer-Encoding", &value_len) != NULL){
		send_error(client, 501, "Not Implemented");
		return -1;
	}

	size_t content_length = 0;
	const char *cl = find_header(headers, "Content-Length", &value_len);
	if (cl != NULL){
		char *end;
		content_length = strtoul(cl, &end, 10);
		if (end == cl){
			send_error(client, 400, "Bad Request");
			return -1;
		}
	}
	if (content_length > max - header_size){
		send_error(client, 413, "Payload Too Large");
		return -1;
	}

	// Le corps peut ne pas être arrivé en entier avec les en-têtes. On le lit même pour un
	// fichier statique : sinon il serait pris pour le début de la requête suivante.
	while (*total - header_size < content_length){
		ssize_t n = read_before_deadline(client, buf + *total, header_size + content_length - *total);
		if (n == -2){
			send_error(client, 408, "Request Timeout");
			return -1;
		}
		if (n <= 0) return -1;
		*total += n;
	}
	*consumed = header_size + content_length;

	// HTTP/1.1 : connexion gardée sauf « Connection: close ». HTTP/1.0 : fermée sauf
	// « Connection: keep-alive ».
	const char *conn = find_header(headers, "Connection", &value_len);
	int wanted = strcmp(version, "HTTP/1.1") == 0
		? !(conn != NULL && has_token(conn, value_len, "close"))
		: (conn != NULL && has_token(conn, value_len, "keep-alive"));
	set_keep_alive(wanted && !last);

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

	if (strstr(path, "..") != NULL){
		send_404(client);
		return 0;
	}

	if (strncmp(path, "/api/", 5) == 0){
		handle_lua(client, ip, head_request ? "GET" : method, path, query, headers, body, content_length);
		return 0;
	}

	if (!head_request && strcmp(method, "GET") != 0){
		send_405_static(client);
		return 0;
	}

	// Fichiers statiques : on décode les %XX, puis on revérifie les « .. » sur le chemin
	// décodé, sinon /%2e%2e/ passerait le contrôle du dessus avant de devenir /../
	// (les routes /api/ ne sont pas décodées ici : le routeur Lua décode ses paramètres)
	if (url_decode(path) < 0){
		set_keep_alive(0);
		send_error(client, 400, "Bad Request");
		return -1;
	}
	if (strstr(path, "..") != NULL){
		send_404(client);
		return 0;
	}
	serve_static(client, path);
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

		// Échéance : la première requête (ou une requête dont le début est déjà là) a
		// cfg.timeout secondes pour arriver en entier ; entre deux requêtes, la suivante doit
		// commencer avant keepalive_timeout, puis a cfg.timeout pour arriver en entier.
		int waiting_next = served > 0 && total == 0;
		set_deadline(waiting_next ? cfg.keepalive_timeout : cfg.timeout);

		// En-têtes complets (ligne vide), qui peuvent arriver en plusieurs morceaux
		char *headers_end;
		while ((headers_end = strstr(buf, "\r\n\r\n")) == NULL){
			if (total >= max){
				send_error(client, 413, "Payload Too Large");
				log_request(ip, "", "", 413, 0);
				return;
			}
			ssize_t n = read_before_deadline(client, buf + total, max - total);
			if (n == -2 && total > 0){
				// Requête commencée mais pas terminée à temps
				send_error(client, 408, "Request Timeout");
				log_request(ip, "", "", 408, 0);
				return;
			}
			if (n <= 0){
				// Client parti, ou rien reçu à temps. Entre deux requêtes, c'est la fin
				// normale d'une connexion keep-alive : rien à journaliser.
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

		// Durée journalisée : du moment où les en-têtes sont complets à la fin de la réponse
		struct timespec debut, fin;
		clock_gettime(CLOCK_MONOTONIC, &debut);
		size_t consumed = 0;
		int result = process_request(client, ip, buf, &total, max, headers_end, &consumed,
		                             served + 1 >= cfg.keepalive_max);
		clock_gettime(CLOCK_MONOTONIC, &fin);
		log_request(ip, journal.method, journal.path, journal.status,
		            (fin.tv_sec - debut.tv_sec) * 1e3 + (fin.tv_nsec - debut.tv_nsec) / 1e6);

		if (result < 0 || !keep_alive) return;

		// Les octets après cette requête sont le début de la suivante : on les ramène devant
		memmove(buf, buf + consumed, total - consumed);
		total -= consumed;
		buf[total] = '\0';
	}
}
