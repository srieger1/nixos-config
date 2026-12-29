# deep-thought home-manager config for flex.
#
# - paseo daemon (user service, linger): same as omnius.
# - hermes: CLI + config only, NO gateway (Matrix stays on omnius — one
#   gateway per Matrix account, and this machine is not permanently on).
#   OpenRouter as primary; fallbacks: local Strata Qwen4, then ollama.
#   Secret OPENROUTER_API_KEY in ~/.config/private/hermes.env (0600,
#   outside the repo) — must exist BEFORE home-manager activation.
# - Local-model harnesses (pi, omp, opencode, claude-local) point at the
#   Strata server on this machine (../deep-thought/strata.nix). The API key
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

  # Claude Code against the local Strata (Anthropic-compatible /v1/messages).
  # A separate command so the normal `claude` keeps using Anthropic.
  claudeLocal = pkgs.writeShellScriptBin "claude-local" ''
    export ANTHROPIC_BASE_URL=${strataUrl}
    ANTHROPIC_AUTH_TOKEN="$(cat ${strataKeyFile})"
    export ANTHROPIC_AUTH_TOKEN
    export ANTHROPIC_MODEL=${qwen4.id}
    export ANTHROPIC_SMALL_FAST_MODEL=${qwen4.id}
    export ANTHROPIC_DEFAULT_SONNET_MODEL=${qwen4.id}
    export ANTHROPIC_DEFAULT_OPUS_MODEL=${qwen4.id}
    export ANTHROPIC_DEFAULT_HAIKU_MODEL=${qwen4.id}
    export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
    export DISABLE_AUTOUPDATER=1
    export DISABLE_TELEMETRY=1
    export CLAUDE_CODE_MAX_CONTEXT_TOKENS=${toString qwen4.context}
    export CLAUDE_CODE_MAX_OUTPUT_TOKENS=${toString qwen4.maxTokens}
    exec claude "$@"
  '';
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

  home.packages = [ claudeLocal ];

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
      };
    };

    environmentFiles = [
      "/home/flex/.config/private/hermes.env"
      osConfig.sops.templates."hermes-strata.env".path
    ];
  };
}
