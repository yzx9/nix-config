_: prev:

let
  version = "0.23.0-Beta";
in
prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
  aerospace =
    if prev.lib.versionOlder prev.aerospace.version version then
      prev.aerospace.overrideAttrs (old: {
        inherit version;

        # The upstream fetchzip URL already follows finalAttrs.version.
        src = old.src.overrideAttrs (_: {
          outputHash = "sha256-4qrUipy0/Macwv6Pz3ByNPpT2m/kpl2kCj+QzeBvA44=";
        });
      })
    else
      prev.aerospace;
}
