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

## How a release works

Each package's workflow runs every 3 hours or on dispatch. For workmux and
unpoller, it also runs when the workflow file or `nix/<package>/package-bin.nix`
changes on `main`.

Upstream code runs only in `build` and `validate`, with a read-only token. The
jobs holding the write token never run it.

Published releases never change. Rebuilding a version creates
`<package>-vX.Y.Z-r1`, then `-r2`, and so on.
