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

const char *content_type(const char *filename){
	const char *dot = strrchr(filename, '.');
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
		send_404(client);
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
