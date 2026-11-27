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

// Le navigateur a déjà cette version (If-Modified-Since) ? Dates comparées en time_t.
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

// Contenu du fichier, par morceaux : jamais entier en mémoire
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

void serve_static(int client, const char *path, const char *headers){
	char filename[512];
	snprintf(filename, sizeof(filename), "%s%s", cfg.webmedia, strcmp(path, "/") == 0 ? "/index.html" : path);

	struct stat info;
	if (stat(filename, &info) < 0 || !S_ISREG(info.st_mode) || access(filename, R_OK) < 0){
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
