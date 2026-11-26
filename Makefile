CC      = gcc
CFLAGS  = -Wall -Wextra -O2 $(shell pkg-config --cflags lua5.4)
LDLIBS  = $(shell pkg-config --libs lua5.4)

APP    ?= app

# make        : compile le serveur
# make run    : compile puis lance le serveur sur $(APP) (make run APP=autre_dossier)
# make test   : compile puis lance les tests (sur un port à part, ton serveur peut tourner)
# make free   : arrête le serveur qui occupe le port de $(APP)/config.lua
# make new DIR=~/nouveauProjet : crée un projet (framework + application minimale)
# make clean  : supprime le binaire

SRC     = $(wildcard framework/src/*.c)
HEADERS = $(wildcard framework/src/*.h)

server: $(SRC) $(HEADERS)
	$(CC) $(CFLAGS) -o $@ $(SRC) $(LDLIBS)

run: server
	./server $(APP)

test: server
	tests/run.sh

# N'arrête le processus que si c'est bien ce binaire : un autre programme sur le port
# est signalé mais laissé tranquille. « (deleted) » : binaire recompilé depuis le lancement.
free: server
	@port=$$(./server --get port $(APP)) || exit 1; \
	pid=$$(ss -ltnpH "sport = :$$port" | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2); \
	if [ -z "$$pid" ]; then echo "port $$port déjà libre"; exit 0; fi; \
	exe=$$(readlink /proc/$$pid/exe | sed 's/ (deleted)$$//'); \
	if [ "$$exe" != "$(CURDIR)/server" ]; then \
		echo "port $$port tenu par $$exe (pid $$pid) : ce n'est pas ce serveur, rien n'est arrêté"; exit 1; \
	fi; \
	kill $$pid && echo "serveur arrêté (pid $$pid, port $$port)"

new:
	@framework/new.sh "$(DIR)"

clean:
	rm -f server

.PHONY: run test free new clean
