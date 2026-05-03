# Agent Working Guide — DeerFlow Wrapper Project

## What Is This?

This repo wraps the upstream [deer-flow](https://github.com/bytedance/deer-flow) project with:

- A reproducible Nix build derivation (backend Python/uv2nix, frontend Node/pnpm)
- An OCI container image for agent sandbox builds
- A NixOS module for system service deployment

Source code is fetched via Nix flake input (`upstream-src`), not committed here.

## Environment

Loaded via `direnv` (`use flake`). The vendor/ directory is gitignored — local modifications should go in `.direnv/vendor/`.

## Workflow

### Sandboxed Build (CI-ready)

```bash
nix build          # Builds from pinned flake input
```

### Local Iteration (for development)

```bash
setup-local-source  # Copy source to .direnv/vendor/upstream for editing
# Edit files in .direnv/vendor/upstream/
# To test changes, update flake.nix or vendor/ directly
```

### Container Image

```bash
nix build .#agent-container
./result | docker load
# Or all-in-one:
nix run .#build-agent-container
```

## Available Commands

| Command                             | Description                                  |
| ----------------------------------- | -------------------------------------------- |
| `setup-local-source`                | Copy upstream source into `.direnv/vendor/`  |
| `nix build`                         | Build from pinned flake input (reproducible) |
| `nix build .#agent-container`       | Build OCI agent sandbox image                |
| `nix build .#gateway-image`         | Build deer-flow gateway OCI image            |
| `nix build .#frontend-image`        | Build deer-flow frontend OCI image           |
| `nix build .#provisioner-image`     | Build sandbox provisioner OCI image          |
| `nix run .#build-image -- .#<pkg>`  | Build + load any image into Docker           |
| `nix run .#push-multi-arch -- <pkg> <name> <owner> [tag]` | Multi-arch push to registry |
| `nix flake update upstream-src`     | Update pinned upstream source                |
| `nix flake check`                   | Run formatting check + build                 |

## NixOS Module

This flake exposes `self.nixosModules.default` for deploying deerflow as systemd services.

## Mandatory Pre-Submission

```bash
nix flake check
nix build
```

## Container Image Details

The `agent-container` image provides:
- Nix package manager (single-user mode, no daemon)
- Python 3.12 + uv for harness execution
- GCC, make, binutils for building Nix packages
- Git, curl, tar, xz for fetching sources

Use this image in k8s pods or Docker for agent sandbox build environments that need Nix.

## Why This Pattern?

- Upstream deer-flow changes frequently — pinning via flake lock gives reproducible builds
- Keeps the repo lean (only Nix logic, not the full upstream source)
- Provides both hermetic builds and fast local iteration (setup-local-source)
- Container image allows multi-agent workflows to use Nix in sandboxed build environments on k8s
