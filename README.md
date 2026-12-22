# omp — release build & packaging

This repository holds **no source code**. It is the release automation for
[can1357/oh-my-pi](https://github.com/can1357/oh-my-pi),
[raine/workmux](https://github.com/raine/workmux) and
[unpoller/unpoller](https://github.com/unpoller/unpoller) ("upstream"), plus a
Nix flake that consumes the binaries this automation publishes.

## What is here

| Path | Purpose |
|---|---|
| `.github/workflows/release-check.yml` | Shared first stage every package workflow calls: resolve the upstream release (the newest stable one that has been public for 3 days; for unpoller the pinned one) and its commit, and whether it still needs a fork release. Runs no upstream code. |
| `.github/workflows/release-publish.yml` | Shared last stage: publish the package's `release-files` as a new, immutable fork release (attested once this repo is public), validate the regenerated pin with `nix build`, then commit it. `publish` and `commit-pin` hold the write token and never run upstream code; `validate` and every package's own `build` job run upstream code with a read-only token. |
| `.github/workflows/build-binary.yml` | Every 3 h (or on dispatch): `omp-linux-x64`, fork release tag `omp-vX.Y.Z` (the only package marked latest). Holds the package's own `build` job. |
| `.github/workflows/build-workmux.yml` | Every 3 h, on dispatch, or when its packaging changes on `main`: static musl `workmux-linux-x64` (built with `cross`, like upstream), fork release tag `workmux-vX.Y.Z` (never marked latest). Holds the package's own `build` job. |
| `.github/workflows/build-unpoller.yml` | Same triggers: static `unpoller-linux-x64` with the `patches/unpoller` wan3 patches, fork release tag `unpoller-vX.Y.Z`. **Pinned**: it rebuilds the version `nix/unpoller/release.json` names and moves only through a dispatch with `tag`. Holds the package's own `build` job. |
| `patches/unpoller/` | The wan3 patches `build-unpoller` applies to unpoller and its vendored unifi library. |
| `.github/workflows/nix.yml` | Evaluate the flake and build + smoke-test the pinned `.#omp-bin` and, once pinned, `.#workmux-bin` and `.#unpoller-bin` (the pins are the only package sources, so this is the flake's whole contract). |
| `.github/workflows/lint.yml` | `actionlint` over the workflows, plus the unit tests of the scripts below. |
| `flake.nix`, `nix/`, `flake.lock` | Prebuilt-only flake: `packages.<system>.default`/`omp`/`omp-bin` and `<name>`/`<name>-bin` for workmux and unpoller = the pinned release assets, `apps`, module evaluations. |
| `nix/<package>/release.json` | The pins: release repo, tag, version, and per-asset id + SRI hash. Every pin but omp's appears with the package's first published release; until then the flake has no outputs for that package. |
| `scripts/nix-pin-release.ts` | Regenerates a pin from a release's `SHA256SUMS.txt`; the tag prefix selects the package (run by the `publish` job). |
| `scripts/fix-dt-verdef.ts` | Repairs `DT_VERDEF` after the fixup chain patchelf runs; used by `nix/omp/package-bin.nix`. |

## Flow

```mermaid
flowchart LR
  A[upstream release tag] --> B["check (read): newest tag at least 3 days old + commit, already released?"]
  B --> C["build (read, in the package's build-*.yml): checkout upstream commit, build binary, smoke"]
  C -->|"release-files artifact"| D["publish (write): verify + hash files, fork release, generate pin"]
  D --> E["validate (read): nix build .#&lt;package&gt;-bin from the pin"]
  E --> G["commit-pin (write): commit nix/&lt;package&gt;/release.json"]
  G --> F["users: nix run from the main tarball"]
```

## Using the flake

```sh
flake=tarball+https://api.github.com/repos/1Jo1/nix-builder/tarball/main
nix run "$flake"            # prebuilt linux-x64 omp from the pinned release
nix build "$flake#omp"      # alias of the same package
nix run "$flake#workmux"    # prebuilt linux-x64 workmux, once its first release is pinned
nix run "$flake#unpoller"   # likewise: unpoller
```

This repo uses Git's SHA-256 object format, which Nix cannot read: `github:` and
`git+https:` references fail. Use the tarball URL above, with a commit id
instead of `main` when locking it as a flake input, and `path:.` instead of `.`
inside a checkout (`nix build path:.#omp`). While the repo is private, the
tarball needs a `machine api.github.com` entry in Nix's `netrc-file`;
`access-tokens` applies to `github:` references only.

The flake supports Linux only (`x86_64-linux`, `aarch64-linux`), and the pinned
releases ship **linux-x64 only**. `aarch64-linux` exposes no
`packages.<system>.*` and no `apps.<system>.*` until an asset for it is
published and pinned; it still evaluates (`nix flake check --all-systems`).
Only omp is the default package and installed by the `programs.omp` modules;
`overlays.default` adds `workmux` and `unpoller` next to `omp`, each once
pinned. git and tmux (or another multiplexer) stay the user's to install.

Release assets need no token when this repo is public. While it is private,
`nix build` needs a fine-grained `GITHUB_TOKEN` with `contents: read` on this
repo only. Never put it in `nix.conf` itself, which is world-readable (on NixOS
it is also in the Nix store). Put `impure-env = GITHUB_TOKEN=…` in a separate
file such as `/etc/nix/impure-env.conf` (owner `root`, mode 0640) and load it
from `nix.conf` with `!include /etc/nix/impure-env.conf`; this needs the
`configurable-impure-env` experimental feature. Single-user Nix reads
`GITHUB_TOKEN` from your shell instead.

## Operating it

- **Rebuild a release**: dispatch `build-binary.yml` (omp) or the package's
  `build-<package>.yml` with a `tag` (empty = newest stable upstream release at
  least 3 days old, never older than the pin; for unpoller the pinned version)
  and `force`. Published releases never change: a rebuild of the same version is
  released as `<package>-vX.Y.Z-r1`, then `-r2`, ….
- **Skip the 3-day wait** (urgent upstream fix): dispatch with an explicit
  `tag`.
- **Verify a download** (releases published while this repo is public):
  `gh attestation verify <file> -R 1Jo1/nix-builder`.
- **Bump unpoller**: dispatch `build-unpoller.yml` with the upstream `tag`.
  After changing `patches/unpoller`, dispatch it with `force`.
- **Re-pin by hand** (only when the `commit-pin` job could not push):
  `GITHUB_TOKEN=… bun scripts/nix-pin-release.ts <fork-tag>`
  (`<package>-vX.Y.Z` or `…-rN`) then commit `nix/<package>/release.json`.
- **Update the flake's own machinery**: the flake configures nothing from the
  repo tree anymore, so `flake.lock` changes only when inputs are bumped
  (`nix flake update`, then let `nix.yml` validate `.#omp-bin`).
