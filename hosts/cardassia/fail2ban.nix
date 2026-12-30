# fail2ban for the services reachable from the internet.
#
# SSH arrives directly (router port forward), so the usual firewall ban works.
# HTTP arrives through the ionos reverse proxy: the TCP source is always the
# proxy, a firewall ban on the client would do nothing (and one on the proxy
# would lock out everybody). So nginx resolves the real client from
# X-Forwarded-For (trusted from the proxy only) and the HTTP jails ban via an
# nginx deny list.
#
# Unban: fail2ban-client unban <ip>
{ config, lib, private, ... }:

let
  denyDir = "/var/lib/nginx-deny";
in
{
  services.fail2ban = {
    enable = true;
    maxretry = 5;
    bantime = "1h";
    bantime-increment = {
      enable = true;
      maxtime = "168h";
    };
    ignoreIP = [ "${private.lanSubnet}0/24" "100.64.0.0/10" ] ++ private.trustedProxies;

    jails = {
      # sshd: enabled by the module

      nextcloud = {
        settings = {
          backend = "auto"; # log file, not the journal
          logpath = "/var/lib/nextcloud/data/nextcloud.log";
          action = "nginx-deny";
          findtime = "10m";
        };
        # from the Nextcloud admin manual, without "Trusted domain error"
        filter.Definition = {
          _groupsre = ''(?:(?:,?\s*"\w+":(?:"[^"]+"|\w+))*)'';
          failregex = ''
            ^\{%(_groupsre)s,?\s*"remoteAddr":"<HOST>"%(_groupsre)s,?\s*"message":"Login failed:
                        ^\{%(_groupsre)s,?\s*"remoteAddr":"<HOST>"%(_groupsre)s,?\s*"message":"Two-factor challenge failed:'';
          datepattern = '',?\s*"time"\s*:\s*"%%Y-%%m-%%d[T ]%%H:%%M:%%S(%%z)?"'';
        };
      };

      # Not named "vaultwarden": fail2ban ships a filter of that name, which would
      # win and does not match lines read from the journal.
      vaultwarden-login = {
        settings = {
          action = "nginx-deny";
          findtime = "10m";
        };
        filter.Definition = {
          failregex = ''^.*?Username or password is incorrect\. Try again\. IP: <ADDR>\. Username:.*$'';
          journalmatch = "_SYSTEMD_UNIT=vaultwarden.service";
        };
      };
    };
  };

  # umask: fail2ban runs with 0077, but nginx (unprivileged) must read the lists;
  # otherwise it fails to reload and even to start.
  environment.etc."fail2ban/action.d/nginx-deny.conf".text = ''
    [Definition]
    actionstart = umask 022; : > ${denyDir}/<name>.conf
    actionstop = umask 022; : > ${denyDir}/<name>.conf
    actionban = umask 022; echo 'deny <ip>;' >> ${denyDir}/<name>.conf
    actionunban = umask 022; sed -i '/^deny <ip>;$/d' ${denyDir}/<name>.conf
  '';

  systemd.tmpfiles.rules = [ "d ${denyDir} 0755 root root -" ];
  systemd.services.fail2ban = {
    serviceConfig.ReadWritePaths = [ denyDir ];
    # the module does not restart on action changes
    restartTriggers = [ config.environment.etc."fail2ban/action.d/nginx-deny.conf".text ];
  };

  # fail2ban is sandboxed; the reload is triggered from outside.
  systemd.paths.nginx-deny = {
    wantedBy = [ "multi-user.target" ];
    pathConfig.PathChanged = denyDir;
  };
  systemd.services.nginx-deny = {
    description = "Reload nginx after a fail2ban change";
    serviceConfig.Type = "oneshot";
    script = "systemctl reload nginx.service";
  };

  services.nginx.commonHttpConfig = ''
    ${lib.concatMapStringsSep "\n" (ip: "set_real_ip_from ${ip};") private.trustedProxies}
    real_ip_header X-Forwarded-For;
    real_ip_recursive on;
    include ${denyDir}/*.conf;
  '';
}
