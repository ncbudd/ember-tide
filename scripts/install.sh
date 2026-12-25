#!/bin/sh
# Ember & Tide: install it with one command on a Raspberry Pi, a Linux machine or a Mac.
#
#   curl -fsSL https://raw.githubusercontent.com/ncbudd/ember-tide/main/scripts/install.sh | sh
#
# It checks Docker (and offers to install it on Linux), makes the folder ~/ember-tide with a Compose file in it, fills in
# your time zone, starts the server, waits until it is ready, and prints the address to open. Safe to run again: it never
# replaces an existing Compose file or touches your data.
#
# Later, from the same folder:   sh install.sh doctor     what is wrong, in plain words
#                                sh install.sh update     get the newest version
#                                sh install.sh code       show the setup link again
#                                sh install.sh backup     copy your data and keys to ./backups
#                                sh install.sh local-broker   start the broker for a fully local bed
#
# EMBERTIDE_DIR=/some/folder and EMBERTIDE_PORT=8791 change where it goes and its port.
set -u

RAW="${EMBERTIDE_RAW:-https://raw.githubusercontent.com/ncbudd/ember-tide/main}"    # another source: only for tests
DIR="${EMBERTIDE_DIR:-$HOME/ember-tide}"
PORT="${EMBERTIDE_PORT:-8790}"
WAIT="${EMBERTIDE_WAIT:-180}"
DOCKER="docker"
TTY="${EMBERTIDE_TTY:-/dev/tty}"                       # where questions are asked; another file only for tests
ZONEINFO="${EMBERTIDE_ZONEINFO:-/usr/share/zoneinfo}"

say() { printf '%s\n' "$*"; }
step() { printf '\n==> %s\n' "$*"; }
stop() { printf '\nStopped: %s\n' "$1" >&2; shift; for l in "$@"; do printf '  %s\n' "$l" >&2; done; exit 1; }

# The script itself comes in on stdin (curl | sh), so questions go to the terminal. No terminal = the answer is no.
ask() {
  [ -r "$TTY" ] && [ -w "$TTY" ] || return 1
  { printf '%s [y/N] ' "$1" >> "$TTY" && read -r a < "$TTY"; } 2>/dev/null || return 1
  case "$a" in [Yy]*) return 0 ;; *) return 1 ;; esac
}

as_root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }

# What to type so the person who ran this may use Docker without sudo.
docker_group() {
  u="${SUDO_USER:-$(id -un)}"
  if command -v sudo >/dev/null 2>&1; then printf 'sudo usermod -aG docker %s' "$u"; else printf "su -c '/usr/sbin/usermod -aG docker %s'" "$u"; fi
}
needs_64bit() { stop "This system is 32-bit, and Ember & Tide needs a 64-bit one." "On a Raspberry Pi 3, 4 or 5: put the 64-bit Raspberry Pi OS on the card, then run this command again."; }

find_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    if [ "$(uname -s)" = Darwin ]; then
      stop "Docker isn't installed on this Mac." "Install Docker Desktop from https://www.docker.com/products/docker-desktop/" "Open it once, wait until it says it is running, then run this command again."
    fi
    # before anything is installed: a 32-bit system can't run it whatever we do
    [ "$(getconf LONG_BIT 2>/dev/null)" = 32 ] && needs_64bit
    case "$(uname -m)" in armv6l|armv7l|i386|i686) needs_64bit ;; esac
    say "Docker isn't installed yet. Ember & Tide runs inside it."
    [ "$(id -u)" = 0 ] || command -v sudo >/dev/null 2>&1 || stop "Installing Docker needs an administrator, and this system has no 'sudo'." "Type 'su -' to become the administrator (root), then run this command again."
    if ask "Install Docker now, with Docker's own installer (get.docker.com)?"; then
      curl -fsSL https://get.docker.com -o "${TMPDIR:-/tmp}/get-docker.$$" || stop "Couldn't download Docker's installer." "Check this machine's internet connection and run the command again."
      as_root sh "${TMPDIR:-/tmp}/get-docker.$$"; got=$?
      rm -f "${TMPDIR:-/tmp}/get-docker.$$"
      [ "$got" = 0 ] || stop "Docker's installer didn't finish (its message is above)." "Follow https://docs.docker.com/engine/install/ for this system, then run this command again."
      [ "$(id -u)" = 0 ] || say "To use Docker without 'sudo' later, run: $(docker_group) and then log out and in."
    else
      stop "Docker is needed first." "Install it from https://docs.docker.com/engine/install/ and run this command again."
    fi
  fi
  if ! err="$(docker info 2>&1 >/dev/null)"; then
    if [ "$(uname -s)" != Darwin ] && command -v sudo >/dev/null 2>&1 && sudo docker info >/dev/null 2>&1; then
      DOCKER="sudo docker"
    elif [ "$(uname -s)" = Darwin ]; then
      stop "Docker is installed but not running." "Open Docker Desktop, wait until it says it is running, then run this command again."
    else
      case "$err" in *"ermission denied"*)
        stop "Your user isn't allowed to use Docker yet." "Run: $(docker_group)" "Then log out, log in again and run this command again." ;; esac
      if command -v systemctl >/dev/null 2>&1; then start="sudo systemctl enable --now docker"; else start="sudo service docker start"; fi
      stop "Docker is installed but not running." "Start it with: $start" "Then run this command again."
    fi
  fi
  $DOCKER compose version >/dev/null 2>&1 || stop "This Docker is too old: it has no 'docker compose'." "Update Docker: https://docs.docker.com/compose/install/"
  case "$($DOCKER version --format '{{.Server.Arch}}' 2>/dev/null)" in
    amd64|arm64|"") ;;
    *) needs_64bit ;;
  esac
}

