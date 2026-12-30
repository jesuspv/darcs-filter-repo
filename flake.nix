# From https://ertt.ca/nix/shell-scripts/
{
  description = "git filter-repo mimic for darcs: erase, move or edit paths and text across the whole history, or split a directory into its own repo";

  inputs.flake-utils.url = "github:numtide/flake-utils";
  inputs.nixpkgs.url     = "nixpkgs";

  outputs = { self, flake-utils, nixpkgs, ... }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        bin  = pkgs.writeScriptBin name (builtins.readFile ./${name});
        name = "darcs-filter-repo";
        path = bin.overrideAttrs(old: {
            buildCommand = "${old.buildCommand}\n patchShebangs $out";
            });
        pkgs = nixpkgs.legacyPackages.${system};
      in {
        packages.default       = self.packages.${system}.${name};
        packages.darcs-filter-repo = pkgs.symlinkJoin {
          name        = name;
          paths       = [ path pkgs.coreutils pkgs.darcs pkgs.python3 ];
          buildInputs = [ pkgs.makeWrapper ];
          postBuild   = "wrapProgram $out/bin/${name} --prefix PATH : $out/bin";
        };
      }
    ) // {
      # system-independent, as nixpkgs.overlays expects
      overlays.default = final: prev: {
        darcs-filter-repo = self.packages.${prev.stdenv.hostPlatform.system}.default;
      };
    };
}
