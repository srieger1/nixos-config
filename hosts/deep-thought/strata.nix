# Strata (github.com/niko1221/strata) — local LLM inference on the RX 7900 XTX.
# Pattern from github:Shochraos/Nixfiles modules/features/ai/local.nix (docker
# oci-container, API key via sops), adapted for AMD + tailnet access.
#
# Two models, ONE at a time (each needs most of the 24 GiB VRAM):
#   strata-qwen4    Qwen4-35B-A3B "Balanced" (22.6 GB) — default, starts at boot
#                   http://deep-thought:8080/v1   (Anthropic API: http://deep-thought:8080)
#   strata-glimmer  Muse-Glimmer 1.5 30B (vision, CPU picture reader) — on demand
#                   http://deep-thought:8081/v1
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
          MODEL = "Balanced";
          CONTEXT = "128k";
          KV = "int8";
          VISION = "off";
          STRATA_SET = "vram-reserve=1536";
        };
      };
      strata-glimmer = mkStrata {
        name = "strata-glimmer";
        port = 8081;
        environment = {
          FAMILY = "glimmer";
          MODEL = "UD-Q4_K_XL";
          KV = "int8";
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

  # Exactly one model on the card at a time; qwen4 is the default at boot.
  systemd.services.strata-qwen4 = {
    conflicts = [ "strata-glimmer.service" ];
    wantedBy = [ "multi-user.target" ];
    # No restart loop on a failed (e.g. still downloading / OOM) start.
    serviceConfig.Restart = lib.mkForce "no";
  };
  systemd.services.strata-glimmer = {
    conflicts = [ "strata-qwen4.service" ];
    serviceConfig.Restart = lib.mkForce "no";
  };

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