# UTC under any of its names: almost never where the bed is. (Etc/GMT+5 and the like are other zones.)
is_utc() {
  case "$1" in
    UTC|UCT|GMT|Universal|Zulu|Greenwich|Etc/UTC|Etc/UCT|Etc/GMT|Etc/GMT0|Etc/GMT+0|Etc/GMT-0|Etc/Universal|Etc/Zulu|Etc/Greenwich) return 0 ;;
    *) return 1 ;;
  esac
}
# How to change the zone in .env: said the same way after an install and by the doctor.
zone_in_env() { printf 'To change it, put a line like TZ=America/New_York (your own zone) in %s/.env, then run: cd %s && %s compose up -d' "$DIR" "$DIR" "$DOCKER"; }
zone_ok() {
  case "$1" in *[!A-Za-z0-9_+/-]*|""|/*) return 1 ;; esac
  [ ! -d "$ZONEINFO" ] || [ -f "$ZONEINFO/$1" ]
}
# Ask for the zone when this machine doesn't know it. Prints the answer; nothing when there's no terminal or no answer.
ask_zone() {
  [ -r "$TTY" ] && [ -w "$TTY" ] || return 1
  for try in 1 2 3; do
    { printf '\nWhat is your time zone? Bedtimes use it, and this machine says %s.\nType it, like America/New_York or Europe/London, or press Enter to keep %s: ' "$1" "$1" >> "$TTY" && read -r a < "$TTY"; } 2>/dev/null || return 1
    a="$(printf '%s' "$a" | tr -d ' \r')"
    [ -n "$a" ] || return 1
    if zone_ok "$a"; then printf '%s' "$a"; return 0; fi
    { printf 'That is not a time zone name (try %s of 3). Capitals and the / matter.\n' "$try" >> "$TTY"; } 2>/dev/null
  done
  return 1
}
time_zone() {
  z=""
  command -v timedatectl >/dev/null 2>&1 && z="$(timedatectl show -p Timezone --value 2>/dev/null)"
  [ -n "$z" ] || z="$(cat /etc/timezone 2>/dev/null)"
  [ -n "$z" ] || z="$(readlink /etc/localtime 2>/dev/null | sed 's|.*zoneinfo/||')"
  case "$z" in *[!A-Za-z0-9_+/-]*|""|UTC) z="Etc/UTC" ;; esac
  if is_utc "$z"; then a="$(ask_zone "$z")" && z="$a"; fi
  printf '%s' "$z"
}

# curl's exit code 7 = nobody is listening there
# (--noproxy: a proxy set for this machine must not be asked about the machine itself)
port_free() { curl --noproxy '*' -s -o /dev/null --max-time 3 "http://127.0.0.1:$1/"; [ $? = 7 ]; }
healthy() { curl --noproxy '*' -fs --max-time 3 "http://127.0.0.1:$PORT/healthz" >/dev/null 2>&1; }
# (LC_ALL=C: a byte that isn't UTF-8 in .env is just a byte)
env_value() { LC_ALL=C sed -n "s/^export  *//; s/^$1=//p" "$DIR/.env" 2>/dev/null | tail -n 1 | LC_ALL=C tr -d "\"' \r"; }
# A setting written in the Compose file, as "NAME: value" or "- NAME=value".
compose_value() {
  sed -n -e "s/^ *$1: *\([^ #]*\).*/\1/p" -e "s/^ *- *[\"']\{0,1\}$1=\([^ #\"']*\).*/\1/p" "$DIR/docker-compose.yml" | head -n 1 | tr -d "\"'\r"
}
# The time zone the app gets: a fixed value in the Compose file, ${TZ:-default} filled in from .env, or .env handed over
# by env_file. ET_TZ wins. Nothing printed = not known from these two files.
used_zone() {
  from_file=""; grep -q '^ *env_file:' "$DIR/docker-compose.yml" && from_file=1
  v="$(compose_value ET_TZ)"
  if [ -z "$v" ] && [ -n "$from_file" ]; then v="$(env_value ET_TZ)"; fi
  [ -n "$v" ] || v="$(compose_value TZ)"
  if [ -z "$v" ] && [ -n "$from_file" ]; then v="$(env_value TZ)"; fi
  case "$v" in
    '${TZ:-'*'}') v="${v#??????}"; v="${v%?}"; e="$(env_value TZ)"; [ -n "$e" ] && v="$e" ;;
    '${TZ}') v="$(env_value TZ)"; [ -n "$v" ] || v="Etc/UTC" ;;
  esac
  printf '%s' "$v"
}
# (unset TZ: one exported in this shell would otherwise win over the Compose file and .env)
compose() { (cd "$DIR" && unset TZ && $DOCKER compose "$@"); }
# The zone first-run setup took from the browser, kept in the database. The app uses it when its own is UTC and ET_TZ
# isn't set. Nothing printed = none, or not known (server not running, or one from before this was added).
ZONE_PY='import json, os, sqlite3
db = os.path.join(os.environ.get("ET_DATA_DIR", "/data"), "embertide.db")
try:
    row = sqlite3.connect(db, timeout=5).execute("SELECT value FROM kv WHERE key=?", ("tz_choice",)).fetchone() if os.path.exists(db) else None
    zone = json.loads(row[0]) if row else ""
    print(zone if isinstance(zone, str) else "")
