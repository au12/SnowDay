#!/bin/bash
# A Samba server on a macOS CI runner, so the simulator can reach a real SMB share on 127.0.0.1.
# Uses Homebrew's Samba, not macOS's own file sharing. Needs sudo (CI runners have it without a password).
#   scripts/mac-samba.sh start <folder to share>   prints SNOWDAY_SMB=host:port/share once it answers
#   scripts/mac-samba.sh stop
set -uo pipefail
ROOT=/tmp/snowday-mac-samba
PORT=4455
USER_NAME="$(id -un)"
PASSWORD="hold-the-picture"
case "${1:-}" in
  start)
    share="$2"
    brew list samba > /dev/null 2>&1 || brew install samba > /dev/null 2>&1 || { echo "Homebrew's Samba wouldn't install" >&2; exit 1; }
    prefix="$(brew --prefix samba)"
    # Homebrew renames some of Samba's programs so they don't clash with macOS's own (samba-dot-org-smbd).
    smbd="$(find "$prefix/" \( -name smbd -o -name 'samba-dot-org-smbd' \) -type f -perm -u+x 2>/dev/null | head -1)"
    smbpasswd="$(find "$prefix/" \( -name smbpasswd -o -name 'samba-dot-org-smbpasswd' \) -type f -perm -u+x 2>/dev/null | head -1)"
    if [ -z "$smbd" ] || [ -z "$smbpasswd" ]; then
      echo "No smbd or smbpasswd under $prefix. Programs there:" >&2; find "$prefix/" -path '*bin/*' -type f 2>/dev/null | head -40 >&2; exit 1
    fi
    mkdir -p "$ROOT"/{lock,state,cache,private,log,ncalrpc,pid}
    cat > "$ROOT/smb.conf" <<CONF
[global]
  workgroup = WORKGROUP
  server role = standalone server
  security = user
  smb ports = $PORT
  bind interfaces only = yes
  interfaces = 127.0.0.1
  log file = $ROOT/log/log.%m
  log level = 3 auth:5 smb2:3
  pid directory = $ROOT/pid
  lock directory = $ROOT/lock
  state directory = $ROOT/state
  cache directory = $ROOT/cache
  private dir = $ROOT/private
  ncalrpc dir = $ROOT/ncalrpc
  passdb backend = tdbsam
  server min protocol = SMB2
  load printers = no
  disable spoolss = yes
  # macOS has no POSIX ACLs and its own extended-attribute names: keep Samba off both, or creating anything fails
  # with "access denied" even though the folder is writable.
  store dos attributes = no
  ea support = no
  nt acl support = no
  map acl inherit = no
  inherit acls = no
  create mask = 0666
  directory mask = 0777
[games]
  path = $share
  read only = no
  guest ok = no
  valid users = $USER_NAME
  force user = $USER_NAME
CONF
    printf '%s\n%s\n' "$PASSWORD" "$PASSWORD" | sudo "$smbpasswd" -c "$ROOT/smb.conf" -s -a "$USER_NAME" > /dev/null
    sudo "$smbd" -D -s "$ROOT/smb.conf"
    for _ in $(seq 1 30); do
      nc -z 127.0.0.1 $PORT 2> /dev/null && { echo "SNOWDAY_SMB=127.0.0.1:$PORT/games"; echo "SNOWDAY_SMB_USER=$USER_NAME"; echo "SNOWDAY_SMB_PASSWORD=$PASSWORD"; exit 0; }
      sleep 1
    done
    echo "smbd didn't answer on $PORT" >&2; tail -30 "$ROOT"/log/* >&2 2>/dev/null; exit 1
    ;;
  stop)
    sudo pkill -f "smbd.*$ROOT" 2> /dev/null; exit 0
    ;;
  *) sed -n 2,6p "$0"; exit 1 ;;
esac
