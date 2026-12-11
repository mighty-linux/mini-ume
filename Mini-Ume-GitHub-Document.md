# Mini-UME — Self-Healing Docker Project
### Project 2 by mighty-linux

> mighty-monitor only *reports* problems.
> Mini-UME *fixes* them — and knows when to stop and call a human.

This project was built hands-on in an Ubuntu VM to learn how real telecom / UME-style systems stay alive:
containers that die, a script that notices, cron that runs it automatically, and escalation when healing keeps failing.

**No magic. Every command below is explained.**

---

## What This Project Does

| Day | What was built | What it proves |
| :--- | :--- | :--- |
| Day 1 | 3 containers: `mighty-sleeper` + `mighty-web` + `mighty-db` | A mini system with a worker, a web server, and a database |
| Day 2 | `auto-heal.sh` v1 — heals by NAME | Stopped container comes back after running the script |
| Day 3 | `auto-heal.sh` on cron every 2 min, then 5 min | Container heals even when nobody types anything |
| Day 4 | `auto-heal-v2.sh` — 3-strike rule + `NEEDS HUMAN` | Heals twice, 3rd failure refuses to restart and escalates |

Final running state:

- `mighty-monitor` — watches and reports every 30 minutes
- `mini-ume` — watches and fixes every 5 minutes, and calls a human after 3 failures

---

## Environment

- Host: Windows 11 PC
- Lab: Ubuntu VM in VirtualBox
- User in VM: `mighty`
- Project folder: `~/mini-ume`
- Log folder: `~/mini-ume/logs`
- Docker: already installed and working
- UME note: This project is SAFE to test in the VM because we can stop containers on purpose. Never do break-it tests on a real UME controller.

---

## Folder Structure

```text
~/mini-ume/
├── auto-heal.sh       # v1 - simple heal, restarts forever
├── auto-heal-v2.sh    # v2 - smart heal, 3-strike + NEEDS HUMAN (live version)
└── logs/
    ├── heal.log            # v1 log
    ├── heal-v2.log         # v2 log (live log)
    ├── mighty-web.fails    # counter for mighty-web, holds one number: 0, 1, 2, 3...
    └── mighty-db.fails     # counter for mighty-db
```

Why two projects, two folders?

- `~/mighty-monitor` = Project 1, reporting only.
- `~/mini-ume` = Project 2, healing.
- Separate folders = separate logs = proof never mixes.

---

## Day 1 — Build 3 Containers

### Step 1 — Create the project folder

```bash
mkdir -p ~/mini-ume/logs
cd ~/mini-ume
```

- `mkdir -p ~/mini-ume/logs` = make folder `mini-ume`, and inside it make `logs`.
  - `-p` = make parents too, don't complain if it already exists.
  - `~` = home folder, `/home/mighty`.
- `cd ~/mini-ume` = go stand inside that folder, so later files land there.

### Step 2 — mighty-sleeper (already existed from earlier practice)

```bash
docker run -d --name mighty-sleeper alpine sleep infinity
```

- `docker run` = create + start a container.
- `-d` = detached, run in background, give terminal back.
- `--name mighty-sleeper` = give it a name we can use later, instead of a random name.
- `alpine` = tiny Linux image.
- `sleep infinity` = the command inside: do nothing forever. That keeps the container alive.
- Why: a simple always-on container to practice on, with no port and no service.

### Step 3 — mighty-web (web server)

```bash
docker run -d --restart unless-stopped --name mighty-web -p 8080:80 nginx:alpine
```

- `--restart unless-stopped` = if Docker restarts, or VM reboots, start this container again automatically — unless we stopped it on purpose.
  - This is Docker's own auto-restart. Our auto-heal script is a second layer on top.
- `--name mighty-web` = name it.
- `-p 8080:80` = port mapping, the hallway.
  - `8080` = outside door, on the VM.
  - `80` = inside door, inside the container, where nginx listens.
  - `8080->80` means: knock on VM port 8080, Docker forwards you to container port 80.