except Exception:
    pass'
setup_zone() {
  v="$(compose_value ET_TZ)"
  if [ -z "$v" ] && grep -q '^ *env_file:' "$DIR/docker-compose.yml"; then v="$(env_value ET_TZ)"; fi
  [ -z "$v" ] || return 0
  v="$(compose exec -T embertide python -c "$ZONE_PY" 2>/dev/null | head -n 1 | tr -d '\r')"
  case "$v" in ""|*[!A-Za-z0-9_+/-]*) ;; *) printf '%s' "$v" ;; esac
}
used_port() { sed -n 's/^ *- *"\([0-9][0-9]*\):8790".*/\1/p' "$DIR/docker-compose.yml" 2>/dev/null | head -n 1; }

# The broker's settings, which the Compose file mounts from ./deploy/mosquitto. Only missing files are fetched, so your
# own changes stay. The broker runs as its own user, so it has to be able to read them.
broker_files() {
  b="$DIR/deploy/mosquitto"
  mkdir -p "$b" 2>/dev/null || return 1
  for bf in acl acl-app acl-bed broker.conf mosquitto.conf; do
    # an earlier start without the files leaves empty folders where Docker expected them
    if [ -d "$b/$bf" ]; then rmdir "$b/$bf" 2>/dev/null || return 1; fi
    if [ ! -s "$b/$bf" ]; then
      if curl -fsSL "$RAW/deploy/mosquitto/$bf" -o "$b/.$bf.new" 2>/dev/null && mv "$b/.$bf.new" "$b/$bf"; then :
      else rm -f "$b/.$bf.new"; return 1; fi
    fi
    chmod a+r "$b/$bf" 2>/dev/null
  done
  chmod a+rx "$DIR/deploy" "$b" 2>/dev/null
  return 0
}

