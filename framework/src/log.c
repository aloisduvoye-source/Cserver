#include<stdio.h>
#include<time.h>

#include "log.h"

struct journal journal;

// Caractères de contrôle remplacés par '?' : pas de séquence d'échappement vers le terminal
void log_request(const char *ip, const char *method, const char *path, int status, double ms){
	char date[32];
	time_t now = time(NULL);
	strftime(date, sizeof(date), "%Y-%m-%d %H:%M:%S", localtime(&now));

	char safe[256];
	size_t i = 0;
	for (; path[i] != '\0' && i < sizeof(safe) - 1; i++){
		unsigned char c = path[i];
		safe[i] = (c < 0x20 || c == 0x7f) ? '?' : c;
	}
	safe[i] = '\0';

	char code[12] = "-";
	if (status > 0) snprintf(code, sizeof(code), "%d", status);

	printf("%s %s %s %s %s %.1fms\n", date, ip, method[0] ? method : "-", safe[0] ? safe : "-", code, ms);
}
