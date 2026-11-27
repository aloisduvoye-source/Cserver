#ifndef HTTP_H
#define HTTP_H

#include<stddef.h>

// En-têtes de sécurité envoyés avec toutes les réponses (voir http.c)
#define SECURITY_COUNT 4
struct header { const char *name, *value; };
extern const struct header security_headers[SECURITY_COUNT];

// Les mêmes, sous forme de texte "Nom: valeur\r\n...", construit par init_security_block()
extern char security_block[1024];
void init_security_block(void);

// write() peut n'envoyer qu'une partie des données : boucle jusqu'à tout envoyer.
// Renvoie -1 si la connexion est perdue.
int write_all(int fd, const void *data, size_t len);

const char *status_text(int status);

// Ajoute "Nom: valeur\r\n" à out (de taille size, déjà rempli sur *len octets).
// -1 si le nom ou la valeur contient un retour à la ligne, ou si out est trop petit.
int append_header(char *out, size_t size, size_t *len, const char *name, const char *value);

void send_404(int client);
void send_error(int client, int status, const char *text);
void send_busy(int client);

// "Connection: keep-alive\r\nKeep-Alive: ...\r\n" ou "Connection: close\r\n", selon la
// requête en cours : à ajouter aux en-têtes de chaque réponse
extern char connection_block[96];

// 1 si la requête en cours est un HEAD : envoyer les en-têtes de la réponse, sans le corps
extern int head_request;

// Traite les requêtes d'une connexion (keep-alive) jusqu'à sa fermeture : chacune est
// envoyée vers Lua (/api/) ou les fichiers statiques, et journalisée
void handle_connection(int client, const char *ip);

#endif