- `nginx:alpine` = image = nginx web server on tiny alpine Linux.
  - First time = Docker downloads it. Next time = instant.

### Step 4 — mighty-db (database)

```bash
docker run -d --restart unless-stopped --name mighty-db -e POSTGRES_PASSWORD=mighty123 postgres:alpine
```

- `-e POSTGRES_PASSWORD=mighty123` = `-e` = environment variable, pass a setting inside.
  - Postgres refuses to start with no password.
  - `mighty123` is a LAB password only. Never use it on UME or any real system.
- `postgres:alpine` = Postgres database on alpine.
- No `-p` here on purpose. That means port 5432 is open inside Docker only, not published to the VM. Safer for a database.

Postgres is slow to start. Wait about 10 seconds after the command returns.

### Step 5 — Verify Day 1

```bash
docker ps
curl -s localhost:8080 | head -20
docker exec mighty-db pg_isready -U postgres
```

- `docker ps` = list RUNNING containers only.
- `curl -s localhost:8080` = ask the web server for its homepage.
  - `-s` = silent, no progress bar.
  - `| head -20` = show only first 20 lines.
- `docker exec mighty-db pg_isready -U postgres` = go INSIDE the db container and ask: are you ready?
  - `docker exec` = run a command inside a running container.
  - `pg_isready` = Postgres health tool.
  - `-U postgres` = connect as user `postgres`.

Expected Day 1 result:

```text
mighty-db       postgres:alpine   Up   5432/tcp                  mighty-db
mighty-web      nginx:alpine      Up   0.0.0.0:8080->80/tcp      mighty-web
mighty-sleeper  alpine            Up                            mighty-sleeper
```

- `mighty-web: 0.0.0.0:8080->80/tcp` = published, reachable from outside.
- `mighty-db: 5432/tcp` = NOT published, no `->`. Reachable only via `docker exec`. That is correct and safer.
- `mighty-sleeper: (empty)` = no port. Correct, it just sleeps.
- `curl` shows `Welcome to nginx!`
- `pg_isready` shows `/var/run/postgresql:5432 - accepting connections`

Day 1 = COMPLETE: 3 / 3 containers Up, web answers, DB answers.

> Terminal tip: if names look cut off like `mighty-d`, `mighty-w`, that is only the terminal being narrow and wrapping the line. Make the terminal wider, names show full. Not a container problem.

---

## Day 2 — Build auto-heal.sh v1

### The idea

> For each container I care about, ask Docker: "Are you running?"
> If YES → write `OK`
> If NO → do `docker start`, write `HEALED`

mighty-monitor only *counts*. Auto-heal *fixes*, by NAME.

### Step 1 — Go to project folder

```bash
cd ~/mini-ume
```

### Step 2 — Create v1

```bash
cat > auto-heal.sh << 'EOF'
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
EOF
```

Breakdown, no magic:

- `#!/bin/bash` = shebang, run this file with bash.
- `LOGFILE="$HOME/mini-ume/logs/heal.log"` = new log file, `heal.log`. Not `health.log` — separate project, separate notebook.
- `echo "========== Auto-heal: $(date) ==========" >> "$LOGFILE"` = title + timestamp.
  - `$(date)` = run `date`, put its output here.
  - `>>` = append to file, do not overwrite.
- `for NAME in mighty-web mighty-db; do` = LOOP. Do the next block twice.
  - First time, `NAME` = `mighty-web`.
  - Second time, `NAME` = `mighty-db`.
  - This avoids writing the same code twice.
- `RUNNING=$(docker inspect --format '{{.State.Running}}' "$NAME" 2>/dev/null)`
  - `docker inspect` = ask Docker for full details about one container.
  - `--format '{{.State.Running}}'` = "Don't give me the whole book, just give me one line: is it Running? Answer `true` or `false`."
  - `"$NAME"` = which container.
  - `2>/dev/null` = if container does not exist, throw the error away, we handle it below.
  - `RUNNING=$(...)` = save answer (`true` / `false` / empty) in box `RUNNING`.
