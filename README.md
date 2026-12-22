# omp — release build & packaging

Builds and publishes Linux binaries of three upstream projects, plus a Nix flake
that installs them. **No upstream source code lives here.**

| Package | Upstream | Release tag | Version built |
|---|---|---|---|
| `omp` | [can1357/oh-my-pi](https://github.com/can1357/oh-my-pi) | `omp-vX.Y.Z` (marked latest) | newest stable, at least 3 days old |
| `workmux` | [raine/workmux](https://github.com/raine/workmux) | `workmux-vX.Y.Z` | newest stable, at least 3 days old |
| `unpoller` | [unpoller/unpoller](https://github.com/unpoller/unpoller) + wan3 patches | `unpoller-vX.Y.Z` | **pinned**, bumped by hand |

## How a release works

Each package's workflow runs every 3 hours or on dispatch. For workmux and
unpoller, it also runs when the workflow file or `nix/<package>/package-bin.nix`
changes on `main`.

Upstream code runs only in `build` and `validate`, with a read-only token. The
jobs holding the write token never run it.

Published releases never change. Rebuilding a version creates
`<package>-vX.Y.Z-r1`, then `-r2`, and so on.
