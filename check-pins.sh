#!/usr/bin/env bash
# check-pins.sh [--build] — report which pins/workarounds in this flake are
# still needed. Read-only: never edits anything, only prints a report.
#
# Each known workaround has a check below that tests its *cause* (the broken
# version is still current upstream, the patch is still applied, ...) against
# the LOCKED inputs, so run it after `nix flake update` (update.sh does).
# --build additionally test-builds the unpinned variant where a cheap check
# can't tell (slow: real builds).
#
# Adding a workaround? Add a check_* function here, next to its comment in
# the .nix file — otherwise it never gets reviewed again. The generic section
# at the end catches pins without a dedicated check.
#
# Output: OK-REMOVE (can go), NEEDED, RETRY (cause may be gone — test it),
# INFO.
set -uo pipefail

FLAKE="$(cd "$(dirname "$0")" && pwd)"
BUILD=0
[ "${1:-}" = "--build" ] && BUILD=1

red=$'\e[31m'; grn=$'\e[32m'; ylw=$'\e[33m'; dim=$'\e[2m'; rst=$'\e[0m'
report() { # status name detail
  local c
  case "$1" in OK-REMOVE) c=$grn ;; RETRY) c=$ylw ;; NEEDED) c=$red ;; *) c=$dim ;; esac
  printf '%s%-9s%s %-24s %s\n' "$c" "$1" "$rst" "$2" "$3"
}

# Evaluate a Nix expression with `f` = this flake (locked inputs).
nev() {
  nix eval --impure --raw --expr "let f = builtins.getFlake \"$FLAKE\"; u = f.inputs.nixpkgs-unstable.legacyPackages.x86_64-linux; s = f.inputs.nixpkgs.legacyPackages.x86_64-linux; in $1" 2>/dev/null
}

try_build() { # name installable...
  local name=$1; shift
  if nix build --no-link "$@" >/dev/null 2>&1; then
    report OK-REMOVE "$name" "unpinned build succeeded"
  else
    report NEEDED "$name" "unpinned build still fails"
  fi
}

# --- dedicated checks -------------------------------------------------------

# flake.nix input nixpkgs-ollama (caladan ollama-vulkan): 0.40.26 fetches
# shaderc at build time and fails in the sandbox.
check_ollama() {
  local v; v=$(nev 'u.ollama-vulkan.version')
  if [ "$v" = "0.40.26" ]; then
    report NEEDED nixpkgs-ollama "unstable ollama-vulkan still $v (broken version)"
  elif [ $BUILD = 1 ]; then
    try_build nixpkgs-ollama --impure --expr "(builtins.getFlake \"$FLAKE\").inputs.nixpkgs-unstable.legacyPackages.x86_64-linux.ollama-vulkan"
  else
    report RETRY nixpkgs-ollama "unstable ollama-vulkan now ${v:-?} (was 0.40.26) — try --build"
  fi
}

# flake.nix input containerlab pinned to 80224c6d (0.82.x): 0.83.0 broke the
# vendored go modules / vendorHash.
check_containerlab() {
  local latest
  latest=$(git ls-remote --tags --sort=-v:refname https://github.com/srl-labs/containerlab 'v*' 2>/dev/null \
    | grep -v '\^{}' | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+$' | head -1)
  if [ $BUILD = 1 ]; then
    try_build containerlab github:srl-labs/containerlab
  elif [ "$latest" = "v0.83.0" ]; then
    report NEEDED containerlab "latest release still $latest (HEAD failed 2026-12-29: vendorHash mismatch)"
  else
    report RETRY containerlab "new release ${latest:-?} — try --build"
  fi
}

# modules/home-manager/hermes-package.nix: strips hermes-agent's
# unconditional patchelf patch. Obsolete once hermes no longer applies it.
check_hermes_patchelf() {
  local src; src=$(nev 'f.inputs.hermes-agent.outPath')
  if [ -n "$src" ] && grep -q 'patchelf-fix-executable-header-load-overlap' "$src/nix/pm-packages.nix" 2>/dev/null; then
    report NEEDED hermes-patchelf "hermes-agent still applies the patch (unstable patchelf $(nev 'u.patchelf.version'))"
  else
    report OK-REMOVE hermes-patchelf "hermes-agent dropped the patch — delete hermes-package.nix"
  fi
}

# hosts/caladan/configuration.nix ath11kFirmwarePinned: linux-firmware
# 20261224 has a broken WCN6855 amss.bin (mhi -110). Compares the file of the
# locked linux-firmware version with the known-broken one.
check_ath11k_firmware() {
  local v sum
  v=$(nev 'u.linux-firmware.version')
  sum=$(set -o pipefail; curl -fsSL -m 60 "https://gitlab.com/kernel-firmware/linux-firmware/-/raw/$v/ath11k/WCN6855/hw2.0/amss.bin" 2>/dev/null \
    | sha256sum | cut -d' ' -f1) || sum=
  case "$sum" in
    3557a7dd8bc800dd844f06d7b24e31c091d9d7ea0e3bb96161adf0862a755de3)
      report NEEDED ath11k-firmware "linux-firmware $v still has the broken WCN6855 amss.bin" ;;
    e12b23ddc4b8d2d2a10a651a5d6fdcd00f60fcae884d2cf5dad17627211fcdfd)
      report OK-REMOVE ath11k-firmware "linux-firmware $v is back to the pinned amss.bin" ;;
    "") report INFO ath11k-firmware "could not fetch amss.bin of linux-firmware ${v:-?}" ;;
    *) report RETRY ath11k-firmware "linux-firmware $v has a new WCN6855 amss.bin — test without the pin" ;;
  esac
}

