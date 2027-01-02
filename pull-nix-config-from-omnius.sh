#!/usr/bin/env bash
# Usage: pull-nix-config-from-omnius.sh [--detail]
#
# Fetch commits that agents made on omnius (which cannot push to GitHub
# itself), show them for review, and only after a "y" take them over and push.
# Until then nothing but the remote-tracking branch omnius/master changes.
#
#   --detail   diff with moved lines colored differently, plus a list of
#              touched files that deserve a closer look (inputs, secrets, scripts)
#
# Review BEFORE answering y: omnius and cardassia deploy what is on GitHub
# every night (modules/nixos/auto-upgrade.nix).
set -euo pipefail

FLAKE="/home/flex/flexos"
URL="ssh://flex@omnius.tail58cb2.ts.net/home/flex/Dev/nixos-config"

DETAIL=""
case "${1:-}" in
  "") ;;
  --detail) DETAIL=1 ;;
  *) echo "Usage: $0 [--detail]" >&2; exit 2 ;;
esac

cd "$FLAKE"
if [ "$(git branch --show-current)" != "master" ]; then
  echo "ERROR: $FLAKE is not on branch master." >&2
  exit 1
fi

git pull --rebase --autostash
git remote get-url omnius >/dev/null 2>&1 || git remote add omnius "$URL"
git fetch omnius

# Fixed commit: what is reviewed is exactly what is taken over.
NEW=$(git rev-parse refs/remotes/omnius/master)
if git merge-base --is-ancestor "$NEW" master; then
  echo "Nothing new on omnius."
  exit 0
fi

git log --stat "master..$NEW"
if [ -n "$DETAIL" ]; then
  git diff --color-moved "master...$NEW"
  echo
  echo "Inputs, secrets and scripts touched:"
  SENSITIVE=$(git diff --stat "master...$NEW" -- flake.nix flake.lock secrets .sops.yaml '*.sh')
  echo "${SENSITIVE:- none}"
else
  git diff "master...$NEW"
fi

echo
echo "From omnius:"
git --no-pager log --oneline "master..$NEW"
if [ -n "$(git rev-list origin/master..master)" ]; then
  echo "Local commits that would be pushed as well:"
  git --no-pager log --oneline origin/master..master
fi
echo
read -r -p "Take over and push to GitHub? [y/N] " ANSWER || ANSWER=""
case "$ANSWER" in
  y|Y|yes|j|J|ja) ;;
  *) echo "Nothing taken over, nothing pushed."; exit 0 ;;
esac

if git merge-base --is-ancestor origin/master "$NEW"; then
  git rebase --autostash "$NEW"
else
  # omnius lacks commits that are already on GitHub: a rebase would rewrite
  # those and the push would be rejected.
  git merge --autostash --no-edit "$NEW"
fi
git push
