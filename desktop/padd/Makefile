# padd -- gamepad daemon for the RGB20SX desktop.
#   make                 build for this machine
#   make CC=aarch64-linux-gnu-gcc   cross-build for the device
#   make test            run the control-map unit tests
#   make install DESTDIR=/path/to/rootfs

CC ?= cc
CFLAGS ?= -O2 -pipe
# override: keep these when CFLAGS is given on the command line
override CFLAGS += -std=c11 -Wall -Wextra
LDLIBS = -lm
PREFIX ?= /usr

all: padd

padd: padd.c map.c padd.h
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ padd.c map.c $(LDLIBS)

test_map: test_map.c map.c padd.h
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ test_map.c map.c $(LDLIBS)

test: test_map
	./test_map

install: padd
	install -Dm755 padd $(DESTDIR)$(PREFIX)/bin/padd
	test -e $(DESTDIR)/etc/padd.conf || install -Dm644 padd.conf $(DESTDIR)/etc/padd.conf
	test -e $(DESTDIR)/etc/padd/games || install -Dm644 games $(DESTDIR)/etc/padd/games

clean:
	rm -f padd test_map

.PHONY: all test install clean
