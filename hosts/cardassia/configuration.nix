# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ config, pkgs, private, ... }:

{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ./nextcloud.nix
      ./vaultwarden.nix
      ./slimserver.nix
      ./samba.nix
      ./ddclient.nix
      ./linkding.nix
      ./rtmp.nix
      ./syslog.nix
      ./monitoring.nix
      ./attic.nix
      ./forgejo.nix
      ./hedgedoc.nix
      ./auto-upgrade.nix
      ./backup.nix
      ./mosquitto.nix
      ./fail2ban.nix
      ./wireguard.nix
      ./dyndns.nix
      #./unifi.nix
    ];

  # Bootloader.
  boot.loader.grub.enable = true;
  # by-id: with the data disks attached, sda is not reliably the system disk
  boot.loader.grub.device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0";
  boot.loader.grub.useOSProber = true;

  networking = {
    interfaces = {
      ens18.ipv4.addresses = [{
        address = private.staticIp;
        prefixLength = 24;
      }];
    };
    defaultGateway = {
      address = private.gateway;
      interface = "ens18";
    };
  };

  # not working:
  #localDnsResolver = false;

  networking.hostName = "cardassia"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = false;

  # custom dns
  # todo: add ipv6 dns
  networking.nameservers = private.nameservers;
  # Split-DNS via systemd-resolved (26.9.2026): global DNS = private.nameservers,
  # tailscale registers 100.100.100.100 per link, only for 100.64/10 + MagicDNS.
  # Previously tailscale rewrote /etc/resolv.conf and displaced the LAN DNS.
  #services.resolved.enable = true;
  # Reverted 14.12.2026: resolved got stuck on a broken nameserver (
  # "degraded feature set TCP" -> every lookup EBADMSG) and never failed over
  # to the working one -> no DNS, ddclient couldn't update cardassia3.homeip.net.
  # Now: plain glibc resolv.conf + tailscale --accept-dns=false (see below);
  # cardassia doesn't need MagicDNS names. Short timeout so a dead server
  # only costs ~1s before glibc tries the next one.
  services.resolved.enable = false;
  networking.resolvconf.extraOptions = [ "timeout:1" "attempts:2" ];
  #networking.networkmanager.appendNameservers = private.nameservers;

  # Set your time zone.
  time.timeZone = "Europe/Berlin";

  # Select internationalisation properties.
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

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "de";
    variant = "nodeadkeys";
  };

  # Configure console keymap
  console.keyMap = "de-latin1-nodeadkeys";

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.flex = {
    isNormalUser = true;
    description = "Sebastian Rieger";
    extraGroups = [ "networkmanager" "wheel" ];
    packages = with pkgs; [
      htop
      btop
      ncdu
    ];
  };

  #nix.optimise.automatic = true;
  #
  #nix.gc = {
  #  automatic = true;
  #  dates = "weekly";
  #  options = "--delete-older-than 14d";
  #};

  programs.nh = {
    enable = true;
    clean = {
      enable = true;
      dates = "06:00"; # Daily at 6 AM
      extraArgs = "--optimise --keep-since 14d --keep 10";
    };
    flake = "/home/flex/flexos"; # sets NH_OS_FLAKE variable for you
  };

  # Enable the Flakes feature and the accompanying new nix command-line tool
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
  #  vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
  #  wget
    vim
    neovim
    wget
    htop
    git # needed on PATH for git-upload-pack/git-receive-pack when hosts pull/push /root/git/flexos-private.git over ssh
    jq # needed for new myipv6 script
    wakeonlan # caladan wakes deep-thought from here (modules/home-manager/deep-thought-ai.nix)
  ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # Enable the OpenSSH daemon.
  services.openssh.enable = true;
  # 24722 in addition to 22: same port at home and from the internet, so one ssh
  # config entry works everywhere (like 24744 for https).
  services.openssh.ports = [ 22 24722 ];
  # reachable from the internet: keys only
  services.openssh.settings = {
    PasswordAuthentication = false;
    KbdInteractiveAuthentication = false;
  };
  services.tailscale.enable = true;
  # keep tailscale from rewriting /etc/resolv.conf (no resolved on cardassia, see above)
  services.tailscale.extraSetFlags = [ "--accept-dns=false" ];

  # http://<static-ip>:8082
  services.homepage-dashboard = {
    enable = true;
    allowedHosts = "${private.staticIp}:8082,localhost:8082,127.0.0.1:8082";
    #openFirewall = true;
  };

  # http://<static-ip>:8096
  services.jellyfin = {
    enable = true;
    #openFirewall = true;
  };

  # http://<static-ip>:28981/
  services.paperless.enable = true;

  #services.immich.enable = true;

  services.qemuGuest.enable = true;

  # Open ports in the firewall.
  networking.firewall.allowedTCPPorts = [ 22 80 443 8080 8082 8096 9000 24744 24745 28981 ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  services.cloudflared = {
    enable = true;
    tunnels = {
      ${private.cloudflareTunnelId} = {
        credentialsFile = "/etc/cloudflare/tunnel-credentials.json";
        warp-routing.enabled = true;
        default = "http_status:404";
      };
    };
  };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "24.05"; # Did you read the comment?

}
