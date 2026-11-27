#include<stdio.h>
#include<string.h>
#include<strings.h>
#include<unistd.h>
#include<fcntl.h>
#include<sys/stat.h>

#include "static.h"
#include "config.h"
#include "http.h"
#include "log.h"

static const char *mime_types[][2] = {
	{ ".html", "text/html" }, { ".css", "text/css" }, { ".js", "text/javascript" },
	{ ".json", "application/json" }, { ".txt", "text/plain; charset=utf-8" },
	{ ".png", "image/png" }, { ".jpg", "image/jpeg" }, { ".jpeg", "image/jpeg" },
	{ ".gif", "image/gif" }, { ".webp", "image/webp" }, { ".svg", "image/svg+xml" },
	{ ".ico", "image/x-icon" }, { ".woff2", "font/woff2" },
};

const char *content_type(const char *filename){
	const char *dot = strrchr(filename, '.');
	for (size_t i = 0; dot != NULL && i < sizeof(mime_types) / sizeof(mime_types[0]); i++){
		if (strcasecmp(dot, mime_types[i][0]) == 0) return mime_types[i][1];   // .JPG = .jpg
	}
	return "text/plain";
}

void serve_static(int client, const char *path){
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
		send_error(client, 404);
		return;
	}

	char header[1536];
	int lenght = snprintf(header, sizeof(header),
		"HTTP/1.1 200 OK\r\n"
		"Content-Type: %s\r\n"
		"Content-Length: %ld\r\n"
		"%s%s"
		"\r\n",
		content_type(filename),(long)info.st_size, security_block, connection_block
	);
	char buffer[4096];
	ssize_t count;

	journal.status = 200;
	if (write_all(client, header, lenght) == 0 && !head_request){
		while ((count = read(file, buffer, sizeof(buffer))) >0){
			if (write_all(client, buffer, count) < 0) break;
		}
	}
	close(file);
}
