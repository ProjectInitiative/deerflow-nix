# DeerFlow Nix Wrapper — Design Decisions

## Purpose

This repo wraps upstream [deer-flow](https://github.com/bytedance/deer-flow) with Nix for reproducible builds, OCI container images for k8s deployment, and a NixOS module for system service management.

## Source Strategy

Source is fetched via Nix flake input (`upstream-src`) rather than committed to this repo. This keeps the repo lean and allows pinning exact upstream versions via `flake.lock`.

For local iteration, `setup-local-source` copies upstream source to `.direnv/vendor/upstream/` for editing.

## Build Architecture

### Python Backend (uv2nix)

- Uses `pyproject-nix` + `uv2nix` to convert `uv.lock`-managed dependencies to Nix derivations
- An overlay fixes setuptools discovery (`app/` is a namespace package) and wraps a `deer-flow-gateway` entrypoint with `makeWrapper`
- Harness is a sibling workspace member (`packages/harness/`) built via `hatchling`

### Node Frontend (pnpm)

- Standard `stdenv.mkDerivation` with `pnpmConfigHook`
- pnpm dependencies fetched via `fetchPnpmDeps` with content-hash pinning
- Build produces a standalone Next.js server in `.next/`

## Container Images

All images use `dockerTools.buildImage` (produces `.tar.gz` for `docker load`):

| Image | Base | Purpose |
|-------|------|---------|
| `deerflow-gateway` | `deer-flow` Python package | REST API gateway |
| `deerflow-frontend` | Built Next.js app | Web UI |
| `deerflow-provisioner` | `app.py` + FastAPI/uvicorn/kubernetes | K8s sandbox lifecycle manager |
| `deerflow-agent-nix-env` | Nix + gcc + Python + uv | Agent sandbox build environment |

Multi-arch push via `ops-utils` (`push-multi-arch`). CI pushes all images to GHCR on main/tag.

## NixOS Module

The module at `nix/nixos-module.nix` exposes `services.deerflow` for deploying both backend and frontend as systemd services on NixOS.

## OCI Container Build Pattern

Containers follow the golden-template container pattern:
- `buildImage` with `buildEnv` for `copyToRoot`
- ops-utils for build/push workflows
- `build-images` app for local dev (build all + docker load)
- CI matrix for multi-arch GHCR push
