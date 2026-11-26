CC      = gcc
CFLAGS  = -Wall -Wextra -O2 $(shell pkg-config --cflags lua5.4)
LDLIBS  = $(shell pkg-config --libs lua5.4)

# make        : compile le serveur
# make run    : compile puis lance le serveur
# make test   : compile puis lance les tests (le port 8080 doit être libre)
# make clean  : supprime le binaire

server: server.c
	$(CC) $(CFLAGS) -o $@ $< $(LDLIBS)

run: server
	./server

test: server
	tests/run.sh

clean:
	rm -f server

.PHONY: run test clean
