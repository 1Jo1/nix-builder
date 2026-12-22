# Prebuilt OMP from the GitHub Release pinned in ./release.json — this fork's
# own release (built by .github/workflows/build-binary.yml), not upstream's.
# Applies the same NixOS runtime fixups as upstream's from-source build
# (can1357/oh-my-pi's nix/package.nix, which this repo does not carry) —
# interpreter/RPATH, libstdc++ preload, OMP_NATIVE_LIBRARY_PATH wrapper,
# DT_VERDEF repair — but compiles nothing. Re-pin with
# `bun scripts/nix-pin-release.ts`. Only systems whose asset is listed in the
# pin can be built; flake.nix exposes `omp-bin` for exactly those.
#
# ../fetch-release-asset.nix fetches the assets by id; only a private repo needs
# GITHUB_TOKEN (see there for where Nix reads the token from).
{
  addDriverRunpath,
  autoPatchelfHook,
  config,
  cudaPackages_13 ? null,
  fetchurl,
  lib,
  makeBinaryWrapper,
  stdenv,
  # Same semantics and closure cost as upstream's from-source derivation.
  cudaSupport ? config.cudaSupport,
}:
let
  release = lib.importJSON ./release.json;
  asset =
    {
      aarch64-linux = "omp-linux-arm64";
      x86_64-linux = "omp-linux-x64";
    }
    .${stdenv.hostPlatform.system}
      or (throw "No prebuilt OMP release asset for ${stdenv.hostPlatform.system}");
  fetchAsset = import ../fetch-release-asset.nix {
    inherit fetchurl release;
    pname = "omp-bin";
  };
  runtimeNativeLibraries = import ./native-runtime-libraries.nix {
    inherit
      addDriverRunpath
      cudaPackages_13
      cudaSupport
      lib
      stdenv
      ;
  };
in
stdenv.mkDerivation {
  pname = "omp-bin";
  inherit (release) version;

  # Lets flake.nix test `release.assets ? assetName` without forcing src.
  passthru.assetName = asset;

  src = fetchAsset asset;
  license = fetchAsset "LICENSE";
  thirdPartyNotices = fetchAsset "THIRD-PARTY-NOTICES.txt";

  nativeBuildInputs = [
    autoPatchelfHook
    makeBinaryWrapper
  ];
  # libstdc++ / libgcc_s for the DT_NEEDED added in postFixup (autoPatchelf
  # resolves them from here).
  buildInputs = [ stdenv.cc.cc.lib ];

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 "$src" "$out/bin/omp"
    install -Dm644 "$license" "$out/share/doc/omp/LICENSE"
    install -Dm644 "$thirdPartyNotices" "$out/share/doc/omp/THIRD-PARTY-NOTICES.txt"

    # fix-dt-verdef.ts (preInstallCheck) must run after the fixup chain has
    # grown `.dynamic`, at which point $out/bin/omp itself no longer starts
    # (issue #9881). A copy whose interpreter alone is repointed does start
    # (nothing in `.dynamic` moves), and BUN_BE_BUN=1 turns it into a plain
    # Bun runtime, so the prebuilt binary runs the repair script on itself
    # and no separate bun is needed at build time.
    cp "$src" "$TMPDIR/omp-runner"
    chmod u+w,+x "$TMPDIR/omp-runner"
    patchelf --set-interpreter "${stdenv.cc.bintools.dynamicLinker}" "$TMPDIR/omp-runner"

    runHook postInstall
  '';

  # libstdc++ preload + worker library path: identical to upstream's postFixup
  # and for the same reasons (prebuilt addons omp installs at first use dlopen
  # libstdc++.so.6 / libgcc_s.so.1, which nix glibc's default loader path
  # lacks). patchelf must precede wrapProgram, which moves the ELF to
  # $out/bin/.omp-wrapped; the autoPatchelfHook pass follows and sets RPATH.
  postFixup = ''
    patchelf --add-needed libstdc++.so.6 "$out/bin/omp"
    wrapProgram "$out/bin/omp" \
      --set-default OMP_NATIVE_LIBRARY_PATH "${lib.makeLibraryPath runtimeNativeLibraries}"
  '';

  # Last hook after every fixup pass; mirrors upstream's preInstallCheck.
  preInstallCheck = ''
    BUN_BE_BUN=1 "$TMPDIR/omp-runner" ${../../scripts/fix-dt-verdef.ts} "$out/bin/.omp-wrapped"
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    # Capture rather than pipe into grep: piping masks a signal death of omp
    # under `set -o pipefail` (grep -q's exit status wins), which hid the
    # loader SIGSEGV in issue #9881. With a variable, errexit surfaces omp's
    # real exit status and stderr in the build log.
    smokeOutput="$(HOME="$TMPDIR" "$out/bin/omp" --smoke-test)"
    grep -q "smoke-test: ok" <<<"$smokeOutput"
    # The pinned asset must be the pinned version: hashes copied from another
    # tag than `version` would otherwise install silently.
    [ "$(HOME="$TMPDIR" "$out/bin/omp" --version)" = "omp/${release.version}" ]
    # The addons are dlopen'd, so prove the advertised directories actually
    # resolve the libraries rather than merely carrying a plausible string.
    env -u LD_LIBRARY_PATH BUN_BE_BUN=1 "$out/bin/omp" -e \
      'const {dlopen}=require("bun:ffi");const dirs=(process.env.OMP_NATIVE_LIBRARY_PATH||"").split(":").filter(Boolean);const need={"libstdc++.so.6":{__cxa_demangle:{args:["ptr","ptr","ptr","ptr"],returns:"ptr"}},"libgcc_s.so.1":{_Unwind_Backtrace:{args:["ptr","ptr"],returns:"i32"}}};for(const lib of Object.keys(need)){let ok=false;for(const d of dirs){try{dlopen(d+"/"+lib,need[lib]);ok=true;break}catch(e){}}if(!ok){console.error("unresolved: "+lib);process.exit(1)}}'
    # The libstdc++ preload (see postFixup) must survive: without it addons the
    # main process dlopen's directly fail to resolve libstdc++.so.6 on NixOS.
    # wrapProgram moved the real ELF to .omp-wrapped.
    patchelf --print-needed "$out/bin/.omp-wrapped" | grep -q '^libstdc++\.so\.6$'
    runHook postInstallCheck
  '';

  meta = {
    description = "Terminal-based coding agent with multi-model support (prebuilt release binary)";
    homepage = "https://omp.sh";
    changelog = "https://github.com/${release.repo}/releases/tag/omp-v${release.version}";
    license = lib.licenses.mit;
    mainProgram = "omp";
    platforms = [
      "aarch64-linux"
      "x86_64-linux"
    ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
