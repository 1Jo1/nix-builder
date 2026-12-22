# Prebuilt unpoller from the GitHub Release pinned in ./release.json — this
# fork's own `unpoller-vX.Y.Z` release: upstream unpoller/unpoller plus the
# wan3 patches in ../../patches/unpoller, built static (CGO_ENABLED=0) by
# .github/workflows/build-unpoller.yml.
#
# Pinned: CI rebuilds only the version ./release.json already names, so the
# version moves only through a build-unpoller.yml dispatch with `tag`. After
# changing the patches, dispatch with `force` (the release for the same
# version is already complete). Re-pin by hand with
# `bun scripts/nix-pin-release.ts unpoller-vX.Y.Z`.
# flake.nix exposes this package only once ./release.json exists.
#
# ../fetch-release-asset.nix fetches the assets by id; only a private repo needs
# GITHUB_TOKEN (see there for where Nix reads the token from).
{
  lib,
  stdenvNoCC,
  fetchurl,
}:
let
  release = lib.importJSON ./release.json;
  fetchAsset = import ../fetch-release-asset.nix {
    inherit fetchurl release;
    pname = "unpoller-bin";
  };
in
stdenvNoCC.mkDerivation {
  pname = "unpoller-bin";
  inherit (release) version;

  src = fetchAsset "unpoller-linux-x64";
  license = fetchAsset "LICENSE";

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontPatchELF = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 "$src" "$out/bin/unpoller"
    install -Dm644 "$license" "$out/share/doc/unpoller/LICENSE"

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    # Captured rather than piped into grep, so a crash of the binary fails
    # the build with its own exit status (see omp-bin's install check).
    version="$("$out/bin/unpoller" --version)"
    # The pinned asset must be the pinned version: hashes copied from another
    # tag than `version` would otherwise install silently.
    grep -qF -- "${release.version}" <<<"$version"
    # The wan3 patches are the reason this build exists: the patched unifi
    # struct tag must be compiled in.
    grep -aqF 'json:"wan3"' "$out/bin/unpoller"
    runHook postInstallCheck
  '';

  meta = {
    description = "Prometheus/InfluxDB exporter for UniFi controllers, with wan3 export (prebuilt release binary)";
    homepage = "https://github.com/unpoller/unpoller";
    changelog = "https://github.com/${release.repo}/releases/tag/unpoller-v${release.version}";
    license = lib.licenses.mit;
    mainProgram = "unpoller";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
