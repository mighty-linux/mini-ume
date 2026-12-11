#!/bin/bash
# Project 2 - Day 2: auto-heal.sh
# Checks mighty-web + mighty-db BY NAME, restarts whichever stopped.

LOGFILE="$HOME/mini-ume/logs/heal.log"

echo "========== Auto-heal: $(date) ==========" >> "$LOGFILE"

for NAME in mighty-web mighty-db; do
  # Is this container running? true or false
  RUNNING=$(docker inspect --format '{{.State.Running}}' "$NAME" 2>/dev/null)

  if [ "$RUNNING" = "true" ]; then
    echo "✅ OK: $NAME is running" >> "$LOGFILE"
  elif [ "$RUNNING" = "false" ]; then
    echo "⚠️ ALARM: $NAME is stopped - trying to restart..." >> "$LOGFILE"
    docker start "$NAME" >> "$LOGFILE" 2>&1
    echo "🩹 HEALED: restarted $NAME at $(date)" >> "$LOGFILE"
  else
    echo "❌ ERROR: $NAME does not exist - cannot heal" >> "$LOGFILE"
  fi
done

echo "" >> "$LOGFILE"
echo "Auto-heal saved to $LOGFILE"