- `if [ "$RUNNING" = "true" ]; then` = if answer is exactly `true`.
- `echo "✅ OK: $NAME is running"` = write OK.
- `elif [ "$RUNNING" = "false" ]; then` = otherwise, if answer is exactly `false` — container exists but stopped.
- `echo "⚠️ ALARM: ... trying to restart..."` = write alarm.
- `docker start "$NAME" >> "$LOGFILE" 2>&1` = wake it up, same container.
  - `>>` = write Docker's reply (`mighty-web`) into log too.
  - `2>&1` = send errors to same place as normal output, so they also land in the log.
- `echo "🩹 HEALED: restarted $NAME at $(date)"` = write HEALED + time. This is the proof auto-heal worked.
- `else` = otherwise — `RUNNING` is neither `true` nor `false`, it is empty. Container does not exist at all.
- `echo "❌ ERROR: $NAME does not exist"` = write error. We cannot heal what does not exist.
- `fi` = end if.
- `done` = end loop. Go back, do second container.
- `echo ""` = blank line.
- `echo "Auto-heal saved to $LOGFILE"` = print to screen, not to log.

### Step 3 — Make it runnable + test when healthy

```bash
chmod +x auto-heal.sh
./auto-heal.sh
cat ~/mini-ume/logs/heal.log
```

- `chmod +x auto-heal.sh` = give permission to run.
- `./auto-heal.sh` = run it. `./` = "in this folder".
- `cat` = show log.

Expected, both healthy:

```text
========== Auto-heal: ... ==========
✅ OK: mighty-web is running
✅ OK: mighty-db is running
```

### Step 4 — Real test: break it on purpose, watch it heal

Safe in VM. Never do this on real UME.

```bash
docker stop mighty-web
docker ps
./auto-heal.sh
docker ps
cat ~/mini-ume/logs/heal.log
```

What should happen:

1. `docker stop mighty-web` = stop web on purpose.
2. First `docker ps` = only 2 rows: `mighty-db` + `mighty-sleeper`. `mighty-web` gone.
3. `./auto-heal.sh` = script sees `mighty-web` = `false`, does `docker start mighty-web`.
4. Second `docker ps` = 3 rows again, `mighty-web` back Up.
5. `cat heal.log` shows:

```text
⚠️ ALARM: mighty-web is stopped - trying to restart...
mighty-web
🩹 HEALED: restarted mighty-web at ...
✅ OK: mighty-db is running
```

Day 2 = DONE. Self-healing by hand.

---

## Day 3 — Put auto-heal on cron

### The problem

v1 only runs when *we* type `./auto-heal.sh`. We want the computer to run it for us, every 2 minutes for testing, then every 5 minutes for real life.

### Step 1 — First attempt: crontab -e (and the lesson)

```bash
crontab -e
```

Add at bottom:

```bash
*/2 * * * * /home/mighty/mini-ume/auto-heal.sh
```

- `*/2` = every 2 minutes. `*` = every minute, `*/2` = every 2nd minute.
- `* * * *` = every hour, every day, every month, every weekday. No restriction.
- `/home/mighty/mini-ume/auto-heal.sh` = FULL path. Cron does not start in `~/mini-ume`, so it must be full path, or cron will not find it. Same rule as mighty-monitor.
- Save in nano: `Ctrl+O`, Enter, `Ctrl+X`.

Lesson learned in this project: `crontab -l` showed only ONE line afterwards — the mighty-monitor line. The auto-heal line did NOT save, because `Ctrl+X` alone = leave without saving. Always `Ctrl+O` first.

### Step 2 — Safer way: add without opening the editor

```bash
( crontab -l; echo "*/2 * * * * /home/mighty/mini-ume/auto-heal.sh" ) | crontab -
```

