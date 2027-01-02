# deep-thought-models.nix — the Strata models on deep-thought
# (hosts/deep-thought/strata.nix) as plain data plus the omp pieces. Not a
# module: imported by ./deep-thought-ai.nix (caladan, omnius), ./omp/default.nix
# (caladan, giedi-prime) and hosts/omnius/home.nix, so ids/ports live in one place.
{ pkgs, homeDirectory }:
let
  yaml = pkgs.formats.yaml { };
in
rec {
  # Strata API key (0600, outside the store), see ./deep-thought-ai.nix.
  keyFile = "${homeDirectory}/.config/private/strata-deep-thought.key";

  # MagicDNS FQDN: the short name can resolve to a foreign host on a WiFi with
  # wildcard DNS, which would then receive prompts + API key over plain http.
  hostName = "deep-thought.tail58cb2.ts.net";
  host = "http://${hostName}";

  context = 131072; # 128k, strata.nix
  maxTokens = 16384;

  # Attribute name = provider name in pi/omp/hermes = suffix of the commands.
  models = {
    deep-thought = {
      id = "qwen4-35b-a3b-ud-q4_k_xl";
      name = "Qwen4-35B-A3B (Strata, deep-thought)";
      port = 8080;
      input = [ "text" ];
    };
    deep-thought-glimmer = {
      id = "glimmer-ud-q4_k_xl";
      name = "Muse-Glimmer 1.5 30B (Strata, deep-thought)";
      port = 8081;
      input = [ "text" "image" ];
    };
  };

  # omp: providers for models.yml (the "!..." apiKey is a shell command
  # resolver, omp uses its trimmed stdout).
  ompProviders = builtins.mapAttrs (_: m: {
    baseUrl = "${host}:${toString m.port}/v1";
    api = "openai-completions";
    apiKey = "!cat ${keyFile}";
    compat.supportsDeveloperRole = false;
    models = [
      {
        inherit (m) id name input;
        inherit maxTokens;
        reasoning = true;
        contextWindow = context;
        thinking = {
          mode = "effort";
          efforts = [ "minimal" "low" "medium" "high" ];
          defaultLevel = "medium";
        };
        cost = { input = 0; output = 0; cacheRead = 0; cacheWrite = 0; };
      }
    ];
  }) models;

  # omp-deep-thought, omp-deep-thought-glimmer: every role on that one model
  # (only one is loaded at a time).
  ompCommands = pkgs.lib.mapAttrsToList (provider: m:
    let
      role = "${provider}/${m.id}";
      overlay = yaml.generate "omp-${provider}.yml" {
        modelRoles = { default = role; advisor = role; smol = role; tiny = role; };
        advisor.enabled = false;
        autolearn.enabled = false;
      };
    in
    pkgs.writeShellScriptBin "omp-${provider}" ''
      exec omp --config ${overlay} "$@"
    '') models;
}
