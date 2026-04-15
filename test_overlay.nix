let
  pkgs = import <nixpkgs> {};
  pyproject-nix = import (pkgs.fetchFromGitHub {
    owner = "pyproject-nix";
    repo = "pyproject.nix";
    rev = "master"; # Just for testing
    hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="; # Will fail but tell us the hash
  }) { inherit pkgs; };
in
  pyproject-nix.overlays.default
