#!/usr/bin/env bash
# Usage: rebuild-switch.sh [target]   (default target: current hostname)
#
#   caladan / giedi-prime  local flow: nh os switch
#   cardassia              on cardassia itself: same local flow (--impure for
#                          private.nix). From any other host: commit+push
#                          local changes, then ssh to cardassia and run
#                          rebuild-switch.sh there.
#   rura-penthe            remote build + deploy from caladan
#                          (nixos-rebuild switch --target-host) + attic push
#                          of the new rura-penthe closure. From any other
#                          host: abort — build on caladan, deploy from there.
#   omnius                 same as rura-penthe: build on caladan, deploy
#                          via nixos-rebuild switch --target-host, then
#                          attic push. From any other host: abort.
#   deep-thought           same as omnius (GPU workstation, not always on:
#                          woken via Wake-on-LAN first if it does not answer).
set -o pipefail

FLAKE="/home/flex/flexos"
TARGET="${1:-$HOSTNAME}"
HOST="$HOSTNAME"
LOG="$FLAKE/log/nixos-update-$TARGET.log"
DATE=$(date)

# Dispatch — same rules as update.sh (see the header there for the model:
# only caladan advances flake.lock; cardassia rebuilds locally as flex;
# rura-penthe is deployed from caladan).
MODE="local"
case "$TARGET" in
  "$HOST") MODE="local" ;;
  cardassia) MODE="cardassia-ssh" ;;
  rura-penthe|omnius|deep-thought)
    if [ "$HOST" != "caladan" ]; then
      echo "ERROR: $TARGET is built and deployed from caladan." >&2
      echo "  Run on caladan:  $0 $TARGET" >&2
      exit 1
    fi
    MODE="remote-deploy"
    ;;
  *)
    echo "Unknown target: '$TARGET'" >&2
    echo "Supported: caladan, giedi-prime, cardassia, rura-penthe, omnius, deep-thought" >&2
    echo "(locally on the respective host, cardassia/rura-penthe/omnius/deep-thought as above)" >&2
    exit 1
    ;;
esac

cd /home/flex/flexos

echo "Changes (git diff):"
echo "====================================================="
echo ""
echo
git diff
echo
# Only ask when there is something to commit (tracked files, like commit -a).
COMMIT_MSG=""
DIRTY=""
if ! git diff --quiet HEAD; then
  DIRTY=1
  read -r -e -p "Commit message [rebuild - $HOSTNAME]: " COMMIT_MSG || COMMIT_MSG=""
fi
COMMIT_MSG=${COMMIT_MSG:-"rebuild - $HOSTNAME"}
# A failed pull must abort: otherwise the rebuild silently re-applies the old
# checkout (cardassia 2026-12: empty forwarded ssh agent -> no GitHub access
# -> "rebuild" with DIFF 0 bytes since 2026-11-27, looked like success).
pushd $FLAKE
if ! git pull --rebase --autostash; then
  echo "ERROR: git pull in $FLAKE failed — aborting (not rebuilding a stale checkout)." >&2
  echo "  On cardassia: check the deploy key (git config core.sshCommand in ~/flexos) or the forwarded ssh-agent (ssh-add -l)." >&2
  exit 1
fi
[ -z "$DIRTY" ] || git commit -a -m "$COMMIT_MSG" || true
popd

PRIVATE_SYNC="$HOME/.config/flexos-private-sync"
[ -d "$PRIVATE_SYNC/.git" ] && (cd "$PRIVATE_SYNC" && git pull --rebase --autostash)

if [ "$MODE" = "cardassia-ssh" ]; then
  # Push first so cardassia's `git pull` inside its own rebuild-switch.sh
  # gets the latest state; gate the delegate on a full flake check.
  pushd $FLAKE
  if nix flake check --impure && git push; then
    popd
    echo "===== DELEGATE cardassia (ssh, flex@cardassia) ===== $(date)" >>"$LOG"
    # MagicDNS FQDN: the short name may resolve to a foreign host (wildcard
    # DNS on hotel WiFi). HostKeyAlias reuses the known_hosts entry.
    exec ssh -t -A -o HostKeyAlias=cardassia -o StrictHostKeyChecking=yes flex@cardassia.tail58cb2.ts.net '~/flexos/rebuild-switch.sh'
  else
    popd
    echo "nix flake check/push failed — skipping cardassia rebuild" >&2
    exit 1
  fi
fi

echo "===== REBUILD ($TARGET) ===== $DATE" >>$LOG

if [ "$MODE" = "remote-deploy" ]; then
  # MagicDNS FQDN: a short name may resolve to a foreign host (wildcard DNS on
  # hotel WiFi). Only the already known host key is accepted: wrong host = no connection.
  DEPLOY_HOST="$TARGET.tail58cb2.ts.net"
  SSH_OPTS=(-o "HostKeyAlias=$TARGET" -o StrictHostKeyChecking=yes)
  export NIX_SSHOPTS="${SSH_OPTS[*]}"
  # deep-thought suspends when idle (hosts/deep-thought/idle-suspend.nix):
  # wake it via magic packet (LAN only) and wait for ssh.
  if [ "$TARGET" = "deep-thought" ] && ! ssh "${SSH_OPTS[@]}" -o ConnectTimeout=5 -o BatchMode=yes "root@$DEPLOY_HOST" true 2>/dev/null; then
    echo "deep-thought not reachable — sending Wake-on-LAN" >&2
    nix shell nixpkgs#wakeonlan -c wakeonlan d8:5e:d3:58:12:74
    for _ in $(seq 1 24); do
      ssh "${SSH_OPTS[@]}" -o ConnectTimeout=5 -o BatchMode=yes "root@$DEPLOY_HOST" true 2>/dev/null && break
      sleep 5
    done
  fi
  # Remote build + deploy from caladan (server ⇒ switch), then push the new
  # closure to the attic cache for GC recovery / fast pulls.
  if ! nixos-rebuild switch --flake "$FLAKE#$TARGET" --target-host "root@$DEPLOY_HOST" | tee -a $LOG; then
    echo "Deploy to $TARGET failed" >&2
    exit 1
  fi
  TGL=$(nix eval --raw "$FLAKE#nixosConfigurations.$TARGET.config.system.build.toplevel")
  (setsid nix shell nixpkgs#attic-client -c attic push -j1 flexos "$TGL" >>"$LOG" 2>&1) &
  disown
  pushd $FLAKE && (nix flake check --impure && git push || echo "nix flake check failed — not pushing" >&2) && popd
  exit 0
fi

# Local flow (caladan / giedi-prime).
if ! nh os switch --impure $FLAKE --ask | tee -a $LOG; then
  echo "nh os switch failed — skipping flake check and push" >&2
  exit 1
fi
pushd $FLAKE && (nix flake check --impure && git push || echo "nix flake check failed — not pushing" >&2) && popd

# Push the new system closure to the attic cache (flexos, on cardassia) so
# openlogi, containerlab and pumpkin don't get rebuilt on giedi-prime and
# rura-penthe. Fire-and-forget in the background; failures must not abort.
(setsid nix shell nixpkgs#attic-client -c attic push -j1 flexos /run/current-system >>"$LOG" 2>&1) &
disown
