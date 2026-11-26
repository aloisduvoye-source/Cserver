#include<stdio.h>
#include<stdlib.h>
#include<string.h>
#include<strings.h>
#include<unistd.h>
#include<errno.h>
#include<ctype.h>
#include<sys/socket.h>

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
		case 413: return "Payload Too Large";
		case 429: return "Too Many Requests";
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

	// Fichiers statiques : on décode les %XX, puis on revérifie les « .. » sur le chemin
	// décodé, sinon /%2e%2e/ passerait le contrôle du dessus avant de devenir /../
	// (les routes /api/ ne sont pas décodées ici : le routeur Lua décode ses paramètres)
	if (url_decode(path) < 0){
		send_error(client, 400, "Bad Request");
		return;
	}
	if (strstr(path, "..") != NULL){
		send_404(client);
		return;
	}
	serve_static(client, path);
}
