# logoglow — build / install / uninstall
PREFIX  ?= $(HOME)/.local
BIN      = $(PREFIX)/bin/logoglow
AGENT    = $(HOME)/Library/LaunchAgents/local.logoglow.plist
LABEL    = local.logoglow
DOMAIN   = gui/$(shell id -u)
RISE    ?= 8
FALL    ?= 8
ON      ?= 0
OFF     ?= 3
# Fade curve springs (see README): fade in / fade out
STIFFNESS ?= 0.1
DAMPING   ?= 0
VELOCITY  ?= 0
DOWN_STIFFNESS ?= 3
DOWN_DAMPING   ?= 1
DOWN_VELOCITY  ?= 5
SPRINGS = $(STIFFNESS) $(DAMPING) $(VELOCITY) $(DOWN_STIFFNESS) $(DOWN_DAMPING) $(DOWN_VELOCITY)
NITS    ?= 100

CFLAGS  = -O2 -fobjc-arc -Wno-deprecated-declarations
LDFLAGS = -framework Foundation -framework CoreGraphics

.PHONY: all install uninstall setup steady on off status curve clean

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

curve: logoglow
	@./logoglow --curve $(RISE) $(FALL) $(SPRINGS) $(ON) $(OFF)

install: logoglow
	@./logoglow --curve $(RISE) $(FALL) $(SPRINGS) $(ON) $(OFF)
	mkdir -p $(dir $(BIN)) $(dir $(AGENT))
	install -m 755 logoglow $(BIN)
	sed -e 's|@BIN@|$(BIN)|' -e 's|@RISE@|$(RISE)|' -e 's|@FALL@|$(FALL)|' -e 's|@OFF@|$(OFF)|' \
	    -e 's|@S0@|$(STIFFNESS)|' -e 's|@S1@|$(DAMPING)|' -e 's|@S2@|$(VELOCITY)|' \
	    -e 's|@S3@|$(DOWN_STIFFNESS)|' -e 's|@S4@|$(DOWN_DAMPING)|' -e 's|@S5@|$(DOWN_VELOCITY)|' -e 's|@ON@|$(ON)|' \
	    launchd/$(LABEL).plist.in > $(AGENT)
	@launchctl bootout $(DOMAIN)/$(LABEL) 2>/dev/null || true
	@for i in 1 2 3 4 5 6 7 8 9 10; do launchctl print $(DOMAIN)/$(LABEL) >/dev/null 2>&1 || break; sleep 0.5; done
	launchctl bootstrap $(DOMAIN) $(AGENT)

uninstall:
	@launchctl bootout $(DOMAIN)/$(LABEL) 2>/dev/null || true
	@for i in 1 2 3 4 5 6 7 8 9 10; do launchctl print $(DOMAIN)/$(LABEL) >/dev/null 2>&1 || break; sleep 0.5; done
	rm -f $(AGENT) $(BIN)

clean:
	rm -f logoglow
