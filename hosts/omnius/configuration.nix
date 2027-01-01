# omnius — Proxmox VM running the Paseo daemon plus the coding agent CLIs
# (claude code, omp, pi, opencode) and hermes with its Matrix gateway.
# Named after Omnius, the distributed AI consciousness from Dune.
#
# Same deployment model as rura-penthe: the *same* evaluation builds both
# the running system and the importable Proxmox image, so they can never
# drift:
#
#   nix build .#omnius-proxmox-image      # → vzdump-qemu-omnius.vma.zst
#   scp result/vzdump-qemu-omnius.vma.zst root@<pve-host>:/tmp/
#   qmrestore /tmp/vzdump-qemu-omnius.vma.zst <VMID> --storage local-lvm
#
# After the first boot, rebuilds deploy straight from caladan:
#   nixos-rebuild switch --flake ~/flexos#omnius --target-host root@omnius.tail58cb2.ts.net
#
# Runs on nixpkgs-unstable: the agent CLIs move fast and omnius is an agent
# host (matches caladan/rura-penthe; stable would pin stale claude-code etc.).
{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
{
  # claude-code is unfree.
  nixpkgs.config.allowUnfree = true;

  imports = [
    # Proxmox image support: disk layout (root on /dev/disk/by-label/nixos,
    # GRUB on /dev/vda), qemu-guest-agent, sshd, and the VMA image build
    # output consumed by the flake's `omnius-proxmox-image` package.
    "${inputs.nixpkgs-unstable}/nixos/modules/virtualisation/proxmox-image.nix"
    ../../modules/nixos/auto-upgrade.nix
  ];

  # Nightly unattended upgrades from the GitHub flake (see the module). On
  # unstable this can bring major version bumps, not just security fixes —
  # accepted for an agent VM without important data; roll back via an older
  # generation if needed.
  flexos.autoUpgrade = {
    enable = true;
    nixpkgsInput = "nixpkgs-unstable";
    branch = "nixos-unstable";
  };

  # VM shape baked into the generated qemu-server.conf (adjustable in PVE
  # afterwards). Sized for parallel agent sessions: 4 cores / 8 GiB like the
  # initial Debian VM.
  #
  # Disk: keep the image SMALL (~10 GiB: ~6 GiB agent closure + 4G headroom).
  # make-disk-image's cptofs (LKL, hardcoded mem=100M) kernel-panics with
  # "System is deadlocked on memory" when the target filesystem gets large
  # (known upstream issue; rura-penthe's ~12G image works, 32G does not).
  # The root filesystem auto-grows on boot (growPartition + autoResize), so
  # enlarge the disk in PVE after the import (e.g. `qm resize` to 64G) and
  # the first boot extends it.
  proxmox.qemuConf = {
    name = "omnius";
    cores = 4;
    memory = 8192;
    additionalSpace = "4G";
  };
  # CPU type "host": with the PVE default CPU type claude-code did not run
  # (2027-01-01). Set by hand on the live VM; this covers re-imports.
  proxmox.qemuExtraConf.cpu = "host";
  # No cloud-init: hostname and DHCP come from this config, so the guest is
  # self-contained. Pin the VM's DHCP lease in the router
  # (the address the existing ~/.ssh/config entry uses) or switch to a
  # static IP here, cardassia-style via private.nix.
  proxmox.cloudInit.enable = false;

  # The agent CLI closure (claude-code, omp, pi, opencode, paseo, hermes) is
  # far larger than rura-penthe's: diskSize "auto" sizes the image to fit it.
  virtualisation.diskSize = "auto";

  # Needed by plain `nix-shell -p` too: NIX_PATH is nixpkgs=flake:nixpkgs.
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Safety net for parallel agent sessions (no OOM kill at the first peak).
  # Created on boot/activation, so it does not enlarge the VMA image — but
  # enlarge the disk in PVE before the first boot after an import (see above).
  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 8192; # MiB
    }
  ];

  networking = {
    hostName = "omnius";
    useDHCP = true;
    networkmanager.enable = false;
  };

  time.timeZone = "Europe/Berlin";
  i18n.defaultLocale = "en_US.UTF-8";

  # Root is the deploy target (`nixos-rebuild ... --target-host root@omnius.tail58cb2.ts.net`),
  # reachable with caladan's key only — no password login anywhere. flex
  # exists for the agent/user services (paseo daemon, hermes gateway run as
  # systemd user units, enabled via `linger` below).
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGKY9jyesFbszrveSupV0WlbxMjPR4kCkZe3tFkqQ9xe flex@cardassia"
  ];
  users.users.flex = {
    isNormalUser = true;
    description = "Sebastian Rieger";
    # docker: containerlab runtime for agents. clab_admins: group the
    # containerlab flake module creates (programs.containerlab, see below).
    extraGroups = [ "wheel" "docker" "clab_admins" ];
    # Keep user services alive at boot without an active login session.
    linger = true;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGKY9jyesFbszrveSupV0WlbxMjPR4kCkZe3tFkqQ9xe flex@cardassia"
    ];
  };

  home-manager = {
    # Same pattern as caladan: reuse the system's unstable pkgs for
    # home-manager and pass the flake inputs through to HM modules.
    useGlobalPkgs = true;
    extraSpecialArgs = { inherit inputs; };
    backupFileExtension = "backup";
    users = {
      "flex" = import ./home.nix;
    };
  };

  services.openssh.enable = true;

  # Paseo daemon listens on all interfaces (runtime setting in
  # ~/.paseo/config.json, set to 0.0.0.0:6767 after first boot — paseo owns
  # that file); the firewall restricts 6767 to the tailnet so LAN stays out.
  # Desktop app + iOS app connect via Tailscale (MagicDNS name `omnius`).
  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 6767 ];

  # Phone access: paseo clients (iOS app) connect to the daemon over the
  # tailnet instead of paseo's e2ee relay. One-time `sudo tailscale up`
  # needed after first boot.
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
    tmux # interactive agent sessions that survive an SSH disconnect

    # devenv.sh project environments (agents run devenv shells in repo work).
    # On caladan/giedi-prime this comes via modules/nixos/packages-common.nix;
    # omnius is self-contained, so it's listed here.
    devenv

    # GitHub + file-sync workflow (moved from caladan's daily toolset).
    gh
    nextcloud-client # headless: `nextcloudcmd` for one-way syncs
    rclone           # scriptable WebDAV/Nextcloud sync — agent-friendly

    # Coding agent CLIs, driven by the paseo daemon (user service in home.nix).
    omp
    claude-code
    pi-coding-agent
    opencode
    paseo

    # Wake deep-thought (suspends when idle) and wait until ssh answers, e.g.
    # before using its Strata models. Magic packet: same LAN only.
    (writeShellApplication {
      name = "wake-deep-thought";
      runtimeInputs = [ wakeonlan netcat coreutils ];
      text = ''
        host=deep-thought.tail58cb2.ts.net
        up() { timeout 4 nc -z -w 3 "$host" 22 2>/dev/null; }
        if up; then echo "deep-thought is already awake"; exit 0; fi
        for _ in $(seq 1 12); do
          wakeonlan -i 192.168.78.255 d8:5e:d3:58:12:74 >/dev/null
          for _ in 1 2; do
            if up; then echo "deep-thought is awake"; exit 0; fi
            sleep 3
          done
        done
        echo "deep-thought did not answer within about 2 minutes" >&2
        exit 1
      '';
    })
  ];

  # containerlab + docker: agents build and deploy network labs on this host
  # (GitHub repo work). Same wiring as caladan via common.nix — the containerlab
  # flake module provides programs.containerlab + the pkgs.containerlab overlay.
  programs.containerlab.enable = true;
  virtualisation.docker.enable = true;

  # containerlab needs elevated netns/capabilities; NOPASSWD sudo avoids a
  # password prompt on every lab deploy, across every path containerlab's
  # binary might resolve to (nix profile symlink vs. system profile vs. PATH).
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
