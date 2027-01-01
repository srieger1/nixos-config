# Suspend deep-thought only when it is really unused.
#
# GNOME's own idle suspend (gsd-power, 15 min) only watches local
# keyboard/mouse input: it suspended the machine mid-deploy over SSH
# (2026-12-26). So GNOME/GDM auto-suspend is OFF, and this timer decides
# instead. "In use" = any of:
#   - local desktop input within the idle window (Mutter IdleMonitor)
#   - an established SSH connection (interactive, nixos-rebuild, scp, ...)
#   - a coding agent CLI working (claude, omp, opencode, pi — paseo sessions):
#     its process tree used >= agentCpuSeconds CPU since the last check;
#     an agent idling at its prompt does not count
#   - a model loaded in ollama (KEEP_ALIVE 15m keeps it awake after use)
#   - the 7900 XTX busy (gpu_busy_percent above threshold)
#   - an open client connection to the Strata API (8080/8081), or a strata
#     unit still downloading/loading its model (running, /health not OK)
#   - a running docker container other than strata-* (containerlab labs)
#   - a sleep-blocking inhibitor (`systemd-inhibit --what=sleep ...`)
#   - gaming mode (gaming.nix): gamepads don't count as desktop input
# Only after IDLE_MINUTES without any of these: systemctl suspend.
# Wake again via Wake-on-LAN (enp5s0, MAC d8:5e:d3:58:12:74).
{ pkgs, lib, ... }:
let
  idleMinutes = 30;
  gpuBusyThreshold = 15; # percent
  agentCpuSeconds = 5; # CPU seconds of agent process trees per check interval (5 min)
  stateDir = "/run/idle-suspend";

  check = pkgs.writeShellApplication {
    name = "idle-suspend-check";
    runtimeInputs = with pkgs; [ coreutils gnugrep gnused gawk jq procps iproute2 systemd curl docker glib util-linux ];
    text = ''
      mkdir -p ${stateDir}
      last="${stateDir}/last-busy"
      now=$(date +%s)
      [ -f "$last" ] || echo "$now" > "$last"

      busy() { echo "busy: $1"; echo "$now" > "$last"; exit 0; }

      # Coding agent CLIs of user flex — only when they actually work. A mere
      # running process is not enough: an idle pi/claude left open in a paseo
      # terminal kept the machine awake all night (2026-12-27). So: CPU time
      # of all agent processes plus their descendants (shells, builds, ...;
      # --cumulative adds already-exited children) since the previous check
      # must exceed agentCpuSeconds. Runs first so the stored counter is
      # updated on every check, not only when nothing else is busy.
      cpufile="${stateDir}/agent-cpu"
      roots=$(pgrep -u flex -x 'claude|omp|opencode|pi' | tr '\n' ' ' || true)
      cpu=0
      if [ -n "$roots" ]; then
        cpu=$(ps -e --cumulative -o pid=,ppid=,times= | awk -v roots="$roots" '
          { ppid[$1] = $2; t[$1] = $3 }
          END {
            n = split(roots, r, " "); for (i = 1; i <= n; i++) mark[r[i]] = 1
            do { changed = 0
              for (p in ppid) if (!(p in mark) && (ppid[p] in mark)) { mark[p] = 1; changed = 1 }
            } while (changed)
            s = 0; for (p in mark) s += t[p]; print s
          }')
      fi
      prev=$(cat "$cpufile" 2>/dev/null || echo 0)
      echo "$cpu" > "$cpufile"
      delta=$(( cpu - prev ))
      if [ "$delta" -ge ${toString agentCpuSeconds} ]; then busy "agent (''${delta}s cpu)"; fi

      # Gaming mode (gaming.nix): never suspend automatically.
      if [ -e /run/gaming-mode ]; then busy gaming-mode; fi

      # SSH connections (inbound :22).
      if [ -n "$(ss -Htn state established '( sport = :22 )')" ]; then busy ssh; fi

      # ollama with a loaded model.
      if curl -fsS --max-time 3 http://127.0.0.1:11434/api/ps 2>/dev/null | grep -q '"name"'; then busy ollama; fi

      # GPU load (any amdgpu card exposing gpu_busy_percent).
      for f in /sys/class/drm/card*/device/gpu_busy_percent; do
        [ -r "$f" ] || continue
        if [ "$(cat "$f")" -ge ${toString gpuBusyThreshold} ]; then busy "gpu $f"; fi
      done

      # Strata API in use (open client connections to 8080/8081). The strata
      # containers themselves run permanently and don't count as "busy".
      if [ -n "$(ss -Htn state established '( sport = :8080 or sport = :8081 )')" ]; then busy strata-api; fi
      # A strata unit that runs but isn't healthy yet is downloading or
      # loading its model (first start: tens of GB) — don't suspend then.
      for s in strata-qwen4:8080 strata-glimmer:8081; do
        if systemctl is-active --quiet "''${s%%:*}" \
           && ! curl -fs -o /dev/null --max-time 3 "http://127.0.0.1:''${s##*:}/health"; then
          busy "''${s%%:*} loading"
        fi
      done

      # Running containers other than strata (containerlab labs etc.).
      if [ -S /run/docker.sock ] && docker ps --format '{{.Names}}' 2>/dev/null | grep -qv '^strata-'; then busy docker; fi

      # Explicit sleep-blocking inhibitors (GNOME's own are 'delay' or
      # handle-* only, so they don't count).
      # ListInhibitors → [[what, who, why, mode, uid, pid], ...]
      if busctl --json=short call org.freedesktop.login1 /org/freedesktop/login1 \
           org.freedesktop.login1.Manager ListInhibitors 2>/dev/null \
         | jq -e '.data[0] | any(.[3] == "block" and (.[0] | split(":") | index("sleep")))' >/dev/null; then
        busy inhibitor
      fi

      # Local desktop input: Mutter idle time of every graphical session.
      for uid in $(loginctl list-sessions --no-legend | awk '{print $2}' | sort -u); do
        bus="/run/user/$uid/bus"
        [ -S "$bus" ] || continue
        user=$(id -nu "$uid")
        ms=$(runuser -u "$user" -- env DBUS_SESSION_BUS_ADDRESS="unix:path=$bus" \
               gdbus call --session --dest org.gnome.Mutter.IdleMonitor \
               --object-path /org/gnome/Mutter/IdleMonitor/Core \
               --method org.gnome.Mutter.IdleMonitor.GetIdletime 2>/dev/null \
             | sed -nE 's/.*uint64 ([0-9]+).*/\1/p' || true)
        # (not `grep -oE '[0-9]+' | head -1`: that picked the "64" of
        # "uint64" → desktop always "busy" while a GNOME session ran)
        if [ -n "$ms" ] && [ "$ms" -lt $(( ${toString idleMinutes} * 60 * 1000 )) ]; then busy "desktop $user"; fi
      done

      idle=$(( now - $(cat "$last") ))
      echo "idle for $(( idle / 60 )) min"
      if [ "$idle" -ge $(( ${toString idleMinutes} * 60 )) ]; then
        echo "suspending"
        systemctl suspend
      fi
    '';
  };
in
{
  # GNOME (user session) and GDM greeter must not suspend on their own.
  services.displayManager.gdm.autoSuspend = false;
  programs.dconf.profiles.user.databases = [
    {
      settings."org/gnome/settings-daemon/plugins/power" = {
        sleep-inactive-ac-type = "nothing";
        sleep-inactive-battery-type = "nothing";
      };
    }
  ];

  systemd.services.idle-suspend = {
    description = "Suspend when deep-thought is not in use";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe check;
    };
  };
  systemd.timers.idle-suspend = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "10min";
      OnUnitActiveSec = "5min";
    };
  };

  # After resume the idle clock starts over (otherwise the stale timestamp
  # from before suspend would trigger an immediate re-suspend).
  powerManagement.resumeCommands = ''
    mkdir -p ${stateDir}; date +%s > ${stateDir}/last-busy
  '';

  # Wake-on-LAN (magic packet) on the onboard NIC.
  networking.interfaces.enp5s0.wakeOnLan.enable = true;
}
