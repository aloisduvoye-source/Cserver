#define _GNU_SOURCE   // ppoll()
// Lit la config, ouvre le port, confie chaque connexion à un processus enfant (http.c)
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

// volatile : modifié par le gestionnaire de SIGCHLD
static volatile sig_atomic_t active_children = 0;

// pid des enfants (0 = libre), pour l'arrêt : pas de kill() sur le groupe, qui contient make
static pid_t *children = NULL;

// SIGTERM ou SIGINT (make free, Ctrl+C)
static volatile sig_atomic_t stop_requested = 0;

// waitpid en boucle : plusieurs fins d'enfants peuvent n'envoyer qu'un seul SIGCHLD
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

static void wait_children(int ms){
	struct timespec pause = { .tv_sec = 0, .tv_nsec = 50 * 1000000 };
	for (int waited = 0; active_children > 0 && waited < ms; waited += 50){
		nanosleep(&pause, NULL);
	}
}

// Arrêt : plus de connexions, SHUTDOWN_GRACE_MS pour finir, puis SIGTERM et SIGKILL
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
	struct sigaction sa;
	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = on_child_exit;
	sigemptyset(&sa.sa_mask);
	sa.sa_flags = SA_RESTART | SA_NOCLDSTOP;
	sigaction(SIGCHLD, &sa, NULL);

	sigset_t chld;
	sigemptyset(&chld);
	sigaddset(&chld, SIGCHLD);
	// Débloqués seulement pendant ppoll() : jamais entre le test de stop_requested et l'attente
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

	// Un client parti ne doit pas tuer le processus : write() renvoie EPIPE
	signal(SIGPIPE, SIG_IGN);

	// Journal ligne par ligne, même redirigé vers un fichier
	setvbuf(stdout, NULL, _IOLBF, 0);

	// framework/ est à côté du binaire
	char exe[PATH_MAX];
	if (realpath("/proc/self/exe", exe) == NULL){
		perror("realpath /proc/self/exe");
		exit(1);
	}
	char framework_dir[PATH_MAX];
	snprintf(framework_dir, sizeof(framework_dir), "%s/framework", dirname(exe));
	lua_bridge_init(framework_dir);

	// ./server [--get KEY] [dossier] ; les chemins de l'application sont relatifs à son dossier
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
	clean_upload_tmp();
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

		// SIGCHLD bloqué : un enfant très rapide fausserait le compteur au milieu de ++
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
			// Signaux par défaut : SIGTERM doit pouvoir arrêter l'enfant
			signal(SIGCHLD, SIG_DFL);
			signal(SIGTERM, SIG_DFL);
			signal(SIGINT, SIG_DFL);
			sigprocmask(SIG_UNBLOCK, &chld, NULL);
			sigprocmask(SIG_UNBLOCK, &stop_signals, NULL);
			close(server);

			// Client qui ne lit rien pendant timeout secondes : abandonné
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
