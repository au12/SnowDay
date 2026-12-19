#!/bin/bash
# A throwaway Samba server for the share tests. Needs root (CI: sudo), smbd and smbpasswd.
#   samba-test-server.sh start   start it and print the SMB_TEST_* variables to export
#   samba-test-server.sh stop    stop it, as if the cable was pulled
#   samba-test-server.sh resume  start it again with the same files
#   samba-test-server.sh clean   stop it and delete everything
set -u
ROOT="${SMB_TEST_ROOT:-/tmp/snowday-samba}"
PORT="${SMB_TEST_PORT:-4455}"
USER_NAME="retro"
PASSWORD="hold-the-picture"
CONF="$ROOT/smb.conf"

write_conf() {
  mkdir -p "$ROOT"/{lock,state,cache,private,log,ncalrpc,share/games,share/readonly,share/private,share/tiny}
  chmod -R 0777 "$ROOT/share"
  cat > "$CONF" <<CONF
[global]
  workgroup = WORKGROUP
  server role = standalone server
  security = user
  map to guest = Bad User
  guest account = nobody
  smb ports = $PORT
  bind interfaces only = yes
  interfaces = lo 127.0.0.1
  log file = $ROOT/log/log.%m
  max log size = 2000
  log level = 3
  pid directory = $ROOT
  lock directory = $ROOT/lock
  state directory = $ROOT/state
  cache directory = $ROOT/cache
  private dir = $ROOT/private
  ncalrpc dir = $ROOT/ncalrpc
  passdb backend = tdbsam
  server min protocol = SMB2
  load printers = no
  disable spoolss = yes
  unix extensions = no
[games]
  path = $ROOT/share/games
  read only = no
  guest ok = yes
  force user = root
[readonly]
  path = $ROOT/share/readonly
  read only = yes
  guest ok = yes
[private]
  path = $ROOT/share/private
  read only = no
  guest ok = no
  valid users = $USER_NAME
  force user = root
[tiny]
  path = $ROOT/share/tiny
  read only = no
  guest ok = yes
  force user = root
CONF
}

start_daemon() {
  smbd --configfile="$CONF" --daemon --no-process-group >/dev/null 2>&1 || smbd -s "$CONF" -D
  for _ in $(seq 1 50); do
    if (exec 3<>/dev/tcp/127.0.0.1/"$PORT") 2>/dev/null; then return 0; fi
    sleep 0.1
  done
  echo "smbd did not start; see $ROOT/log" >&2
  return 1
}

stop_daemon() {
  if [ -f "$ROOT/smbd.pid" ]; then
    pid="$(cat "$ROOT/smbd.pid")"
    pkill -KILL -P "$pid" 2>/dev/null
    kill -KILL "$pid" 2>/dev/null
  fi
  pkill -KILL -f "smbd.*$CONF" 2>/dev/null
  for _ in $(seq 1 30); do
    if ! (exec 3<>/dev/tcp/127.0.0.1/"$PORT") 2>/dev/null; then return 0; fi
    sleep 0.1
  done
}

case "${1:-start}" in
  start)
    stop_daemon
    umount -l "$ROOT/share/tiny" 2>/dev/null
    rm -rf "$ROOT"
    write_conf
    id "$USER_NAME" >/dev/null 2>&1 || useradd -M -s /usr/sbin/nologin "$USER_NAME"
    printf '%s\n%s\n' "$PASSWORD" "$PASSWORD" | smbpasswd -c "$CONF" -s -a "$USER_NAME" >/dev/null 2>&1
    # A 2 MB filesystem behind the "tiny" share, to fill the disk for real. Skipped where mounting isn't allowed.
    TINY=0
    if mount -t tmpfs -o size=2m tmpfs "$ROOT/share/tiny" 2>/dev/null; then chmod 0777 "$ROOT/share/tiny"; TINY=1; fi
    echo "read-only file" > "$ROOT/share/readonly/hello.txt"
    start_daemon || exit 1
    echo "export SMB_TEST_HOST=127.0.0.1 SMB_TEST_PORT=$PORT SMB_TEST_USER=$USER_NAME SMB_TEST_PASSWORD=$PASSWORD SMB_TEST_TINY=$TINY SMB_TEST_FILES=$ROOT/share SMB_TEST_CONTROL=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
    ;;
  stop) stop_daemon ;;
  resume) start_daemon ;;
  clean)
    stop_daemon
    umount -l "$ROOT/share/tiny" 2>/dev/null
    rm -rf "$ROOT"
    ;;
  *) echo "usage: $0 start|stop|resume|clean" >&2; exit 2 ;;
esac
