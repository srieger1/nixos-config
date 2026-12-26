# deep-thought home-manager config for flex.
#
# - paseo daemon (user service, linger): same as omnius.
# - hermes: CLI + config only, NO gateway (Matrix stays on omnius — one
#   gateway per Matrix account, and this machine is not permanently on).
#   OpenRouter as primary, the local ollama (ROCm, see configuration.nix) as
#   fallback. Secret OPENROUTER_API_KEY in ~/.config/private/hermes.env
#   (0600, outside the repo) — must exist BEFORE home-manager activation.
{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  # hermes-agent's pmPackages patched for the current nixpkgs-unstable
  # patchelf — see ../../flake.nix and ../../modules/home-manager/hermes-package.nix.
  hermesPackage = (import ../../modules/home-manager/hermes-package.nix { inherit lib; })
    inputs.hermes-agent.packages.${pkgs.system};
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
      # Local ollama on this machine's 7900 XTX (pull the model once:
      # `ollama pull gpt-oss:20b`).
      fallback_model = [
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

    environmentFiles = [ "/home/flex/.config/private/hermes.env" ];
  };
}