lan_ip() {
  ip=""
  command -v ip >/dev/null 2>&1 && ip="$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -n 1)"
  [ -n "$ip" ] || { command -v ipconfig >/dev/null 2>&1 && ip="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null)"; }
  [ -n "$ip" ] || ip="$(hostname -I 2>/dev/null | cut -d' ' -f1)"
  case "$ip" in *[!0-9.]*|"") ip="localhost" ;; esac
  printf '%s' "$ip"
}

address() { printf 'http://%s:%s' "$(lan_ip)" "$PORT"; }

# Add the "local-bed" profile to .env, so this and every later 'docker compose up' includes the broker.
broker_profile_on() {
  env="$DIR/.env"
  p="$(env_value COMPOSE_PROFILES)"
  case ",$p," in *,local-bed,*) return 0 ;; esac
  [ -f "$env" ] || (umask 077; : > "$env") || return 1
  rm -f "$env.new"
  # (the copy holds the same secrets, so only you may read it; writing back with cat keeps .env's owner and mode)
  (umask 077
    LC_ALL=C sed '/^COMPOSE_PROFILES=/d' "$env" > "$env.new" || exit 1
    [ -z "$(tail -c 1 "$env.new")" ] || echo >> "$env.new" || exit 1
    printf 'COMPOSE_PROFILES=%s\n' "${p:+$p,}local-bed" >> "$env.new") && cat "$env.new" > "$env"
  got=$?
  rm -f "$env.new"
  return "$got"
}

broker_answers() {
  n=0
  # (127.0.0.1, not "localhost": inside the container that name can mean ::1, where the broker doesn't listen)
  while ! why="$(compose --profile local-bed exec -T mosquitto nc -z 127.0.0.1 1883 2>&1)"; do
    n=$((n + 1)); [ "$n" -ge 10 ] && return 1
    sleep 2
  done
}

# so that a broker that doesn't work isn't left restarting
broker_remove() { compose --profile local-bed rm -sf mosquitto >/dev/null 2>&1; }

local_broker() {
  here
  yml="$DIR/docker-compose.yml"
  grep -q '^  mosquitto:' "$yml" || stop "Your docker-compose.yml has no 'mosquitto' service." "Copy it from $RAW/docker-compose.example.yml"
  # A broker with every right taken away (cap_drop) and started as root stops at once, so say it before starting it.
  # (without cap_drop, an older file without the line still works)
  broker="$(sed -n '/^  mosquitto:/,/^  [A-Za-z0-9_-]*:/p' "$yml")"
  if printf '%s\n' "$broker" | grep -q '^ *cap_drop:' && ! printf '%s\n' "$broker" | grep -q '^ *user:'; then
    stop "The broker can't start with this Compose file." "Your Compose file is an older one." 'Add this line under mosquitto:, with four spaces in front: user: "1883:1883"' "Then run this again."
  fi
  step "Getting the broker's settings"
  broker_files || stop "Couldn't put the broker's settings in $DIR/deploy/mosquitto." "Check this machine's internet connection." "If Docker made that folder, take it back with: sudo chown -R $(id -u) $DIR/deploy" "Then run this again."
  # switched on in .env only once it answers: a broker that can't start must not come along with every later update
  step "Starting the broker"
  if ! compose --profile local-bed up -d; then
    case ",$(env_value COMPOSE_PROFILES)," in *,local-bed,*) ;; *) broker_remove ;; esac    # (one already in use stays)
    stop "The broker didn't start (Docker's message is above)." "If it says port 1883 is already in use, another MQTT broker is running on this machine."
  fi
  if ! broker_answers; then
    compose --profile local-bed logs --no-color --tail 20 mosquitto 2>&1
    [ -z "$why" ] || say "$why"
    broker_remove
    stop "The broker isn't answering (its last lines are above)." "See $RAW/docs/troubleshooting.md"
  fi
  broker_profile_on || stop "Couldn't write $DIR/.env." "Add this line to it yourself: COMPOSE_PROFILES=local-bed"
  port=1884
  grep -q 'broker.conf' "$yml" || port=1883
  step "The broker is running"
  say "Next, to move the bed to it:"
  say "  1. In your router or DNS server, point dev.orionbed.com at $(lan_ip)."
  say "  2. Unplug the bed's control unit for ten seconds, then plug it in again."
  say "  3. In the app: Studio, Bed hub, Bed connection, 'Orion topper, fully local', address mqtt://mosquitto:$port"
  say ""
  say "Step by step, and how to go back: https://github.com/Ncbudd/ember-tide/blob/main/docs/bed-cutover.md"
  [ "$port" = 1884 ] || say "Your broker setup is an older one: see 'Securing the local broker' in docs/troubleshooting.md."
}

