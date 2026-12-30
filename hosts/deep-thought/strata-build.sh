#!/usr/bin/env bash
# Builds the local strata image for the RX 7900 XTX (gfx1100) from the
# release's engine packages: main engine + shape engines glimmer (Muse-Glimmer)
# and q4-lite (Qwen4-35B-A3B). There is no published rocm-gfx110x image with
# Glimmer (newest is 0.2.22). Used by strata.nix (image tag below).
#
# Run on deep-thought as root:
#   scp hosts/deep-thought/strata-build.sh root@deep-thought.tail58cb2.ts.net:/var/lib/strata-build/build.sh
#   ssh root@deep-thought.tail58cb2.ts.net /var/lib/strata-build/build.sh
# To bump: change TAG/EV to a release that has all three *-hip-rx7900
# packages, rebuild, then update `image` in strata.nix.
set -euo pipefail
TAG=v0.2.42
EV=0.1.94
cd /var/lib/strata-build
[ -d src ] || git clone --depth 1 --branch "$TAG" https://github.com/niko1221/strata.git src
mkdir -p pkgs
args=()
for n in engine glimmer q4-lite; do
  a="strata-$n-$EV-linux-x86_64-hip-rx7900"
  [ -f "pkgs/$a.tar.gz" ] || curl -fL -o "pkgs/$a.tar.gz" "https://github.com/niko1221/strata/releases/download/$TAG/$a.tar.gz"
  [ -d "pkgs/$a" ] || { mkdir "pkgs/$a" && tar -xzf "pkgs/$a.tar.gz" -C "pkgs/$a"; }
  d=$(dirname "$(find "$PWD/pkgs/$a" -name engine-component.json | head -1)")
  if [ "$n" = engine ]; then args+=(--engine "$d"); else args+=(--shape-engine "$d"); fi
done
sh src/tools/docker/build.sh --flavor hip "${args[@]}" --tag "strata:${TAG#v}-rocm-gfx110x"
docker image ls strata
