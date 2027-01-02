{ self, config, lib, pkgs, ... }: {
  services.ddclient = {
    enable = true;
    configFile = "/run/secrets/ddclient.conf";
  };
  systemd.services.ddclient.path = [pkgs.iproute2];

  # With a custom configFile the module's generated `cache=` line is not used,
  # so ddclient falls back to <store path>/var/cache/ddclient (read-only →
  # "Failed to create cache file directory" on every run, and no cache means
  # it can't tell whether the IP changed). Point it at the module's
  # StateDirectory (/var/lib/ddclient) via the CLI instead of touching the
  # sops-encrypted config.
  systemd.services.ddclient.serviceConfig.ExecStart = lib.mkForce
    "${lib.getExe config.services.ddclient.package} -file /run/ddclient/ddclient.conf --cache=/var/lib/ddclient/ddclient.cache";

  # Started by its timer only (10 min after boot, then every 10 min). The
  # module also hangs it on multi-user.target, so every switch started it, and
  # on 2027-01-02 that failed the whole switch (exit 4): "install: invalid user
  # 'ddclient'". The user is a systemd DynamicUser, looked up through nscd,
  # which probably was restarting in the same switch.
  systemd.services.ddclient.wantedBy = lib.mkForce [ ];
}
