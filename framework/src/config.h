#ifndef CONFIG_H
#define CONFIG_H

// Réglages du serveur, lus au démarrage dans config.lua (dossier de l'application).
// Les valeurs par défaut (config.c) servent quand une clé est absente.
struct config {
	int port;
	char bind_address[64];
	int max_clients;      // processus enfants simultanés, au-delà on répond 503
	int max_request;      // en-têtes + corps en octets, au-delà on refuse
	int timeout;          // secondes sans activité avant d'abandonner un client
	int backlog;          // connexions en attente d'accept()
	char webmedia[256];   // dossier des fichiers statiques, relatif au dossier de l'application
	int keepalive_timeout;   // secondes d'attente de la requête suivante sur une connexion
	int keepalive_max;       // requêtes servies au plus sur une même connexion
	int lua_timeout;         // secondes d'exécution au plus pour une route Lua (sinon 500)
};

extern struct config cfg;

// Charge config.lua s'il existe. -1 : le serveur ne doit pas démarrer.
int load_config(void);

// ./server --get KEY [dossier] : affiche la valeur utilisée (pour make free, les tests...)
int print_config(const char *key);

#endif
