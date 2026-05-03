{
  description = "DeerFlow - Super Agent Harness (Nix wrapper)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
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
    ops-utils.url = "github:projectinitiative/ops-utils";

    upstream-src = {
      url = "github:bytedance/deer-flow/main";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      pyproject-nix,
      uv2nix,
      pyproject-build-systems,
      flake-utils,
      ops-utils,
      upstream-src,
    }:
    let
      nixosModule = import ./nix/nixos-module.nix;
    in
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
        };
        lib = pkgs.lib;

        src = upstream-src;

        # --- Backend (Python) ---

        workspaceRoot = src + "/backend";

        workspace = uv2nix.lib.workspace.loadWorkspace {
          inherit workspaceRoot;
        };

        python = pkgs.python312;

        overlay = lib.composeManyExtensions [
          pyproject-build-systems.overlays.default

          (
            final: prev:
            let
              pyproject-pkgs = pkgs.callPackage pyproject-nix.build.packages {
                python = final.python;
              };
            in
            {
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

          (workspace.mkPyprojectOverlay {
            sourcePreference = "wheel";
          })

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

        pythonSet =
          (pkgs.callPackage pyproject-nix.build.packages {
            inherit python;
          }).overrideScope
            overlay;

        project = pyproject-nix.lib.project.loadUVPyproject {
          projectRoot = workspaceRoot;
        };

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
            hash = "sha256-gblEyN4CpN5cJQfxMRPkojHV6gz6XwKr8DP0/nczqYg=";
            fetcherVersion = 3;
          };

          postPatch = ''
            ${pkgs.jq}/bin/jq 'del(.packageManager)' package.json > package.json.tmp
            mv package.json.tmp package.json
          '';

          buildPhase = ''
            export HOME=$TMPDIR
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

        # --- Dev helper scripts (wrapper project pattern) ---

        setupLocalSource = pkgs.writeShellScriptBin "setup-local-source" ''
          echo "Setting up local source in .direnv/vendor..."
          mkdir -p .direnv/vendor
          if [ -d ".direnv/vendor/upstream" ]; then
            echo "Removing existing source..."
            rm -rf .direnv/vendor/upstream
          fi
          echo "Copying from Nix store..."
          cp -r ${upstream-src} .direnv/vendor/upstream
          chmod -R +w .direnv/vendor/upstream
          echo "Done. Source is in .direnv/vendor/upstream"
          echo "You can now edit and rebuild with: nix build"
        '';

        # --- ops-utils: build/push utilities ---

        ops = ops-utils.lib.mkUtils { inherit pkgs; };
        opsApps = ops-utils.lib.mkApps { inherit pkgs; } ops;

        # --- Provisioner (Python FastAPI for K8s sandbox management) ---

        deerflowProvisioner = pkgs.stdenv.mkDerivation {
          pname = "deerflow-provisioner";
          version = "0.1.0";
          src = src + "/docker/provisioner";

          nativeBuildInputs = [ pkgs.makeWrapper ];

          installPhase = ''
            mkdir -p $out/bin $out/lib/python3.12/site-packages
            cp app.py $out/lib/python3.12/site-packages/

            makeWrapper ${
              pkgs.python312.withPackages (ps: [
                ps.fastapi
                ps.uvicorn
                ps.kubernetes
                ps.pydantic
                ps.httpx
              ])
            }/bin/python $out/bin/deerflow-provisioner \
              --add-flags "-m uvicorn app:app" \
              --add-flags "--host 0.0.0.0 --port 8002" \
              --prefix PYTHONPATH : "$out/lib/python3.12/site-packages"
          '';
        };

        # --- OCI container images ---

        gatewayImage = pkgs.dockerTools.buildImage {
          name = "deerflow-gateway";
          tag = "latest";

          copyToRoot = pkgs.buildEnv {
            name = "image-root";
            paths = [
              pythonSet.deer-flow
              pkgs.cacert
            ];
            pathsToLink = [
              "/bin"
              "/lib"
            ];
          };

          config = {
            Cmd = [ "${pythonSet.deer-flow}/bin/deer-flow-gateway" ];
            Env = [
              "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
            ];
          };
        };

        frontendImage = pkgs.dockerTools.buildImage {
          name = "deerflow-frontend";
          tag = "latest";

          copyToRoot = pkgs.buildEnv {
            name = "image-root";
            paths = [
              deerflowFrontend
              pkgs.cacert
            ];
            pathsToLink = [
              "/bin"
              "/lib"
            ];
          };

          config = {
            Cmd = [ "${deerflowFrontend}/bin/deerflow-frontend" ];
            Env = [
              "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
            ];
          };
        };

        provisionerImage = pkgs.dockerTools.buildImage {
          name = "deerflow-provisioner";
          tag = "latest";

          copyToRoot = pkgs.buildEnv {
            name = "image-root";
            paths = [
              deerflowProvisioner
              pkgs.cacert
            ];
            pathsToLink = [
              "/bin"
              "/lib"
            ];
          };

          config = {
            Cmd = [ "${deerflowProvisioner}/bin/deerflow-provisioner" ];
            Env = [
              "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
            ];
            ExposedPorts = {
              "8002/tcp" = { };
            };
          };
        };

        agentContainer = pkgs.dockerTools.buildImage {
          name = "deerflow-agent-nix-env";
          tag = "latest";

          copyToRoot = pkgs.buildEnv {
            name = "image-root";
            paths = with pkgs; [
              bash
              coreutils-full
              gnutar
              gzip
              xz
              git
              curl
              cacert
              gcc
              binutils
              gnumake
              python312
              uv
              nix
            ];
            pathsToLink = [ "/bin" ];
          };

          config = {
            Env = [
              "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
              "NIX_SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
              "USER=root"
              "NIX_PATH=nixpkgs=${nixpkgs.outPath}"
            ];
            Cmd = [ "/bin/bash" ];
          };
        };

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
          agent-container = agentContainer;
          gateway-image = gatewayImage;
          frontend-image = frontendImage;
          provisioner-image = provisionerImage;
          inherit setupLocalSource;
        }
        // ops;

        apps = opsApps // {
          setup-local-source = {
            type = "app";
            program = "${setupLocalSource}/bin/setup-local-source";
          };
          build-agent-container = {
            type = "app";
            program = toString (
              pkgs.writeShellScript "build-agent-container" ''
                nix build ".#agent-container" -o result-agent-container
                docker load < result-agent-container
                echo "Container loaded. Tag: docker tag deerflow-agent-nix-env:latest <registry>/deerflow-agent-nix-env:latest"
              ''
            );
          };
          build-images = {
            type = "app";
            program = toString (
              pkgs.writeShellScript "build-images" ''
                set -e
                for pkg in gateway-image frontend-image provisioner-image agent-container; do
                  echo "=== Building $pkg ==="
                  nix build ".#$pkg" -o "result-$pkg"
                  docker load < "result-$pkg"
                  echo ""
                done
                echo "=== All containers built and loaded ==="
              ''
            );
          };
        };

        devShells.default = pkgs.mkShell {
          inputsFrom = [
            pythonSet.deer-flow
            pythonSet.deerflow-harness
          ];
          packages = [
            pkgs.uv
            pkgs.nodejs_22
            pkgs.pnpm
            pkgs.docker
            pkgs.skopeo
            pkgs.nixfmt
            setupLocalSource
            pythonSet.pytest
            pythonSet.ruff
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
            echo "Container Images:"
            echo "  nix build .#gateway-image       - Build gateway OCI image"
            echo "  nix build .#frontend-image      - Build frontend OCI image"
            echo "  nix build .#provisioner-image   - Build provisioner OCI image"
            echo "  nix build .#agent-container     - Build agent sandbox env image"
            echo "  nix run .#build-image -- .#<pkg> - Build + load any image into Docker"
            echo "  nix run .#build-agent-container - Build + load agent container"
            echo "  nix run .#build-images           - Build + load ALL containers"
            echo ""
            echo "CI / Registry (ops-utils):"
            echo "  nix run .#push-multi-arch -- <package> <image-name> <owner> [tag]"
            echo ""
            echo "Dev Commands:"
            echo "  setup-local-source  - Copy upstream source to .direnv/vendor/ for editing"
            echo ""
            echo "NixOS Module available: self.nixosModules.default"
            echo "========================================================="
            export UV_PYTHON_PREFERENCE=only-system
          '';
        };

        checks = {
          formatting =
            pkgs.runCommand "check-formatting"
              {
                nativeBuildInputs = with pkgs; [ nixfmt ];
                src = ./.;
              }
              ''
                cd $src
                nixfmt --check *.nix
                touch $out
              '';
          build = pythonSet.deer-flow;
          tests = pythonSet.deer-flow;
        };

        formatter = pkgs.nixfmt;
      }
    )
    // {
      nixosModules.default = nixosModule;
    };
}
