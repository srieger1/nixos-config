{ self, config, lib, pkgs, ... }: {
  services.slimserver = {
    enable = true;
  };

  # Same music path as on cardassia-old: playlists, favourites and play counts
  # refer to the files by their full path.
  fileSystems."/media/iTunes" = {
    device = "/media/userdata/iTunes";
    fsType = "none";
    options = [ "bind" "nofail" "x-systemd.requires-mounts-for=/media/userdata" ];
  };
  systemd.services.slimserver.unitConfig.RequiresMountsFor = [ "/media/iTunes" ];

  # 3483: the players themselves (discovery via UDP). Web UI (9000) is opened
  # in configuration.nix.
  networking.firewall.allowedTCPPorts = [ 3483 ];
  networking.firewall.allowedUDPPorts = [ 3483 ];
}
