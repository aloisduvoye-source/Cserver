#ifndef LOG_H
#define LOG_H

// Ce que le processus enfant retient de sa requête, pour sa ligne de journal
struct journal {
	char method[8];
	char path[256];   // sans la query string, qui peut contenir des données personnelles
	int status;       // 0 : aucune réponse envoyée (client parti, timeout...)
};

extern struct journal journal;

// Une ligne par requête : date, IP, méthode, chemin, statut, durée en millisecondes
void log_request(const char *ip, const char *method, const char *path, int status, double ms);

#endif
