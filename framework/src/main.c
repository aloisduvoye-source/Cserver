#define _GNU_SOURCE   // ppoll()
// Point d'entrée : lit la config, ouvre le port, puis accepte les connexions et confie
// chacune à un processus enfant. Le traitement d'une requête est dans http.c.
#include<stdio.h>
#include<stdlib.h>
#include<string.h>
#include<unistd.h>
#include<limits.h>
#include<libgen.h>
#include<signal.h>
#include<errno.h>
#include<time.h>
#include<sys/socket.h>
#include<sys/time.h>
#include<sys/wait.h>
#include<netinet/in.h>
#include<arpa/inet.h>
#include<poll.h>

#include "config.h"
#include "http.h"
#include "log.h"
#include "lua_bridge.h"

#define DEFAULT_APP "app"   // dossier de l'application si aucun n'est donné : ./server [dossier]
#define SHUTDOWN_GRACE_MS 2000   // à l'arrêt : temps laissé aux requêtes en cours

// Nombre de processus enfants en cours. Modifié par le gestionnaire de SIGCHLD :
// volatile pour que le compilateur relise toujours la vraie valeur.
static volatile sig_atomic_t active_children = 0;

// pid des enfants en cours (0 = case libre), pour pouvoir les arrêter à l'arrêt du serveur.
// Pas de kill() sur tout le groupe de processus : make run ou le script de test en font
// partie et seraient tués avec.
static pid_t *children = NULL;

// Mis à 1 par SIGTERM ou SIGINT (Ctrl+C, make free) : le parent arrête d'accepter
static volatile sig_atomic_t stop_requested = 0;

// Appelé quand un enfant se termine : on le récupère (pas de zombie) et on le décompte.
// waitpid en boucle, car plusieurs fins d'enfants peuvent n'envoyer qu'un seul signal.
static void on_child_exit(int sig){
	(void)sig;
	int saved_errno = errno;   // waitpid peut modifier errno, que le code interrompu utilise peut-être
	pid_t pid;
	while ((pid = waitpid(-1, NULL, WNOHANG)) > 0){
		active_children--;
		for (int i = 0; i < cfg.max_clients; i++){
			if (children[i] == pid){ children[i] = 0; break; }
		}
	}
	errno = saved_errno;
}

static void on_stop(int sig){
	(void)sig;
	stop_requested = 1;
}

// Attend que tous les enfants soient terminés, au plus ms millisecondes
static void wait_children(int ms){
	struct timespec pause = { .tv_sec = 0, .tv_nsec = 50 * 1000000 };
	for (int waited = 0; active_children > 0 && waited < ms; waited += 50){
		nanosleep(&pause, NULL);
	}
}

// Arrêt propre : plus de nouvelles connexions, SHUTDOWN_GRACE_MS pour finir les requêtes
// en cours, puis SIGTERM aux enfants restants (et SIGKILL s'ils résistent)
static void shutdown_server(int server){
	close(server);
	printf("arrêt demandé : %d connexion(s) en cours\n", (int)active_children);
	wait_children(SHUTDOWN_GRACE_MS);
	if (active_children > 0){
		printf("arrêt : %d connexion(s) interrompue(s)\n", (int)active_children);
		for (int i = 0; i < cfg.max_clients; i++){
			if (children[i] > 0) kill(children[i], SIGTERM);
		}
		wait_children(1000);
		for (int i = 0; i < cfg.max_clients; i++){
			if (children[i] > 0) kill(children[i], SIGKILL);
		}
		wait_children(1000);
	}
	printf("serveur arrêté\n");
}

