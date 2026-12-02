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

.PHONY: all install uninstall setup status clean

all: logoglow

logoglow: logoglow.m
	clang $(CFLAGS) $< -o $@ $(LDFLAGS)

setup: logoglow
	./logoglow --setup $(NITS)

status: logoglow
	./logoglow --status

install: logoglow
	mkdir -p $(dir $(BIN)) $(dir $(AGENT))
	install -m 755 logoglow $(BIN)
	sed -e 's|@BIN@|$(BIN)|' -e 's|@RISE@|$(RISE)|' -e 's|@FALL@|$(FALL)|' -e 's|@OFF@|$(OFF)|' \
	    launchd/$(LABEL).plist.in > $(AGENT)
	-launchctl bootout $(DOMAIN)/$(LABEL) 2>/dev/null
	launchctl bootstrap $(DOMAIN) $(AGENT)

uninstall:
	-launchctl bootout $(DOMAIN)/$(LABEL) 2>/dev/null
	rm -f $(AGENT) $(BIN)

clean:
	rm -f logoglow
