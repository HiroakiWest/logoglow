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
DOWN_STIFFNESS ?= 2.6
DOWN_DAMPING   ?= 1
DOWN_VELOCITY  ?= 5.75
SPRINGS = $(STIFFNESS) $(DAMPING) $(VELOCITY) $(DOWN_STIFFNESS) $(DOWN_DAMPING) $(DOWN_VELOCITY)
NITS    ?= 100

CFLAGS  = -O2 -fobjc-arc -Wno-deprecated-declarations
LDFLAGS = -framework Foundation -framework CoreGraphics


.PHONY: help jhelp all install uninstall setup steady on off status curve clean

all: logoglow

help:
	@echo '日本語の説明: make jhelp'
	@echo ''
	@echo 'logoglow -- breathe the glowing Apple logo (MacBook Pro)'
	@echo ''
	@echo 'Targets'
	@echo '  make help            this help (make jhelp: Japanese)'
	@echo '  make curve [VAR=...] show the settings and one cycle as a table (the logo is not touched)'
	@echo '  make install [VAR=...] apply: reinstall and start the daemon; prints the table'
	@echo '  make uninstall       stop and remove the daemon'
	@echo '  make status          current logo state'
	@echo '  make setup [NITS=]   pin the lit brightness (once)'
	@echo '  make steady [NITS=]  steady light instead of breathing'
	@echo '  make on | make off   turn the logo on / off now'
	@echo ''
	@echo 'Timing, seconds   [current value]'
	@echo '  RISE=$(RISE)   fade in'
	@echo '  ON=$(ON)     hold at full'
	@echo '  FALL=$(FALL)   fade out'
	@echo '  OFF=$(OFF)    hold dark'
	@echo ''
	@echo 'Fade-in curve'
	@echo '  STIFFNESS=$(STIFFNESS)   spring strength  (0.01-1000)'
	@echo '  DAMPING=$(DAMPING)       braking          (0-1000; no effect above 2*sqrt(STIFFNESS))'
	@echo '  VELOCITY=$(VELOCITY)      initial speed    (0-100)'
	@echo 'Fade-out curve (same meanings)'
	@echo '  DOWN_STIFFNESS=$(DOWN_STIFFNESS)  DOWN_DAMPING=$(DOWN_DAMPING)  DOWN_VELOCITY=$(DOWN_VELOCITY)'
	@echo ''
	@echo 'What changes what (check with make curve)'
	@echo '  Fade in:  VELOCITY or DAMPING larger -> leaves dark sooner (less gentle start)'
	@echo '  Fade out: DOWN_* smaller -> dim light lingers longer, vanishes more gently'
	@echo '            DOWN_* larger  -> goes dark sooner (more abrupt); too large = dark before FALL ends'
	@echo '  Defaults: the fade-out is the time-mirror of the fade-in'
	@echo ''
	@echo 'Example:  make curve DOWN_STIFFNESS=2   ->   make install DOWN_STIFFNESS=2'

jhelp:
	@echo 'logoglow -- MacBook Pro 背面のリンゴロゴをゆっくり明滅させる'
	@echo ''
	@echo 'ターゲット'
	@echo '  make jhelp           この説明（英語は make help）'
	@echo '  make curve [変数=値] 設定と 1 周期の表を表示（ロゴは動かさない）'
	@echo '  make install [変数=値] 反映：常駐を入れ直して起動し、表も表示'
	@echo '  make uninstall       常駐を止めて削除'
	@echo '  make status          今のロゴの状態'
	@echo '  make setup [NITS=]   点灯時の明るさを固定（初回のみ）'
	@echo '  make steady [NITS=]  明滅せず点けっぱなし'
	@echo '  make on | make off   今すぐ点灯・消灯'
	@echo ''
	@echo '時間（秒）  [今の値]'
	@echo '  RISE=$(RISE)   点灯にかける時間'
	@echo '  ON=$(ON)     最大のまま止める時間'
	@echo '  FALL=$(FALL)   消灯にかける時間'
	@echo '  OFF=$(OFF)    消えたまま止める時間'
	@echo ''
	@echo '点灯の曲線'
	@echo '  STIFFNESS=$(STIFFNESS)   ばねの強さ（0.01〜1000）'
	@echo '  DAMPING=$(DAMPING)       減衰（0〜1000。2√STIFFNESS より大きくしても変わらない）'
	@echo '  VELOCITY=$(VELOCITY)      初速度（0〜100）'
	@echo '消灯の曲線（意味は同じ）'
	@echo '  DOWN_STIFFNESS=$(DOWN_STIFFNESS)  DOWN_DAMPING=$(DOWN_DAMPING)  DOWN_VELOCITY=$(DOWN_VELOCITY)'
	@echo ''
	@echo '効き方（make curve で確認できます）'
	@echo '  点灯: VELOCITY・DAMPING を大きく -> 暗い所から早く出る（出だしのじわっと感が減る）'
	@echo '  消灯: DOWN_* を小さく -> 暗い光が長く残り、消え方が穏やか'
	@echo '        DOWN_* を大きく -> 早く暗くなる（消え方が急）。大きすぎると FALL より前に消える'
	@echo '  既定値: 消灯は点灯を時間で裏返した形'
	@echo ''
	@echo '例:  make curve DOWN_STIFFNESS=2   ->   make install DOWN_STIFFNESS=2'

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
