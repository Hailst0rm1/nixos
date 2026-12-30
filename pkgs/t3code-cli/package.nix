{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeBinaryWrapper,
}:
# Upstream's prebuilt server bundle (the `t3` CLI plus the web client). nixpkgs'
# t3code builds the desktop app from source and lags: it had no workflows when
# this was written.
stdenv.mkDerivation (finalAttrs: {
  pname = "t3code-cli";
  version = "0.1.18";

  src = fetchurl {
    url = "https://github.com/pingdotgg/t3code/releases/download/v${finalAttrs.version}/t3-${finalAttrs.version}-linux-x64.tar.gz";
    hash = "sha256-8OEXyh/ZMZphYdtDL5nbf1HvJtWeHv213TAB6rl/dbI=";
  };

  nativeBuildInputs = [autoPatchelfHook makeBinaryWrapper];
  buildInputs = [stdenv.cc.cc.lib];

  # `t3` is a single-file Node binary with its app appended; stripping it drops the app.
  dontStrip = true;
  # Only the GPU build of the voice-transcription addon wants Vulkan; it falls back to CPU.
  autoPatchelfIgnoreMissingDeps = ["libvulkan.so.1"];

  installPhase = ''
    runHook preInstall
    # musl builds of the optional native modules can never load on glibc.
    find . -path '*musl*' -prune -exec rm -rf {} +
    mkdir -p $out/lib/t3code $out/bin
    cp -r . $out/lib/t3code
    # The server looks for this sidecar here before its bundled locations.
    makeWrapper $out/lib/t3code/t3 $out/bin/t3 \
      --set-default T3CODE_RESOURCE_MONITOR_PATH $out/lib/t3code/resource-monitor/linux-x64/t3-resource-monitor
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    HOME=$TMPDIR $out/bin/t3 --version | grep -F ${finalAttrs.version}
  '';

  meta = {
    description = "T3 Code server and CLI: a web control plane for coding agents";
    homepage = "https://github.com/pingdotgg/t3code";
    license = lib.licenses.mit;
    sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    platforms = ["x86_64-linux"];
    mainProgram = "t3";
  };
})
