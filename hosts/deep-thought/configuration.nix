# deep-thought — bare-metal GPU workstation (Intel CPU, 64 GiB, Radeon RX
# 7900 XTX). Not always on (woken on demand). Named after the computer from
# The Hitchhiker's Guide that computed the answer to everything.
#
# Same agent toolset as omnius (paseo daemon + coding agent CLIs, hermes,
# containerlab/docker), plus the local GPU: ROCm + Vulkan, and an ollama
# (ROCm build) that hermes uses as local fallback. NO hermes Matrix gateway —
# that stays on omnius (one gateway per Matrix account, and this machine is
# not permanently on).
#
# Replaced a Windows install with the same name; the tailnet node
# "deep-thought" now points here.
#
# Deploy from caladan:
#   nixos-rebuild boot --flake ~/flexos#deep-thought --target-host root@deep-thought.tail58cb2.ts.net
# (boot, not switch: GNOME desktop, see AGENTS.md on `nh os switch`).
#
# Runs on nixpkgs-unstable: agent CLIs move fast, and current ROCm/mesa for
# RDNA3 (matches caladan/omnius).
{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
{
  imports = [
    ./hardware-configuration.nix
    ./idle-suspend.nix # suspend only when unused, WoL
    ./strata.nix # local LLMs (Qwen4, Muse-Glimmer) over the tailnet, API key via sops
    ./gaming.nix # Steam + Sunshine, on demand instead of local AI
  ];

  # claude-code is unfree.
  nixpkgs.config.allowUnfree = true;
  # NOT nixpkgs.config.rocmSupport = true (caladan has it): that flips every
  # package with a rocm option to a variant Hydra doesn't build → mass
  # source builds. ROCm comes in explicitly via ollama-rocm / rocmPackages.

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking = {
    hostName = "deep-thought";
    networkmanager.enable = true;
  };

  time.timeZone = "Europe/Berlin";
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "de_DE.UTF-8";
    LC_IDENTIFICATION = "de_DE.UTF-8";
    LC_MEASUREMENT = "de_DE.UTF-8";
    LC_MONETARY = "de_DE.UTF-8";
    LC_NAME = "de_DE.UTF-8";
    LC_NUMERIC = "de_DE.UTF-8";
    LC_PAPER = "de_DE.UTF-8";
    LC_TELEPHONE = "de_DE.UTF-8";
    LC_TIME = "de_DE.UTF-8";
  };
  console.keyMap = "de";

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # ── Desktop (kept from the graphical installer) ──────────────────────
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;
  services.xserver.xkb = {
    layout = "de";
    variant = "";
  };
  services.printing.enable = true;
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };
  programs.firefox.enable = true;

  # ── GPU: RX 7900 XTX (RDNA3, gfx1100) ────────────────────────────────
  # amdgpu in initrd for early KMS. Vulkan = mesa RADV (part of
  # hardware.graphics). ROCm OpenCL via hardware.amdgpu.opencl (rocm clr
  # ICD); HIP/ROCm runtime for ollama via the ollama-rocm package.
  # gfx1100 is officially supported — no HSA_OVERRIDE_GFX_VERSION needed.
  hardware.amdgpu.initrd.enable = true;
  hardware.amdgpu.opencl.enable = true;
  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };
  # Many ROCm-built tools expect /opt/rocm (HIP hardcodes it).
  systemd.tmpfiles.rules = [
    "L+ /opt/rocm/hip - - - - ${pkgs.rocmPackages.clr}"
  ];

  # Local LLM backend: ROCm build. hermes (home.nix) uses it as fallback;
  # reachable from the tailnet only (firewall rule below), e.g. as GPU
  # fallback for omnius' hermes while deep-thought is on.
  services.ollama = {
    enable = true;
    package = pkgs.ollama-rocm;
    host = "0.0.0.0";
    # Unload after idle instead of pinning a 20 GB model in VRAM/RAM
    # (caladan 2026-10-31 OOM lesson).
    environmentVariables = { OLLAMA_KEEP_ALIVE = "15m"; };
  };

  # ── Users / access ───────────────────────────────────────────────────
  # Root is the deploy target (`--target-host root@deep-thought.tail58cb2.ts.net`), caladan's
  # key only. flex runs the agent user services (linger, like omnius).
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGKY9jyesFbszrveSupV0WlbxMjPR4kCkZe3tFkqQ9xe flex@cardassia"
  ];
  users.users.flex = {
    isNormalUser = true;
    description = "Sebastian Rieger";
    # video/render: /dev/kfd + /dev/dri for ROCm/Vulkan compute.
    extraGroups = [ "wheel" "networkmanager" "docker" "clab_admins" "video" "render" ];
    linger = true;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGKY9jyesFbszrveSupV0WlbxMjPR4kCkZe3tFkqQ9xe flex@cardassia"
      # Second key that was already in ~/.ssh/authorized_keys after install.
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILXgxgUKVzD2LIi/lllUbm9MVI0FUXKvo4dpV5HkrCAm"
      # omnius (agent VM): may only switch/query the Strata model, no shell.
      ''restrict,command="/run/current-system/sw/bin/strata-switch" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHBDTAAUeUHSDd3KvgpATLz735Wxu6E0Hj+Zupyn3ESm flex@omnius''
    ];
  };

  home-manager = {
    useGlobalPkgs = true;
    extraSpecialArgs = { inherit inputs; };
    backupFileExtension = "backup";
    users = {
      "flex" = import ./home.nix;
    };
  };

  services.openssh.enable = true;

  # Paseo daemon (6767) and ollama (11434) only over the tailnet.
  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 6767 11434 ];

  # One-time `sudo tailscale up --hostname=deep-thought` after first boot.
  services.tailscale.enable = true;
  # tailscale's own iptables chain (ts-input, jumped to BEFORE nixos-fw)
  # accepts EVERYTHING on tailscale0 — the interfaces."tailscale0" port
  # lists above were therefore decorative (2026-12-27). nodivert: tailscale
  # still creates its chains but doesn't hook them into INPUT/FORWARD, so the
  # NixOS firewall decides; openFirewall opens its UDP port for direct
  # (non-DERP) connections.
  services.tailscale.openFirewall = true;
  services.tailscale.extraSetFlags = [ "--netfilter-mode=nodivert" ];

  environment.systemPackages = with pkgs; [
    vim
    htop
    git
    pciutils

    devenv
    gh
    nextcloud-client
    rclone

    # Coding agent CLIs, driven by the paseo daemon (user service in home.nix).
    omp
    claude-code
    pi-coding-agent
    opencode
    paseo
    # Reverse-engineering CLI + MCP server (as in Shochraos/Nixfiles; his
    # wrapper additionally bundles ghidra + frida — not done here yet).
    rea

    # llama.cpp: ROCm build as the default (llama-server, llama-cli, ...),
    # the Vulkan (RADV) build alongside with a -vulkan suffix
    # (llama-server-vulkan, ...) — same binary names otherwise collide.
    llama-cpp-rocm
    (pkgs.runCommand "llama-cpp-vulkan-suffixed" { } ''
      mkdir -p $out/bin
      for f in ${pkgs.llama-cpp-vulkan}/bin/*; do
        ln -s "$f" "$out/bin/$(basename "$f")-vulkan"
      done
    '')

    # GPU diagnostics: rocminfo/rocm-smi (ROCm), vulkaninfo (RADV), clinfo
    # (OpenCL), nvtop (usage).
    rocmPackages.rocminfo
    rocmPackages.rocm-smi
    vulkan-tools
    clinfo
    nvtop
  ];

  # containerlab + docker, same as omnius.
  programs.containerlab.enable = true;
  virtualisation.docker.enable = true;

  security.sudo.extraRules = [
    {
      users = [ "flex" ];
      commands = [
        {
          command = "${pkgs.containerlab}/bin/containerlab";
          options = [ "NOPASSWD" ];
        }
        {
          command = "/etc/profiles/per-user/flex/bin/containerlab";
          options = [ "NOPASSWD" ];
        }
        {
          command = "/run/current-system/sw/bin/containerlab";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  system.stateVersion = "26.11"; # Did you read the comment?
}