# Stable channel: a newer nixos-YY.MM than the nixpkgs input means the
# current one goes EOL ~1 month after that release. Also checks that
# cardassia's auto-upgrade branch matches.
check_stable_release() {
  local cur newest au
  cur=$(grep -oE 'github:nixos/nixpkgs/nixos-[0-9]+\.[0-9]+"' "$FLAKE/flake.nix" | grep -oE '[0-9]+\.[0-9]+' | head -1)
  newest=$(git ls-remote https://github.com/NixOS/nixpkgs 'refs/heads/nixos-[0-9]*' 2>/dev/null \
    | grep -oE 'nixos-[0-9]+\.[0-9]+$' | sort -V | tail -1 | cut -d- -f2)
  if [ -n "$newest" ] && [ "$cur" != "$newest" ]; then
    report NEEDED stable-release "nixpkgs input is nixos-$cur, nixos-$newest exists — upgrade before $cur goes EOL"
  else
    report INFO stable-release "nixos-$cur is the newest stable"
  fi
  au=$(grep -oE 'branch = "nixos-[0-9.]+"' "$FLAKE/hosts/cardassia/auto-upgrade.nix" | grep -oE '[0-9]+\.[0-9]+')
  [ "$au" != "$cur" ] && report NEEDED auto-upgrade "cardassia auto-upgrade branch nixos-$au ≠ flake nixos-$cur"
}

# hosts/cardassia/nextcloud.nix pins the Nextcloud major (one major per step).
check_nextcloud() {
  local pinned newest
  pinned=$(grep -oE 'pkgs\.nextcloud[0-9]+' "$FLAKE/hosts/cardassia/nextcloud.nix" | grep -oE '[0-9]+' | head -1)
  newest=$(nev 'with s.lib; toString (foldl max 0 (map (n: toInt (removePrefix "nextcloud" n))
    (filter (n: builtins.match "nextcloud[0-9]+" n != null) (attrNames s))))')
  if [ -n "$newest" ] && [ "$newest" -gt "${pinned:-0}" ]; then
    report INFO nextcloud "pinned nextcloud$pinned, stable has nextcloud$newest (upgrade one major at a time)"
  fi
}

# --- generic ----------------------------------------------------------------

# Inputs pinned to a commit in flake.nix (active lines only) and active
# overlays — anything not covered by a check above shows up here.
generic() {
  local known=" nixpkgs-ollama containerlab "
  grep -nE '^[^#]*github:[^/]+/[^/]+/[0-9a-f]{40}' "$FLAKE/flake.nix" | while IFS= read -r line; do
    local name; name=$(sed -E 's/^\s*([A-Za-z0-9_-]+)(\.url)?\s*=.*/\1/' <<<"${line#*:}")
    [[ "$name" == url* ]] && name=$(sed -n "$(( ${line%%:*} - 1 ))p" "$FLAKE/flake.nix" | grep -oE '[A-Za-z0-9_-]+' | head -1)
    [[ "$known" == *" $name "* ]] || report INFO "pin:$name" "commit-pinned input without a check (flake.nix:${line%%:*})"
  done
  grep -nE '^\s*\(import \./' "$FLAKE/overlays/default.nix" | while IFS= read -r line; do
    report INFO "overlay" "active: $(grep -oE '\./[A-Za-z0-9_-]+' <<<"$line") (overlays/default.nix:${line%%:*})"
  done
}

cd "$FLAKE" || exit 1
echo "== check-pins ($( [ $BUILD = 1 ] && echo with || echo without ) test builds) — locked inputs of $FLAKE"
check_stable_release
check_ollama
check_containerlab
check_hermes_patchelf
check_nextcloud
check_ath11k_firmware
generic

exit 0
