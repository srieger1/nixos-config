# Desktop-specific half of the caladan/giedi-prime shared config (GNOME,
# audio, virtualisation, networking). See modules/nixos/common.nix for the
# non-desktop-specific half. Not imported by cardassia.
{ ... }:
{
  services.xserver.enable = true;
  services.xserver.xkb.layout = "de";

  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  services.printing.enable = true;

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };
  #programs.librepods.enable = true; # currently disabled don't need to tune airpods and don't use them so much, also needs to run desktop app with constant window
  # solaar lives in hosts/caladan/configuration.nix — programs.solaar doesn't
  # exist in giedi-prime's stable-26.05 nixpkgs, keeping it here broke its eval.

  virtualisation.libvirtd.enable = true;
  virtualisation.vswitch.enable = true;
  virtualisation.docker.enable = true;
  # NixOS default liveRestore=true leaves containers running when dockerd
  # stops, so at shutdown systemd has to kill them itself. containerlab nodes
  # run `sleep infinity` as PID 1 of their PID namespace, which ignores
  # SIGTERM -> systemd-shutdown waited the full 90 s ("Waiting for process:
  # (sleep)", 2026-12-27). Without live-restore dockerd stops them on
  # shutdown (SIGTERM, SIGKILL after 10 s). restart=always still brings them
  # back at boot.
  virtualisation.docker.liveRestore = false;
  # Docker's default pools (172.17-172.31/16, then 192.168.0.0/16 in /20s) collide with
  # train/hotel hotspots: the DB wifi uses 172.18.0.0/16, exactly the first
  # user-defined docker network (2026-12-30). Use a range that is unlikely to
  # be handed out by hotspots. Only applies to newly created networks;
  # networks with an explicit subnet (containerlab: 172.20.20.0/24) keep it.
  virtualisation.docker.daemon.settings = {
    bip = "10.213.0.1/24"; # docker0
    default-address-pools = [
      { base = "10.213.0.0/16"; size = 24; }
    ];
  };
  users.extraGroups.docker.members = [ "flex" ];

  networking.networkmanager.enable = true;
  # NM pushes per-connection DNS + search domains into resolved (scoped to the
  # link): physical link keeps DHCP DNS as default, tailscale registers
  # 100.100.100.100 only for the tailnet domains, eduVPN/OpenVPN search
  # domains land scoped on the tun link instead of clobbering
  # /etc/resolv.conf (pattern verified on cardassia, 2026-09-26).
  networking.networkmanager.dns = "systemd-resolved";
  services.resolved.enable = true;

  services.tailscale.enable = true;
  services.openssh.enable = true;

  # allow wireguard VPN host as default gw, allow exit nodes and subnet
  # routers in tailscale
  networking.firewall.checkReversePath = "loose";
}
