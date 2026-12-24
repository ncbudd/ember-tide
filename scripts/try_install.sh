#!/bin/sh
# For the checks on GitHub (needs real Docker): install Ember & Tide the way people do, with this checkout's installer and
# the image just built (tagged ghcr.io/ncbudd/ember-tide:latest), then make an account and change the bed in the app.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
export EMBERTIDE_RAW="file://$root" EMBERTIDE_DIR="$work/ember-tide"
trap 'st=$?; [ $st = 0 ] || (cd "$EMBERTIDE_DIR" && docker compose logs --no-color --tail 60) || true; (cd "$EMBERTIDE_DIR" && docker compose down) >/dev/null 2>&1 || true; exit $st' EXIT

echo "--- the command from the README"
sh < "$root/scripts/install.sh" | tee "$work/out"
link="$(sed -n 's/^ *\(http[^ ]*#setup=[^ ]*\)$/\1/p' "$work/out" | head -n 1)"
[ -n "$link" ] || { echo "no setup link was printed"; exit 1; }
base="${link%%/#*}"; code="${link##*#setup=}"

echo "--- doctor, and a second run that must change nothing"
cp "$EMBERTIDE_DIR/docker-compose.yml" "$work/before.yml"
(cd "$EMBERTIDE_DIR" && EMBERTIDE_DIR= sh install.sh doctor) | tee "$work/doctor"
sh "$root/scripts/install.sh"
cmp "$work/before.yml" "$EMBERTIDE_DIR/docker-compose.yml"

echo "--- the broker for a local bed: it starts with its rights dropped, and a message gets from the bed's port to the app's"
(cd "$EMBERTIDE_DIR" && EMBERTIDE_DIR= sh install.sh local-broker)
(cd "$EMBERTIDE_DIR" && docker compose exec -T mosquitto sh -c 'mosquitto_pub -p 1883 -t orion/test/out -r -m hello && mosquitto_sub -p 1884 -t orion/test/out -C 1 -W 10') | grep -q hello
[ "$(docker inspect -f '{{.RestartCount}}' ember-tide-mosquitto)" = 0 ]

call() { curl -fsS -b "$work/jar" -c "$work/jar" -H "X-Embertide: 1" -H "Content-Type: application/json" "$@"; }

echo "--- an account with the code from the link, then a bed chosen in the app: the server starts itself again"
pw="$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"
call -X POST "$base/api/auth/setup" -d "{\"username\":\"tester\",\"password\":\"$pw\",\"person\":\"p1\",\"setup_code\":\"$code\"}" > /dev/null
started="$(docker inspect -f '{{.State.StartedAt}}' ember-tide)"
call -X PUT "$base/api/bed-setup" -d '{"bed":"free-sleep","url":"http://127.0.0.1:9","anyway":true}' > "$work/put"
i=0
until [ "$(call "$base/api/bed-setup" 2>/dev/null | grep -c '"bed":"free-sleep","from":"app"')" = 1 ]; do
  i=$((i + 1)); [ "$i" -lt 40 ] || { echo "it didn't come back with the new bed"; cat "$work/put"; exit 1; }
  sleep 1
done
[ "$started" = "$(docker inspect -f '{{.State.StartedAt}}' ember-tide)" ] || { echo "the container itself restarted"; exit 1; }
[ "$(docker inspect -f '{{.RestartCount}}' ember-tide)" = 0 ]

echo "--- a backup made inside the read-only container, with a database that opens"
(cd "$EMBERTIDE_DIR" && EMBERTIDE_DIR= sh install.sh backup)
db="$(ls "$EMBERTIDE_DIR"/backups/*/embertide.db)"
python3 -c 'import sqlite3, sys; assert sqlite3.connect(sys.argv[1]).execute("PRAGMA integrity_check").fetchone() == ("ok",)' "$db"

echo "--- and it is still there after the container is made again"
(cd "$EMBERTIDE_DIR" && docker compose up -d --force-recreate embertide)
i=0; until call "$base/api/bed-setup" 2>/dev/null | grep -q '"bed":"free-sleep"'; do i=$((i + 1)); [ "$i" -lt 60 ] || exit 1; sleep 1; done
echo "--- a data folder owned by root, with a folder only another user may read, is handed back to the app's user"
(cd "$EMBERTIDE_DIR" && docker compose down)
# (the folder is not the helper's own, so reading it needs DAC_OVERRIDE: CHOWN alone would fail here)
docker run --rm -v "$EMBERTIDE_DIR/data:/data" busybox:1.37 sh -c 'mkdir -p /data/traces && chmod 700 /data/traces && touch /data/traces/x && chown -R 0:0 /data && chown 1000:1000 /data/traces'
(cd "$EMBERTIDE_DIR" && docker compose up -d)
i=0; until call "$base/api/bed-setup" 2>/dev/null | grep -q '"bed":"free-sleep"'; do i=$((i + 1)); [ "$i" -lt 60 ] || exit 1; sleep 1; done
[ "$(docker run --rm -v "$EMBERTIDE_DIR/data:/data" busybox:1.37 stat -c %u /data/traces/x)" = 1000 ]
echo "OK"
