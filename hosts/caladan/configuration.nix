# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

 { config, pkgs, lib, inputs, ... }:

let
  ollamaVulkanPinned = inputs.nixpkgs-ollama.legacyPackages.${pkgs.stdenv.hostPlatform.system}.ollama-vulkan;

  # niri doesn't advertise a desktop environment Electron/libsecret recognizes
  # (unlike the GNOME session on the same GDM login screen), so vscode/signal
  # report "no OS keyring available" even though gnome-keyring's secret
  # service is running and reachable (e.g. via Seahorne/GNOME Passwords).
  # Force the gnome-libsecret backend explicitly on the wrapped binary; the
  # .desktop files' `Exec=code %F` / `Exec=signal-desktop %U` resolve via
  # PATH, so this also covers noctalia's app launcher.
  wrapPasswordStore = pkg: bin: pkgs.symlinkJoin {
    name = "${pkg.pname or pkg.name}-libsecret";
    paths = [ pkg ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = "wrapProgram $out/bin/${bin} --add-flags --password-store=gnome-libsecret";
  };

  # 2026-12-30: linux-firmware 20261224 ships a broken amss.bin (build
  # 3.6510.45) for the internal WLAN (QCNFA765 / WCN6855 hw2.1, 17cb:1103):
  # "ath11k_pci: failed to power up mhi: -110", independent of the kernel
  # (first seen on 7.3.9 after a live switch). Pin only this file to 20261124
  # (3.6510.41); hw2.1 is a symlink to hw2.0 as upstream. A failed start
  # wedges the chip across reboots: power OFF completely (unplug AC) after
  # changing this. Reports: https://bbs.archlinux.org/viewtopic.php?id=315910
  # Reviewed by check_ath11k_firmware in check-pins.sh.
  ath11kFirmwarePinned = pkgs.runCommand "ath11k-wcn6855-firmware-20261124" {
    amss = pkgs.fetchurl {
      url = "https://gitlab.com/kernel-firmware/linux-firmware/-/raw/20261124/ath11k/WCN6855/hw2.0/amss.bin";
      hash = "sha256-4Ssj3cS40tKhCmUaXW/c0A9g/K6ITSz12tF2JyEfzf0=";
    };
  } ''
    dir=$out/lib/firmware/ath11k/WCN6855
    mkdir -p $dir/hw2.0 $dir/hw2.1
    cp $amss $dir/hw2.0/amss.bin
    ln -s ../hw2.0/amss.bin $dir/hw2.1/amss.bin
  '';
in
{
  imports =
    [
      # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ../../modules/nixos/common.nix
      ../../modules/nixos/desktop-common.nix
      ../../modules/nixos/packages-common.nix
      ../../modules/nixos/thunderbolt.nix
      #../../modules/nixos/cosmic.nix
    ];

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  #boot.loader.efi.canTouchEfiVariables = true;

  # frequent freezes with 6.15 and 6.16
  boot.kernelPackages = pkgs.linuxPackages_latest; # https://search.nixos.org/packages?channel=25.11&query=linuxKernel.kernels.linux_6_18
  #boot.kernelPackages = pkgs.linuxPackages_testing; # needed as MST deep daisy chaining was not working in 6.18 (https://gitlab.freedesktop.org/drm/amd/-/issues/4756)
  #  https://search.nixos.org/packages?channel=25.11&query=linuxKernel.kernels.linux_testing
  #boot.kernelPackages = pkgs.linuxPackages_6_17;
  #boot.kernelPackages = pkgs.linuxPackages_6_12;
  #boot.kernelPackages = pkgs.linuxPackages_6_11;

  # amdgpu kernel params here: https://docs.kernel.org/gpu/amdgpu/module-parameters.html
  # amdgpu.dcdemugmask not necessary anymore? not need in kernel >=6.6
  #boot.kernelParams = [ "amdgpu.dcdebugmask=0x10" "amd_pstate=guided" "amdgpu.dc=1" ]; # amdgpu.dcdebugmask seems to fix 780M glitches, disables panel self refresh 
  boot.kernelParams = [
    #"ttm.pages_limit=524288" # 2GB * 1024 * 1024 * 1024 / 4096 page
    # 16GB * 1024 * 1024 * 1024 / 4096 page
    #"ttm.page_pool_size=4194304" # 16GB * 1024 * 1024 * 1024 / 4096 page
    "amdgpu.dcdebugmask=0x10" # seems to fix system freeze on >=6.15? (e.g., ctrl+tab switch in gnome?) amdgpu.dcdebugmask seems to fix 780M glitches, disables panel self refresh
    "pm_debug_messages=1" # 2026-10-10: log the exact ACPI wake source ("PM: Triggering wakeup from IRQ") for recurring suspend aborts — remove again once stable
    "zswap.enabled=1" # enables zswap
    "zswap.compressor=lz4" # compression algorithm
    "zswap.max_pool_percent=20" # maximum percentage of RAM that zswap is allowed to use
    "zswap.shrinker_enabled=1" # whether to shrink the pool proactively on high memory pressure
    "resume_offset=187985920" # hibernate support, see https://nixos.wiki/wiki/Hibernation
  ];
  # amdgpu.dc to support standby when using external monitor see: https://forums.linuxmint.com/viewtopic.php?t=404544 and 
  #boot.kernelParams = [ "amdgpu.dc=0" "amd_pstate=guided" ];
  # not needed?
  #boot.kernelParams = [ "amd_pstate=guided" ];
  # fix external monitor >=6.18?
  #boot.kernelParams = [ "amdgpu.dcdebugmask=0x10" "amdgpu.dc=1" ];
  #boot.kernelParams = [
  #  "video=DP-10:2560x1440@60"
  #  "video=DP-12:2560x1440@60"
  #];

  powerManagement.enable = true;
  #powerManagement.cpuFreqGovernor = "schedutil";

  boot.supportedFilesystems = [ "ntfs" ];
  boot.initrd.kernelModules = [ "lz4" "amdgpu" ];
  #boot.initrd.systemd.enable = true; # removed, not supported anymore 10/2026
  # Prevent systemd from waiting for network online 
  # (Optional but recommended for faster boot with VPNs)
  systemd.network.wait-online.enable = false; 
  boot.initrd.systemd.network.wait-online.enable = false;

  # Faster shutdown: cap how long systemd waits for a unit (and, in the final
  # systemd-shutdown phase, for leftover processes) before SIGKILL. Default
  # 90 s; a stray process otherwise blocks reboot for 1.5 min (2026-12-27).
  systemd.settings.Manager.DefaultTimeoutStopSec = "30s";
  systemd.user.settings.Manager.DefaultTimeoutStopSec = "15s";

  # hibernate support
  boot.resumeDevice = "/dev/disk/by-uuid/e6e6071d-2737-4f98-ac4f-7bddfc4e8a2d";

  #environment.systemPackages = [ pkgs.lan-mouse_git ];
  #boot.kernelPackages = pkgs.linuxPackages_cachyos; # chaotic
  #services.scx.enable = true; # by default uses scx_rustland scheduler

  networking.hostName = "caladan"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # first package in the list wins on file collisions
  hardware.firmware = lib.mkBefore [ ath11kFirmwarePinned ];

  systemd.services.ath11k-suspend = {
    enable = true;
    description = "Suspend: rmmod ath11k_pci";
    unitConfig = {
      Before = [ "sleep.target" "suspend.target" "hibernate.target" "hybrid-sleep.target" ];
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.kmod}/bin/rmmod ath11k_pci";
    };
    wantedBy = [ "sleep.target" "suspend.target" "hibernate.target" "hybrid-sleep.target" ];
  };

  # 2026-11-22: plain ExecStart=modprobe was blind: ath11k_pci probe returns
  # immediately, the real init runs async in the ath11k_qmi_driver_event
  # workqueue, so the unit reported success while ath11k_dp_alloc failed a
  # second later with -ENOMEM (needs a 1 MiB contiguous order-8 alloc; right
  # after s2idle resume memory is too fragmented for that) -> firmware RDDM
  # crash, radio dead until manual rmmod/modprobe a few minutes later (once
  # compaction had produced >=1 MiB blocks). Now: modprobe, wait for a wlan
  # interface, on failure rmmod + force memory compaction + modprobe again.
  # 2026-12-30: only accept an interface that belongs to ath11k_pci — any wl*
  # also matched a USB WLAN adapter and reported success with the radio dead.
  systemd.services.ath11k-resume = {
    enable = true;
    description = "Resume: modprobe ath11k_pci with DP-alloc-failure retry";
    unitConfig = {
      After = [ "suspend.target" "suspend-then-hibernate.target" "hibernate.target" "hybrid-sleep.target" ];
    };
    serviceConfig = {
      Type = "oneshot";
    };
    script = ''
      wait_for_wlan() {
        # iface appears a few seconds after probe (QMI async init)
        local i
        for i in $(seq 1 10); do
          if ls -d /sys/bus/pci/drivers/ath11k_pci/*/net/wl* >/dev/null 2>&1; then
            return 0
          fi
          sleep 2
        done
        return 1
      }

      attempt() {
        ${pkgs.kmod}/bin/modprobe ath11k_pci || return 1
        wait_for_wlan
      }

      if attempt; then
        echo "ath11k-resume: wlan interface up"
        exit 0
      fi

      for i in 1 2 3; do
        echo "ath11k-resume: ath11k init failed (see kernel log: DP alloc ENOMEM or mhi -110), retry $i/3"
        ${pkgs.kmod}/bin/rmmod ath11k_pci || true
        ${pkgs.kmod}/bin/rmmod ath11k || true
        sleep 3
        # free fragmented pages so the order-8 alloc can succeed
        echo 1 > /proc/sys/vm/compact_memory 2>/dev/null || true
        if attempt; then
          echo "ath11k-resume: wlan interface up after retry $i"
          exit 0
        fi
      done

      echo "ath11k-resume: ath11k still down after retries"
      exit 1
    '';
    wantedBy = [ "suspend.target" "suspend-then-hibernate.target" "hibernate.target" "hybrid-sleep.target" ];
  };

  # XHC0 (the USB-C xHCI host controller, pci:0000:c3:00.3) fired spurious
  # ACPI wakeup events that immediately abort s2idle suspend (system woke
  # ~1s after entering sleep; attribution needed pm_debug_messages=1). The
  # udev rule sets the baseline at device-add time, but xhci_pci's probe()
  # can re-enable wakeup after that (add-event/probe ordering isn't
  # guaranteed), so also force it off right before every suspend, same
  # pattern as ath11k-suspend above.
  #
  # 2026-10-10: same pattern for the dock-side controllers. Manual "Lock &
  # Suspend" from noctalia with the Thunderbolt dock attached aborts s2idle
  # after ~5s (journal: amd_pmc "Last suspend didn't reach deepest state" +
  # dock re-enumeration: thunderbolt 1-2 retimer disconnect, usb7/usb8
  # teardown, r8152 re-probe; wake source was an amdgpu DMUB HPD IRQ,
  # link_index=6 — i.e. a hotplug event from the docked monitors). A
  # dock-attached lid-close with the cable pulled sleeps 12h clean, with
  # the cable in it wakes immediately — so the dock is the waker. Covers
  # the c5:00.x dock path (XHC3=c5:00.3, XHC4=c5:00.4, NHI0=c5:00.5,
  # NHI1=c5:00.6); the laptop's own XHC1 (c3:00.4) intentionally stays
  # enabled so USB devices you plug directly keep working as wake sources.
  services.udev.extraRules = ''
    SUBSYSTEM=="pci", KERNEL=="0000:c3:00.3", ATTR{power/wakeup}="disabled"
    SUBSYSTEM=="pci", KERNEL=="0000:c5:00.3", ATTR{power/wakeup}="disabled"
    SUBSYSTEM=="pci", KERNEL=="0000:c5:00.4", ATTR{power/wakeup}="disabled"
    SUBSYSTEM=="pci", KERNEL=="0000:c5:00.5", ATTR{power/wakeup}="disabled"
    SUBSYSTEM=="pci", KERNEL=="0000:c5:00.6", ATTR{power/wakeup}="disabled"
  '';

  systemd.services.xhci-wakeup-disable = {
    enable = true;
    description = "Suspend: force-disable spurious ACPI wakeups (XHC0 + dock-side USB-C/Thunderbolt)";
    unitConfig = {
      Before = [ "sleep.target" "suspend.target" "hibernate.target" "hybrid-sleep.target" ];
    };
    serviceConfig = {
      Type = "oneshot";
    };
    script = ''
      for dev in 0000:c3:00.3 0000:c5:00.3 0000:c5:00.4 0000:c5:00.5 0000:c5:00.6; do
        echo disabled > /sys/bus/pci/devices/$dev/power/wakeup || true
      done
    '';
    wantedBy = [ "sleep.target" "suspend.target" "hibernate.target" "hybrid-sleep.target" ];
  };

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking (networkmanager itself is enabled in modules/nixos/desktop-common.nix)
  #networking.hostFiles = [ "/etc/hosts.clab" ];
  networking.networkmanager.plugins = [
    pkgs.networkmanager-openconnect # still needed for 42cluster
  #  pkgs.networkmanager-openvpn
  ];

  # Set your time zone.
  # 2026-12-27: fixed zone again. automatic-timezoned (geoclue) rarely paid
  # off (hardly ever in other zones) but kept failing: boot race with geoclue
  # (FDO NoReply) and again on every switch when geoclue restarts — a failed
  # unit makes nh skip the boot entry. When travelling:
  # `sudo timedatectl set-timezone <Zone>` (or re-enable the block below).
  time.timeZone = "Europe/Berlin";
  #services.automatic-timezoned.enable = true;
  ## Boot race: the daemon starts before geoclue is ready and dies with
  ## FDO(NoReply) -> red FAILED on the boot console. Retry until geoclue is up.
  #systemd.services.automatic-timezoned.serviceConfig = {
  #  Restart = "on-failure";
  #  RestartSec = 5;
  #};
  time.hardwareClockInLocalTime = true;

  #services.xserver.videoDrivers = [ "nvidia" ];
  # displaylink and/or modesetting currently breaks suspend
  #services.xserver.videoDrivers = [ "amdgpu" "displaylink" "modesetting" ];
  #services.xserver.videoDrivers = [ "amdgpu" ];
  services.xserver.videoDrivers = [ "modesetting" ]; # recommended default over amdgpu for AMD GPUs on NixOS
  # nix-prefetch-url --name displaylink-580.zip https://www.synaptics.com/sites/default/files/exe_files/2023-08/DisplayLink%20USB%20Graphics%20Software%20for%20Ubuntu5.8-EXE.zip
  # nix-prefetch-url --name displaylink-600.zip https://www.synaptics.com/sites/default/files/exe_files/2024-05/DisplayLink%20USB%20Graphics%20Software%20for%20Ubuntu6.0-EXE.zip
  # https://nixos.wiki/wiki/Displaylink

  #services.xserver.displayManager.sessionCommands = ''
  #  ${lib.getBin pkgs.xorg.xrandr}/bin/xrandr --setprovideroutputsource 2 0
  #'';

  # Enable the Desktop Environments
  #services.displayManager.sddm.enable = true;
  #services.xserver.desktopManager.xfce.enable = true;
  #services.desktopManager.plasma6.enable = true;
  services.udev.packages = with pkgs; [ gnome-settings-daemon ];

  # 2026-10-15 step 1 GDM -> noctalia-greeter (greetd): the greeter ships its
  # own wlroots compositor (no niri/Cage needed) and lists all registered
  # Wayland sessions — niri AND GNOME. GNOME is kept as fallback for good:
  # niri 26.04 can't mirror outputs, but screen mirroring to a projector
  # (GNOME's Super+P) was actually needed in practice (2026-10-16).
  # Keyring unlock moves via PAM with it: greetd instead of gdm (line ~241).
  # 2026-11-22: switched from a hand-rolled greetd default_session to the
  # nixpkgs module. That also fixes session persistence: the greeter stores
  # the last selected session in /var/lib/noctalia-greeter/sync.toml, but the
  # directory never existed (nothing created it), so every boot fell back to
  # the greeter's default (GNOME) instead of the last used session. The
  # module creates the dir (tmpfiles 0750 greeter) and sets up the polkit
  # rule so noctalia can sync appearance without password prompts.
  services.displayManager.noctalia-greeter = {
    enable = true;
    passwordlessSyncUsers = [ "flex" ];
    # Explicit de: matches services.xserver.xkb below (and the umbriel
    # session config in hosts/caladan/home.nix); the greeter's built-in
    # default is us.
    settings.keyboard = {
      layout = "de";
      model = "pc105";
    };
  };
  # 2026-10-15 step 1: GDM is off, greetd owns the seat. mkForce because GDM
  # stays enabled in modules/nixos/desktop-common.nix (shared with
  # giedi-prime) — that host keeps running GNOME, here it's not the login
  # screen anymore (but the GNOME session remains selectable as fallback).
  services.displayManager.gdm.enable = lib.mkForce false;

  # niri: scrollable-tiling Wayland compositor. Default session under the new
  # noctalia-greeter (greetd, see above); GNOME stays registered as fallback.
  # Paired with noctalia v5 (see modules/home-manager/niri) for
  # bar/launcher/lock. https://wiki.nixos.org/wiki/Niri
  programs.niri.enable = true;

  # 2026-11-22: umbriel (noctalia's wlroots compositor, still unreleased,
  # nixpkgs builds an unstable snapshot) as an ADDITIONAL session alongside
  # niri — selectable in the noctalia-greeter, niri stays the default.
  # 2026-11-23: moved from hand-rolled sessionPackages/systemPackages wiring
  # to the nixpkgs programs.umbriel module. That module also registers the
  # systemd --user units (systemd.packages) — without them start-umbriel
  # died silently right after greetd login (observed 2026-11-22, session
  # exited before producing a single log line) — plus xdg-desktop-portal-
  # umbriel (ScreenCast/Screenshot; the gnome portal needs mutter and only
  # works under GNOME sessions) and /share/umbriel/effects via pathsToLink.
  # Portals: modules/home-manager/gtk keeps gtk/gnome as fallbacks.
  programs.umbriel.enable = true;
  # Explicit here since niri's setup guide calls it out directly; GNOME's
  # module already enables it as a side effect, so this is a no-op for now
  # but matters if GNOME ever gets dropped — GNOME stays as the fallback
  # session (mirroring), so polkit comes from there for now.
  security.polkit.enable = true;

  # Configure keymap in X11 (layout set in modules/nixos/desktop-common.nix)
  services.xserver.xkb = {
    #variant = "no-dead-keys";
    variant = "";
    options = "";
    model = "pc105";
  };

  # xfce
  #services.xserver = {
  #  desktopManager = {
  #    xterm.enable = false;
  #    xfce.enable = true;
  #  };
  #  #displayManager.defaultSession = "xfce";
  #};

  # e.g., to detect printers in the network
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
  };

  # https://nixos.wiki/wiki/Printing
  #services.printing.drivers = [ pkgs.hplip ]; # breaks build 20.10.2026
  # universal standard drivers for printing on the go:
  services.printing.drivers = [ pkgs.gutenprint pkgs.cups-filters ]; 

  # Enable sound with pipewire. Base config (pulseaudio disabled, alsa/pulse
  # compat) lives in modules/nixos/desktop-common.nix.
  # 2026-12-27: jack.enable removed — deprecated, it set LD_LIBRARY_PATH to
  # pipewire's JACK libs for EVERY process (global impurity). No JACK app in
  # this config; if one is needed, start it via `pw-jack <app>` (pipewire.jack
  # output, in environment.systemPackages).
  #services.pipewire.jack.enable = true;

  services.gnome.gnome-keyring.enable = true;
  # 2026-10-15 step 1: keyring unlock via PAM moves from gdm to greetd (GDM
  # is off). Without this, vscode/signal would face a locked keyring right
  # after login (see the wrapPasswordStore comment above).
  security.pam.services = {
    greetd.enableGnomeKeyring = true;
    #gdm.enableGnomeKeyring = true;
    #login.enableGnomeKeyring = true;
  };
  #services.gnome.gnome-remote-desktop.enable = true;

  # breaks e.g. nextcloud tray icon:
  #qt = {
  #  enable = true;
  #  platformTheme = "gnome";
  #  style = "adwaita"; # don't use adwaita-dark, will set a whole bunch of QT env vars and break e.g. nextcloud-client tray icon
  #};

  # Enable touchpad support (enabled default in most desktopManager).
  # services.xserver.libinput.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.flex.extraGroups = [ "dialout" ];
  # keep the user manager alive after logout — hermes-agent gateway needs it
  users.users.flex.linger = true;

  users.users.flex.packages = with pkgs; [

      # desktop
      #gnome-themes-extra
      #orchis-theme
      gnome-clocks
      #gnomeExtensions.wintile-windows-10-window-tiling-for-gnome
      gnomeExtensions.gsconnect
      gnomeExtensions.blur-my-shell
      gnomeExtensions.just-perfection
      gnomeExtensions.tiling-shell
      gnomeExtensions.thinkpad-thermal
      gnomeExtensions.thinkpad-battery-threshold
      gnomeExtensions.tailscale-status
      gnomeExtensions.system-monitor-2
      #gnomeExtensions.wiggle
      #gnomeExtensions.appindicator
      adwaita-icon-theme
      kora-icon-theme
      #catppuccin-cursors.mochaBlue
      #catppuccin
      #easyeffects # flatpak now

      # virtualization
      #virtualbox # defined by virtualization. below
      #virt-manager # enabled by virtualization. ... below

      # browsers
      #librewolf # insecure no maintainer in nix - 6/2026 

      # sync & share
      # move to home-manager?
      #nextcloud-client

      # music
      spotify
      #pear-desktop # previously youtube-music # not really used currently

      # password manager
      #bitwarden-desktop

      # dev
      (wrapPasswordStore vscode "code") # further extensions to be defined declaratively? cline, ...? forces gnome-libsecret (niri lacks XDG_CURRENT_DESKTOP electron recognizes)
      #(vscode-with-extensions.override {
      #  vscodeExtensions = with vscode-extensions; [
      #    bbenoist.nix
      #    ms-python.python
      #    ms-azuretools.vscode-docker
      #    ms-vscode-remote.remote-ssh
      #  ] ++ pkgs.vscode-utils.extensionsFromVscodeMarketplace [
      #    {
      #      name = "remote-ssh-edit";
      #      publisher = "ms-vscode-remote";
      #      version = "0.47.2";
      #      sha256 = "1hp6gjh4xp2m1xlm1jsdzxw9d8frkiidhph6nvl24d0h8z34w49g";
      #    }
      #  ];
      #})

      #jetbrains.rust-rover 
      #jetbrains-toolbox 
      #jetbrains.goland # disabled, use vscode for now seems to be enough
      #jetbrains.pycharm # disabled, use vscode for now seems to be enough
      #nodejs_20 # using devenv now
      #fnm # node version manager - using devenv now
      #python3 # using devenv now
      #go # using devenv now
      rustc
      jdk # jameica

      # ops / cloud
      k9s

      # editors
      #zed-editor # currently not used
      #helix # currently not used
      #vimPlugins.LazyVim # not really used
      #neovim

      # msg
      halloy # remove? weechat?
      (wrapPasswordStore signal-desktop "signal-desktop") # forces gnome-libsecret, see vscode wrapper comment above
      #slack
      #webex # does not work anyway currently? using browser-based webex for now

      # ai
      lmstudio
      ollamaVulkanPinned # pinned, see nixpkgs-ollama input in flake.nix

      # conf
      #teams-for-linux

      # productivity
      #super-productivity # flatpak now

      # cli
      eza
      fd
      ripgrep
      bat
      ncdu

      # games
      #steam # enabled by programs.steam below
      #lutris
      #protonup-qt
      #parsec-bin # broke update 2026-06-29, primarily using sunshine and moonlight now (flathub)

      # vpn
      tailscale

      # office
      #libreoffice-fresh # now flathub
      #onlyoffice-desktopeditors

      # emu / retro
      #fsuae # 2026-10-10: fails to build with gcc-16 (`std::numbers` collision in statusline.cpp), upstream dead since 2023 — use amiberry instead
      #fsuae-launcher@master # currently build in unstable breaks with python "distutils" not found, 2024-08-05
      #fsuae-launcher # removed with fsuae (see above)
      #vice # currently breaks build # flatpak now
      amiberry # actively maintained UAE fork, replaces nix fs-uae (gcc-16 breakage, dead upstream); needs Kickstart ROMs (own files, or AROS34.5 replacements from the BlitterStudio/amiberry-kickstarts GitHub repo — not a nixpkgs package)

      # network
      #gns3-gui@2.2.42 # lock gns3-gui to a specific version
      #openvswitch
      ethtool
      iw

      # terminal
      #kitty # remove?
      #zellij
      #starship # enabled as program below
      #alacritty
      #wezterm

      # pdf
      #masterpdfeditor4
      #masterpdfeditor

      # gfx
      gimp
      inkscape
      pinta

      # tex
      #texliveFull # big package - optimize -> DONE separate flake now

      # remote desktop
      anydesk # breaks update 2026-06-29
      remmina

      # video
      yt-dlp

      # 3d printing
      #prusa-slicer

      # sec
      sops
  ];

  home-manager = {
    # caladan runs the whole system on nixos-unstable now; reuse the
    # system's pkgs (unstable) for home-manager instead of home-manager's
    # own nixpkgs input (still pinned to stable), so user packages match.
    useGlobalPkgs = true;
    # also pass inputs to home-manager modules
    extraSpecialArgs = { inherit inputs; };
    backupFileExtension = "backup";
    users = {
      "flex" = import ./home.nix;
    };
  };

  #nix.optimise.automatic = true;
  #
  #nix.gc = {
  #  automatic = true;
  #  dates = "weekly";
  #  options = "--delete-older-than 14d";
  #};

  programs.nh = {
    enable = true;
    clean = {
      enable = true;
      dates = "06:00"; # Daily at 6 AM
      extraArgs = "--optimise --keep-since 14d --keep 10";
    };
    flake = "/home/flex/flexos"; # sets NH_OS_FLAKE variable for you
  };

  fonts.packages = with pkgs; [
    google-fonts # nunito for hs-fulda
    liberation_ttf # dfg
    fira-code # dfg
  ];

  # e.g., to allow cachix for devenv: https://devenv.cachix.org
  nix.extraOptions = ''
    extra-substituters = https://devenv.cachix.org https://nixpkgs-python.cachix.org
    extra-trusted-public-keys = devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw= nixpkgs-python.cachix.org-1:hxjI7pFxTyuTHn2NkvWCrAUcNZLNS3ZAvfYNuYifcEU=
  '';
  # for xfce: really necessary?
  #nixpkgs.config.pulseaudio = true;
  nixpkgs.config.rocmSupport = true;

  # vscode, signal, kuro, ... :(
  #nixpkgs.config.permittedInsecurePackages = [
  #  #"electron-22.3.27"
  #  #"electron-25.9.0"
  #  "electron-29.4.6"
  #];

  # not needed?
  #hardware.amdgpu.initrd.enable = true; #redundant?
  #hardware.amdgpu.opencl.enable = true; # brings back rocm and this currently does not compile in v6.0.2

  #nixpkgs.config.packageOverrides =
  #  pkgs: {
  #    vaapiIntel = pkgs.vaapiIntel.override {
  #    enableHybridCodec = true;
  #  };
  #};
  # OpenGL
  #hardware.opengl = {
  #  enable = true;
  #  driSupport = true;
  #  driSupport32Bit = true;
  #  extraPackages = with pkgs; [
  #    intel-media-driver
  #    vaapiIntel
  #    vaapiVdpau
  #    libvdpau-va-gl
  #  ];
  #};

  #hardware.nvidia = {
  #  # Modesetting is required.
  #  modesetting.enable = true;
  #  # Nvidia power management. Experimental, and can cause sleep/suspend to fail.
  #  powerManagement.enable = false;
  #  # Fine-grained power management. Turns off GPU when not in use.
  #  # Experimental and only works on modern Nvidia GPUs (Turing or newer).
  #  powerManagement.finegrained = false;
  #  # Use the NVidia open source kernel module (not to be confused with the
  #  # independent third-party "nouveau" open source driver).
  #  # Support is limited to the Turing and later architectures. Full list of
  #  # supported GPUs is at:
  #  # https://github.com/NVIDIA/open-gpu-kernel-modules#compatible-gpus
  #  # Only available from driver 515.43.04+
  #  # Currently alpha-quality/buggy, so false is currently the recommended setting.
  #  open = false;
  #  # Enable the Nvidia settings menu,
  #	# accessible via `nvidia-settings`.
  #  nvidiaSettings = true;
  #  # Optionally, you may need to select the appropriate driver version for your specific GPU.
  #  package = config.boot.kernelPackages.nvidiaPackages.stable;
  #  prime = {
  #    offload = {
  #		enable = true;
  #		enableOffloadCmd = true;
  #	  };
  #    # Make sure to use the correct Bus ID values for your system!
  #    intelBusId = "PCI:0:2:0";
  #    nvidiaBusId = "PCI:1:0:0";
  #  };
  #};

  #hardware.opengl.extraPackages = with pkgs; [
  #  rocmPackages.clr.icd
  #];

  #not needed anymore:
  #hardware.opengl.driSupport = true; # This is already enabled by default
  hardware.graphics.enable = true;
  hardware.graphics.enable32Bit = true; # For 32 bit applications

  hardware.graphics.extraPackages = with pkgs; [
    #rocmPackages.clr.icd
  ];

  hardware.logitech.wireless.enable = true;
  #programs.openlogi.enable = true; # solaar is enough for now - I don't really use smart functions
  programs.solaar.enable = true;

  # hosts file allow write for containerlab
  environment.etc.hosts.enable = false;

  # to build ff a lot of /bin/bash was given in like every file
  services.envfs.enable = true;

  # Declarative flatpak package management via nix-flatpak (github:gmodena/nix-flatpak).
  # uninstallUnmanaged is intentionally NOT set: this list is additive only for now
  # (missing packages get installed, but nothing installed outside this list gets removed).
  services.flatpak = {
    enable = true;
    remotes = [
      { name = "flathub"; location = "https://dl.flathub.org/repo/flathub.flatpakrepo"; }
#      {
#        name = "threema-desktop";
#        location = "https://releases.threema.ch/flatpak/threema-desktop/";
#        gpg-import = "${./flatpak-keys/threema-desktop.gpg}";
#      }
    ];
    packages = [
      "org.libreoffice.LibreOffice"
      # 2026-12-27: Threema disabled (remote above too) — Threema's signing subkey
      # 57140C27F527D8CA expired 2026-11-28, also in the key published in
      # releases.threema.ch/…/ch.threema.threema-desktop.flatpakref, so
      # flatpak-managed-install failed and nh refused the boot entry. App stays
      # installed (additive-only list) but gets no updates. Re-enable once
      # Threema ships a renewed key (refresh flatpak-keys/threema-desktop.gpg).
      #{ appId = "ch.threema.threema-desktop"; origin = "threema-desktop"; }
      "com.bitwarden.desktop"
      #"com.blitterstudio.amiberry" # 2026-10-10: replaced by nixpkgs amiberry (fs-uae dropped, see emu section); list is additive-only, uninstall manually via `flatpak uninstall com.blitterstudio.amiberry`
      "com.github.IsmaelMartinez.teams_for_linux"
      "com.github.wwmm.easyeffects"
      "com.protonvpn.www"
      "com.super_productivity.SuperProductivity"
      "com.usebottles.bottles"
      "de.willuhn.Jameica"
      "me.dumke.Reinschrift"
      "net.sf.VICE"
      "net.trowell.typesetter"
      "com.moonlight_stream.Moonlight"
      "tech.dongdongbh.mindwtr"
      #"org.freedesktop.Bustle"
    ];
    update.onActivation = true;
    # Flatpak sandboxes get an allow-listed session bus; mindwtr (Tauri) hits
    # org.freedesktop.secrets to store its WebDAV password but the app's
    # finish-args don't request it, so the keyring reads as "unavailable" and
    # it falls back to plaintext secrets.toml. The wrapPasswordStore fix above
    # can't help here — sandboxes don't exec the wrapped host binaries.
    # Note: merged with (not replacing) any manually applied overrides.
    overrides = {
      "tech.dongdongbh.mindwtr" = {
        "Session Bus Policy" = { "org.freedesktop.secrets" = "talk"; };
      };
    };
  };
  
  # not needed anymore?, for vscode:
  #environment.sessionVariables.NIXOS_OZONE_WL = "1";
  environment.sessionVariables = {
    QT_QPA_PLATFORM = "wayland;xcb"; # ensure wayland for qt apps, removed warning "Ignoring XDG_SESSION_TYPE=wayland on Gnome. Use QT_QPA_PLATFORM=wayland to run on Wayland anyway."
  };

  # Set the default editor to vim
  environment.variables.EDITOR = "vim";

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
  #  vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
  #  wget
    vim
    pipewire.jack # pw-jack wrapper, see services.pipewire.jack note
    htop
    nautilus-python
    libimobiledevice # iphone
    ifuse # iphone - optional to mount using ifuse
    reaction # ip46tables
    pciutils
    psmisc # killall, ...
    clinfo
    attic-client # push builds to the attic cache on cardassia (hosts/cardassia/attic.nix)
    #kdePackages.xwaylandvideobridge # needed for x11 programs using video in wayland
    #spice-gtk # needed for usb pass through in virt-manager
    usbutils # lsusb etc.
    #libfido2
    dnsmasq
    ebtables
    #lan-mouse_git # chaotic # dead
    lan-mouse
    #gnomeExtensions.appindicator
    # not needed anymore?
    #libappindicator-gtk2
    #libappindicator-gtk3
    #kdePackages.breeze-gtk
    # niri session (see programs.niri.enable above)
    noctalia # v5 native shell: bar/launcher/control-center/lock-screen, run by the
    # systemd --user service in modules/home-manager/niri/default.nix
    xwayland-satellite # XWayland app support under niri, https://wiki.nixos.org/wiki/Niri#XWayland_apps_not_working
    inputs.muxus.packages.${pkgs.stdenv.hostPlatform.system}.default # SSH/RDP/VNC client with network-device workbench (own flake input, built from its pinned nixpkgs)
  ];

  # conflicts with services.power-profiles-daemon.enable = true;
  #services.tlp = {
  #  enable = true;
  #  settings = {
  #    TLP_DEFAULT_MODE = "BAT";
  #    TLP_PERSISTENT_DEFAULT = 1;
  #  };
  #};
  #services.power-profiles-daemon.enable = false; 
  #services.power-profiles-daemon.enable = true; 

  #powerManagement.powertop.enable = true;

  # iPhone devices
  services.usbmuxd = {
    enable = true;
    package = pkgs.usbmuxd2;
  };

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  #programs.mtr.enable = true;
  #programs.gnupg.agent = {
  #  enable = true;
  #  enableSSHSupport = true;
  #};

  # support appimage - e.g., for copperline
  programs.appimage = {
    enable = true;
    binfmt = true;
  };

  programs = {
    fuse.userAllowOther = true;
    mtr.enable = true;
    gnupg.agent = {
      enable = true;
      enableSSHSupport = true;
      pinentryPackage = pkgs.pinentry-gnome3;
      # when trying kde:
      # pinentryPackage = pkgs.pinentry-qt;
    };
  };

  # containerlab 
  #security.wrappers.containerlab = {
  #  source = "${pkgs.containerlab}/bin/containerlab";
  #  capabilities = "cap_net_admin,cap_net_raw,cap_sys_admin+eip";
  #  owner = "root";
  #  group = "root";
  #};

  # In sudoers via NixOS:
  # containerlab NOPASSWD rules live in modules/nixos/common.nix; nsenter and
  # docker NOPASSWD is caladan-only (container debugging).
  security.sudo.extraRules = [{
    users = [ "flex" ];
    commands = [
      {
        command = "${pkgs.util-linux}/bin/nsenter";
        options = [ "NOPASSWD" ];
      }
      {
        command = "${pkgs.docker}/bin/docker";
        options = [ "NOPASSWD" ];
      }
    ];
  }];

  programs.virt-manager.enable = true;

  # disabled: using virt-manager and kvm by default
  #virtualisation.virtualbox.host.enable = true;
  #causes recompilation:
  #virtualisation.virtualbox.host.enableExtensionPack = true;
  #users.extraGroups.vboxusers.members = [ "flex" ];

  virtualisation.spiceUSBRedirection.enable = true;

  # Steam Configuration
  programs.steam = {
    enable = true;
    remotePlay.openFirewall = true;
    dedicatedServer.openFirewall = true;
    gamescopeSession.enable = true;
  };

  #programs.hyprland = {
  #  enable = true;
  #  #package = inputs.hyprland.packages.${pkgs.system}.hyprland;
  #  xwayland.enable = true;
  #};

  programs.dconf.enable = true;
  programs.seahorse.enable = true;

  # needed when kde and gnome are enabled:
  #programs.ssh.askPassword = pkgs.lib.mkForce "${pkgs.kdePackages.ksshaskpass.out}/bin/ksshaskpass";

  # List services that you want to enable:

  services.fwupd.enable = true;

  # ollama as a system service, emergency fallback for hermes (now on omnius:
  # its fallback_model points at this instance over Tailscale). Vulkan build —
  # the same package the user already had in home packages.
  services.ollama = {
    enable = true;
    package = ollamaVulkanPinned; # pinned, see nixpkgs-ollama input in flake.nix
    # Listen on all interfaces so omnius can reach it via the tailnet;
    # the firewall already restricts inbound to trusted interfaces
    # (tailscale0 + virbr0), so LAN/guests stay out.
    host = "0.0.0.0";
    # Static user instead of the module default (DynamicUser + PrivateUsers):
    # the Oct 31 manual model migration (rsync ~/.ollama → /var/lib/ollama)
    # left files owned by the static `ollama` user, which the DynamicUser
    # userns maps to nobody → "permission denied" at startup. With a static
    # user the ownership model is stable. NOTE: /var/lib/ollama currently is
    # a symlink into /var/lib/private/ollama (DynamicUser layout) — untangled
    # once, see the root commands in the 2026-11-08 session notes.
    user = "ollama";
    group = "ollama";
    # 2026-10-31: 15 min instead of 24h — 24h kept gpt-oss:20b (15.6 GB) resident
    # and drove the Oct 31 night into OOM (RAM+swap full, OOM killer killed the
    # desktop session). 15 min unloads after idle; hermes reloads in seconds on demand.
    environmentVariables = { OLLAMA_KEEP_ALIVE = "15m"; };
  };

  # tailscale/openssh enable live in modules/nixos/desktop-common.nix
  #services.tailscale.useRoutingFeatures = "client";

  #services.fprintd.enable = true;
  #services.fprintd.tod.enable = true;

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  #networking.firewall = {
  # # if packets are still dropped, they will show up in dmesg
  #logReversePathDrops = true;
  # # wireguard trips rpfilter up
  # extraCommands = ''
  #   ip46tables -t mangle -I nixos-fw-rpfilter -p udp -m udp --sport 51820 -j RETURN
  #   ip46tables -t mangle -I nixos-fw-rpfilter -p udp -m udp --dport 51820 -j RETURN
  # '';
  # extraStopCommands = ''
  #   ip46tables -t mangle -D nixos-fw-rpfilter -p udp -m udp --sport 51820 -j RETURN || true
  #   ip46tables -t mangle -D nixos-fw-rpfilter -p udp -m udp --dport 51820 -j RETURN || true
  # '';
  #};
  #networking.firewall.checkReversePath = false;
  #networking.firewall.checkReversePath = "loose";

  networking.firewall = {
    enable = true;
    # Always allow traffic from your Tailscale network
    trustedInterfaces = [
      "virbr0" # allow VM NAT / Internet access
      config.services.tailscale.interfaceName # trust tailscale dev
    ];
    allowedUDPPorts = [
      51820 # wireguard Clients and peers can use the same port, see listenport
      config.services.tailscale.port # Allow the Tailscale UDP port through the firewall
    ]; 
    #allowedTCPPorts = [ 3389 ]; # gnome remote desktop
  };

  # temporary rules: nixos-firewall-tool, e.g.:
  #   sudo nixos-firewall-tool open tcp 4001

  #networking.firewall = {
  # # if packets are still dropped, they will show up in dmesg
  # logReversePathDrops = true;
  # # wireguard trips rpfilter up
  # extraCommands = ''
  #   ip46tables -t mangle -I nixos-fw-rpfilter -p udp -m udp --sport 47334 -j RETURN
  #   ip46tables -t mangle -I nixos-fw-rpfilter -p udp -m udp --sport 51820 -j RETURN
  #   ip46tables -t mangle -I nixos-fw-rpfilter -p udp -m udp --dport 47334 -j RETURN
  #   ip46tables -t mangle -I nixos-fw-rpfilter -p udp -m udp --dport 51820 -j RETURN
  # '';
  # extraStopCommands = ''
  #   ip46tables -t mangle -D nixos-fw-rpfilter -p udp -m udp --sport 47334 -j RETURN || true
  #   ip46tables -t mangle -D nixos-fw-rpfilter -p udp -m udp --sport 51820 -j RETURN || true
  #   ip46tables -t mangle -D nixos-fw-rpfilter -p udp -m udp --dport 47334 -j RETURN || true
  #   ip46tables -t mangle -D nixos-fw-rpfilter -p udp -m udp --dport 51820 -j RETURN || true
  # '';
  #}

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "23.11"; # Did you read the comment?

}
