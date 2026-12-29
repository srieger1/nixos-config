# Unattended nightly upgrades (the NixOS counterpart to Debian/Ubuntu's
# unattended-upgrades), for the always-on hosts.
#
# The host builds its config straight from GitHub (what's pushed to master)
# and overrides ONLY the nixpkgs input with the current channel head:
#   - no lock file on the host, no bot commits in the repo: --override-input
#     is per-invocation and never written anywhere;
#   - every other input (home-manager, sops-nix, llm-agents, ...) stays at the
#     repo's flake.lock, which update.sh keeps advancing as before;
#   - nixos-XX.YY / nixos-unstable channels only move once Hydra's tested
#     jobset is green, so each night picks up a tested commit.
# home-manager etc. `follows` the overridden input, so they build against it.
#
# Gotchas:
#   - Unpushed changes are NOT deployed — and a manual deploy of unpushed
#     commits gets reverted to origin/master the next night. Push first
#     (rebuild-switch.sh/update.sh do).
#   - A manual deploy from caladan rolls nixpkgs back to the repo's lock until
#     the next nightly run. Harmless, just don't be surprised.
#   - Container images (:latest) are not covered — see podman-auto-update in
#     hosts/cardassia.
{ config, lib, ... }:

let
  cfg = config.flexos.autoUpgrade;
in
{
  options.flexos.autoUpgrade = {
    enable = lib.mkEnableOption "nightly unattended upgrades from the GitHub flake";
    nixpkgsInput = lib.mkOption {
      type = lib.types.str;
      default = "nixpkgs";
      description = "Flake input this host's nixpkgs comes from (nixpkgs or nixpkgs-unstable).";
    };
    branch = lib.mkOption {
      type = lib.types.str;
      example = "nixos-26.05";
      description = "nixpkgs channel branch to override nixpkgsInput with.";
    };
  };

  config = lib.mkIf cfg.enable {
    system.autoUpgrade = {
      enable = true;
      flake = "github:srieger1/nixos-config#${config.networking.hostName}";
      flags = [
        "--override-input" cfg.nixpkgsInput "github:nixos/nixpkgs/${cfg.branch}"
        "-L"
      ];
      # --upgrade only refreshes nix-channels, which flakes don't use.
      upgrade = false;
      operation = "switch";
      dates = "04:00";
      randomizedDelaySec = "45min";
      # Reboots only when kernel/initrd/modules changed, and only inside the
      # window — otherwise the new generation is just set as boot default.
      allowReboot = true;
      rebootWindow = { lower = "04:00"; upper = "06:00"; };
      # GC stays with programs.nh.clean (nix.gc is deliberately off).
      runGarbageCollection = false;
    };
  };
}
