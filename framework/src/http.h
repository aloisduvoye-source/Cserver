#ifndef HTTP_H
#define HTTP_H

#include<stddef.h>

// En-têtes de sécurité envoyés avec toutes les réponses (voir http.c)
#define SECURITY_COUNT 4
struct header { const char *name, *value; };
extern const struct header security_headers[SECURITY_COUNT];

extern char security_block[1024];
void init_security_block(void);

// write() peut être partiel : boucle jusqu'à tout envoyer ; -1 si la connexion est perdue
int write_all(int fd, const void *data, size_t len);

const char *status_text(int status);

// Valeur de l'en-tête name (casse ignorée) dans le bloc d'en-têtes, et sa longueur, ou NULL
const char *find_header(const char *headers, const char *name, size_t *len);

// Ajoute "Nom: valeur\r\n" à out ; -1 si retour à la ligne ou out trop petit
int append_header(char *out, size_t size, size_t *len, const char *name, const char *value);

// type : Content-Type ; extra : en-têtes en plus ("Nom: valeur\r\n...") ou ""
void send_response(int client, int status, const char *type, const char *extra, const char *body);
void send_error(int client, int status);   // corps « 404 Not Found »...
void send_busy(int client);                // 503, envoyé par le parent

// "Connection: ..." de la requête en cours, à ajouter à chaque réponse
extern char connection_block[96];

// HEAD : en-têtes seulement
extern int head_request;

// Au démarrage : supprime les corps restés dans upload_dir/.tmp (serveur arrêté pendant un envoi)
void clean_upload_tmp(void);

// Sert les requêtes d'une connexion (Lua pour /api/, sinon fichiers) jusqu'à sa fermeture
void handle_connection(int client, const char *ip);

#endif
