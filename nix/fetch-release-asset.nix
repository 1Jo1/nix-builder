# Fetches one asset of a release pinned by scripts/nix-pin-release.ts
# (`nix/<package>/release.json`) from this fork.
#
# The fork is private, so the assets are fetched through the REST API by asset
# id with a token: the fixed-output derivation reads GITHUB_TOKEN as a fetchurl
# impure env var. Nix takes it from the `impure-env` setting (nix.conf
# `impure-env = GITHUB_TOKEN=…`, experimental feature configurable-impure-env)
# or, failing that, from the environment of the process running the build —
# nix-daemon for user builds, root's own process for `sudo nixos-rebuild`, your
# shell for single-user nix. The invoking shell's variable is NOT seen through
# the daemon, which is why nix.conf is the reliable place. The token only
# needs `contents: read` on the fork. fetchurl prefers a local build, so the
# machine evaluating the system needs it, not remote builders.
{
  fetchurl,
  # The parsed release.json.
  release,
  # Package name (e.g. omp-bin) used in error messages.
  pname,
}:
name:
let
  pinned =
    release.assets.${name}
      or (throw "${pname}: pinned release v${release.version} of ${release.repo} has no asset ${name}");
in
fetchurl {
  inherit name;
  url = "https://api.github.com/repos/${release.repo}/releases/assets/${toString pinned.id}";
  inherit (pinned) hash;
  # octet-stream turns the asset endpoint from JSON metadata into a redirect
  # to the signed download URL; curl drops the netrc credentials there.
  curlOptsList = [
    "-H"
    "Accept: application/octet-stream"
  ];
  netrcImpureEnvVars = [ "GITHUB_TOKEN" ];
  netrcPhase = ''
    if [ -z "''${GITHUB_TOKEN:-}" ]; then
      echo "${pname}: GITHUB_TOKEN is not set in the build environment; cannot fetch ${name} from private ${release.repo}" >&2
      echo "${pname}: export it in the nix-daemon environment (or the shell for single-user nix)" >&2
      exit 1
    fi
    cat > netrc <<EOF
    machine api.github.com
    login x-access-token
    password $GITHUB_TOKEN
    EOF
  '';
}
