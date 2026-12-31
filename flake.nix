{
  description = "Nixos config flake";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    # hermes-agent (omnius) applies an unconditional patchelf fix
    # (NixOS/patchelf@59acc3d9, patchelf#672) that only patches against
    # patchelf 0.19.2. nixos-unstable's default patchelf is currently
    # 0.15.2 (2026-12: 4/6 hunks fail). Instead of PINNING the whole
    # unstable channel for one host (tried 2026-11-08–12-08, blocks
    # kernel/CVE updates), hosts/omnius/home.nix strips that patch from
    # hermes' pmPackages whenever patchelf != 0.19.2. Pattern from
    # github:Shochraos/nixfiles modules/features/ai/harness.nix. Self-healing:
    # once hermes-agent makes the patch conditional (or nixpkgs ships
    # 0.19.2+ with the fix), the filter finds nothing to remove.
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    # Temporary pin for caladan's ollama-vulkan only (2026-12-29): 0.40.26 in
    # nixpkgs-unstable c4761e9 fails in the sandbox — ggml-vulkan fetches
    # shaderc via CMake FetchContent ("Could not resolve host:
    # codeload.github.com"; the sandbox has no network, NOT a resolved issue).
    # 23bf328 = last working rev (0.40.22, already in the store). Drop this
    # input once nixpkgs-unstable builds ollama-vulkan again.
    nixpkgs-ollama.url = "github:nixos/nixpkgs/23bf3288d87fd6d46b0f2ef6e7050b770839f5d6";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # home-manager's `master` branch is the one meant to track
    # nixpkgs-unstable (release-XX.YY branches pair with the matching
    # stable nixos-XX.YY). Used only for caladan, which runs unstable.
    home-manager-unstable = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    nix-flatpak.url = "github:gmodena/nix-flatpak?ref=latest";

    # No `inputs.nixpkgs.follows` here: the numtide binary cache is only
    # populated for llm-agents.nix's own pinned nixpkgs. Following our
    # nixpkgs would change every package's derivation hash and force
    # source builds (verified: differing drvPath with vs. without follows).
    llm-agents-nix.url = "github:numtide/llm-agents.nix";

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # No `inputs.nixpkgs.follows` here (same rationale as llm-agents-nix above):
    # openlogi is a Rust/GPUI app with no public binary cache, so every nixpkgs
    # bump on our side was forcing a ~13min from-source rebuild via the shared
    # input. Letting it pin its own nixpkgs decouples rebuilds from our routine
    # `update.sh` runs, at the cost of a second nixpkgs closure.
    #openlogi.url = "github:AprilNEA/OpenLogi";

    # 2026-09-26: unpin — srl-labs fixed the vendorHash via #3389 (merged
    # 0bb144e, hash now xp6YIoq…); see also our PR #3419 (closed as redundant).
    # 2026-11-13: re-pin to 80224c6d (last good, 0.82.x) — 0.83.0 (f57133d8)
    # fails to build: vendor/modules.txt lists modules that go.mod no longer
    # explicitly requires ("is marked as explicit in vendor/modules.txt, but
    # not explicitly required in go.mod"). Unpin once srl-labs fixes the
    # vendored tree for 0.83.x.
    # 2026-12-30: unpin - build succeeded now in check-pins.sh
    containerlab = {
      url = "github:srl-labs/containerlab";
      #inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    # SSH/Telnet/serial/RDP/VNC client with a network-device workbench
    # (github.com/FloSch62/muxus; nixpkgs-style package in its nix/ dir).
    # x86_64-linux only at present (muxus flake packages/devShells).
    # No `inputs.nixpkgs.follows` here — built from source (no public binary
    # cache yet), so following us would rebuild it on every nixpkgs bump.
    muxus.url = "github:FloSch62/muxus";

    # Native Wayland file manager from the noctalia family (to try alongside
    # nautilus, which stays the default). Used via home.packages on caladan.
    # No `inputs.nixpkgs.follows` — built from source (no public binary cache),
    # so following us would rebuild it on every nixpkgs-unstable bump (same
    # rationale as muxus/openlogi above).
    luciole.url = "github:noctalia-dev/luciole";

    hermes-agent = {
      url = "github:NousResearch/hermes-agent";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    # Toolchain-only pin for services.pumpkin.package on rura-penthe: unstable's
    # rustc 1.99.0 stack-overflows (rustc bug, LTO-independent) compiling
    # pumpkin-data; 1.98.1 (this rev, the 26.11.20261005.494ce7f lock) built it.
    # Deliberately NO follows — following nixpkgs-unstable would move the
    # toolchain and defeat the pin. Drop when the overflow is fixed upstream.
    # 2026-12-29: dropped — pumpkin is cached on cache.nixos.org again
    # (unstable rustc 1.100.1), see hosts/rura-penthe/configuration.nix.
    #nixpkgs-rustc-1-98.url = "github:nixos/nixpkgs/494ce7fd23ff6a5dff39e1fb11e9b6f2ac74bf25";

    #chaotic.url = "github:chaotic-cx/nyx/nyxpkgs-unstable"; # cachyos kernel etc. # dead

    #hyprland.url = "github:hyprwm/Hyprland";

    #nixvim = {
    #  url = "github:nix-community/nixvim";
    #  #url = "github:nix-community/nixvim/nixos-24.05";
    #  inputs.nixpkgs.follows = "nixpkgs";
    #};

    #nixpkgs.url = "nixpkgs/nixos-unstable";

  };

  #outputs = { self, nixpkgs, chaotic, ... }@inputs: {
  outputs = { self, nixpkgs, nixpkgs-unstable, ... }@inputs:
  let
    system = "x86_64-linux";
    lib = nixpkgs.lib;

    # Secrets/host-specific values that must never land in the (public) git
    # repo. Flakes only see git-tracked files, so gitignoring a file in-repo
    # isn't enough — it silently falls back to the checked-in .example.
    # The real file lives at an absolute path outside the repo, keyed off
    # $HOME so it resolves correctly whichever user builds the flake (flex
    # on caladan/giedi-prime/cardassia). Reading it needs `--impure` too,
    # since pure eval also refuses external absolute paths (already set in
    # update.sh / rebuild-switch.sh).
    #
    # FLEXOS_PRIVATE_DIR overrides the directory: system.autoUpgrade runs as
    # root (HOME=/root), so its nixos-upgrade service points this at flex's
    # dir instead (see modules/nixos/auto-upgrade.nix). Setting HOME=/home/flex
    # there instead would make root write into flex's ~/.cache/nix.
    #
    # The .example fallback is tagged `isExample = true` so a host can refuse
    # to activate it (cardassia: system.preSwitchChecks) — it can't simply
    # throw here, because `nix flake check` on caladan has no private files
    # and must still evaluate every host.
    privateFor = host:
      let
        envDir = builtins.getEnv "FLEXOS_PRIVATE_DIR";
        dir = if envDir != "" then envDir else builtins.getEnv "HOME" + "/.config/flexos-private";
        path = builtins.toPath (dir + "/${host}.nix");
      in
      if builtins.pathExists path
      then import path
      else import ./hosts/${host}/private.nix.example // { isExample = true; };

    # Collects each host's boilerplate nixosSystem call into one place, so
    # the per-host differences below (which nixpkgs channel, which
    # home-manager input, which extra modules) are what's visible.
    mkHost = { hostname, nixpkgsFlake, homeManagerInput, extraSpecialArgs ? {}, extraModules ? [] }:
      nixpkgsFlake.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; } // extraSpecialArgs;
        modules = [
          ./hosts/${hostname}/configuration.nix
          homeManagerInput.nixosModules.default
        ] ++ extraModules ++ [
          (import ./overlays)
        ];
      };
  in {
    nixosConfigurations = {
      caladan = mkHost {
        hostname = "caladan";
        nixpkgsFlake = nixpkgs-unstable;
        homeManagerInput = inputs.home-manager-unstable;
        extraModules = [
          inputs.nix-flatpak.nixosModules.nix-flatpak
          #inputs.openlogi.nixosModules.default
          inputs.containerlab.nixosModules.default
        ];
      };
      giedi-prime = mkHost {
        hostname = "giedi-prime";
        nixpkgsFlake = nixpkgs;
        homeManagerInput = inputs.home-manager;
        extraSpecialArgs = { private = privateFor "giedi-prime"; };
        extraModules = [
          inputs.nix-flatpak.nixosModules.nix-flatpak
          #inputs.openlogi.nixosModules.default
          inputs.containerlab.nixosModules.default
        ];
      };
      cardassia = mkHost {
        hostname = "cardassia";
        nixpkgsFlake = nixpkgs;
        homeManagerInput = inputs.home-manager;
        extraSpecialArgs = { private = privateFor "cardassia"; inherit self; };
        extraModules = [
          ./hosts/cardassia/sops.nix
          inputs.sops-nix.nixosModules.sops
        ];
      };
      # Headless Proxmox VM running the Pumpkin Minecraft server. Unstable
      # because services.pumpkin + the pumpkin package only exist there.
      # Its eval also builds the importable Proxmox image — see the
      # packages output below and hosts/rura-penthe/configuration.nix.
      rura-penthe = mkHost {
        hostname = "rura-penthe";
        nixpkgsFlake = nixpkgs-unstable;
        homeManagerInput = inputs.home-manager-unstable;
      };
      # Proxmox VM running the Paseo daemon + coding agent CLIs (claude code,
      # omp, pi, opencode) and hermes with its Matrix gateway — the KI-HQ.
      # Unstable because the agent CLIs move fast (matches caladan). Its eval
      # also builds the importable Proxmox image — see the packages output
      # below and hosts/omnius/configuration.nix.
      omnius = mkHost {
        hostname = "omnius";
        nixpkgsFlake = nixpkgs-unstable;
        homeManagerInput = inputs.home-manager-unstable;
        extraModules = [
          inputs.containerlab.nixosModules.default
        ];
      };
      # Bare-metal GPU workstation (RX 7900 XTX, ROCm + Vulkan): omnius'
      # agent toolset plus a local ollama, no hermes gateway. Not always on.
      # Unstable for the same reasons as omnius (agent CLIs, current ROCm).
      deep-thought = mkHost {
        hostname = "deep-thought";
        nixpkgsFlake = nixpkgs-unstable;
        homeManagerInput = inputs.home-manager-unstable;
        extraModules = [
          inputs.containerlab.nixosModules.default
          # strata API key (secrets/deep-thought.yaml); sops-nix follows the
          # stable nixpkgs input, its module works on unstable too.
          inputs.sops-nix.nixosModules.sops
        ];
      };
    };
    # Proxmox VMA backup archives (vzdump-qemu-<host>.vma.zst) built from each
    # host's own eval, importable with `qmrestore`. Same NixOS config as the
    # nixosConfigurations entry, so image and deployed system never drift.
    packages.${system} = {
      rura-penthe-proxmox-image =
        self.nixosConfigurations.rura-penthe.config.system.build.image;
      omnius-proxmox-image =
        self.nixosConfigurations.omnius.config.system.build.image;
    };
  };
}