- `crontab -l` = read old list, the 1 mighty-monitor line.
- `;` = then do next thing.
- `echo "..."` = print new auto-heal line.
- `( ... )` = brackets = take BOTH outputs together — old line + new line — as one list.
- `| crontab -` = pipe that combined list back into cron as new crontab. `-` = read new list from what is piped, not from a file.

Run that command ONLY once. Running it twice = duplicate line = cron runs it twice.

### Step 3 — Verify

```bash
crontab -l
```

Should show exactly 2 lines:

```text
*/30 * * * * /home/mighty/mighty-monitor/health-check-v4.sh
*/2 * * * * /home/mighty/mini-ume/auto-heal.sh
```

### Step 4 — Hands-off test: break it, DON'T fix it

Do NOT run `./auto-heal.sh` yourself this time.

```bash
docker stop mighty-web
docker ps
```

First `docker ps` = 2 rows, web gone. Wait 2-3 minutes, do nothing.

Then:

```bash
docker ps
tail -20 ~/mini-ume/logs/heal.log
```

Actual proof from this project:

```text
========== Auto-heal: Thu Dec 10 06:52:01 PM WAT 2026 ==========
⚠️ ALARM: mighty-web is stopped - trying to restart...
mighty-web
🩹 HEALED: restarted mighty-web at Thu Dec 10 06:52:03 PM WAT 2026

========== Auto-heal: Thu Dec 10 06:54:02 PM WAT 2026 ==========
⚠️ ALARM: mighty-web is stopped - trying to restart...
mighty-web
🩹 HEALED: restarted mighty-web at Thu Dec 10 06:54:02 PM WAT 2026
```

- `06:52` → `06:54` = exactly 2 minutes apart. That is `*/2` cron.
- `06:39` earlier was by hand. `06:52` and `06:54` were cron, while nobody typed.
- Final `docker ps`: `mighty-web Up About a minute`.

Day 3 = DONE.

- Day 2: *you* run the doctor.
- Day 3: *the doctor runs itself*.

---

## Day 4 — auto-heal v2: Smart, Not Stubborn

### The problem with v1

v1 will restart `mighty-web` forever, even if it dies 100 times in a row. A real system should say:

> "I healed you 3 times already. Something is really broken. HUMAN, COME LOOK."

### The v2 rule

- Stopped? → Count it.
- 1st time → Heal it.
- 2nd time → Heal it.
- 3rd time → STOP. Write `NEEDS HUMAN`. Do NOT restart.
- Healthy again? → Reset counter to 0.

Why 3? If a service dies 3 times in a row, restarting again usually just hides a real bug — bad config, full disk, bad password. Heal twice, then shout for a human.

### How do we remember the count?

Cron runs the script fresh every time, so a normal variable dies when the script ends. We need a tiny file on disk that survives — one counter file per container:

```text
~/mini-ume/logs/mighty-web.fails  → contains just one number, like 2
~/mini-ume/logs/mighty-db.fails   → contains just one number, like 0
```

### Step 1 — Create v2 (keep v1 safe, do not overwrite it)

```bash
cd ~/mini-ume
cat > auto-heal-v2.sh << 'EOF'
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
EOF
```

New parts only, rest is same as v1:

