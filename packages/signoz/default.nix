{
  lib,
  buildGoModule,
  fetchFromGitHub,
  fetchPnpmDeps,
  makeBinaryWrapper,
  nodejs_22,
  nix-update-script,
  pnpm_10,
  pnpmConfigHook,
  stdenvNoCC,
}:

let
  pname = "signoz";
  version = "0.157.2";

  src = fetchFromGitHub {
    owner = "SigNoz";
    repo = "signoz";
    tag = "v${version}";
    hash = "sha256-++7h+4JEXNgKFaTEH2i+gFwHlDYYksEaSe6PEo/0MIc=";
  };

  signoz-frontend = import ./frontend.nix {
    inherit
      lib
      fetchPnpmDeps
      nodejs_22
      pnpm_10
      pnpmConfigHook
      stdenvNoCC
      src
      version
      ;
  };
in
buildGoModule (finalAttrs: {
  inherit pname version src;

  nativeBuildInputs = [ makeBinaryWrapper ];

  subPackages = [
    "cmd/community"
    "scripts/clickhouse/histogramquantile"
  ];

  tags = [ "timetzdata" ];

  modBuildPhase = ''
    runHook preBuild

    if [ -d vendor ]; then
      echo "vendor folder exists, please set 'vendorHash = null;' in your expression"
      exit 10
    fi
    export GIT_SSL_CAINFO=$NIX_SSL_CERT_FILE
    go mod tidy
    go mod vendor
    mkdir -p vendor

    runHook postBuild
  '';

  ldflags = [
    "-s"
    "-w"
    "-X github.com/SigNoz/signoz/pkg/version.version=v${finalAttrs.version}"
    "-X github.com/SigNoz/signoz/pkg/version.variant=community"
    "-X github.com/SigNoz/signoz/pkg/version.hash=d488844"
    "-X github.com/SigNoz/signoz/pkg/version.time=2026-12-23T11:43:27Z"
    "-X github.com/SigNoz/signoz/pkg/version.branch=v${finalAttrs.version}"
  ];

  vendorHash = "sha256-0oBDYO2+cy2zsZgy7cjq/KwdoeYzqpjHqWUiOqvPt2s=";

  postInstall =
    let
      share = "$out/share/signoz";
    in
    ''
      install -m 0755 -D $out/bin/histogramquantile $out/libexec/signoz/histogramQuantile
      rm $out/bin/histogramquantile
      mv $out/bin/community $out/bin/signoz

      mkdir -p ${share}
      cp -r ${signoz-frontend} ${share}/web
      cp -r ${finalAttrs.src}/templates ${share}/templates

      wrapProgram $out/bin/signoz \
        --set-default SIGNOZ_WEB_DIRECTORY "${share}/web" \
        --set-default SIGNOZ_EMAILING_TEMPLATES_DIRECTORY "${share}/templates/email" \
        --set-default SIGNOZ_ALERTMANAGER_SIGNOZ_TEMPLATES "${share}/templates/alertmanager/*.gotmpl"
    '';

  passthru = {
    frontend = signoz-frontend;
    updateScript = nix-update-script {
      extraArgs = [
        "--subpackage"
        "frontend"
      ];
    };
  };

  meta = {
    description = "OpenTelemetry-native observability platform";
    homepage = "https://signoz.io/";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ yzx9 ];
    mainProgram = "signoz";
    platforms = lib.platforms.linux;
  };
})