show_link() {
  code="$(compose exec -T embertide python -m embertide setup-code 2>/dev/null | sed -n 's/^First-time setup code: *//p' | tr -d '\r')"
  if [ -n "$code" ]; then
    say "Open this on your phone or computer, on the same home network:"
    say ""
    say "    $(address)/#setup=$code"
    say ""
    say "The setup code ($code) is already in that link. Next: make your account, then connect your bed."
  else
    say "Open this on your phone or computer, on the same home network:"
    say ""
    say "    $(address)"
  fi
}

# How to run this script again: the copy in the folder, or (when it couldn't be fetched) straight from GitHub.
again() {
  if [ -f "$DIR/install.sh" ]; then printf 'cd "%s" && sh install.sh %s' "$DIR" "$1"
  else printf 'curl -fsSL %s/scripts/install.sh | EMBERTIDE_DIR="%s" sh -s %s' "$RAW" "$DIR" "$1"; fi
}

wait_ready() {
  i=0
  while ! healthy; do
    i=$((i + 3)); [ "$i" -ge "$WAIT" ] && return 1
    sleep 3
  done
}

install() {
  step "Checking Docker"
  find_docker
  say "Docker is ready."

  step "Setting up $DIR"
  mkdir -p "$DIR" || stop "Couldn't make the folder $DIR." "Pick another one: EMBERTIDE_DIR=/some/folder in front of 'sh'."
  if [ -f "$DIR/docker-compose.yml" ]; then
    p="$(used_port)"; [ -n "$p" ] && PORT="$p"
    say "Already set up here: keeping your docker-compose.yml and your data."
  else
    if [ -n "$($DOCKER ps -aq --filter 'name=^/?ember-tide$' 2>/dev/null)" ]; then
      stop "Ember & Tide is already installed on this machine, in another folder." "Go to that folder (cd) and run: curl -fsSL $RAW/scripts/install.sh | sh -s doctor"
    fi
    if ! port_free "$PORT"; then
      old="$PORT"
      for p in 8791 8792 8793 8794 8795; do if port_free "$p"; then PORT="$p"; break; fi; done
      [ "$PORT" = "$old" ] && stop "Port $old is in use by something else on this machine." "Pick a free one: EMBERTIDE_PORT=9790 in front of 'sh'."
      say "Port $old is in use by something else, so Ember & Tide gets $PORT."
    fi
    tz="$(time_zone)"
    curl -fsSL "$RAW/docker-compose.example.yml" -o "$DIR/.compose.new" || { rm -f "$DIR/.compose.new"; stop "Couldn't download the Compose file from GitHub." "Check this machine's internet connection and run the command again."; }
    sed -e 's|^\( *TZ:\) ${TZ:-[^}]*}|\1 ${TZ:-'"$tz"'}|' -e "s|^\( *TZ:\) [^\$ #][^ #]*|\1 $tz|" -e "s|\"8790:8790\"|\"$PORT:8790\"|" "$DIR/.compose.new" > "$DIR/docker-compose.yml"
    rm -f "$DIR/.compose.new"
    say "Time zone: $tz"
    is_utc "$tz" && say "That may be wrong, and your bedtimes use it. $(zone_in_env)"
  fi

  get_script          # every time: an older copy in the folder does not know the newer words
  broker_files || say "Couldn't get the broker's settings. Only a fully local bed needs them; to try again: $(again local-broker)"

  step "Downloading and starting Ember & Tide (a few minutes the first time)"
  compose up -d || { say ""; doctor_body; exit 1; }

  step "Waiting until it is ready"
  wait_ready || { say "It isn't answering yet."; doctor_body; exit 1; }

  step "Ember & Tide is running"
  show_link
  say ""
  say "Something not working later?  $(again doctor)"
}

