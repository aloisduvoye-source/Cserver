#ifndef STATIC_H
#define STATIC_H

// Type MIME déduit de l'extension (insensible à la casse)
const char *content_type(const char *filename);

#include<stddef.h>
#include<time.h>

// Date au format HTTP ("Tue, 03 Nov 2026 10:00:00 GMT")
void http_date(char *out, size_t size, time_t t);

// 1 si l'en-tête If-Modified-Since de la requête est postérieur ou égal à mtime
int is_not_modified(const char *headers, time_t mtime);

// Contenu de filename, par morceaux (sans en-têtes)
void send_file_content(int client, const char *filename);

// Envoie le fichier cfg.webmedia + path ("/" -> "/index.html"), ou une 404
void serve_static(int client, const char *path, const char *headers);

#endif
