# ./overlays/hid-parser/default.nix
# 2026-12-27: nixpkgs-unstable (update 1b6c2b1) ships flit-core 4.2.0, but
# hid-parser 0.1.0 (dependency of solaar on caladan) caps its build backend:
#   [build-system] requires = ['flit_core >=3.2,<4']
#   ERROR Unmet dependencies … flit_core<4,>=3.2 … found: 4.2.0
# Drop the upper bound — flit_core 4 builds it fine. Only applied where
# flit-core is >= 4, so the stable hosts keep the cached package.
# REMOVE once nixpkgs fixes hid-parser (or solaar drops it).
(final: prev: {
  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    # The condition sits inside the value: making the attribute itself
    # conditional (optionalAttrs) recurses infinitely in the package set.
    (pyfinal: pyprev: {
      hid-parser =
        if prev.lib.versionAtLeast pyprev.flit-core.version "4" then
          pyprev.hid-parser.overridePythonAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace pyproject.toml \
                --replace-fail "'flit_core >=3.2,<4'" "'flit_core >=3.2'"
            '';
          })
        else
          pyprev.hid-parser;
    })
  ];
})
