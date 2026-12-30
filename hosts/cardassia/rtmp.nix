{ config, pkgs, ... }: {
  # RTMP server (e.g. for OBS ingest) via nginx's rtmp module.
  #
  # Port 1935 is open to the internet, so publishing needs a secret key.
  # OBS: server rtmp://<host>/live, stream key <name>?key=<rtmp_publish_key>
  #   sops -d --extract '["rtmp_publish_key"]' secrets/cardassia.yaml
  # Watching (rtmp://<host>/live/<name>) stays open to everyone who knows <name>.
  sops.secrets.rtmp_publish_key = { };
  # Outside the nix store, which is world-readable.
  sops.templates."rtmp-auth.conf" = {
    owner = "nginx";
    reloadUnits = [ "nginx.service" ];
    content = ''
      map $arg_key $rtmp_publish_allowed {
        default 0;
        "${config.sops.placeholder.rtmp_publish_key}" 1;
      }
    '';
  };

  services.nginx = {
    enable = true;
    package = pkgs.nginxStable.override {
      modules = [ pkgs.nginxModules.rtmp ];
    };

    commonHttpConfig = ''
      include ${config.sops.templates."rtmp-auth.conf".path};
    '';

    # Answers on_publish below: 2xx = allowed, everything else = refused.
    virtualHosts."rtmp-auth" = {
      listen = [ { addr = "127.0.0.1"; port = 8935; } ];
      extraConfig = "access_log off;"; # the key is in the query string
      locations."/".return = "403";
      locations."= /publish".extraConfig = ''
        if ($rtmp_publish_allowed = 0) { return 403; }
        return 204;
      '';
    };

    # rtmp {} is a top-level directive (sibling of http {}), so it must be
    # appended after the generated http {} block rather than nested inside it.
    appendConfig = ''
      # nginx runs several workers; without this only viewers that happen to land
      # in the publisher's worker get the stream.
      rtmp_auto_push on;
      rtmp_socket_dir /run/nginx;
      rtmp {
              # default format without $args, which contain the publish key
              log_format nokey '$remote_addr [$time_local] $command "$app" "$name" - $bytes_received $bytes_sent "$pageurl" "$flashver" ($session_readable_time)';
              access_log /var/log/nginx/rtmp.log nokey;

              server {
                      listen 1935;
                      # The rtmp module does not listen on IPv6 by itself, but the DynDNS
                      # name has an AAAA record.
                      listen [::]:1935 ipv6only=on;
                      chunk_size 4096;
                      notify_method get;

                      application live {
                              live on;
                              record off;
                              on_publish http://127.0.0.1:8935/publish;
                      }
              }
      }
    '';
  };

  networking.firewall.allowedTCPPorts = [ 1935 ];
}
