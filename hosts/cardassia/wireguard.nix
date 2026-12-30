# WireGuard VPN into the LAN, moved from cardassia-old (12/2026) with the same
# server key, so the clients only need a new endpoint name.
# Router: UDP port forward (IPv4) and firewall rule (IPv6) to cardassia.
{ config, private, ... }:

{
  sops.secrets.wireguard_private_key = { };

  networking.wireguard.interfaces.wg0 = {
    # IPv6 as /128: the clients' addresses are in the same /64 as the LAN, a /64
    # here would compete with ens18's route. The peers get their own routes.
    ips = [ "10.9.0.1/24" "fd78:ffff::1/128" ];
    listenPort = private.wireguard.port;
    privateKeyFile = config.sops.secrets.wireguard_private_key.path;
    peers = private.wireguard.peers;
  };

  networking.nat = {
    enable = true;
    enableIPv6 = true;
    internalInterfaces = [ "wg0" ];
    externalInterface = "ens18";
  };

  # IPv6 forwarding (set by nat) makes the kernel ignore router advertisements
  # unless accept_ra is 2: cardassia would lose its public IPv6 address.
  boot.kernel.sysctl."net.ipv6.conf.ens18.accept_ra" = 2;

  networking.firewall.allowedUDPPorts = [ private.wireguard.port ];
}
