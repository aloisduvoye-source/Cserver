#include<stdio.h>
#include<stdlib.h>
#include<sys/socket.h>
#include<unistd.h>
#include<netinet/in.h>
#include<string.h>
#include<sys/stat.h>
#include<fcntl.h>
#include<signal.h>
#include<sys/time.h>
#include<strings.h>
#include<lua.h>
#include<lauxlib.h>
#include<lualib.h>

#define MAX_REQUEST 65536   // en-têtes + corps, au-delà on refuse

char *content_type(char* filename){
	char *dot =strrchr(filename, '.');
	if (dot == NULL) return "text/plain";
	if (strcmp(dot, ".html") == 0) return "text/html";
	if (strcmp(dot, ".css") == 0) return "text/css";
	if (strcmp(dot, ".png") == 0) return "image/png";
	if (strcmp(dot, ".jpg") == 0) return "image/jpeg";
	if (strcmp(dot, ".js") == 0) return "text/javascript";
	if (strcmp(dot, ".svg") == 0) return "image/svg+xml";
	return "text/plain";
}

void send_404(int client){
	char* response =
	"HTTP/1.0 404 not found\r\n"
	"Content-Type: text/html\r\n"
	"\r\n"
	"<h1>404 btw.</h1>\n";
	write(client, response, strlen(response));
}

void send_error(int client, int status, const char *text){
	char response[256];
	int len = snprintf(response, sizeof(response),
		"HTTP/1.0 %d %s\r\n"
		"Content-Type: text/plain\r\n"
		"\r\n"
		"%d %s\n",
		status, text, status, text
	);
	write(client, response, len);
}

const char *status_text(int status){
	switch (status){
		case 200: return "OK";
		case 201: return "Created";
		case 400: return "Bad Request";
		case 404: return "Not Found";
		case 405: return "Method Not Allowed";
		default:  return status < 500 ? "Error" : "Internal Server Error";
	}
}

// Passe la requête à la fonction handle(method, path, body) de app.lua
// et envoie ce qu'elle renvoie : status, content-type, corps
void handle_lua(int client, const char *method, const char *path, const char *body, size_t body_len){
	lua_State *L = luaL_newstate();
	luaL_openlibs(L);

	if (luaL_dofile(L, "app.lua") != LUA_OK){
		fprintf(stderr, "app.lua: %s\n", lua_tostring(L, -1));
		send_error(client, 500, "Internal Server Error");
		lua_close(L);
		return;
	}

	lua_getglobal(L, "handle");
	lua_pushstring(L, method);
	lua_pushstring(L, path);
	lua_pushlstring(L, body, body_len);

	if (lua_pcall(L, 3, 3, 0) != LUA_OK){
		fprintf(stderr, "handle(): %s\n", lua_tostring(L, -1));
		send_error(client, 500, "Internal Server Error");
		lua_close(L);
		return;
	}

	if (!lua_isinteger(L, -3) || !lua_isstring(L, -2) || !lua_isstring(L, -1)){
		fprintf(stderr, "handle() doit renvoyer status, content-type, corps\n");
		send_error(client, 500, "Internal Server Error");
		lua_close(L);
		return;
	}

	int status = (int)lua_tointeger(L, -3);
	const char *type = lua_tostring(L, -2);
	size_t len;
	const char *resp = lua_tolstring(L, -1, &len);

	char header[256];
	int hlen = snprintf(header, sizeof(header),
		"HTTP/1.0 %d %s\r\n"
		"Content-Type: %s\r\n"
		"Content-Length: %zu\r\n"
		"\r\n",
		status, status_text(status), type, len
	);
	write(client, header, hlen);
	write(client, resp, len);

	lua_close(L);
}

void handle_client(int client){
	// Lit jusqu'à la fin des en-têtes (ligne vide), qui peut arriver en plusieurs morceaux
	static char request[MAX_REQUEST + 1];
	size_t total = 0;
	char *headers_end = NULL;

	while (headers_end == NULL){
		if (total >= MAX_REQUEST){
			send_error(client, 413, "Payload Too Large");
			return;
		}
		ssize_t n = read(client, request + total, MAX_REQUEST - total);
		if (n <= 0) return;   // client parti ou timeout
		total += n;
		request[total] = '\0';
		headers_end = strstr(request, "\r\n\r\n");
	}

	char method[8], path[256];
	if (sscanf(request, "%7s %255s", method, path) != 2) return;

	printf("%s %s\n", method, path);

	if (strstr(path, "..") != NULL){
		send_404(client);
		return;
	}

	if (strncmp(path, "/api/", 5) == 0){
		// Cherche Content-Length (insensible à la casse) dans les en-têtes
		size_t content_length = 0;
		*headers_end = '\0';
		char *line = strstr(request, "\r\n");
		while (line != NULL){
			line += 2;
			if (strncasecmp(line, "Content-Length:", 15) == 0){
				content_length = strtoul(line + 15, NULL, 10);
			}
			line = strstr(line, "\r\n");
		}

		char *body = headers_end + 4;
		size_t header_size = body - request;
		if (content_length > MAX_REQUEST - header_size){
			send_error(client, 413, "Payload Too Large");
			return;
		}

		// Le corps peut ne pas être arrivé en entier avec les en-têtes
		while (total - header_size < content_length){
			ssize_t n = read(client, request + total, header_size + content_length - total);
			if (n <= 0) return;
			total += n;
		}

		handle_lua(client, method, path, body, content_length);
		return;
	}

	char filename[512];
	snprintf(
		filename,
		sizeof(filename),
		"www%s",
		strcmp(path, "/") == 0 ? "/index.html" : path
	);

	struct stat info;
	int file = -1;

	if (stat(filename, &info) <0 || !S_ISREG(info.st_mode) || (file = open(filename, O_RDONLY)) < 0){
		send_404(client);
		return;
	}

	char header[256];
	int lenght = snprintf(header, sizeof(header),
		"HTTP/1.0 200 OK\r\n"
		"Content-Type: %s\r\n"
		"Content-Length: %ld\r\n"
		"\r\n",
		content_type(filename),(long)info.st_size
	);
	write(client, header, lenght);
	char buffer[4096];
	ssize_t count;

	while ((count = read(file, buffer, sizeof(buffer))) >0){
		write(client, buffer, count);
	}
	close(file);
}

int main(){
	signal(SIGCHLD, SIG_IGN);

	int server = socket(AF_INET, SOCK_STREAM, 0);
	if (server <0 ){
		perror("socket");
		exit(1);
	}

	struct sockaddr_in address;
	memset(&address, 0, sizeof(address));
	address.sin_family = AF_INET;
	address.sin_addr.s_addr = INADDR_ANY;
	address.sin_port = htons(8080);

	int yes = 1;
	setsockopt(server, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

	if (bind(server, (struct sockaddr *)&address, sizeof(address)) <0){
		perror("bind");
		exit(1);
	}

	if(listen(server, 10)<0){
		perror("listen");
		exit(1);
	}

	printf("listening on 8080\n");
	while (1){

		int client = accept(server, NULL, NULL);
		if (client <0 ){
			perror("accept");
			continue;
		}

		printf("client fd %d\n", client);
		fflush(stdout);

		pid_t pid = fork();

		if (pid < 0){
			perror("fork");
			close(client);
			continue;
		}

		if (pid == 0){
			close(server);

			// Un client qui n'envoie rien (ou ne lit rien) pendant 5 s est abandonné
			struct timeval tv = { .tv_sec = 5, .tv_usec = 0 };
			setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
			setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

			handle_client(client);
			close(client);
			exit(0);
		}

		close(client);
	}

	return 0;
}
