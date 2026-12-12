{ claude-code-proxy, ... }:

final: prev:

{
  claude-code-proxy =
    claude-code-proxy.packages.${prev.stdenv.hostPlatform.system}.default.overrideAttrs
      (old: {
        patches = (old.patches or [ ]) ++ [
          (final.fetchpatch {
            name = "claude-code-proxy-227.patch";
            url = "https://github.com/raine/claude-code-proxy/commit/b14e6bdddaa56b7b5ac7366827ba1e4c0adfaa36.patch";
            hash = "sha256-No2OXSjIXBaj4Bgamq0kCIh2zpeQzuzs+Tt668pOUfQ=";
          })
        ];
      });
}
