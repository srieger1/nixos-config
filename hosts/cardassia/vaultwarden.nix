{ self, config, lib, pkgs, private, ... }: {
  # SMTP_* settings, taken over from the container on cardassia-old
  sops.secrets.vaultwarden_env = { };

  services.vaultwarden = {
    enable = true;
    backupDir = "/var/backup/vaultwarden";
    environmentFile = config.sops.secrets.vaultwarden_env.path;
    config = {
        ROCKET_ADDRESS = "127.0.0.1";
        ROCKET_PORT = 8222;
        DOMAIN = "https://${private.vaultwardenHostname}";
        SIGNUPS_ALLOWED = false;
    };
  };

  services.nginx.virtualHosts.${private.vaultwardenHostname} = {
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
    locations."/" = {
      proxyPass = "http://127.0.0.1:8222";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Real-IP $remote_addr;
        client_max_body_size 525M;
      '';
    };
  };
}