# One plain answer for each thing that commonly goes wrong. Reads only.
doctor_body() {
  bad=0
  hint() { bad=1; printf '\n  ! %s\n' "$1"; shift; for l in "$@"; do printf '    %s\n' "$l"; done; }
  step "Checking"
  log="$(compose logs --no-color --tail 300 embertide 2>&1)"
  state="$($DOCKER inspect -f '{{.State.Status}}' ember-tide 2>/dev/null)"
  # Only a server that isn't up: in a healthy one these lines are left over from an earlier start.
  if [ "$state" != running ] || ! healthy; then
    case "$log" in *"can't write to its data folder"*)
      hint "It can't write to its data folder." "Fix it with: sudo chown -R 1000:1000 $DIR/data" "Then: cd $DIR && $DOCKER compose up -d" ;; esac
    case "$log" in *" is required for the "*|*"isn't a known bed driver"*)
      hint "A bed setting in docker-compose.yml isn't complete:" "$(printf '%s\n' "$log" | grep -e ' is required for the ' -e "isn't a known bed driver" | tail -n 1 | sed 's/^[^|]*| *//')" "Easiest: put '# ' in front of the ET_BED line in docker-compose.yml and choose the bed in the app (Studio, Bed hub)." ;; esac
  fi
  if [ -z "$state" ]; then
    hint "Ember & Tide hasn't been started on this machine." "Start it with: cd $DIR && $DOCKER compose up -d" "If that says a port is already allocated: change \"$PORT:8790\" to \"8791:8790\" in docker-compose.yml."
  elif [ "$state" != running ]; then
    [ "$bad" = 1 ] || hint "It stopped (state: $state). The last lines of its log:" "$(printf '%s\n' "$log" | tail -n 5)"
  elif ! healthy; then
    hint "It is running but not answering yet." "Give it a minute and run this again. A slow SD card can take a few minutes the first time."
  fi
  z="$(used_zone)"
  # a server left on UTC takes the zone from the browser at first-run setup: then that one counts
  if [ -n "$z" ] && is_utc "$z" && [ "$state" = running ]; then picked="$(setup_zone)"; [ -z "$picked" ] || z="$picked"; fi
  if [ -n "$z" ] && is_utc "$z"; then
    # a zone written into the Compose file wins over .env, so then that line is the one to change
    line=""; [ -n "$(compose_value ET_TZ)" ] && line=ET_TZ
    if [ -z "$line" ]; then case "$(compose_value TZ)" in ""|'${TZ'*) ;; *) line=TZ ;; esac; fi
    if [ -z "$line" ]; then fix="$(zone_in_env)"
    else fix="Change the $line line in $DIR/docker-compose.yml to your own zone, for example America/New_York, then run: cd $DIR && $DOCKER compose up -d"; fi
    if [ "$line" = ET_TZ ]; then hint "The time zone is UTC, so bedtimes are probably hours off." "$fix"
    else hint "The time zone is UTC, so bedtimes are probably hours off." "$fix" "(Not set up in the browser yet? Setup takes the zone from your phone or computer, and this goes away.)"; fi
  fi
  if [ "$bad" = 0 ]; then
    say "Everything looks fine on this machine."
    show_link
    say ""
    say "Can't open that address from your phone? The phone has to be on the same home network (not a guest network, no VPN)."
  fi
  return "$bad"
}

# A copy of this script next to the Compose file, fetched whole and checked before it takes an old one's place.
get_script() {
  new="$DIR/.install.new"
  if curl -fsSL "$RAW/scripts/install.sh" -o "$new" 2>/dev/null && [ "$(tail -n 1 "$new")" = 'main "$@"' ] && sh -n "$new" 2>/dev/null; then
    mv "$new" "$DIR/install.sh"
  fi
  rm -f "$new"
}

# A Compose file without comments, the time zone and the web port: what is left is worth telling apart.
plain_compose() {
  sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]]#.*$//' -e 's/[[:space:]]*$//' -e '/^$/d' -e 's/^\( *TZ:\).*/\1/' -e 's/"[0-9]*:8790"/"8790:8790"/' "$1"
}
compose_news() {
  new="$DIR/.compose.new"
  if curl -fsSL "$RAW/docker-compose.example.yml" -o "$new" 2>/dev/null && [ "$(plain_compose "$new")" != "$(plain_compose "$DIR/docker-compose.yml")" ]; then
    say ""
    say "Note: your docker-compose.yml is different from the current example. Yours was not changed."
    say "To see what's new, compare it with $RAW/docker-compose.example.yml"
  fi
  rm -f "$new"
}

