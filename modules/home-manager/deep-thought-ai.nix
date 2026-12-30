# deep-thought-ai.nix — the Strata server on deep-thought (RX 7900 XTX, see
# hosts/deep-thought/strata.nix) as an extra provider for the agent CLIs on
# this machine, over the tailnet:
#   deep-thought          http://deep-thought.tail58cb2.ts.net:8080/v1  Qwen4-35B-A3B UD-Q4_K_XL (default, autostart)
#   deep-thought-glimmer  http://deep-thought.tail58cb2.ts.net:8081/v1  Muse-Glimmer 1.5 30B   (on demand:
#                         `ssh root@deep-thought.tail58cb2.ts.net systemctl start strata-glimmer` — stops Qwen4)
# Wired into pi (models.json), omp (models.yml, ./omp/default.nix + omp-deep-thought),
# hermes (providers.*) and Claude Code (`claude-deep-thought`, Anthropic API).
# deep-thought suspends when idle — wake it with `wakeonlan d8:5e:d3:58:12:74`
# (LAN) or run ./rebuild-switch.sh deep-thought.
#
# Secret: the Strata API key (sops secrets/deep-thought.yaml strata/api-key)
# lives in two 0600 files outside the store, written once from sops:
#   ~/.config/private/strata-deep-thought.key   (bare key: pi, omp, claude)
#   ~/.config/private/hermes-deep-thought.env   (DEEP_THOUGHT_STRATA_KEY=…: hermes)
#   K=$(sops -d --extract '["strata"]["api-key"]' secrets/deep-thought.yaml)
{ config, pkgs, lib, ... }:
let
  keyFile = "${config.home.homeDirectory}/.config/private/strata-deep-thought.key";
  readKey = "!${pkgs.coreutils}/bin/cat ${keyFile}";
  # MagicDNS FQDN: the short name can resolve to a foreign host on a WiFi with
  # wildcard DNS, which would then receive prompts + API key over plain http.
  host = "http://deep-thought.tail58cb2.ts.net";

  qwen4 = {
    id = "qwen4-35b-a3b-ud-q4_k_xl";
    name = "Qwen4-35B-A3B (Strata, deep-thought)";
    port = 8080;
    input = [ "text" ];
  };
  glimmer = {
    id = "glimmer-ud-q4_k_xl";
    name = "Muse-Glimmer 1.5 30B (Strata, deep-thought)";
    port = 8081;
    input = [ "text" "image" ];
  };
  context = 131072;
  maxTokens = 16384;

  piProvider = m: {
    baseUrl = "${host}:${toString m.port}/v1";
    api = "openai-completions";
    apiKey = readKey;
    compat = {
      supportsDeveloperRole = false;
      supportsReasoningEffort = false;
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

  # Claude Code against deep-thought's Strata (Anthropic-compatible
  # /v1/messages; settings from `strata connect claude-code`). Separate
  # command: plain `claude` keeps using Anthropic.
  claudeDeepThought = pkgs.writeShellScriptBin "claude-deep-thought" ''
    export ANTHROPIC_BASE_URL=${host}:${toString qwen4.port}
    ANTHROPIC_AUTH_TOKEN="$(cat ${keyFile})"
    export ANTHROPIC_AUTH_TOKEN
    unset ANTHROPIC_API_KEY
    export ANTHROPIC_MODEL=${qwen4.id}
    export ANTHROPIC_SMALL_FAST_MODEL=${qwen4.id}
    export ANTHROPIC_DEFAULT_SONNET_MODEL=${qwen4.id}
    export ANTHROPIC_DEFAULT_OPUS_MODEL=${qwen4.id}
    export ANTHROPIC_DEFAULT_HAIKU_MODEL=${qwen4.id}
    export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
    export DISABLE_AUTOUPDATER=1
    export DISABLE_TELEMETRY=1
    export CLAUDE_CODE_MAX_CONTEXT_TOKENS=${toString context}
    export CLAUDE_CODE_MAX_OUTPUT_TOKENS=${toString maxTokens}
    exec claude "$@"
  '';
in
{
  home.packages = [ claudeDeepThought ];

  # ── pi ── (installed imperatively via `nix profile`, so package = null)
  # Replaces the old "strata" provider (Windows deep-thought, 100.94.170.106).
  programs.pi-coding-agent = {
    enable = true;
    package = null;
    mutableSettings = true;
    models.providers = {
      deep-thought = piProvider qwen4;
      deep-thought-glimmer = piProvider glimmer;
    };
    settings = {
      defaultProvider = "deep-thought";
      defaultModel = qwen4.id;
    };
  };

  # ── hermes ── extra named providers (per-call choice / `hermes model`);
  # merges into services.hermes-agent from ./hermes.nix.
  services.hermes-agent = {
    settings.providers = {
      deep-thought = {
        base_url = "${host}:${toString qwen4.port}/v1";
        key_env = "DEEP_THOUGHT_STRATA_KEY";
      };
      deep-thought-glimmer = {
        base_url = "${host}:${toString glimmer.port}/v1";
        key_env = "DEEP_THOUGHT_STRATA_KEY";
      };
    };
    environmentFiles = [ "${config.home.homeDirectory}/.config/private/hermes-deep-thought.env" ];
  };
  # omp: providers live in ./omp/default.nix (its models.yml is one file).
}
