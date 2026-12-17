#!/usr/bin/env bash
# Nightly update: 1) docker containers  2) OS (apt or dnf)  3) reboot (only if needed)
# Writes a log per run with old and new versions to /var/log/nightly-update/
set -uo pipefail
source /etc/nightly-update.env   # PUSHOVER_TOKEN, PUSHOVER_USER, DOCKCHECK, DC_USER
# Always use the system daemon: DC_USER may have a docker context for a (rootless) daemon (docker01)
export DOCKER_HOST=unix:///var/run/docker.sock

if command -v apt-get >/dev/null; then PM=apt
elif command -v dnf >/dev/null; then PM=dnf
else echo "No supported package manager (apt or dnf) found" >&2; exit 1; fi

HOST=$(hostname)
LOGDIR=/var/log/nightly-update
mkdir -p "$LOGDIR"; chmod 750 "$LOGDIR"
RUNLOG="$LOGDIR/$(date +%F_%H%M).log"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
strip() { sed -r 's/\x1b\[[0-9;]*[A-Za-z]//g; s/\r//g'; }
log() { printf '%s\n' "$*" | tee -a "$RUNLOG"; }

push() { # title, message, priority (default -1 = silent notification)
  curl -fsS --max-time 20 \
    --form-string "token=$PUSHOVER_TOKEN" --form-string "user=$PUSHOVER_USER" \
    --form-string "title=$1" --form-string "message=${2:0:1000}" \
    --form-string "priority=${3:--1}" https://api.pushover.net/1/messages.json >/dev/null || true
}

# --- snapshots and comparison ---
snap_docker() { # name | image | image-id | digest(s) | version label
  command -v docker >/dev/null || return 0
  local n id dig ver
  docker ps -a --format '{{.Names}}' | sort | while read -r n; do
    id=$(docker inspect -f '{{.Image}}' "$n")
    dig=$(docker image inspect -f '{{join .RepoDigests ","}}' "$id" 2>/dev/null)
    ver=$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.version"}}' "$id" 2>/dev/null)
    printf '%s\t%s\t%s\t%s\t%s\n' "$n" "$(docker inspect -f '{{.Config.Image}}' "$n")" \
      "${id#sha256:}" "${dig:--}" "${ver:--}"
  done
}
diff_docker() {
  awk -F'\t' 'NR==FNR{o[$1]=$0;next}
    { n=$1
      if(!(n in o)) printf "NEW     %s: %s  id=%s\n",n,$2,substr($3,1,12)
      else { split(o[n],a,"\t")
        if(a[3]!=$3) printf "UPDATE  %s (%s)\n    old:   id=%s version=%s\n           digest=%s\n    new:   id=%s version=%s\n           digest=%s\n",n,$2,substr(a[3],1,12),a[5],a[4],substr($3,1,12),$5,$4
        delete o[n] } }
    END{ for(n in o){ split(o[n],a,"\t"); printf "REMOVED %s (%s) id=%s\n",n,a[2],substr(a[3],1,12) } }' "$1" "$2"
}
snap_pkgs() {
  case "$PM" in
    apt) dpkg-query -W -f='${Package}:${Architecture}\t${Version}\n' | sort ;;
    dnf) rpm -qa --qf '%{NAME}.%{ARCH}\t%{VERSION}-%{RELEASE}\n' | sort ;;
  esac
}
diff_pkgs() {
  awk -F'\t' 'NR==FNR{o[$1]=$2;next}
    { if(!($1 in o)) printf "NEW     %s %s\n",$1,$2
      else { if(o[$1]!=$2) printf "UPDATE  %s: %s -> %s\n",$1,o[$1],$2; delete o[$1] } }
    END{ for(p in o) printf "REMOVED %s %s\n",p,o[p] }' "$1" "$2" | sort
}

log "nightly-update $HOST  $(date '+%F %T')"
DFAIL=0; OFAIL=0

# 1) Docker containers
log ""; log "== 1. Docker containers (dockcheck) =="
snap_docker >"$TMP/d.before"
if [ -x "$DOCKCHECK" ]; then
  runuser -u "$DC_USER" -- "$DOCKCHECK" -a -p -I -u >"$TMP/dockcheck.out" 2>&1 || DFAIL=1
else
  echo "dockcheck not found: $DOCKCHECK" >"$TMP/dockcheck.out"; DFAIL=1
fi
snap_docker >"$TMP/d.after"
diff_docker "$TMP/d.before" "$TMP/d.after" >"$TMP/d.diff"
NC=$(grep -c '^UPDATE' "$TMP/d.diff")
log "Changes ($NC updated):"
[ -s "$TMP/d.diff" ] && log "$(cat "$TMP/d.diff")" || log "  none"
log "Rollback tip: 'docker pull <image>@<old digest>', put that digest in the compose file and run 'docker compose up -d'."
log "(dockcheck -p prunes old images, so the digest is the way back)"
log ""; log "--- dockcheck output ---"; strip <"$TMP/dockcheck.out" >>"$RUNLOG"

