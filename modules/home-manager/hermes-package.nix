# Shared hermes-agent package override: strip the version-specific patchelf
# fetchpatch hermes-agent applies unconditionally in nix/pm-packages.nix
# (NixOS/patchelf@59acc3d9 — patchelf#672, executable-header LOAD overlap).
#
# The patch was written against nixpkgs' patchelf 0.19.2 source; on any other
# nixpkgs patchelf it fails to apply (0.15.2: 4/6 hunks fail) and kills every
# pm-* derivation — including the node that hermesDesktop's renderer and
# node-gyp build on (nix/lib.nix: pmNode = pmPackages.node). On 0.15.2 the
# bug predates the regression, on 0.19.3+ the fix is already upstream, so
# dropping the patch is correct either way.
#
# Self-healing: once hermes-agent ships a conditional (or dropped) patch,
# the filter finds nothing to remove. Delete this file when upstream adapts
# — see the nixpkgs-unstable input comment in ../../flake.nix.
#
# Usage: (import ./hermes-package.nix { inherit lib; }) inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}
# Pattern from github:Shochraos/nixfiles modules/features/ai/harness.nix.
{ lib }:
hermesPackages:
let
  compatiblePatchelf =
    dependency:
    if (dependency.pname or "") == "patchelf" && (dependency.version or "") != "0.19.2" then
      dependency.overrideAttrs (previous: {
        patches = lib.filter (
          patch:
          !(
            lib.isAttrs patch && (patch.name or "") == "patchelf-fix-executable-header-load-overlap.patch"
          )
        ) (previous.patches or [ ]);
      })
    else
      dependency;
in
hermesPackages.default.override (previous: {
  pmPackages = builtins.mapAttrs (
    _: pkg:
    pkg.overrideAttrs (old: {
      nativeBuildInputs = map compatiblePatchelf (old.nativeBuildInputs or [ ]);
    })
  ) previous.pmPackages;
})
