# omp — release build & packaging

Builds and publishes Linux binaries of three upstream projects, plus a Nix flake
that installs them. **No upstream source code lives here.**

| Package | Upstream | Release tag | Version built |
|---|---|---|---|
| `omp` | [can1357/oh-my-pi](https://github.com/can1357/oh-my-pi) | `omp-vX.Y.Z` (marked latest) | newest stable, at least 3 days old |
| `workmux` | [raine/workmux](https://github.com/raine/workmux) | `workmux-vX.Y.Z` | newest stable, at least 3 days old |
| `unpoller` | [unpoller/unpoller](https://github.com/unpoller/unpoller) + wan3 patches | `unpoller-vX.Y.Z` | **pinned**, bumped by hand |

## Using the flake

```sh
flake=tarball+https://api.github.com/repos/1Jo1/nix-builder/tarball/main
nix run "$flake"            # omp (default package)
nix run "$flake#workmux"
nix run "$flake#unpoller"
```

- **Use the tarball URL.** This repo uses Git's SHA-256 object format, which Nix
  cannot read, so `github:` and `git+https:` fail. For a flake input, replace
  `main` with a commit id. In a checkout, use `path:.` (`nix build path:.#omp`).
- **Only linux-x64 has binaries.** `aarch64-linux` evaluates but exposes no
  packages or apps yet.
- **Modules and overlay:** the `programs.omp` modules install only omp;
  `overlays.default` provides all three packages.
- **Not included:** git and tmux (or another multiplexer).

### Access while this repo is private

Two credentials are needed; neither is once the repo is public.

1. **Flake tarball:** a `machine api.github.com` entry in Nix's `netrc-file`.
   `access-tokens` does not work here; it covers `github:` references only.
2. **Release assets:** a fine-grained `GITHUB_TOKEN` with `contents: read` on
   this repo only.
   - Single-user Nix reads it from your shell.
   - Otherwise, enable the `configurable-impure-env` experimental feature, put
     `impure-env = GITHUB_TOKEN=…` in `/etc/nix/impure-env.conf` (owner `root`,
     mode 0640), and add `!include /etc/nix/impure-env.conf` to `nix.conf`.

   Never put the token in `nix.conf` itself: it is world-readable, and on NixOS
   also in the Nix store.

## How a release works

Each package's workflow runs every 3 hours or on dispatch. For workmux and
unpoller, it also runs when the workflow file or `nix/<package>/package-bin.nix`
changes on `main`.

```mermaid
flowchart LR
  A[upstream release] --> B["check (read): pick version, already released?"]
  B --> C["build (read): build + smoke test"]
  C --> D["publish (write): fork release + new pin"]
  D --> E["validate (read): nix build from the pin"]
  E --> F["commit-pin (write): commit release.json"]
```

Upstream code runs only in `build` and `validate`, with a read-only token. The
jobs holding the write token never run it.

Published releases never change. Rebuilding a version creates
`<package>-vX.Y.Z-r1`, then `-r2`, and so on.

## Operating it

| Task | How |
|---|---|
| Rebuild a release | Dispatch the package's workflow with `force`, plus `tag` for a specific version. Without `tag` it picks the version as in the first table, never older than the pin. |
| Skip the 3-day wait | Dispatch with an explicit `tag`. |
| Bump unpoller | Dispatch `build-unpoller.yml` with the upstream `tag`. |
| Release changed unpoller patches | Dispatch `build-unpoller.yml` with `force`. |
| Verify a download | `gh attestation verify <file> -R 1Jo1/nix-builder` (only releases published while this repo is public). |
| Re-pin by hand, if `commit-pin` could not push | `GITHUB_TOKEN=… bun scripts/nix-pin-release.ts <release-tag>`, then commit `nix/<package>/release.json`. |
| Update flake inputs | `nix flake update`, then let `nix.yml` validate. |

## Layout

| Path | Purpose |
|---|---|
| `.github/workflows/build-binary.yml` | Builds omp. |
| `.github/workflows/build-workmux.yml` | Builds workmux (static musl, via `cross`). |
| `.github/workflows/build-unpoller.yml` | Builds unpoller (static, patched). |
| `.github/workflows/release-check.yml` | Shared `check` stage. |
| `.github/workflows/release-publish.yml` | Shared `publish`, `validate` and `commit-pin` stages. |
| `.github/workflows/nix.yml` | Evaluates the flake; builds and smoke-tests all three packages. |
| `.github/workflows/lint.yml` | Runs `actionlint` and the script unit tests. |
| `flake.nix`, `flake.lock`, `nix/` | The flake: packages, apps, modules, overlay. |
| `nix/<package>/release.json` | The pin: release repo, tag, version, asset ids and hashes. |
| `patches/unpoller/` | wan3 patches for unpoller and its vendored unifi library. |
| `scripts/nix-pin-release.ts` | Generates a pin from a release's `SHA256SUMS.txt`. |
| `scripts/fix-dt-verdef.ts` | Repairs `DT_VERDEF` after patchelf; used by `nix/omp/package-bin.nix`. |
