# Samba shares, moved here from cardassia-old together with its data disks
# (12/2026). User names and the LAN subnet come from private.nix.
#
# Samba passwords are not declarative: set them once per user with
#   smbpasswd -a <user>
{ config, lib, pkgs, private, ... }:

let
  admin = "flex";
  second = private.sambaSecondUser.name;
  haBackup = "habackup";

  # Everything is group "users" + setgid, as on cardassia-old.
  mkShare = path: writers: {
    inherit path;
    "browseable" = "yes";
    "guest ok" = "no";
    "read only" = "yes"; # except for the write list
    "write list" = lib.concatStringsSep " " writers;
    "force group" = "users";
    "create mask" = "0660";
    "force create mode" = "0660";
    "directory mask" = "2770";
    "force directory mode" = "2770";
  };

  # Personal share: owner only.
  mkPersonal = path: user: mkShare path [ user ] // {
    "valid users" = user;
    "create mask" = "0600";
    "force create mode" = "0600";
    "directory mask" = "2700";
    "force directory mode" = "2700";
  };
in
{
  # nofail: a missing data disk must not keep the server from booting.
  # Samba itself then stays down (RequiresMountsFor below) instead of writing
  # into the empty mount points on the root disk.
  fileSystems = {
    "/media/share" = {
      device = "/dev/disk/by-uuid/9da91890-67a8-49b0-bd83-f26aefb8b1bc";
      fsType = "ext4";
      options = [ "nofail" ];
    };
    "/media/backup" = {
      device = "/dev/disk/by-uuid/0d2d9508-89da-4682-b25e-cd19a5fb025a";
      fsType = "ext4";
      options = [ "nofail" ];
    };
    # Personal shares + iTunes, were on cardassia-old's root disk.
    "/media/userdata" = {
      device = "/dev/disk/by-label/userdata";
      fsType = "ext4";
      options = [ "nofail" ];
    };
  };

  # Same uid as on cardassia-old, the files on the disks belong to it.
  # Samba only, no shell login.
  users.users.${second} = {
    isNormalUser = true;
    uid = private.sambaSecondUser.uid;
    group = "users";
    createHome = false;
    home = "/var/empty";
    shell = "${pkgs.shadow}/bin/nologin";
  };

  # Home Assistant (HAOS VM 130 on pve1) writes its own backups here. Below
  # /var/backup, so borg and restic (backup.nix) pick them up. Old backups are
  # deleted by Home Assistant itself. Samba only, no shell login.
  users.users.${haBackup} = {
    isSystemUser = true;
    group = haBackup;
  };
  users.groups.${haBackup} = { };
  systemd.tmpfiles.rules = [
    "d /var/backup/homeassistant 0700 ${haBackup} ${haBackup} -"
  ];

  services.samba = {
    enable = true;
    openFirewall = true;
    settings = {
      global = {
        "workgroup" = "FLEXNET";
        "server string" = "cardassia";
        "netbios name" = "cardassia";
        "security" = "user";
        # No SMB1/NT1, on purpose (cardassia-old still allowed it).
        "server min protocol" = "SMB2";
        # note: localhost is the ipv6 localhost ::1
        "hosts allow" = "${private.lanSubnet} 127.0.0.1 localhost";
        "hosts deny" = "0.0.0.0/0";
        "map to guest" = "never";
      };

      "backup" = mkShare "/media/backup" [ admin ];
      "Download" = mkShare "/media/share/Download" [ admin ];
      "Flexnet" = mkShare "/media/share/Flexnet" [ "@users" ];
      "Multimedia" = mkShare "/media/share/Multimedia" [ admin second ];
      "Web" = mkShare "/media/share/Web" [ admin second ];
      "Public" = mkShare "/media/share/Public" [ admin second ];
      "iTunes" = mkShare "/media/userdata/iTunes" [ admin second ] // {
        "create mask" = "0664";
        "force create mode" = "0664";
        "directory mask" = "2775";
        "force directory mode" = "2775";
      };
      ${admin} = mkPersonal "/media/userdata/${admin}" admin;
      ${second} = mkPersonal "/media/userdata/${second}" second;

      "homeassistant" = mkPersonal "/var/backup/homeassistant" haBackup // {
        "browseable" = "no";
        "force group" = haBackup;
      };
    };
  };

  systemd.services.samba-smbd.unitConfig.RequiresMountsFor =
    [ "/media/share" "/media/backup" "/media/userdata" ];

  services.samba-wsdd = {
    enable = true;
    openFirewall = true;
  };

  networking.firewall.enable = true;
  networking.firewall.allowPing = true;
}
