# deep-thought home-manager config for flex.
#
# - paseo daemon (user service, linger): same as omnius.
# - hermes: CLI + config only, NO gateway (Matrix stays on omnius — one
#   gateway per Matrix account, and this machine is not permanently on).
#   OpenRouter as primary; fallbacks: local Strata Qwen4, then ollama.
#   Secret OPENROUTER_API_KEY in ~/.config/private/hermes.env (0600,
#   outside the repo) — must exist BEFORE home-manager activation.
# - Local-model harnesses (pi, omp, opencode, claude-local) point at the
#   Strata server on this machine (../deep-thought/strata.nix).
#   They use Qwen4; the *-glimmer commands use Muse-Glimmer. The API key
#   is read at runtime from the sops secret, never written into the store.
#   Settings formats taken from `strata connect <harness>` (Strata 0.2.42).
{
  config,
  pkgs,
  lib,
  inputs,
  osConfig,
  ...
}:
let
  # hermes-agent's pmPackages patched for the current nixpkgs-unstable
  # patchelf — see ../../flake.nix and ../../modules/home-manager/hermes-package.nix.
  hermesPackage = (import ../../modules/home-manager/hermes-package.nix { inherit lib; })
    inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system};

  strataKeyFile = osConfig.sops.secrets."strata/api-key".path;
  strataUrl = "http://127.0.0.1:8080";
  qwen4 = {
    id = "qwen4-35b-a3b-ud-q4_k_xl";
    name = "Qwen4-35B-A3B (Strata, local)";
    context = 131072; # CONTEXT=128k in strata.nix
    maxTokens = 16384;
  };
  glimmerUrl = "http://127.0.0.1:8081";
  glimmer = {
    id = "glimmer-ud-q4_k_xl";
    name = "Muse-Glimmer 1.5 30B (Strata, local)";
    context = 131072; # CONTEXT=128k in strata.nix
    maxTokens = 16384;
  };

  # Claude Code against the local Strata (Anthropic-compatible /v1/messages).
  # A separate command so the normal `claude` keeps using Anthropic.
  claudeFor = command: url: m: extra: pkgs.writeShellScriptBin command ''
    export ANTHROPIC_BASE_URL=${url}
    ANTHROPIC_AUTH_TOKEN="$(cat ${strataKeyFile})" || exit 1
    export ANTHROPIC_AUTH_TOKEN
    unset ANTHROPIC_API_KEY
    export ANTHROPIC_MODEL=${m.id}
    export ANTHROPIC_SMALL_FAST_MODEL=${m.id}
    export ANTHROPIC_DEFAULT_SONNET_MODEL=${m.id}
    export ANTHROPIC_DEFAULT_OPUS_MODEL=${m.id}
    export ANTHROPIC_DEFAULT_HAIKU_MODEL=${m.id}
    export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
    export DISABLE_AUTOUPDATER=1
    export DISABLE_TELEMETRY=1
    export CLAUDE_CODE_MAX_CONTEXT_TOKENS=${toString m.context}
    export CLAUDE_CODE_MAX_OUTPUT_TOKENS=${toString m.maxTokens}
    ${extra}
    exec claude "$@"
  '';
  claudeLocal = claudeFor "claude-local" strataUrl qwen4 "";

  # ── Muse-Glimmer commands ── {claude-local,pi,omp,opencode,hermes}-glimmer.
  # Only one model is loaded at a time, so the plain commands (Qwen4, :8080)
  # don't work while Glimmer runs and vice versa: `strata-switch glimmer|qwen4`.
  # Level "medium" because Glimmer thinks at "xhigh" when a request names none
  # (strength 512 vs. 32) — too slow for agent turns.
  needGlimmer = ''
    if ! ${pkgs.curl}/bin/curl -fs -o /dev/null --max-time 3 ${glimmerUrl}/health; then
      echo "Muse-Glimmer is not ready on ${glimmerUrl}: run 'strata-switch glimmer' (stops Qwen4) and wait for it to load" >&2
      exit 1
    fi
  '';
  glimmerRole = "strata-glimmer/${glimmer.id}";
  ompGlimmer = (pkgs.formats.yaml { }).generate "omp-glimmer.yml" {
    modelRoles = {
      default = glimmerRole;
      advisor = glimmerRole;
      smol = glimmerRole;
      tiny = glimmerRole;
    };
    advisor.enabled = false;
    autolearn.enabled = false;
  };
  glimmerCommands = [
    (claudeFor "claude-local-glimmer" glimmerUrl glimmer ''
      ${needGlimmer}
      export CLAUDE_CODE_EFFORT_LEVEL="''${CLAUDE_CODE_EFFORT_LEVEL:-medium}"
    '')
    (pkgs.writeShellScriptBin "pi-glimmer" ''
      ${needGlimmer}
      exec pi --provider strata-glimmer --model ${glimmer.id} --thinking medium "$@"
    '')
    (pkgs.writeShellScriptBin "omp-glimmer" ''
      ${needGlimmer}
      exec omp --config ${ompGlimmer} "$@"
    '')
    # --standalone: the shared background server would keep its own config.
    (pkgs.writeShellScriptBin "opencode-glimmer" ''
      ${needGlimmer}
      export OPENCODE_CONFIG_CONTENT='${builtins.toJSON { model = glimmerRole; }}'
      exec opencode --standalone "$@"
    '')
    (pkgs.writeShellScriptBin "hermes-glimmer" ''
      ${needGlimmer}
      STRATA_API_KEY="$(cat ${strataKeyFile})" || exit 1
      export STRATA_API_KEY
      exec hermes --provider strata-glimmer --model ${glimmer.id} --reasoning medium "$@"
    '')
  ];
