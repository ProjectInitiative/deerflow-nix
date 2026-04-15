# DeerFlow Nix Packaging Task

## Requirements
* **Package Build Definition**: A working Nix derivation for the `deerflow` software.
* **Shared Dependencies**: A unified way to handle dependencies for both the package build and the `flake.nix` development environment.
* **Flake Structure**: A `flake.nix` in `./deerflow` that provides:
    * A **sandboxed build** (isolated, no network).
    * A **development shell** (local development style for rapid iteration).
* **Strict Isolation**: The build must NOT use `--no-build-isolation`. It must be self-contained and respect Nix's sandbox (no network access).
* **Testing**: Successful build using `nix build` or `nom build`.

## Tasking
1. **Analyze Structure**: Understand the backend (Python/uv/workspace) and frontend (Node/pnpm) requirements.
2. **Dependency Vendoring**: Implement the "Nix way" of vendoring dependencies by defining them as Nix derivations, ensuring they are available for both sandboxed builds and dev shells.
3. **Backend Packaging**:
    * Fix the `setuptools` discovery issue (multiple top-level packages) within the Nix build process.
    * Ensure the `deerflow-harness` workspace member is correctly handled in the sandboxed build.
    * Implement the build using `pip install` in a way that respects build isolation.
4. **Frontend Packaging**: Implement the build process for the frontend using `pnpm`.
5. **Flake Implementation**: 
    * Create the `flake.nix` with `packages` (sandboxed) and `devShells` (local iteration).
    * Use `pyproject-nix` or manual derivation-based dependency management to bridge the gap between Nix and Python.
6. **Verification**: Run `nix build` to confirm the package builds successfully in a fully isolated environment.