# 2) OS updates
log ""; log "== 2. OS updates ($PM) =="
snap_pkgs >"$TMP/o.before"
case "$PM" in
  apt)
    export DEBIAN_FRONTEND=noninteractive
    {
      apt-get update &&
      apt-get -y -o Dpkg::Options::=--force-confold dist-upgrade &&
      apt-get -y autoremove --purge
    } >"$TMP/os.out" 2>&1 || OFAIL=1
    # old .deb files are kept for 30 days in /var/cache/apt/archives (rollback: dpkg -i / apt install pkg=version)
    find /var/cache/apt/archives -maxdepth 1 -name '*.deb' -mtime +30 -delete 2>/dev/null ;;
  dnf)
    # No autoremove on purpose: on dnf it can remove packages that were installed as dependencies by hand.
    dnf -y upgrade --refresh >"$TMP/os.out" 2>&1 || OFAIL=1 ;;
esac
snap_pkgs >"$TMP/o.after"
diff_pkgs "$TMP/o.before" "$TMP/o.after" >"$TMP/o.diff"
NP=$(grep -c '^UPDATE' "$TMP/o.diff")
log "Changes ($NP updated):"
[ -s "$TMP/o.diff" ] && log "$(cat "$TMP/o.diff")" || log "  none"
case "$PM" in
  apt) log "Rollback tip: 'apt install package=old-version' (or 'dpkg -i /var/cache/apt/archives/<package>_<old-version>.deb' while the file is still there)." ;;
  dnf) log "Rollback tip: 'dnf history undo last' (or 'dnf downgrade package')." ;;
esac
log ""; log "--- $PM output ---"; strip <"$TMP/os.out" >>"$RUNLOG"

# 3) Reboot needed? apt: reboot-required, new kernel or microcode according to needrestart.
#    dnf: needs-restarting -r (package dnf-utils), else compare newest installed kernel with the running one.
NEED=0; WHY=""
[ -f /var/run/reboot-required ] && { NEED=1; WHY="reboot-required"; }
if [ "$PM" = dnf ]; then
  if command -v needs-restarting >/dev/null; then
    needs-restarting -r >/dev/null 2>&1 || { NEED=1; WHY="needs-restarting"; }
  else
    LATEST=$(rpm -q kernel --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' 2>/dev/null | sort -V | tail -n1)
    [ -n "$LATEST" ] && [ "$LATEST" != "$(uname -r)" ] && { NEED=1; WHY="kernel"; }
  fi
elif command -v needrestart >/dev/null; then
  NR=$(needrestart -b 2>/dev/null)
  case "$(sed -n 's/^NEEDRESTART-KSTA: //p' <<<"$NR")" in 2|3) NEED=1; WHY="$WHY kernel";; esac
  case "$(sed -n 's/^NEEDRESTART-UCSTA: //p' <<<"$NR")" in 2|3) NEED=1; WHY="$WHY microcode";; esac
else
  LATEST=$(ls -1 /boot/vmlinuz-* 2>/dev/null | sed 's|.*/vmlinuz-||' | sort -V | tail -n1)
  [ -n "$LATEST" ] && [ "$LATEST" != "$(uname -r)" ] && { NEED=1; WHY="kernel"; }
fi
log ""; log "== 3. Reboot =="
log "$([ $NEED -eq 1 ] && echo "Reboot needed (${WHY# })" || echo "No reboot needed")"

# 4) Summary
UPD=$(awk '/^UPDATE/{print $2}' "$TMP/d.diff" | paste -sd, -)
MSG="Containers: $([ $DFAIL -eq 0 ] && echo OK || echo FAILED), $NC updated${UPD:+ ($UPD)}
OS: $([ $OFAIL -eq 0 ] && echo OK || echo FAILED), $NP packages updated
$([ $NEED -eq 1 ] && echo "Reboot in 1 min (${WHY# })" || echo "No reboot needed")
Log: $RUNLOG"
if [ $DFAIL -ne 0 ] || [ $OFAIL -ne 0 ]; then
  push "❌ $HOST update failed" "$MSG
$([ $DFAIL -ne 0 ] && strip <"$TMP/dockcheck.out" | tail -n 6)
$([ $OFAIL -ne 0 ] && strip <"$TMP/os.out" | tail -n 4)" -1
else
  push "✅ $HOST updated" "$MSG" -1
fi

find "$LOGDIR" -name '*.log' -mtime +90 -delete 2>/dev/null
if [ $NEED -eq 1 ]; then
  log "Reboot started $(date '+%T')"
  sync; systemctl reboot
fi
