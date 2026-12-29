# Nightly unattended upgrades — cardassia is reachable from the internet.
# Mechanism and gotchas: modules/nixos/auto-upgrade.nix.
{ lib, private, ... }:

{
  imports = [ ../../modules/nixos/auto-upgrade.nix ];

  flexos.autoUpgrade = {
    enable = true;
    nixpkgsInput = "nixpkgs";
    branch = "nixos-26.11"; # bump together with flake.nix's nixpkgs input
  };

  # private.nix lives outside the repo (see flake.nix privateFor), so the
  # build needs --impure and must find flex's file although it runs as root.
  system.autoUpgrade.flags = [ "--impure" ];
  systemd.services.nixos-upgrade.environment.FLEXOS_PRIVATE_DIR =
    "/home/flex/.config/flexos-private";

  # Refuse to activate a system built from private.nix.example (placeholder
  # IP/gateway/hostnames → cardassia unreachable). Covers manual rebuilds
  # too. Override once with NIXOS_NO_CHECK=1 if ever really needed.
  system.preSwitchChecks.flexosPrivate = lib.mkIf (private.isExample or false) ''
    echo "cardassia was built from private.nix.example — ~/.config/flexos-private/cardassia.nix not found (missing --impure / FLEXOS_PRIVATE_DIR?). Refusing to switch." >&2
    exit 1
  '';

  # Container images (:latest) aren't touched by the NixOS upgrade:
  # podman-auto-update (daily, from the podman package) pulls newer images
  # for containers labelled io.containers.autoupdate=registry and restarts
  # their units — linkding (quadlet AutoUpdate=registry in linkding.nix) and
  # collabora (label in nextcloud.nix). It rolls back if the restart fails.
  systemd.timers.podman-auto-update.wantedBy = [ "timers.target" ];
}
