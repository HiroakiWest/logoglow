# logoglow — build / install / uninstall
PREFIX  ?= $(HOME)/.local
BIN      = $(PREFIX)/bin/logoglow
AGENT    = $(HOME)/Library/LaunchAgents/local.logoglow.plist
LABEL    = local.logoglow
DOMAIN   = gui/$(shell id -u)
RISE    ?= 5
FALL    ?= 5
OFF     ?= 5
NITS    ?= 100

CFLAGS  = -O2 -fobjc-arc -Wno-deprecated-declarations
LDFLAGS = -framework Foundation -framework CoreGraphics

.PHONY: all install uninstall setup steady on off status clean

all: logoglow

logoglow: logoglow.m
	clang $(CFLAGS) $< -o $@ $(LDFLAGS)

setup: logoglow
	./logoglow --setup $(NITS)

# Steady mode: pin the brightness, stop the breathing daemon, and turn the logo on.
steady: logoglow
	./logoglow --setup $(NITS)
	$(MAKE) uninstall
	./logoglow --on

on: logoglow
	./logoglow --on

off: logoglow
	./logoglow --off

status: logoglow
	./logoglow --status

install: logoglow
	mkdir -p $(dir $(BIN)) $(dir $(AGENT))
	install -m 755 logoglow $(BIN)
	sed -e 's|@BIN@|$(BIN)|' -e 's|@RISE@|$(RISE)|' -e 's|@FALL@|$(FALL)|' -e 's|@OFF@|$(OFF)|' \
	    launchd/$(LABEL).plist.in > $(AGENT)
	-launchctl bootout $(DOMAIN)/$(LABEL) 2>/dev/null
	@for i in 1 2 3 4 5 6 7 8 9 10; do launchctl print $(DOMAIN)/$(LABEL) >/dev/null 2>&1 || break; sleep 0.5; done
	launchctl bootstrap $(DOMAIN) $(AGENT)

uninstall:
	-launchctl bootout $(DOMAIN)/$(LABEL) 2>/dev/null
	@for i in 1 2 3 4 5 6 7 8 9 10; do launchctl print $(DOMAIN)/$(LABEL) >/dev/null 2>&1 || break; sleep 0.5; done
	rm -f $(AGENT) $(BIN)

clean:
	rm -f logoglow
