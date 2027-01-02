# Strata (github.com/niko1221/strata) — local LLM inference on the RX 7900 XTX.
# Pattern from github:Shochraos/Nixfiles modules/features/ai/local.nix (docker
# oci-container, API key via sops), adapted for AMD + tailnet access.
#
# Two models, ONE at a time (each needs most of the 24 GiB VRAM):
#   strata-qwen4    Qwen4-35B-A3B UD-Q4_K_XL GGUF (~22 GB), tuned — default, starts at boot
#                   http://deep-thought.tail58cb2.ts.net:8080/v1   (Anthropic API: http://deep-thought.tail58cb2.ts.net:8080)
#   strata-glimmer  Muse-Glimmer 1.5 30B (vision, CPU picture reader) — on demand
#                   http://deep-thought.tail58cb2.ts.net:8081/v1
# Switch: `systemctl start strata-glimmer` (stops strata-qwen4 via Conflicts),
# back with `systemctl start strata-qwen4`. flex may do that without sudo
# (polkit rule below). Model files live in /var/lib/strata (first start
# downloads them — takes a while).
#
# IMAGE: there is no published rocm-gfx110x image newer than 0.2.22, and
# Glimmer arrived later. So the image is built ONCE on deep-thought from the
# release's RX 7900 engine packages (strata-engine + strata-glimmer 0.1.94,
# tag v0.2.42) with upstream tools/docker/build.sh:
#   /var/lib/strata-build/build.sh   →   local image strata:0.2.42-rocm-gfx110x
# (not declarative: rebuild by hand when bumping, then change `image` below).
#
# Network: --network=host so the NixOS firewall applies (docker's -p
# publishing bypasses it); ports 8080/8081 are opened on tailscale0 only.
# Every request needs the API key (sops: secrets/deep-thought.yaml
# strata/api-key) — with a key set, Strata also turns off its DNS-rebinding
# host check, so `deep-thought` as host name works.
{ config, lib, pkgs, ... }:
let
  image = "strata:0.2.42-rocm-gfx110x";
  dataDir = "/var/lib/strata";
  keyInContainer = "/run/strata-api-key";
  keyOnHost = config.sops.secrets."strata/api-key".path;

  mkStrata = { name, port, environment }: {
    inherit image;
    # Unit name = container name (default would be docker-<name>), so the
    # systemd.services.<name> overrides below hit the real unit.
    serviceName = name;
    autoStart = false;
    volumes = [ "${dataDir}:/data" ];
    environment = environment // {
      PORT = toString port;
      # Own launch preset per container in the shared /data (default "docker"
      # would make the two models collide on one saved launch).
      PRESET = name;
      API_KEY_FILE = keyInContainer;
      # The launcher checks the signed update feed at every start and fetches
      # a newer engine itself (image 0.2.42 ships 0.1.94, 2026-12-29 it pulled
      # 0.1.98) — no image rebuild / `strata update` needed for engine bumps.
      # Default target /opt/strata/components is inside the --rm container,
      # so the ~500 MB engine was re-downloaded on EVERY start; keep it in
      # /data instead (shared by both containers). After a big engine jump
      # the saved tuning may be stale: start once with RETUNE = "1".
      STRATA_COMPONENTS_DIR = "/data/components";
    };
    extraOptions = [
      "--network=host"
      "--device=/dev/kfd"
      "--device=/dev/dri"
      "--group-add=video"
      "--group-add=${toString config.users.groups.render.gid}"
      "--ulimit=memlock=-1:-1"
      "--shm-size=2g"
      "--stop-timeout=120"
      "--mount=type=bind,source=${keyOnHost},target=${keyInContainer},readonly"
    ];
  };
