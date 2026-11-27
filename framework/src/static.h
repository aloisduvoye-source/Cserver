#ifndef STATIC_H
#define STATIC_H

// Type MIME déduit de l'extension (insensible à la casse)
const char *content_type(const char *filename);

// Envoie le fichier cfg.webmedia + path ("/" -> "/index.html"), ou une 404
void serve_static(int client, const char *path, const char *headers);

#endif
