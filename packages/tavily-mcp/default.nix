{
  lib,
  buildNpmPackage,
  fetchurl,
  nix-update-script,
}:

buildNpmPackage (finalAttrs: {
  pname = "tavily-mcp";
  version = "0.2.22";

  src = fetchurl {
    url = "https://registry.npmjs.org/tavily-mcp/-/tavily-mcp-${finalAttrs.version}.tgz";
    hash = "sha256-rBqv/qITHYfVHFIpGV1i1hwIH3vHYgJMAK8Pr0i46s8=";
  };

  # The published tarball ships prebuilt JS without a lockfile. Keep its
  # manifest in sync with our lock until upstream drops the vulnerable SDK pin.
  postPatch = ''
    substituteInPlace package.json \
      --replace-fail '"@modelcontextprotocol/sdk": "1.26.0"' '"@modelcontextprotocol/sdk": "1.32.2"'
    cp ${./package-lock.json} package-lock.json
  '';

  npmDepsHash = "sha256-kr/Z7OaQabQX5fvSlWdT7S7iQmj6cA9mZjdCMvqVZz0=";

  dontNpmBuild = true;
  npmPackFlags = [ "--ignore-scripts" ];

  # `nix-update --generate-lockfile` regenerates the vendored package-lock.json
  # (the npm tarball ships none) and refreshes npmDepsHash in one shot.
  passthru.updateScript = nix-update-script {
    extraArgs = [ "--generate-lockfile" ];
  };

  meta = {
    description = "MCP server for advanced web search using Tavily";
    homepage = "https://github.com/tavily-ai/tavily-mcp";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ yzx9 ];
    mainProgram = "tavily-mcp";
    platforms = lib.platforms.all;
  };
})
