#define _GNU_SOURCE   // strptime(), timegm()
#include<stdio.h>
#include<string.h>
#include<strings.h>
#include<unistd.h>
#include<fcntl.h>
#include<sys/stat.h>
#include<time.h>

#include "static.h"
#include "config.h"
#include "http.h"
#include "log.h"

static const char *mime_types[][2] = {
	{ ".html", "text/html" }, { ".css", "text/css" }, { ".js", "text/javascript" },
	{ ".json", "application/json" }, { ".txt", "text/plain; charset=utf-8" },
	{ ".png", "image/png" }, { ".jpg", "image/jpeg" }, { ".jpeg", "image/jpeg" },
	{ ".gif", "image/gif" }, { ".webp", "image/webp" }, { ".svg", "image/svg+xml" },
	{ ".ico", "image/x-icon" }, { ".woff2", "font/woff2" }, { ".pdf", "application/pdf" },
};

const char *content_type(const char *filename){
	const char *dot = strrchr(filename, '.');
	for (size_t i = 0; dot != NULL && i < sizeof(mime_types) / sizeof(mime_types[0]); i++){
		if (strcasecmp(dot, mime_types[i][0]) == 0) return mime_types[i][1];   // .JPG = .jpg
	}
	return "text/plain";
}

// Date HTTP (toujours en GMT, noms anglais : la locale reste « C »)
#define HTTP_DATE "%a, %d %b %Y %H:%M:%S GMT"

void http_date(char *out, size_t size, time_t t){
	strftime(out, size, HTTP_DATE, gmtime(&t));
}

// Dates comparées en time_t
int is_not_modified(const char *headers, time_t mtime){
	size_t len;
	const char *since = find_header(headers, "If-Modified-Since", &len);
	if (since == NULL || len >= 64) return 0;
	char value[64];
	memcpy(value, since, len);
	value[len] = '\0';
	struct tm tm = { 0 };
	return strptime(value, HTTP_DATE, &tm) != NULL && mtime <= timegm(&tm);
}

void send_file_content(int client, const char *filename){
	int file = open(filename, O_RDONLY);
	if (file < 0) return;
	char buffer[65536];
	ssize_t count;
	while ((count = read(file, buffer, sizeof(buffer))) > 0){
		if (write_all(client, buffer, count) < 0) break;
	}
	close(file);
}

static int is_file(const char *filename){
	struct stat info;
	return stat(filename, &info) == 0 && S_ISREG(info.st_mode) && access(filename, R_OK) == 0;
}

// cfg.webmedia + path + suffix ; 0 si le résultat ne tient pas (jamais tronqué : un nom coupé
// pourrait désigner un autre fichier)
static int build(char *out, size_t size, const char *path, const char *suffix){
	int n = snprintf(out, size, "%s%s%s", cfg.webmedia, path, suffix);
	return n >= 0 && (size_t)n < size;
}

static int ends_with(const char *s, const char *suffix){
	size_t len = strlen(s), slen = strlen(suffix);
	return len >= slen && strcmp(s + len - slen, suffix) == 0;
}

// Location : les len premiers octets de raw, add, puis la query string ; 0 si trop long
static int set_location(char *location, size_t size, const char *raw, size_t len, const char *add, const char *query){
	int n = snprintf(location, size, "%.*s%s%s%s", (int)len, raw, add, query[0] ? "?" : "", query);
	return n >= 0 && (size_t)n < size;
}

enum static_kind resolve_static(const char *raw, const char *path, const char *query,
                                char *filename, size_t size, char *location, size_t location_size){
	// Location est construite avec le chemin brut : le chemin décodé pourrait contenir un retour
	// à la ligne (%0D%0A). « // » en tête ferait une adresse vers un autre site (//exemple.com)
	int can_redirect = strstr(raw, "//") == NULL;

	// "/" ou "/blog/" : index.html du dossier
	if (ends_with(path, "/")){
		return build(filename, size, path, "index.html") && is_file(filename) ? STATIC_FILE : STATIC_NONE;
	}

	if (build(filename, size, path, "") && is_file(filename)){
		// Une seule adresse par page : "/doc.html" -> "/doc", "/blog/index.html" -> "/blog/"
		size_t len = strlen(raw);
		if (can_redirect && ends_with(raw, "/index.html")){
			if (set_location(location, location_size, raw, len - strlen("index.html"), "", query)) return STATIC_REDIRECT;
		} else if (can_redirect && ends_with(raw, ".html") && !ends_with(raw, "/.html")){
			if (set_location(location, location_size, raw, len - strlen(".html"), "", query)) return STATIC_REDIRECT;
		}
		return STATIC_FILE;
	}

	// "/doc" -> doc.html
	if (build(filename, size, path, ".html") && is_file(filename)) return STATIC_FILE;

	// "/blog" -> "/blog/" (dossier avec un index.html) : ses liens relatifs partent du dossier
	if (can_redirect && build(filename, size, path, "/index.html") && is_file(filename)
	    && set_location(location, location_size, raw, strlen(raw), "/", query)){
		return STATIC_REDIRECT;
	}
	return STATIC_NONE;
}

void send_redirect(int client, const char *location){
	char extra[600];
	snprintf(extra, sizeof(extra), "Location: %s\r\n", location);
	send_response(client, 301, "text/plain", extra, "301 Moved Permanently\n");
}

void serve_static(int client, const char *filename, const char *headers){
	struct stat info;
	if (stat(filename, &info) < 0 || !S_ISREG(info.st_mode)){
		send_error(client, 404);
		return;
	}
	char modified[64];
	http_date(modified, sizeof(modified), info.st_mtime);

	// 304 sans corps, et sans Content-Length (en keep-alive, celui du fichier ferait attendre
	// un corps qui ne vient pas)
	if (is_not_modified(headers, info.st_mtime)){
		journal.status = 304;
		char header[1536];
		int n = snprintf(header, sizeof(header), "HTTP/1.1 304 Not Modified\r\nLast-Modified: %s\r\n%s%s\r\n",
		                 modified, security_block, connection_block);
		write_all(client, header, n);
		return;
	}

	char header[1536];
	int n = snprintf(header, sizeof(header),
		"HTTP/1.1 200 OK\r\nContent-Type: %s\r\nContent-Length: %ld\r\nLast-Modified: %s\r\n%s%s\r\n",
		content_type(filename), (long)info.st_size, modified, security_block, connection_block);
	journal.status = 200;
	if (write_all(client, header, n) == 0 && !head_request){
		send_file_content(client, filename);
	}
}
