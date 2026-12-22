# Fetches one asset of a release pinned by scripts/nix-pin-release.ts
# (`nix/<package>/release.json`) from this fork.
#
# The assets are fetched through the REST API by asset id, which works for a
# public repo without a token and for a private one with GITHUB_TOKEN. The
# fixed-output derivation reads that as a fetchurl impure env var. Nix takes it
# from the `impure-env` setting (`impure-env = GITHUB_TOKEN=…`, experimental
# feature configurable-impure-env) or, failing that, from the environment of
# the process running the build — nix-daemon for user builds, root's own
# process for `sudo nixos-rebuild`, your shell for single-user nix. The
# invoking shell's variable is NOT seen through the daemon, which is why the
# setting is the reliable place. nix.conf is world-readable: keep the setting in
# a 0640 file that nix.conf `!include`s. The token only needs `contents: read`
# on the fork. fetchurl prefers a local build, so the machine evaluating the
# system needs it, not remote builders.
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
    if [ -n "''${GITHUB_TOKEN:-}" ]; then
      printf 'machine api.github.com login x-access-token password %s\n' "$GITHUB_TOKEN" > netrc
    else
      echo "${pname}: GITHUB_TOKEN is not set in the build environment; fetching ${name} anonymously (a 404 means ${release.repo} is private)" >&2
      : > netrc
    fi
  '';
}
