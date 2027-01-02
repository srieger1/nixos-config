# deep-thought-ai.nix — the Strata server on deep-thought (RX 7900 XTX, see
# hosts/deep-thought/strata.nix) as backend for the agent CLIs on this
# machine, over the tailnet. Used by caladan and omnius.
#
#   provider              model                                  commands
#   deep-thought          Qwen4-35B-A3B  :8080 (default there)   {claude,pi,omp,hermes}-deep-thought
#   deep-thought-glimmer  Muse-Glimmer 1.5 30B  :8081            {claude,pi,omp,hermes}-deep-thought-glimmer
#
# Only ONE of the two models is loaded at a time. Wake + switch + wait:
#   deep-thought-model glimmer | qwen4 | status
# The plain commands (claude, pi, omp, hermes) keep their own default model.
#
# Secret: the Strata API key (sops secrets/deep-thought.yaml strata/api-key)
# lives in a 0600 file outside the store, written once per host from sops:
#   ~/.config/private/strata-deep-thought.key   (bare key)
#   K=$(sops -d --extract '["strata"]["api-key"]' secrets/deep-thought.yaml)
# It is read at run time, so a host without the file still activates fine.
# (caladan also has hermes-deep-thought.env for hermes' own model picker, see
# hosts/caladan/home.nix.)
{ config, pkgs, lib, ... }:
let
  dt = import ./deep-thought-models.nix {
    inherit pkgs;
    inherit (config.home) homeDirectory;
  };
  inherit (dt) keyFile host hostName context maxTokens models;
  cat = "${pkgs.coreutils}/bin/cat";

  # Muse-Glimmer thinks at "xhigh" when a request names no level (Strata
  # default, strength 512 vs. 32 for medium) — far too slow for agent turns on
  # this card. So every glimmer command asks for medium unless told otherwise.
  isGlimmer = provider: provider == "deep-thought-glimmer";

  piProvider = provider: m: {
    baseUrl = "${host}:${toString m.port}/v1";
    api = "openai-completions";
    apiKey = "!${cat} ${keyFile}";
    compat = {
      supportsDeveloperRole = false;
      supportsReasoningEffort = isGlimmer provider;
    };
    models = [
      {
        inherit (m) id name input;
        inherit maxTokens;
        reasoning = true;
        contextWindow = context;
        cost = { input = 0; output = 0; cacheRead = 0; cacheWrite = 0; };
      }
    ];
  };

  # Claude Code: Anthropic-compatible /v1/messages (settings from
  # `strata connect claude-code`).
  claudeCommand = provider: m: pkgs.writeShellScriptBin "claude-${provider}" ''
    ANTHROPIC_AUTH_TOKEN="$(${cat} ${keyFile})" || exit 1
    export ANTHROPIC_AUTH_TOKEN
    export ANTHROPIC_BASE_URL=${host}:${toString m.port}
    unset ANTHROPIC_API_KEY
    export ANTHROPIC_MODEL=${m.id}
    export ANTHROPIC_SMALL_FAST_MODEL=${m.id}
    export ANTHROPIC_DEFAULT_SONNET_MODEL=${m.id}
    export ANTHROPIC_DEFAULT_OPUS_MODEL=${m.id}
    export ANTHROPIC_DEFAULT_HAIKU_MODEL=${m.id}
    export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
    export DISABLE_AUTOUPDATER=1
    export DISABLE_TELEMETRY=1
    export CLAUDE_CODE_MAX_CONTEXT_TOKENS=${toString context}
    export CLAUDE_CODE_MAX_OUTPUT_TOKENS=${toString maxTokens}
    ${lib.optionalString (isGlimmer provider) ''
      export CLAUDE_CODE_EFFORT_LEVEL="''${CLAUDE_CODE_EFFORT_LEVEL:-medium}"
    ''}
    exec claude "$@"
  '';

  piCommand = provider: m: pkgs.writeShellScriptBin "pi-${provider}" ''
    exec pi --provider ${provider} --model ${m.id} ${lib.optionalString (isGlimmer provider) "--thinking medium"} "$@"
  '';

  hermesCommand = provider: m: pkgs.writeShellScriptBin "hermes-${provider}" ''
    DEEP_THOUGHT_STRATA_KEY="$(${cat} ${keyFile})" || exit 1
    export DEEP_THOUGHT_STRATA_KEY
    exec hermes --provider ${provider} --model ${m.id} ${lib.optionalString (isGlimmer provider) "--reasoning medium"} "$@"
  '';

  # Wake deep-thought (suspends when idle) and wait until ssh answers. Magic
  # packets only work from its own LAN, so a mobile host also lets one be sent
  # from there: wakeVia = ssh login on cardassia (same LAN, always on).
  wakeCommand = pkgs.writeShellApplication {
    name = "wake-deep-thought";
    runtimeInputs = with pkgs; [ wakeonlan netcat coreutils openssh ];
    text = ''
      host=${hostName}
      via=${lib.escapeShellArg (toString config.flexos.deepThought.wakeVia)}
      up() { timeout 4 nc -z -w 3 "$host" 22 2>/dev/null; }
      if up; then echo "deep-thought is already awake"; exit 0; fi
      for _ in $(seq 1 12); do
        wakeonlan -i 192.168.78.255 d8:5e:d3:58:12:74 >/dev/null || true
        # After a failed login don't try again (fail2ban on cardassia).
        if [ -n "$via" ] && ! ssh -n -o BatchMode=yes -o ConnectTimeout=5 -o HostKeyAlias=cardassia \
          -o StrictHostKeyChecking=yes "$via" wakeonlan -i 192.168.78.255 d8:5e:d3:58:12:74 >/dev/null; then
          echo "could not send the magic packet via $via, only trying the local network" >&2
          via=""
        fi
        for _ in 1 2; do
          if up; then echo "deep-thought is awake"; exit 0; fi
          sleep 3
        done
      done
      echo "deep-thought did not answer within about 2 minutes" >&2
      exit 1
    '';
  };

  # Switching goes through strata-switch on deep-thought (strata.nix). omnius'
  # key may run nothing else there.
  modelCommand = pkgs.writeShellApplication {
    name = "deep-thought-model";
    runtimeInputs = [ wakeCommand ] ++ (with pkgs; [ coreutils curl openssh ]);
    text = ''
      case "''${1:-}" in
        qwen4) port=${toString models.deep-thought.port} ;;
        glimmer) port=${toString models.deep-thought-glimmer.port} ;;
        status) port="" ;;
        *) echo "usage: deep-thought-model glimmer | qwen4 | status" >&2; exit 2 ;;
      esac
      if [ -n "$port" ]; then wake-deep-thought; fi
      # HostKeyAlias + strict checking: wrong host = no connection.
      ssh -o BatchMode=yes -o ConnectTimeout=5 -o HostKeyAlias=deep-thought \
        -o StrictHostKeyChecking=yes flex@${hostName} strata-switch "$1"
      [ -n "$port" ] || exit 0
      echo "waiting for the model (the very first start downloads it) ..."
      for _ in $(seq 1 100); do
        if curl -fs -o /dev/null --max-time 3 "${host}:$port/health"; then echo "$1 is ready"; exit 0; fi
        sleep 3
      done
      echo "$1 is not ready after 5 minutes; check: deep-thought-model status" >&2
      exit 1
    '';
  };
in
{
  options.flexos.deepThought.wakeVia = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "flex@cardassia.tail58cb2.ts.net";
    description = "ssh login in deep-thought's LAN that wake-deep-thought also sends the magic packet from.";
  };

  config = {
    home.packages =
      [ modelCommand wakeCommand ]
      ++ dt.ompCommands # providers: models.yml, ./omp/default.nix or the host's home.nix
      ++ lib.concatLists (lib.mapAttrsToList (provider: m: [
        (claudeCommand provider m)
        (piCommand provider m)
        (hermesCommand provider m)
      ]) models);

    # ── pi ── (the binary comes from elsewhere, so package = null)
    programs.pi-coding-agent = {
      enable = true;
      package = null;
      mutableSettings = true;
      models.providers = lib.mapAttrs piProvider models;
    };

    # ── hermes ── extra named providers; merges into services.hermes-agent.
    services.hermes-agent.settings.providers = lib.mapAttrs (_: m: {
      base_url = "${host}:${toString m.port}/v1";
      key_env = "DEEP_THOUGHT_STRATA_KEY";
      models.${m.id}.context_length = context;
    }) models;
  };
}
