# Receives syslog over UDP from devices in the LAN (Homematic CCU), one file per
# sender: /var/log/remote/<ip>.log. The local system keeps using journald only.
{ private, pkgs, ... }:

{
  services.rsyslogd = {
    enable = true;
    defaultConfig = ""; # nothing local to files
    extraConfig = ''
      module(load="imudp")
      template(name="perSender" type="string" string="/var/log/remote/%FROMHOST-IP%.log")
      ruleset(name="remote") {
        action(type="omfile" dynaFile="perSender" dirCreateMode="0750" fileCreateMode="0640")
      }
      input(type="imudp" port="514" ruleset="remote")
    '';
  };
  services.journald.settings.Journal.ForwardToSyslog = false;

  services.logrotate.settings.remote-syslog = {
    files = "/var/log/remote/*.log";
    frequency = "weekly";
    rotate = 8;
    compress = true;
    missingok = true;
    notifempty = true;
    sharedscripts = true;
    postrotate = "${pkgs.systemd}/bin/systemctl kill -s HUP syslog.service";
  };

  # LAN only, not for the internet
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -p udp -s ${private.lanSubnet}0/24 --dport 514 -j nixos-fw-accept
  '';
}
