#!/bin/bash
# Project 2 - Day 4: auto-heal-v2.sh
# Smart heal: restart up to 2 times, 3rd failure = NEEDS HUMAN, do not restart.
# Counter survives between runs in a small .fails file per container.

LOGFILE="$HOME/mini-ume/logs/heal-v2.log"

echo "========== Auto-heal v2: $(date) ==========" >> "$LOGFILE"

for NAME in mighty-web mighty-db; do
  # Counter file for THIS container, e.g. ~/mini-ume/logs/mighty-web.fails
  COUNTFILE="$HOME/mini-ume/logs/$NAME.fails"

  # If no counter file yet, start at 0. -f = "does this file exist?"
  if [ ! -f "$COUNTFILE" ]; then
    echo 0 > "$COUNTFILE"
  fi

  # Read the current count. cat = show file. $(...) = save answer in a box.
  COUNT=$(cat "$COUNTFILE")

  # Is this container running? true / false / empty
  RUNNING=$(docker inspect --format '{{.State.Running}}' "$NAME" 2>/dev/null)

  if [ "$RUNNING" = "true" ]; then
    # Healthy: reset counter to 0, because the streak of failures is over.
    echo 0 > "$COUNTFILE"
    echo "✅ OK: $NAME is running (fail counter reset to 0)" >> "$LOGFILE"

  elif [ "$RUNNING" = "false" ]; then
    # Stopped: add 1 to the counter.
    COUNT=$((COUNT + 1))
    echo "$COUNT" > "$COUNTFILE"

    if [ "$COUNT" -ge 3 ]; then
      # 3rd failure: DO NOT restart. Escalate to human.
      echo "🚨 NEEDS HUMAN: $NAME failed $COUNT times in a row - NOT restarting, check it manually" >> "$LOGFILE"
    else
      # 1st or 2nd failure: heal it, like v1.
      echo "⚠️ ALARM: $NAME is stopped (fail $COUNT/2) - trying to restart..." >> "$LOGFILE"
      docker start "$NAME" >> "$LOGFILE" 2>&1
      echo "🩹 HEALED: restarted $NAME at $(date) (fail $COUNT/2)" >> "$LOGFILE"
    fi

  else
    echo "❌ ERROR: $NAME does not exist - cannot heal" >> "$LOGFILE"
  fi
done

echo "" >> "$LOGFILE"
echo "Auto-heal v2 saved to $LOGFILE"
