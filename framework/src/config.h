#ifndef CONFIG_H
#define CONFIG_H

// Réglages du serveur, lus au démarrage dans config.lua (valeurs par défaut : config.c)
struct config {
	int port;
	char bind_address[64];
	int max_clients;         // processus simultanés, au-delà : 503
	int max_request;         // octets (en-têtes + corps), au-delà : 413
	int timeout;             // secondes pour recevoir une requête entière
	int backlog;             // connexions en attente d'accept()
	char webmedia[256];      // dossier des fichiers statiques
	int keepalive_timeout;   // secondes d'attente de la requête suivante
	int keepalive_max;       // requêtes par connexion
	int lua_timeout;         // secondes d'exécution d'une route Lua, au-delà : 500
	int preload;             // 1 : Lua chargé une fois avant les fork() (production)
	int max_upload;          // octets d'un corps reçu dans un fichier (envoi de fichier), 0 : aucun
	int upload_min_rate;     // octets/s : délai d'un envoi = timeout + taille / upload_min_rate
	char upload_dir[256];    // fichiers envoyés ; corps en cours de réception dans upload_dir/.tmp
};

extern struct config cfg;

int load_config(void);                 // -1 : le serveur ne doit pas démarrer
int print_config(const char *key);     // ./server --get KEY

#endif
