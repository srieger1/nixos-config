{ config, lib, private, ... }:

let
  port = 9091;
  dataDir = "/var/lib/linkding";
in
{
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0750 root root -"
  ];

  # Podman quadlet — systemd-generator picks this up from /etc/containers/systemd/
  environment.etc."containers/systemd/linkding.container".text = ''
    [Unit]
    Description=Linkding Bookmark Manager
    After=network-online.target
    Wants=network-online.target

    [Container]
    Image=docker.io/sissbruecker/linkding:latest
    # picked up by podman-auto-update.timer (enabled in auto-upgrade.nix)
    AutoUpdate=registry
    PublishPort=${toString port}:9090
    Volume=${dataDir}:/etc/linkding/data:z
    Environment=LD_SUPERUSER_NAME=admin
    # same path as on cardassia-old, so its nginx can forward /ld/ to us
    Environment=LD_CONTEXT_PATH=ld/
    Environment=LD_CSRF_TRUSTED_ORIGINS=https://${private.linkdingHostname},https://${private.legacyHostname}
    EnvironmentFile=/run/secrets/linkding_env

    [Service]
    Restart=always
    RestartSec=30

    [Install]
    WantedBy=multi-user.target default.target
  '';

  networking.firewall.allowedTCPPorts = [ port ];

  services.nginx.virtualHosts.${private.linkdingHostname} = {
    forceSSL = true;
    enableACME = true;
    acmeRoot = null;
    # 24744: see forgejo.nix
    listen = [
      {port = 443; addr = "0.0.0.0"; ssl = true;}
      {port = 24744; addr = "0.0.0.0"; ssl = true;}
      {port = 443; addr = "[::]"; ssl = true;}
      {port = 24744; addr = "[::]"; ssl = true;}
    ];
    # behind the proxy: do not leak our port 24744 into the redirect
    extraConfig = "absolute_redirect off;";
    locations."= /".return = "302 /ld/";
    locations."/ld/" = {
      proxyPass = "http://127.0.0.1:${toString port}";
      extraConfig = ''
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      '';
    };
  };
}
