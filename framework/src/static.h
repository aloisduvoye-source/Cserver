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

// Ce que désigne un chemin dans cfg.webmedia (voir resolve_static)
enum static_kind { STATIC_NONE, STATIC_FILE, STATIC_REDIRECT };

// raw : chemin brut de la requête, path : le même décodé (%XX), sans « .. ».
//   STATIC_FILE     : filename rempli. "/x" -> x, sinon x.html ; "/dossier/" -> dossier/index.html
//   STATIC_REDIRECT : location remplie, adresse canonique du fichier, query string comprise
//                     ("/doc.html" -> "/doc", "/blog/index.html" -> "/blog/", "/blog" -> "/blog/")
//   STATIC_NONE     : aucun fichier, la requête est pour Lua
enum static_kind resolve_static(const char *raw, const char *path, const char *query,
                                char *filename, size_t size, char *location, size_t location_size);

// 301 vers location
void send_redirect(int client, const char *location);

// Envoie filename (trouvé par resolve_static), ou 304 si le navigateur l'a déjà
void serve_static(int client, const char *filename, const char *headers);

#endif