in
{
  sops.defaultSopsFile = ../../secrets/deep-thought.yaml;
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
  # Readable by group docker (flex is in it): the harness configs in home.nix
  # read the key from this file at runtime, never from the store.
  sops.secrets."strata/api-key" = {
    group = "docker";
    mode = "0440";
  };

  # hermes reads the Strata key as OPENAI_API_KEY (its lmstudio provider),
  # via an env file it merges into ~/.hermes/.env at activation.
  sops.templates."hermes-strata.env" = {
    content = ''
      OPENAI_API_KEY=${config.sops.placeholder."strata/api-key"}
    '';
    owner = "flex";
    mode = "0400";
  };

  systemd.tmpfiles.rules = [ "d ${dataDir} 0750 root root -" ];

  virtualisation.oci-containers = {
    backend = "docker";
    containers = {
      strata-qwen4 = mkStrata {
        name = "strata-qwen4";
        port = 8080;
        environment = {
          FAMILY = "qwen4-35b-a3b";
          # Was "Balanced" (.strata build) until 2026-12-29: the .strata builds
          # (Compact/Balanced/Ultra) have no tuning settings, only the GGUF
          # builds do. Measured on this card (strata bench run, standard-v1,
          # reports in /var/lib/strata/bench/):
          #   Balanced           prompt 4k/16k 4362/4826 tok/s, decode 128/131/118
          #   UD-Q4_K_XL         prompt 4k/16k 5331/5783 tok/s, decode 162/133/137
          #   UD-Q4_K_XL + tune  prompt 4k/16k 5222/5853 tok/s, decode 152/141/140
          # (decode: short / 4k / 16k prompt). Tuning itself ~+6% at most,
          # mostly noise; the gain is the build. Model id changes with the
          # build: qwen4-35b-a3b-ud-q4_k_xl (hard-coded in omp/default.nix,
          # deep-thought-ai.nix, hosts/deep-thought/home.nix).
          MODEL = "UD-Q4_K_XL";
          CONTEXT = "128k";
          KV = "int8";
          VISION = "off";
          STRATA_SET = "vram-reserve=1536";
          # Tuned once (~7 min at the first start), result kept in the preset
          # in /data; later starts reuse it. After an image/engine bump add
          # RETUNE = "1" for one start.
          TUNE = "quick";
        };
      };
      strata-glimmer = mkStrata {
        name = "strata-glimmer";
        port = 8081;
        environment = {
          FAMILY = "glimmer";
          MODEL = "UD-Q4_K_XL";
          CONTEXT = "128k"; # = Strata's default, pinned: the clients hard-code it
          # Was "int8" until 2027-01-01: not a Muse-Glimmer format, so the
          # launcher dropped it and the engine chose itself — at 128k that is
          # q4_1 unless 4 GiB stay free on top of fp16. 128k of memory costs
          # only fp16 1.63 / q8_0 0.86 / q4_1 0.51 GiB here; q8_0 is what
          # Strata's own planner names for a 24 GB card above 64k.
          KV = "q8_0";
          # No TUNE: the tuner has no settings for this family (it would log
          # "Tuning skipped"). The DFlash-2 drafter is on by default.
          # Picture reader (mmproj) on the CPU: 0 VRAM, the whole card stays
          # for the model. The launcher still prints "[!] Pictures could not
          # be switched on … text only" (0.2.42) — FALSE ALARM: the engine
          # logs "vision mmproj loaded on CPU/RAM" and answers image
          # requests correctly (tested 2026-12-27).
          VISION = "cpu";
        };
      };
    };
  };

  # Exactly one model on the card at a time (boot default: strata-default below).
  systemd.services.strata-qwen4 = {
    conflicts = [ "strata-glimmer.service" ];
    requires = [ "strata-components-seed.service" ];
    after = [ "strata-components-seed.service" ];
    # No restart loop on a failed (e.g. still downloading / OOM) start.
    serviceConfig.Restart = lib.mkForce "no";
  };
  systemd.services.strata-glimmer = {
    conflicts = [ "strata-qwen4.service" ];
    requires = [ "strata-components-seed.service" ];
    after = [ "strata-components-seed.service" ];
    serviceConfig.Restart = lib.mkForce "no";
  };

  # Qwen4 is the default at boot, but NOT via wantedBy on strata-qwen4 itself:
  # every `switch` starts inactive units of multi-user.target, which would fight
  # a running glimmer over `conflicts` and fail the deploy (2027-01-02). This
  # unit stays active after boot, and only acts when glimmer isn't in use.
  systemd.services.strata-default = {
    description = "Start the default Strata model unless another one is in use";
    wantedBy = [ "multi-user.target" ];
    after = [ "strata-glimmer.service" ];
    restartIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      case "$(${config.systemd.package}/bin/systemctl show -P ActiveState strata-glimmer.service)" in
        active | activating | reloading) echo "glimmer is in use, leaving it alone" ;;
        *) ${config.systemd.package}/bin/systemctl start --no-block strata-qwen4.service ;;
      esac
    '';
  };

  # With STRATA_COMPONENTS_DIR set, the launcher only UPDATES an engine it
  # finds there — an empty folder fails the start ("No engine for this PC was
  # found in /data/components", 2026-12-29). Seed it once from the image's
  # bundled engines; the launcher then updates them in place.
  systemd.services.strata-components-seed = {
    requires = [ "docker.service" ];
    after = [ "docker.service" ];
    unitConfig.ConditionPathExists = "!${dataDir}/components/engine";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${config.virtualisation.docker.package}/bin/docker run --rm \
        -v ${dataDir}:/data --entrypoint sh ${image} \
        -c 'mkdir -p /data/components && cp -a /opt/strata/components/. /data/components/'
    '';
  };

  # `strata-switch glimmer|qwen4|status`, for a shell and as the forced command
  # of omnius' ssh key (configuration.nix): then the request is in
  # SSH_ORIGINAL_COMMAND, and nothing but these words is accepted.
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "strata-switch";
      runtimeInputs = [ config.systemd.package ];
      text = ''
        want="''${SSH_ORIGINAL_COMMAND:-''${1:-}}"
        case "''${want#strata-switch }" in
          qwen4) systemctl start strata-qwen4.service ;;
          glimmer) systemctl start strata-glimmer.service ;;
          status)
            for u in strata-qwen4 strata-glimmer; do
              echo "$u: $(systemctl is-active "$u.service" || true)"
            done
            ;;
          *) echo "usage: strata-switch glimmer | qwen4 | status" >&2; exit 2 ;;
        esac
      '';
    })
  ];

  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 8080 8081 ];

  # flex (docker group) may start/stop/restart the two strata units.
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          ["strata-qwen4.service", "strata-glimmer.service"].indexOf(action.lookup("unit")) >= 0 &&
          ["start", "stop", "restart"].indexOf(action.lookup("verb")) >= 0 &&
          subject.isInGroup("docker")) {
        return polkit.Result.YES;
      }
    });
  '';
}
