# Gaming mode: Steam + Sunshine (Moonlight host) on the RX 7900 XTX.
#
# Local AI stays the default: nothing here starts at boot. Strata alone fills
# ~23.7 of 24 GiB VRAM, so games and local models can't share the card.
#
#   log in as `gaming` (GNOME, e.g. via the NanoKVM) → gaming mode on, Sunshine up
#   log out (or reboot)                              → local AI back
#   gaming-mode on|off|status                        → by hand (flex, over ssh)
#
# While the flag file exists, strata-* and ollama refuse to start (condition,
# not Conflicts=: a deploy or an agent starting Strata must not end a running
# game) and idle-suspend.nix leaves the machine awake — suspend by hand.
#
# Streaming: tailnet only. In Moonlight add deep-thought.tail58cb2.ts.net by
# hand (no mDNS over the tailnet). The web UI (47990: first password, pairing
# PINs) is deliberately not opened:
#   ssh -L 47990:localhost:47990 root@deep-thought → https://localhost:47990
# Needs an active output on the 7900 XTX: currently the NanoKVM on its HDMI.
# If that moves to the iGPU, put a dummy plug into the card.
{ config, lib, pkgs, ... }:
let
  flag = "/run/gaming-mode";
  systemctl = "${config.systemd.package}/bin/systemctl";
  blocked.unitConfig.ConditionPathExists = "!${flag}";
in
{
  programs.steam.enable = true;
  # Streaming to the RTMP server on cardassia (hosts/cardassia/rtmp.nix has
  # server and stream key format). Source on GNOME: "Screen Capture (PipeWire)".
  programs.obs-studio.enable = true;

  services.sunshine = {
    enable = true;
    capSysAdmin = true; # KMS capture (GNOME on Wayland)
    # KMS only: otherwise Sunshine also probes the desktop portal at startup and
    # hangs (no ports open) until someone answers GNOME's screen share dialog
    # (2027-01-01). Side effect of any setting here: the web UI can no longer
    # change the configuration, only credentials and pairing.
    settings.capture = "kms";
    # The defaults minus "Low Res Desktop" (xrandr, useless on Wayland).
    applications = {
      env.PATH = "$(PATH):$(HOME)/.local/bin";
      apps = [
        {
          name = "Desktop";
          image-path = "desktop.png";
        }
        {
          name = "Steam Big Picture";
          image-path = "steam.png";
          detached = [ "setsid steam steam://open/bigpicture" ];
          prep-cmd = [
            {
              do = "";
              undo = "setsid steam steam://close/bigpicture";
            }
          ];
        }
      ];
    };
  };

  # Moonlight ports without the web UI (47990).
  networking.firewall.interfaces."tailscale0" = {
    allowedTCPPorts = [ 47984 47989 48010 ];
    allowedUDPPorts = [ 47998 47999 48000 48002 48010 ];
  };

  # 2 TB SATA disk for games (ex Windows NTFS, ext4 since 2027-01-02). Steam:
  # library folder /games/SteamLibrary. nofail: boots without the disk, too.
  fileSystems."/games" = {
    device = "/dev/disk/by-label/games";
    fsType = "ext4";
    options = [ "nofail" "noatime" ];
  };
  # Lutris runs Wine games in the Steam runtime container (umu), which hides
  # /games: Battle.net could not find StarCraft II there (Z:\games).
  environment.sessionVariables.PRESSURE_VESSEL_FILESYSTEMS_RW = "/games";

  # No wheel, no docker: no sudo, no Strata API key, no agents. Password once
  # by hand: `passwd gaming` as root.
  users.users.gaming = {
    isNormalUser = true;
    description = "Gaming";
    extraGroups = [ "uinput" ]; # Sunshine's virtual keyboard/mouse/gamepad
  };
  home-manager.users.gaming = {
    home.stateVersion = "26.11";
    # A blanked or locked screen has nothing to capture.
    dconf.settings = {
      "org/gnome/desktop/session".idle-delay = lib.gvariant.mkUint32 0;
      "org/gnome/desktop/screensaver".lock-enabled = false;
    };
  };

  systemd.services.strata-qwen4 = blocked;
  systemd.services.strata-glimmer = blocked;
  systemd.services.ollama = blocked;

  systemd.services.gaming-mode = {
    description = "Gaming mode (local AI stopped, no idle suspend)";
    # A deploy must not bounce it: stopping would load Strata mid-game.
    restartIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      touch ${flag}
      ${systemctl} stop strata-qwen4.service strata-glimmer.service ollama.service
    '';
    postStop = ''
      rm -f ${flag}
      # Not while shutting down (the start jobs would only be refused).
      if [ "$(${systemctl} is-system-running)" != stopping ]; then
        ${systemctl} start --no-block ollama.service strata-qwen4.service
      fi
    '';
  };

  # Ties the mode to the graphical session of `gaming`.
  systemd.user.services.gaming-mode-session = {
    description = "Gaming mode while this session runs";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    unitConfig.ConditionUser = "gaming";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${systemctl} start gaming-mode.service";
      ExecStop = "${systemctl} stop gaming-mode.service";
    };
  };
  # Otherwise Sunshine would also run in flex's session and the GDM greeter.
  systemd.user.services.sunshine = {
    restartIfChanged = false; # a deploy must not cut a running stream
    unitConfig.ConditionUser = "gaming";
    after = [ "gaming-mode-session.service" ];
  };

  # KMS capture of a DCC-compressed framebuffer (RDNA3) comes out all black,
  # only the cursor is visible — ffmpeg kmsgrab shows the same, so not a
  # Sunshine bug (2027-01-01). Makes GNOME Shell render without DCC.
  systemd.user.services."org.gnome.Shell@user" = {
    overrideStrategy = "asDropin";
    restartIfChanged = false; # a restart would kill the running session
    environment = {
      AMD_DEBUG = "nodcc";
      PATH = lib.mkForce null; # keep the PATH of the session
    };
  };

  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          action.lookup("unit") == "gaming-mode.service" &&
          ["start", "stop"].indexOf(action.lookup("verb")) >= 0 &&
          (subject.user == "gaming" || subject.user == "flex")) {
        return polkit.Result.YES;
      }
    });
  '';

  environment.systemPackages = [
    pkgs.lutris # Battle.net / StarCraft II and other non-Steam games
    (pkgs.writeShellApplication {
      name = "gaming-mode";
      text = ''
        case "''${1:-status}" in
          on) systemctl start gaming-mode.service ;;
          off) systemctl stop gaming-mode.service ;;
          status) ;;
          *) echo "usage: gaming-mode [on|off|status]" >&2; exit 2 ;;
        esac
        if [ -e ${flag} ]; then echo "gaming mode: on"; else echo "gaming mode: off (local AI)"; fi
      '';
    })
  ];
}
