{
  config,
  pkgs,
  inputs,
  ...
}:
let
  ompConfig = (pkgs.formats.yaml { }).generate "oh-my-pi-config.yml" {
    modelRoles = {
      ## anthropic high:
      #default = "anthropic/claude-opus-5:high";
      #advisor = "anthropic/claude-opus-4-8:high";
      ## anthropic medium (used until 8/2026)
      #default = "anthropic/claude-sonnet-5:high";
      #advisor = "anthropic/claude-sonnet-4.5:high";
      #tiny = "anthropic/claude-haiku-4-5:medium";
      #smol = "anthropic/claude-haiku-4-5:medium";
      default = "openrouter/z-ai/glm-5.3-flash:high";
      #advisor = "openrouter/z-ai/glm-5.2:free:high";
      ## advisor without :high — Review-Turns fire for every Primary change
      ## Deep-Thinking 5x cost/lag without quality improvement (triaged 9/2026)
      # 2026-12-02: advisor runaway loop cost $29.94/day (2401 requests,
      # 97% cache-read at glm paid rates) — move advisor to the free model.
      #advisor = "openrouter/google/gemma-4-26b-a4b-it:free";
      # 2026-12-30: back to a paid model, but via its own OpenRouter key with a
      # daily credit limit (provider openrouter-advisor in ompModels below).
      advisor = "openrouter-advisor/z-ai/glm-5.3-flash:low";
      tiny = "openrouter/nvidia/nemotron-3.5-lightning:free:high";
      smol = "openrouter/google/gemma-4-26b-a4b-it:free:high";
    };
    advisor.enabled = true;
    autolearn.enabled = true;
    memory.backend = "mnemopi";
    mnemopi.polyphonicRecall = true;
    mnemopi.enhancedRecall = true;
    mnemopi.autoRetain = false;
    mnemopi.recallLimit = 24;
    mnemopi.proactiveLinking = true;
    providers.memoryModel = "online";
  };

  # Alternative model configs: `omp --config <file>` layers an overlay on top
  # of the base nix-config.yml (modelRoles override, everything else such as
  # memory/mnemopi settings is inherited). Launch via the omp-* wrappers below.
  ompClaude = (pkgs.formats.yaml { }).generate "omp-claude.yml" {
    modelRoles = {
      default = "anthropic/claude-sonnet-5:high";
      advisor = "anthropic/claude-sonnet-5:high";
      smol = "anthropic/claude-haiku-4.5:medium";
      tiny = "anthropic/claude-haiku-4.5:medium";
    };
  };

  # ollama runs on host gpu4 (tailscale). No separate smol/tiny roles: they
  # are pinned to the default model so prewalk/plan-yolo stay on qwen too.
  ompGpu4 = (pkgs.formats.yaml { }).generate "omp-gpu4-qwen3.8.yml" {
    modelRoles = {
      default = "ollama/qwen3.8:27b-128k";
      advisor = "ollama/qwen3.8:27b-128k";
      smol = "ollama/qwen3.8:27b-128k";
      tiny = "ollama/qwen3.8:27b-128k";
    };
  };

  ompLocalAi = (pkgs.formats.yaml { }).generate "omp-local-ai.yml" {
    modelRoles = {
      #default = "lm-studio/qwen/qwen3-30b-a3b-2507";
      default = "lm-studio/google/gemma-4-e4b";
    };
    advisor.enabled = false;
    autolearn.enabled = false;
  };
  # GWDG Academic Cloud CoCo-AI (SAIA): OpenAI-compatible API at
  # https://chat-ai.academiccloud.de/v1, key resolved from models.yml below.
  ompCocoAi = (pkgs.formats.yaml { }).generate "omp-coco-ai.yml" {
    modelRoles = {
      # GWDG serves the same GLM the default config uses via openrouter.
      # Other CoCo-AI models: gwdg-saia/qwen3-coder-next (262K, coding),
      # gwdg-saia/devstral-2-123b-instruct-2512, gwdg-saia/qwen3.5-397b-a17b.
      default = "gwdg-saia/glm-5.3-flash:high";
      advisor = "gwdg-saia/glm-5.3-flash";
      smol = "gwdg-saia/glm-5.3-flash";
      tiny = "gwdg-saia/glm-5.3-flash";
    };
    # GWDG SAIA has no flat-rate plan: advisor/autolearn burn API quota.
    advisor.enabled = false;
    autolearn.enabled = false;
  };

  # models.yml: custom OpenAI-compatible providers (config.yml has no baseUrl
  # key — models.yml is the only way to add non-builtin hosted providers).
  # The "!..." apiKey is a shell-command resolver: omp uses trimmed stdout.
  # The key file itself stays outside the nix store (0600), so the closure
  # never contains the secret.
  # Strata on deep-thought (tailnet, ../deep-thought-ai.nix): Qwen4 on :8080,
  # Muse-Glimmer on :8081 (on demand, stops Qwen4). Key file written from
  # sops (secrets/deep-thought.yaml), 0600, outside the store.
  strataKey = "!cat ${config.home.homeDirectory}/.config/private/strata-deep-thought.key";
  strataProvider = port: id: name: input: {
    # MagicDNS FQDN, not the short name (see ../deep-thought-ai.nix)
    baseUrl = "http://deep-thought.tail58cb2.ts.net:${toString port}/v1";
    api = "openai-completions";
    apiKey = strataKey;
    compat.supportsDeveloperRole = false;
    models = [
      {
        inherit id name input;
        reasoning = true;
        contextWindow = 131072;
        maxTokens = 16384;
        thinking = {
          mode = "effort";
          efforts = [ "minimal" "low" "medium" "high" ];
          defaultLevel = "medium";
        };
        cost = { input = 0; output = 0; cacheRead = 0; cacheWrite = 0; };
      }
    ];
  };

  ompModels = (pkgs.formats.yaml { }).generate "models.yml" {
    providers.gwdg-saia = {
      baseUrl = "https://chat-ai.academiccloud.de/v1";
      api = "openai-completions";
      authHeader = true;
      apiKey = "!cat ${config.home.homeDirectory}/.config/openai-api-keys/gwdg-academiccloud-coco-saia.key";
      discovery.type = "openai-models-list";
    };
    # Second OpenRouter provider only for the advisor role: omp has one key per
    # provider, not per role. The key has a daily credit limit set on
    # openrouter.ai (server-side), so a runaway advisor cannot burn more than
    # that; on 403 the advisor halts, the main model (other key) keeps going.
    providers.openrouter-advisor = {
      baseUrl = "https://openrouter.ai/api/v1";
      api = "openai-completions";
      apiKey = "!cat ${config.home.homeDirectory}/.config/private/openrouter-omp-advisor.key";
      models = [
        {
          id = "z-ai/glm-5.3-flash";
          name = "GLM 5.3 Flash (advisor key)";
          input = [ "text" ];
          reasoning = true;
          thinking = {
            mode = "effort";
            efforts = [ "low" "high" "max" ];
            defaultLevel = "low";
          };
          contextWindow = 131072; # model has 1M; kept small to limit cost per review
          maxTokens = 16384;
          # USD per 1M tokens (OpenRouter, 2026-12-30) — only for omp's cost display
          cost = { input = 0.075; output = 0.25; cacheRead = 0.015; cacheWrite = 0; };
        }
      ];
    };
    providers.deep-thought = strataProvider 8080 "qwen4-35b-a3b-ud-q4_k_xl" "Qwen4-35B-A3B (Strata, deep-thought)" [ "text" ];
    providers.deep-thought-glimmer = strataProvider 8081 "glimmer-ud-q4_k_xl" "Muse-Glimmer 1.5 30B (Strata, deep-thought)" [ "text" "image" ];
  };

  # 2026-12-27: omp-flexnet-ai (LM Studio on the old Windows deep-thought,
  # http://deep-thought:1234) removed — deep-thought is now NixOS with Strata,
  # see omp-deep-thought.
  ompDeepThought = (pkgs.formats.yaml { }).generate "omp-deep-thought.yml" {
    modelRoles = {
      default = "deep-thought/qwen4-35b-a3b-ud-q4_k_xl";
      advisor = "deep-thought/qwen4-35b-a3b-ud-q4_k_xl";
      smol = "deep-thought/qwen4-35b-a3b-ud-q4_k_xl";
      tiny = "deep-thought/qwen4-35b-a3b-ud-q4_k_xl";
    };
    advisor.enabled = false;
    autolearn.enabled = false;
  };

  # Launcher wrappers: exec plain `omp` with the extra overlay plus the
  # provider endpoint env vars (OLLAMA_HOST / LM_STUDIO_BASE_URL are how
  # omp reaches these local providers; no baseUrl config key exists).
  ompClaudeBin = pkgs.writeShellScriptBin "omp-claude" ''
    exec omp --config ${ompClaude} "$@"
  '';
  ompGpu4Bin = pkgs.writeShellScriptBin "omp-gpu4" ''
    export OLLAMA_HOST=http://gpu4:11434
    export OLLAMA_CONTEXT_LENGTH=131072
    exec omp --config ${ompGpu4} "$@"
  '';
  ompLocalAiBin = pkgs.writeShellScriptBin "omp-local-ai" ''
    export LM_STUDIO_BASE_URL=http://localhost:1234/v1
    exec omp --config ${ompLocalAi} "$@"
  '';
  ompCocoAiBin = pkgs.writeShellScriptBin "omp-coco-ai" ''
    exec omp --config ${ompCocoAi} "$@"
  '';
  ompDeepThoughtBin = pkgs.writeShellScriptBin "omp-deep-thought" ''
    exec omp --config ${ompDeepThought} "$@"
  '';

  ompConfigPath = "${config.home.homeDirectory}/.omp/agent/nix-config.yml";
in
{
  home.packages = [
    inputs.llm-agents-nix.packages.${pkgs.stdenv.hostPlatform.system}.omp
    ompClaudeBin
    ompGpu4Bin
    ompLocalAiBin
    ompDeepThoughtBin
    ompCocoAiBin
  ];

  home.file.".omp/agent/nix-config.yml".source = ompConfig;
  home.file.".omp/agent/models.yml".source = ompModels;

  home.sessionVariables.PI_CONFIG_FILES = ompConfigPath;
}
