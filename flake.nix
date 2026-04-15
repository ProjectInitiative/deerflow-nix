{
  description = "DeerFlow - Super Agent Harness";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    pyproject-nix = {
      url = "github:pyproject-nix/pyproject.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    uv2nix = {
      url = "github:pyproject-nix/uv2nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
    };
    pyproject-build-systems = {
      url = "github:pyproject-nix/build-system-pkgs";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
    };
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      self,
      nixpkgs,
      pyproject-nix,
      uv2nix,
      pyproject-build-systems,
      flake-utils,
    }:
    let
      # Define the NixOS module outside the eachDefaultSystem
      nixosModule =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          cfg = config.services.deerflow;
        in
        {
          options.services.deerflow = {
            enable = lib.mkEnableOption "DeerFlow services";

            backend = {
              enable = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Enable DeerFlow backend (gateway).";
              };
              package = lib.mkOption {
                type = lib.types.package;
                description = "The DeerFlow backend package to use.";
              };
              port = lib.mkOption {
                type = lib.types.port;
                default = 8001;
                description = "Port for the backend gateway.";
              };
              configPath = lib.mkOption {
                type = lib.types.path;
                description = "Path to the config.yaml file.";
              };
              environmentFile = lib.mkOption {
                type = lib.types.nullOr lib.types.path;
                default = null;
                description = "Environment file containing secrets (API keys, etc).";
              };
            };

            frontend = {
              enable = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Enable DeerFlow frontend.";
              };
              package = lib.mkOption {
                type = lib.types.package;
                description = "The DeerFlow frontend package to use.";
              };
              port = lib.mkOption {
                type = lib.types.port;
                default = 3000;
                description = "Port for the frontend.";
              };
              backendUrl = lib.mkOption {
                type = lib.types.str;
                default = "http://localhost:8001";
                description = "URL of the backend gateway.";
              };
              environmentFile = lib.mkOption {
                type = lib.types.nullOr lib.types.path;
                default = null;
                description = "Environment file containing secrets (BETTER_AUTH_SECRET, etc).";
              };
            };
          };

          config = lib.mkIf cfg.enable {
            systemd.services.deerflow-backend = lib.mkIf cfg.backend.enable {
              description = "DeerFlow Backend Gateway";
              after = [ "network.target" ];
              wantedBy = [ "multi-user.target" ];
              serviceConfig = {
                ExecStart = "${cfg.backend.package}/bin/deer-flow-gateway --host 0.0.0.0 --port ${toString cfg.backend.port}";
                Environment = [
                  "DEER_FLOW_CONFIG_PATH=${cfg.backend.configPath}"
                ];
                EnvironmentFile = lib.mkOptional (cfg.backend.environmentFile != null) cfg.backend.environmentFile;
                Restart = "always";
                User = "deerflow";
                Group = "deerflow";
                StateDirectory = "deerflow";
                WorkingDirectory = "/var/lib/deerflow";
              };
            };

            systemd.services.deerflow-frontend = lib.mkIf cfg.frontend.enable {
              description = "DeerFlow Frontend";
              after = [ "network.target" "deerflow-backend.service" ];
              wantedBy = [ "multi-user.target" ];
              serviceConfig = {
                ExecStart = "${cfg.frontend.package}/bin/deerflow-frontend";
                Environment = [
                  "PORT=${toString cfg.frontend.port}"
                  "NEXT_PUBLIC_GATEWAY_URL=${cfg.frontend.backendUrl}"
                ];
                EnvironmentFile = lib.mkOptional (cfg.frontend.environmentFile != null) cfg.frontend.environmentFile;
                Restart = "always";
                User = "deerflow";
                Group = "deerflow";
              };
            };

            users.users.deerflow = {
              isSystemUser = true;
              group = "deerflow";
              description = "DeerFlow service user";
            };
            users.groups.deerflow = { };
          };
        };
    in
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
        };
        lib = pkgs.lib;

        src = ./vendor/deer-flow;

        # --- Backend (Python) ---
        
        workspaceRoot = src + "/backend";
        
        workspace = uv2nix.lib.workspace.loadWorkspace {
          inherit workspaceRoot;
        };

        python = pkgs.python312;

        overlay = lib.composeManyExtensions [
          pyproject-build-systems.overlays.default
          
          # Provide hooks from pyproject-nix
          (final: prev: 
            let
              pyproject-pkgs = pkgs.callPackage pyproject-nix.build.packages {
                python = final.python;
              };
            in {
              inherit (pyproject-pkgs)
                pyprojectConfigureHook
                pyprojectBuildHook
                pyprojectInstallHook
                pyprojectOutputSetupHook
                pyprojectHook
                pyprojectWheelHook
                pyprojectEditableHook
                pyprojectBuildEditableHook
                pyprojectFixupEditableHook
                pyprojectInstallDistHook
                pyprojectDistHook
                pyprojectPypaInstallHook
                ;
            }
          )

          # Generate Nix packages for all dependencies in uv.lock
          (workspace.mkPyprojectOverlay {
            sourcePreference = "wheel";
          })
          
          # Fix setuptools discovery issue and other overrides
          (final: prev: {
            deer-flow = prev.deer-flow.overrideAttrs (old: {
              postPatch = (old.postPatch or "") + ''
                cat <<EOF >> pyproject.toml
[tool.setuptools.packages.find]
include = ["app*"]
EOF
              '';

              nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pkgs.makeWrapper ];

              postInstall = (old.postInstall or "") + ''
                mkdir -p $out/bin
                makeWrapper ${final.python}/bin/python $out/bin/deer-flow-gateway \
                  --add-flags "-m uvicorn app.gateway.app:app" \
                  --prefix PYTHONPATH : "$out/${final.python.sitePackages}"
              '';
            });
          })
        ];

        # Create the Python set using pyproject-nix.build.packages
        pythonSet = (pkgs.callPackage pyproject-nix.build.packages {
          inherit python;
        }).overrideScope overlay;

        # Metadata for rendering
        project = pyproject-nix.lib.project.loadUVPyproject {
          projectRoot = workspaceRoot;
        };

        # Development environment
        pythonEnv = pythonSet.python.withPackages (ps: [
          pythonSet.deer-flow
          pythonSet.deerflow-harness
          pythonSet.pytest
          pythonSet.ruff
        ]);

        # --- Frontend (Node) ---
        
        deerflowFrontend = pkgs.stdenv.mkDerivation (finalAttrs: {
          pname = "deerflow-frontend";
          version = "0.1.0";
          src = src + "/frontend";

          nativeBuildInputs = with pkgs; [
            nodejs_22
            pnpm
            pnpmConfigHook
          ];

          pnpmDeps = pkgs.fetchPnpmDeps {
            inherit (finalAttrs) pname version src;
            hash = "sha256-jSJPMzU2vfdrvKk8N4cfLC/P/1hOkmwkVjedTK6w+v4=";
            fetcherVersion = 3;
          };

          postPatch = ''
            # Remove packageManager field to avoid pnpm trying to download itself
            ${pkgs.jq}/bin/jq 'del(.packageManager)' package.json > package.json.tmp
            mv package.json.tmp package.json
          '';

          buildPhase = ''
            export HOME=$TMPDIR
            # Set dummy environment variables for Next.js build
            export BETTER_AUTH_SECRET=dummy_secret
            export NEXT_PUBLIC_APP_URL=http://localhost:3000
            pnpm build
          '';

          installPhase = ''
            mkdir -p $out/share/deerflow-frontend
            cp -r .next $out/share/deerflow-frontend/
            cp -r public $out/share/deerflow-frontend/
            cp package.json $out/share/deerflow-frontend/
            
            mkdir -p $out/bin
            cat <<EOF > $out/bin/deerflow-frontend
#!/bin/sh
exec ${pkgs.nodejs_22}/bin/node $out/share/deerflow-frontend/.next/standalone/server.js
EOF
            chmod +x $out/bin/deerflow-frontend
          '';
        });

      in
      {
        packages = {
          default = pythonSet.deer-flow;
          backend = pythonSet.deer-flow;
          harness = pythonSet.deerflow-harness;
          frontend = deerflowFrontend;
          all = pkgs.buildEnv {
            name = "deerflow-all";
            paths = [
              pythonSet.deer-flow
              pythonSet.deerflow-harness
              deerflowFrontend
            ];
          };
        };

        devShells.default = pkgs.mkShell {
          packages = [
            pythonEnv
            pkgs.uv
            pkgs.nodejs_22
            pkgs.pnpm
          ];

          shellHook = ''
            echo "========================================================="
            echo "   DeerFlow Development Environment (Nix-Unified)"
            echo "========================================================="
            echo "Available Build Commands:"
            echo "  nix build .           - Build the backend (default)"
            echo "  nix build .#all       - Build EVERYTHING (combined)"
            echo "  nix build .#backend   - Build the backend package"
            echo "  nix build .#frontend  - Build the frontend package"
            echo "  nix build .#harness   - Build the deerflow-harness"
            echo ""
            echo "NixOS Module available: self.nixosModules.default"
            echo ""
            echo "Development Commands:"
            echo "  (in backend/)  uv run uvicorn app.gateway.app:app --host 0.0.0.0 --port 8001"
            echo "  (in frontend/) pnpm dev"
            echo "========================================================="
            export UV_PYTHON_PREFERENCE=only-system
          '';
        };
      }
    )
    // {
      nixosModules.default = nixosModule;
    };
}