update() {
  here
  step "Getting the newest version"
  compose pull || stop "Couldn't download the newest version (Docker's message is above), so nothing was changed." "The one you have keeps running. Check this machine's internet connection and run this again."
  if compose up -d && wait_ready; then say "Up to date and running."; else doctor_body; exit 1; fi
  get_script
  compose_news
}

# Runs inside the container, as the app's own user: a consistent copy of the database (the server may be writing to it)
# and the key files, as a tar on stdout. So it works whoever owns the data folder on this machine.
BACKUP_PY='import os, sqlite3, sys, tarfile, tempfile
data = os.environ.get("ET_DATA_DIR", "/data")
db = os.path.join(data, "embertide.db")
if not os.path.exists(db):
    sys.exit("There is no database in the data folder yet: nothing to back up.")
fd, tmp = tempfile.mkstemp(prefix=".backup-", suffix=".db", dir=data)
os.close(fd)
try:
    src, dst = sqlite3.connect(db, timeout=30), sqlite3.connect(tmp)
    src.backup(dst)
    dst.close()
    src.close()
    with tarfile.open(fileobj=sys.stdout.buffer, mode="w|") as tar:
        tar.add(tmp, "embertide.db")
        for name in ("vapid-private.pem", "cloud-secret.key", "fcm-service-account.json"):
            if os.path.exists(os.path.join(data, name)):
                tar.add(os.path.join(data, name), name)
finally:
    os.remove(tmp)'

backup() {
  here
  stamp="$(date +%Y-%m-%d_%H%M%S)"
  out="$DIR/backups/$stamp"
  (umask 077; mkdir -p "$out") || stop "Couldn't make the folder $out." "Check that $DIR is yours: ls -ld \"$DIR\""
  step "Backing up"
  if [ "$($DOCKER inspect -f '{{.State.Status}}' ember-tide 2>/dev/null)" = running ]; then how="exec -T"; else how="run --rm --no-deps -T"; fi
  # shellcheck disable=SC2086  # $how is several words
  if ! { (umask 077; compose $how embertide python -c "$BACKUP_PY" > "$out/backup.tar") && (cd "$out" && tar -xof backup.tar && rm -f backup.tar); }; then
    rm -rf "$out"
    stop "The backup didn't work (the message is above). Nothing was changed." "Try: $(again doctor)"
  fi
  owner="$(ls -ldn "$DIR/data" 2>/dev/null | awk '{print $3 ":" $4}')"
  say "Saved in $out"
  say "It holds your sleep data and keys: keep a copy on another computer, and keep it private."
  say ""
  say "To put it back:"
  # each step only after the one before it worked. The current database is kept first. "cp -r folder/." also works when
  # only root may look into backups (a backup made with sudo), where "folder/*" would not.
  say "  cd \"$DIR\" && $DOCKER compose stop embertide &&"
  say "  sudo cp data/embertide.db data/embertide.db.before-restore &&"
  say "  sudo rm -f data/embertide.db.before-restore-wal &&"
  say "  { [ ! -f data/embertide.db-wal ] || sudo cp data/embertide.db-wal data/embertide.db.before-restore-wal; } &&"
  say "  sudo rm -f data/embertide.db-wal data/embertide.db-shm &&"
  say "  sudo cp -r backups/$stamp/. data/ &&"
  say "  sudo chown -R ${owner:-1000:1000} data &&"
  say "  $DOCKER compose start embertide"
}

here() {
  # without EMBERTIDE_DIR, the folder you're standing in comes before ~/ember-tide
  if [ -z "${EMBERTIDE_DIR:-}" ] && grep -Eq '^[[:space:]]+embertide:' ./docker-compose.yml 2>/dev/null; then DIR="$PWD"; fi
  [ -f "$DIR/docker-compose.yml" ] || stop "Ember & Tide isn't set up in $DIR." "Run this from its folder, or put EMBERTIDE_DIR=/its/folder in front."
  p="$(used_port)"; [ -n "$p" ] && PORT="$p"
  find_docker
}

main() {
  command -v curl >/dev/null 2>&1 || stop "This needs 'curl'." "Install it, for example with: sudo apt install curl"
  case "${1:-install}" in
    install) install ;;
    doctor) here; doctor_body ;;
    update) update ;;
    code) here; show_link ;;
    backup) backup ;;
    local-broker) local_broker ;;
    *) stop "Unknown word '$1'." "Use: sh install.sh [doctor | update | code | backup | local-broker]" ;;
  esac
}

main "$@"