in
{
  home.username = "flex";
  home.homeDirectory = "/home/flex";
  home.stateVersion = "26.11";
  programs.home-manager.enable = true;

  imports = [
    ../../modules/home-manager/paseo.nix
    inputs.hermes-agent.homeManagerModules.default
  ];

  home.packages = [ claudeLocal ] ++ glimmerCommands;

  # ── pi ────────────────────────────────────────────────────────────────
  home.sessionVariables.PI_SKIP_VERSION_CHECK = "1";
  programs.pi-coding-agent = {
    enable = true;
    package = null; # installed system-wide (configuration.nix)
    mutableSettings = true;
    models.providers.strata = {
      baseUrl = "${strataUrl}/v1";
      api = "openai-completions";
      apiKey = "!${pkgs.coreutils}/bin/cat ${strataKeyFile}";
      compat = {
        supportsDeveloperRole = false;
        supportsReasoningEffort = false;
      };
      models = [
        {
          inherit (qwen4) id name maxTokens;
          reasoning = true;
          input = [ "text" ];
          contextWindow = qwen4.context;
          cost = { input = 0; output = 0; cacheRead = 0; cacheWrite = 0; };
        }
      ];
    };
    models.providers.strata-glimmer = {
      baseUrl = "${glimmerUrl}/v1";
      api = "openai-completions";
      apiKey = "!${pkgs.coreutils}/bin/cat ${strataKeyFile}";
      compat.supportsDeveloperRole = false;
      models = [
        {
          inherit (glimmer) id name maxTokens;
          reasoning = true;
          input = [ "text" "image" ];
          contextWindow = glimmer.context;
          cost = { input = 0; output = 0; cacheRead = 0; cacheWrite = 0; };
        }
      ];
    };
    settings = {
      defaultProvider = "strata";
      defaultModel = qwen4.id;
      defaultThinkingLevel = "medium";
      compaction = {
        enabled = true;
        reserveTokens = 64644;
        keepRecentTokens = 4000;
      };
    };
  };

  # ── oh-my-pi (omp) ───────────────────────────────────────────────────
  # models.yml is managed; config.yml stays writable for omp (it records
  # setupVersion etc.) and is only seeded once.
  home.file.".omp/agent/models.yml".text = ''
    providers:
      strata:
        baseUrl: ${strataUrl}/v1
        api: openai-completions
        apiKey: "!${pkgs.coreutils}/bin/cat ${strataKeyFile}"
        compat:
          supportsDeveloperRole: false
        models:
          - id: ${qwen4.id}
            name: ${qwen4.name}
            reasoning: true
            input: [text]
            contextWindow: ${toString qwen4.context}
            maxTokens: ${toString qwen4.maxTokens}
            thinking:
              mode: effort
              efforts: [minimal, low, medium, high]
              defaultLevel: medium
            cost: {input: 0, output: 0, cacheRead: 0, cacheWrite: 0}
      strata-glimmer:
        baseUrl: ${glimmerUrl}/v1
        api: openai-completions
        apiKey: "!${pkgs.coreutils}/bin/cat ${strataKeyFile}"
        compat:
          supportsDeveloperRole: false
        models:
          - id: ${glimmer.id}
            name: ${glimmer.name}
            reasoning: true
            input: [text, image]
            contextWindow: ${toString glimmer.context}
            maxTokens: ${toString glimmer.maxTokens}
            thinking:
              mode: effort
              efforts: [minimal, low, medium, high]
              defaultLevel: medium
            cost: {input: 0, output: 0, cacheRead: 0, cacheWrite: 0}
  '';
  home.activation.ompConfigSeed = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ ! -e "$HOME/.omp/agent/config.yml" ]; then
      $DRY_RUN_CMD mkdir -p "$HOME/.omp/agent"
      $DRY_RUN_CMD cat > "$HOME/.omp/agent/config.yml" <<'EOF'
    modelRoles:
      default: strata/${qwen4.id}
    defaultThinkingLevel: medium
    compaction:
      enabled: true
      thresholdTokens: 66428
      keepRecentTokens: 4000
      methodOrder:
        - soft
      idleEnabled: false
    EOF
    fi
  '';

  # ── opencode ─────────────────────────────────────────────────────────
  programs.opencode = {
    enable = true;
    package = null; # installed system-wide (configuration.nix)
    settings = {
      model = "strata/${qwen4.id}";
      share = "disabled";
      compaction = { auto = true; buffer = 60548; };
      providers.strata = {
        package = "@opencode/ai/providers/openai-compatible";
        name = "Strata (local)";
        settings = {
          baseURL = "${strataUrl}/v1";
          apiKey = "{file:${strataKeyFile}}";
        };
        models.${qwen4.id} = {
          inherit (qwen4) name;
          type = "chat";
          capabilities = {
            tools = true;
            input = [ "text" ];
            output = [ "text" ];
            reasoning = {
              supported = true;
              effort = [ "low" "medium" "high" ];
              toggle = true;
            };
          };
          compatibility.reasoningField = "reasoning_content";
          limit = {
            context = qwen4.context;
            output = qwen4.maxTokens;
          };
        };
      };
      providers.strata-glimmer = {
        package = "@opencode/ai/providers/openai-compatible";
        name = "Strata Glimmer (local)";
        settings = {
          baseURL = "${glimmerUrl}/v1";
          apiKey = "{file:${strataKeyFile}}";
        };
        models.${glimmer.id} = {
          inherit (glimmer) name;
          settings.reasoningEffort = "medium"; # else Glimmer thinks at xhigh
          type = "chat";
          capabilities = {
            tools = true;
            input = [ "text" "image" ];
            output = [ "text" ];
            reasoning = {
              supported = true;
              effort = [ "low" "medium" "high" ];
              toggle = true;
            };
          };
          compatibility.reasoningField = "reasoning_content";
          limit = {
            context = glimmer.context;
            output = glimmer.maxTokens;
          };
        };
      };
    };
  };

  # ── hermes ───────────────────────────────────────────────────────────
  programs.hermes-agent = {
    enable = true;
    desktop.enable = false;
  };

  services.hermes-agent = {
    enable = true;
    gateway.enable = false;
    package = hermesPackage;

    settings = {
      model = {
        default = "z-ai/glm-5.3-flash";
        provider = "openrouter";
        base_url = "https://openrouter.ai/api/v1";
      };
      # Fallbacks on this machine: Strata Qwen4 (lmstudio-type provider: the
      # one hermes accepts with an explicit context_length; key from
      # OPENAI_API_KEY, see strata.nix sops template), then ollama
      # (`ollama pull gpt-oss:20b`, done).
      fallback_model = [
        {
          provider = "lmstudio";
          model = qwen4.id;
          base_url = "${strataUrl}/v1";
          context_length = qwen4.context;
        }
        {
          provider = "custom";
          model = "gpt-oss:20b";
          base_url = "http://localhost:11434/v1";
        }
      ];
      providers = {
        openrouter = {
          base_url = "https://openrouter.ai/api/v1";
          key_env = "OPENROUTER_API_KEY";
        };
        # hermes-glimmer exports the key from the sops secret.
        strata-glimmer = {
          base_url = "${glimmerUrl}/v1";
          key_env = "STRATA_API_KEY";
          models.${glimmer.id}.context_length = glimmer.context;
        };
      };
    };

    environmentFiles = [
      "/home/flex/.config/private/hermes.env"
      osConfig.sops.templates."hermes-strata.env".path
    ];
  };
}
