# MQTT broker for the smart home devices (LAN only, plain MQTT).
# Password: sops -d --extract '["mosquitto_password"]' secrets/cardassia.yaml
{ config, ... }:

{
  sops.secrets.mosquitto_password = { };

  services.mosquitto = {
    enable = true;
    listeners = [{
      port = 1883;
      users.flex = {
        acl = [ "readwrite #" ];
        passwordFile = config.sops.secrets.mosquitto_password.path;
      };
    }];
  };

  networking.firewall.allowedTCPPorts = [ 1883 ];
}