int main(int argc, char **argv){
	// SA_RESTART : accept() reprend tout seul quand SIGCHLD l'interrompt
	// SA_NOCLDSTOP : pas de signal quand un enfant est seulement mis en pause
	struct sigaction sa;
	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = on_child_exit;
	sigemptyset(&sa.sa_mask);
	sa.sa_flags = SA_RESTART | SA_NOCLDSTOP;
	sigaction(SIGCHLD, &sa, NULL);

	// Pour modifier active_children sans que le gestionnaire s'exécute au milieu
	sigset_t chld;
	sigemptyset(&chld);
	sigaddset(&chld, SIGCHLD);
	// SIGTERM / SIGINT : arrêt propre. Bloqués en temps normal, ils ne sont acceptés que
	// pendant l'attente d'une connexion (ppoll), pour ne jamais tomber entre la vérification
	// de stop_requested et un appel bloquant.
	struct sigaction stop;
	memset(&stop, 0, sizeof(stop));
	stop.sa_handler = on_stop;
	sigemptyset(&stop.sa_mask);
	sigaction(SIGTERM, &stop, NULL);
	sigaction(SIGINT, &stop, NULL);
	sigset_t stop_signals, wait_mask;
	sigemptyset(&stop_signals);
	sigaddset(&stop_signals, SIGTERM);
	sigaddset(&stop_signals, SIGINT);
	sigprocmask(SIG_BLOCK, &stop_signals, &wait_mask);

	// Écrire vers un client qui a fermé la connexion ne doit pas tuer le processus :
	// write() renvoie alors une erreur (EPIPE), gérée par write_all
	signal(SIGPIPE, SIG_IGN);

	// Journal ligne par ligne, même redirigé vers un fichier (sinon tamponné par blocs de 4 Ko)
	setvbuf(stdout, NULL, _IOLBF, 0);

	// Le framework (framework/lib/, framework/src/) est à côté du binaire, quel que soit le
	// dossier de lancement
	char exe[PATH_MAX];
	if (realpath("/proc/self/exe", exe) == NULL){
		perror("realpath /proc/self/exe");
		exit(1);
	}
	char framework_dir[PATH_MAX];
	snprintf(framework_dir, sizeof(framework_dir), "%s/framework", dirname(exe));
	lua_bridge_init(framework_dir);

	// On se place dans le dossier de l'application : public/, private/, db/ et app.lua y sont relatifs
	// ./server [--get KEY] [dossier]
	const char *get_key = NULL;
	int argi = 1;
	if (argc > 2 && strcmp(argv[1], "--get") == 0){
		get_key = argv[2];
		argi = 3;
	}
	const char *app_dir = argc > argi ? argv[argi] : DEFAULT_APP;
	if (chdir(app_dir) < 0){
		fprintf(stderr, "dossier d'application introuvable : %s\n", app_dir);
		exit(1);
	}

	init_security_block();

	if (load_config() < 0){
		fprintf(stderr, "configuration invalide, arrêt\n");
		exit(1);
	}
	if (get_key != NULL){
		exit(print_config(get_key) == 0 ? 0 : 1);
	}
	children = calloc(cfg.max_clients, sizeof(pid_t));
	if (children == NULL){
		perror("calloc");
		exit(1);
	}

	if (init_lua() < 0){
		fprintf(stderr, "échec de l'initialisation, arrêt\n");
		exit(1);
	}

	int server = socket(AF_INET, SOCK_STREAM, 0);
	if (server <0 ){
		perror("socket");
		exit(1);
	}

	struct sockaddr_in address;
	memset(&address, 0, sizeof(address));
	address.sin_family = AF_INET;
	address.sin_port = htons(cfg.port);
	if (inet_pton(AF_INET, cfg.bind_address, &address.sin_addr) != 1){
		fprintf(stderr, "adresse d'écoute invalide : %s\n", cfg.bind_address);
		exit(1);
	}

	int yes = 1;
	setsockopt(server, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

	if (bind(server, (struct sockaddr *)&address, sizeof(address)) <0){
		perror("bind");
		exit(1);
	}

	if(listen(server, cfg.backlog)<0){
		perror("listen");
		exit(1);
	}

	printf("listening on %s:%d\n", cfg.bind_address, cfg.port);
	struct pollfd listening = { .fd = server, .events = POLLIN };
	while (!stop_requested){
		// Attend une connexion, avec SIGTERM/SIGINT autorisés seulement pendant cette attente
		if (ppoll(&listening, 1, NULL, &wait_mask) < 0){
			if (errno != EINTR) perror("ppoll");
			continue;
		}

		struct sockaddr_in client_addr;
		socklen_t addr_len = sizeof(client_addr);
		int client = accept(server, (struct sockaddr *)&client_addr, &addr_len);
		if (client <0 ){
			perror("accept");
			continue;
		}

		char ip[INET_ADDRSTRLEN];
		inet_ntop(AF_INET, &client_addr.sin_addr, ip, sizeof(ip));

		if (active_children >= cfg.max_clients){
			send_busy(client);
			close(client);
			log_request(ip, "", "", 503, 0);
			continue;
		}

		fflush(stdout);   // sinon un reste de tampon serait écrit deux fois (parent et enfant)

		// SIGCHLD bloqué pendant fork + incrément : sinon un enfant très rapide pourrait
		// être décompté au milieu de active_children++ et le compteur serait faux
		sigprocmask(SIG_BLOCK, &chld, NULL);
		pid_t pid = fork();

		if (pid < 0){
			sigprocmask(SIG_UNBLOCK, &chld, NULL);
			perror("fork");
			close(client);
			continue;
		}

		if (pid > 0){
			active_children++;
			for (int i = 0; i < cfg.max_clients; i++){
				if (children[i] == 0){ children[i] = pid; break; }
			}
			sigprocmask(SIG_UNBLOCK, &chld, NULL);
		}

		if (pid == 0){
			// L'enfant n'a pas d'enfants : il remet SIGCHLD par défaut et le débloque. SIGTERM
			// et SIGINT reprennent leur effet par défaut (arrêt), pour que le parent puisse
			// l'arrêter.
			signal(SIGCHLD, SIG_DFL);
			signal(SIGTERM, SIG_DFL);
			signal(SIGINT, SIG_DFL);
			sigprocmask(SIG_UNBLOCK, &chld, NULL);
			sigprocmask(SIG_UNBLOCK, &stop_signals, NULL);
			close(server);

			// Un client qui ne lit rien pendant cfg.timeout secondes est abandonné (le délai de
			// lecture est réglé par handle_connection, plus court entre deux requêtes)
			struct timeval tv = { .tv_sec = cfg.timeout, .tv_usec = 0 };
			setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

			handle_connection(client, ip);
			close(client);
			exit(0);
		}

		close(client);
	}

	shutdown_server(server);
	return 0;
}
