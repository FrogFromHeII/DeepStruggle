#!/usr/bin/env bash
# Train DeepStruggle automatically while the computer is idle (Linux Mint / X11).
#
#   bash ~/automat.sh zapnout    turn it on (also starts with every login)
#   bash ~/automat.sh vypnout    turn it off (a running training is stopped and saved)
#   bash ~/automat.sh stav       show whether it is on and whether it is training
#
# How it works: a small watcher starts with the desktop session and asks the X server every few
# seconds how long the keyboard and mouse have been untouched (xprintidle). After IDLE_MIN minutes
# idle -- and only on mains power -- it starts the systemd user service ds-trenink, which runs
# ~/trenink.sh. As soon as the keyboard or mouse is used (or the charger is unplugged) it stops the
# service; systemd sends SIGINT, the same as Ctrl+C, so trenink.sh saves and exports the bot.
set -euo pipefail

IDLE_MIN=${IDLE_MIN:-5}
RAW=${RAW:-https://raw.githubusercontent.com/FrogFromHeII/DeepStruggle/kaggle-training/local}
SELF="$HOME/automat.sh"
UNIT=ds-trenink
UNIT_FILE="$HOME/.config/systemd/user/$UNIT.service"
AUTOSTART="$HOME/.config/autostart/ds-hlidac.desktop"
LOG_DIR="$HOME/DeepStruggle"
WATCH_LOG="$HOME/.cache/ds-hlidac.log"
LOCK="$HOME/.cache/ds-hlidac.lock"

notify() { command -v notify-send >/dev/null && notify-send -i applications-games "DeepStruggle" "$1" || true; }

on_mains() {
  # No battery information (a desktop) counts as mains power.
  local any=0 f
  for f in /sys/class/power_supply/*/online; do
    [ -e "$f" ] || continue
    any=1
    [ "$(cat "$f")" = 1 ] && return 0
  done
  [ "$any" = 0 ]
}

idle_ms() { xprintidle 2>/dev/null || echo 0; }

unit_state() { systemctl --user is-active "$UNIT" 2>/dev/null || true; }

manual_training() { pgrep -u "$(id -u)" -f "train_safe.py|tools/train.py" >/dev/null; }

watch_loop() {
  mkdir -p "$(dirname "$LOCK")"
  exec 9>"$LOCK"
  flock -n 9 || { echo "hlídač už běží"; exit 0; }
  echo "$(date '+%F %T') hlídač spuštěn (nečinnost $IDLE_MIN min)"
  local limit=$(( IDLE_MIN * 60000 )) state idle
  while true; do
    idle=$(idle_ms)
    state=$(unit_state)
    if [ "$state" = active ] || [ "$state" = activating ]; then
      if [ "$idle" -lt 5000 ] || ! on_mains; then
        echo "$(date '+%F %T') zpět u počítače (nebo na baterii): zastavuji a ukládám"
        systemctl --user stop --no-block "$UNIT"
        notify "Trénink zastaven, ukládám bota na plochu."
      fi
    elif [ "$state" != deactivating ] && [ "$idle" -ge "$limit" ] && on_mains && ! manual_training; then
      echo "$(date '+%F %T') nečinnost $(( idle / 60000 )) min: spouštím trénink"
      systemctl --user start --no-block "$UNIT"
      notify "Počítač je nečinný, spouštím trénink."
    fi
    sleep 5
  done
}

turn_on() {
  echo ">>> Zapínám automatický trénink (po $IDLE_MIN minutách nečinnosti)"
  if ! command -v xprintidle >/dev/null; then
    echo ">>> Instaluji xprintidle (zeptá se na heslo k počítači)"
    sudo apt-get install -y -q xprintidle
  fi
  if [ -z "${DISPLAY:-}" ] || ! xprintidle >/dev/null 2>&1; then
    echo "!!! Nedaří se zjistit nečinnost (xprintidle). Běží plocha v režimu X11? Spusť to z terminálu na ploše."
    exit 1
  fi
  if [ ! -x "$HOME/DeepStruggle/.venv/bin/python" ]; then
    echo "!!! Nejdřív jednou spusť ruční trénink (bash ~/trenink.sh), aby se vše nainstalovalo."
    exit 1
  fi
  curl -fsSL "$RAW/trenink.sh" -o "$HOME/trenink.sh"
  curl -fsSL "$RAW/automat.sh" -o "$SELF.new" && mv "$SELF.new" "$SELF"
  mkdir -p "$(dirname "$UNIT_FILE")" "$(dirname "$AUTOSTART")" "$LOG_DIR"
  cat > "$UNIT_FILE" <<EOF
[Unit]
Description=DeepStruggle: trenink bota (spousti ho ds-hlidac pri necinnosti)

[Service]
Type=simple
Environment=SKIP_INSTALL=1
ExecStart=/bin/bash %h/trenink.sh
# Stop = Ctrl+C: the training stops, then trenink.sh exports the bot to the desktop.
KillSignal=SIGINT
TimeoutStopSec=300
StandardOutput=append:%h/DeepStruggle/trenink.log
StandardError=inherit
EOF
  cat > "$AUTOSTART" <<EOF
[Desktop Entry]
Type=Application
Name=DeepStruggle hlidac
Comment=Spousti trenink DeepStruggle, kdyz je pocitac necinny
Exec=/bin/bash -c 'IDLE_MIN=$IDLE_MIN bash $SELF hlidat >> $WATCH_LOG 2>&1'
X-GNOME-Autostart-enabled=true
NoDisplay=true
EOF
  systemctl --user daemon-reload
  pkill -u "$(id -u)" -f "automat.sh hlidat" 2>/dev/null || true
  sleep 1
  mkdir -p "$(dirname "$WATCH_LOG")"
  IDLE_MIN=$IDLE_MIN setsid -f bash "$SELF" hlidat >> "$WATCH_LOG" 2>&1 < /dev/null
  echo ">>> Hotovo. Hlídač běží a spustí se i po každém přihlášení."
  echo "    Trénink se spustí po $IDLE_MIN minutách bez myši a klávesnice (jen na nabíječce)."
  echo "    Záznam tréninku: $LOG_DIR/trenink.log    Vypnutí: bash ~/automat.sh vypnout"
}

turn_off() {
  echo ">>> Vypínám automatický trénink"
  rm -f "$AUTOSTART"
  pkill -u "$(id -u)" -f "automat.sh hlidat" 2>/dev/null || true
  if [ "$(unit_state)" = active ]; then
    echo ">>> Zastavuji běžící trénink a ukládám (může to chvíli trvat)"
    systemctl --user stop "$UNIT" || true
  fi
  echo ">>> Vypnuto. Ruční trénink dál funguje: bash ~/trenink.sh"
}

status() {
  if pgrep -u "$(id -u)" -f "automat.sh hlidat" >/dev/null; then echo "Hlídač: zapnutý"; else echo "Hlídač: vypnutý"; fi
  echo "Trénink: $(unit_state)"
  echo "Nečinnost teď: $(( $(idle_ms) / 1000 )) s"
  [ -f "$LOG_DIR/trenink.log" ] && { echo "--- poslední řádky tréninku ---"; tail -n 3 "$LOG_DIR/trenink.log"; }
  return 0
}

case "${1:-}" in
  zapnout) turn_on ;;
  vypnout) turn_off ;;
  stav) status ;;
  hlidat) watch_loop ;;
  *) echo "Použití: bash ~/automat.sh zapnout | vypnout | stav"; exit 1 ;;
esac