- `LOGFILE="$HOME/mini-ume/logs/heal-v2.log"` = new log, `heal-v2.log`, so v1 proof and v2 proof do not mix.
- `COUNTFILE="$HOME/mini-ume/logs/$NAME.fails"` = first loop: `mighty-web.fails`, second loop: `mighty-db.fails`. `$NAME` changes, so file changes.
- `if [ ! -f "$COUNTFILE" ]; then` = `!` = NOT. `-f` = file exists. So: "if this counter file does NOT exist yet..."
- `echo 0 > "$COUNTFILE"` = create it with `0` inside. First ever run = 0 fails.
- `COUNT=$(cat "$COUNTFILE")` = `cat` = read file. `$(...)` = save that number in box `COUNT`.
- Healthy branch + `echo 0 > "$COUNTFILE"` = healthy = forget past failures. If web failed once yesterday, healed, and is healthy today, yesterday's 1 must not count toward today's 3. Healthy resets the streak.
- `COUNT=$((COUNT + 1))` = `$((...))` = do maths. Old count + 1 = new count. If file said `1`, now `COUNT` = `2`.
- `echo "$COUNT" > "$COUNTFILE"` = save new count back to disk. `>` = overwrite, not append. File always holds just one number. This is how count survives to next cron run.
- `if [ "$COUNT" -ge 3 ]; then` = `-ge` = greater than or equal. Numbers use `-ge`, not `=`. Text uses `=`, numbers use `-ge`, `-eq`, `-lt`.
- `echo "🚨 NEEDS HUMAN..."` = escalate. Notice: NO `docker start` in this branch. That is the whole point of v2. We refuse to heal.
- `else` = count is 1 or 2 → heal like v1, but log says `(fail 1/2)` or `(fail 2/2)` so you can see how close to limit you are.

### Step 2 — Make runnable + test the 3-strike logic

```bash
chmod +x auto-heal-v2.sh
```

Break web 3 times, on purpose, one at a time:

**Strike 1:**

```bash
docker stop mighty-web
./auto-heal-v2.sh
cat ~/mini-ume/logs/heal-v2.log
cat ~/mini-ume/logs/mighty-web.fails
```

Expected:

```text
⚠️ ALARM: mighty-web is stopped (fail 1/2) - trying to restart...
🩹 HEALED: restarted mighty-web ... (fail 1/2)
```

And `mighty-web.fails` contains `1`.

**Strike 2:**

```bash
docker stop mighty-web
./auto-heal-v2.sh
cat ~/mini-ume/logs/heal-v2.log
cat ~/mini-ume/logs/mighty-web.fails
```

Expected: `(fail 2/2)` + `HEALED`, fails file = `2`.

**Strike 3 — the important one:**

```bash
docker stop mighty-web
./auto-heal-v2.sh
docker ps
cat ~/mini-ume/logs/heal-v2.log
```

Expected:

```text
🚨 NEEDS HUMAN: mighty-web failed 3 times in a row - NOT restarting, check it manually
```

And `docker ps` = web is STILL stopped. Not healed. That is correct. v2 refused.

Actual proof from this project:

```text
========== Auto-heal v2: Thu Dec 10 07:18:57 PM WAT 2026 ==========
⚠️ ALARM: mighty-web is stopped (fail 1/2) - trying to restart...
🩹 HEALED: restarted mighty-web at Thu Dec 10 07:18:57 PM WAT 2026 (fail 1/2)
✅ OK: mighty-db is running (fail counter reset to 0)

========== Auto-heal v2: Thu Dec 10 07:19:39 PM WAT 2026 ==========
⚠️ ALARM: mighty-web is stopped (fail 2/2) - trying to restart...
🩹 HEALED: restarted mighty-web at Thu Dec 10 07:19:40 PM WAT 2026 (fail 2/2)
✅ OK: mighty-db is running (fail counter reset to 0)

========== Auto-heal v2: Thu Dec 10 07:20:04 PM WAT 2026 ==========
🚨 NEEDS HUMAN: mighty-web failed 3 times in a row - NOT restarting, check it manually
✅ OK: mighty-db is running (fail counter reset to 0)
```

**Reset test:**

```bash
docker start mighty-web
./auto-heal-v2.sh
cat ~/mini-ume/logs/mighty-web.fails
```

Expected: fails file back to `0`, log says `OK: mighty-web is running (fail counter reset to 0)`.

Actual proof: `mighty-web.fails` = `0` after manual start + run.

Day 4 = DONE.

### Step 3 — Put v2 on cron, retire v1

