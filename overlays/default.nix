# ./overlays/default.nix
{ config, pkgs, lib, ... }:

{
  nixpkgs.overlays = [
    # Overlay 1: Use `self` and `super` to express
    # the inheritance relationship
    #(self: super: {
    #  google-chrome = super.google-chrome.override {
    #    commandLineArgs =
    #      "--proxy-server='https=127.0.0.1:3128;http=127.0.0.1:3128'";
    #  };
    #})
 
    #(final: prev: {
    #  containerlab = prev.containerlab.overrideAttrs (finalAttrs: previousAttrs: { 
    ##    version = "0.61.0";
    ##    src = prev.fetchFromGitHub {
    ##      owner = "srl-labs";
    ##      repo = "containerlab";
    ##      rev = "v0.61.0";
    ##      hash = "sha256-VEN2JjgLukE8YQ2nq+qFS2Yq0TdiTyRm2RUm32mJzBM=";
    ##    };
    ##    vendorHash = "sha256-PwPih5LuXPBznSvn4L4h8zCiuWP2+u90PdN5+2Il6j0=";
    #    version = "0.64.0";
    #    src = prev.fetchFromGitHub {
    #      inherit (previousAttrs.src) owner repo;
    #      rev = "v${finalAttrs.version}";
    #      hash = "sha256-ijqylVQKt7N3rc+HVc34XfU3LMXAtn+mhVWIzZZIikw=";
    #    };
    ## to get vendorHash:
    ##    vendorHash = lib.fakeHash;
    #    vendorHash = "sha256-9p4J9qkIQCubn3W4b3qNHfq1M2kMiqG0eGFaBxGdrAk=";
    #    ldflags = [
    #      "-s"
    #      "-w"
    #      "-X github.com/srl-labs/containerlab/cmd.version=${finalAttrs.version}"
    #      "-X github.com/srl-labs/containerlab/cmd.commit=${finalAttrs.src.rev}"
    #      "-X github.com/srl-labs/containerlab/cmd.date=1970-01-01T00:00:00Z"
    #    ];
    #    postInstall = ''
    #      ln -sf "$out/bin/containerlab" "$out/bin/clab"
    #    '';
    #    meta = {
    #      inherit (previousAttrs.meta) description homepage license platforms maintainers mainProgram;
    #      changelog = "https://github.com/srl-labs/containerlab/releases/tag/${finalAttrs.src.rev}";
    #    };
    #  });
    #})

    # Overlay 2: Use `final` and `prev` to express
    # the relationship between the new and the old
    #(final: prev: {
    #  steam = prev.steam.override {
    #    extraPkgs = pkgs: with pkgs; [
    #      keyutils
    #      libkrb5
    #      libpng
    #      libpulseaudio
    #      libvorbis
    #      stdenv.cc.cc.lib
    #      xorg.libXcursor
    #      xorg.libXi
    #      xorg.libXinerama
    #      xorg.libXScrnSaver
    #    ];
    #    extraProfile = "export GDK_SCALE=2";
    #  };
    #})

    # Overlay 3: Define overlays in other files
    # The content of ./overlays/overlay3/default.nix is the same as above:
    # `(final: prev: { xxx = prev.xxx.override { ... }; })`
    #(import ./overlay3)

    #(final: prev: {
    #  # REMOVED 2026-10-10: the c974dbf dock-icon fix (noctalia#4571) is in
    #  # the 5.2.1 release that nixpkgs now ships — compare
    #  # c974dbf...v5.2.1 was ahead 107 / behind 0. Kept commented as
    #  # documentation; this overlay also papered over the 5.1.0
    #  # versionCheckPhase quirk (binary still reported v5.1.0).
    #  noctalia = prev.noctalia.overrideAttrs (old: rec {
    #    src = prev.fetchFromGitHub {
    #      owner = "noctalia-dev";
    #      repo = "noctalia";
    #      rev = "c974dbfabf3d258cc9e813a3b17c2b608017d511";
    #      hash = "sha256-UK7DdfvCUZJAOBqzwwO8vh8uv7E8OzS0oWzte4J3/dw=";
    #    };
    #  });
    #})

    # not needed anymore:
    #(import ./xdg-fix)

    #(import ./containerlab)
    #(import ./ms-python)
    #(import ./pympress)
    #(import ./ghostty)
    #(import ./wireplumber)

    # 2026-11-13: vscode 1.144.0 in the pinned nixpkgs-unstable (1c89083e) moved
    # its bundled ripgrep; remove when the nixpkgs-unstable pin is lifted.
    (import ./vscode-ripgrep)
    #(import ./hid-parser) # flit-core 4 vs hid-parser <4 cap (solaar), see file # fixed 29.12.?

    # copperline is imported directly from modules/nixos/packages-common.nix
  ];
}