```bash
( crontab -l | grep -v "auto-heal.sh"; echo "*/5 * * * * /home/mighty/mini-ume/auto-heal-v2.sh" ) | crontab -
crontab -l
```

- `crontab -l | grep -v "auto-heal.sh"` = old list MINUS old v1 line. `grep -v` = show everything EXCEPT lines matching. That removes v1 without touching mighty-monitor.
- `; echo "*/5 ... auto-heal-v2.sh"` = add new v2 line, every 5 minutes.
  - `*/2` was for testing. `*/5` is for real life: still fast healing, much cleaner log.
- `| crontab -` = save combined list as new crontab.

Final `crontab -l`:

```text
*/30 * * * * /home/mighty/mighty-monitor/health-check-v4.sh
*/5 * * * * /home/mighty/mini-ume/auto-heal-v2.sh
```

---

## How To Check It Anytime (Cheat Commands)

```bash
# Are containers alive?
docker ps

# Is web answering?
curl -s localhost:8080 | head -5

# Is DB ready?
docker exec mighty-db pg_isready -U postgres

# What did auto-heal do?
cat ~/mini-ume/logs/heal-v2.log
tail -20 ~/mini-ume/logs/heal-v2.log

# How many failures in a row right now?
cat ~/mini-ume/logs/mighty-web.fails
cat ~/mini-ume/logs/mighty-db.fails

# Is cron armed?
crontab -l

# Manual heal run (for testing only, cron does it normally)
cd ~/mini-ume
./auto-heal-v2.sh
```

---

## Files To Upload To GitHub

Upload these to repo `mighty-linux/mini-ume`:

- `README.md` = this document
- `auto-heal.sh` = v1 script
- `auto-heal-v2.sh` = v2 script (live version)
- Screenshots: `docker ps` 3 containers, `HEALED`, `NEEDS HUMAN`, `crontab -l` 2 lines

Suggested repo steps:

1. Create new repo on GitHub: `mini-ume`, Public, Add README (or empty, then upload).
2. Upload `auto-heal.sh` + `auto-heal-v2.sh`.
3. Replace README with this document.
4. Add screenshots as proof.

---

## What I Learned (Mastery Notes)

1. `docker ps` only shows RUNNING containers. Stopped containers disappear from `ps`, they are not deleted.
2. `docker inspect --format '{{.State.Running}}'` is how a script asks "are you alive?" and gets a clean `true` / `false`.
3. `for NAME in ...` loop = do same check for many containers, without copy-paste.
4. `if / elif / else / fi` = three doors: healthy, stopped, does not exist. Every case handled.
5. `COUNT=$(cat file)` + `echo $COUNT > file` = how a script remembers across runs. Variables die, files survive.
6. `-ge` is for numbers, `=` is for text. Mixing them is a classic bug.
7. `Ctrl+O` saves in nano, `Ctrl+X` alone exits WITHOUT saving. Always check with `crontab -l`.
8. Cron needs FULL paths. It does not start in your folder.
9. A good monitor heals a little, then escalates. Healing forever hides real bugs.
10. Break-it-on-purpose in a VM is how you prove a system works. Never test by breaking real UME.

---

## Project 1 vs Project 2

|  | mighty-monitor (Project 1) | mini-ume (Project 2) |
| :--- | :--- | :--- |
| Job | Report | Fix |
| Runs | Every 30 min | Every 5 min |
| On failure | Writes `ALARM` | Writes `ALARM` + restarts |
| After 3 failures | Still just reports | Writes `NEEDS HUMAN`, stops restarting |
| Script | `health-check-v4.sh` | `auto-heal-v2.sh` |
| Log | `~/mighty-monitor/logs/health.log` | `~/mini-ume/logs/heal-v2.log` |

Together: one watches, one heals, both call a human when needed. That is a real mini monitoring + self-healing system.

---

Built by mighty-linux — learning Linux hands-on, one project at a time.
