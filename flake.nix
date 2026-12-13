{
  description = "tsuji (辻, crossroads): a macOS http/https handler (systems.bounded.tsuji) that routes each link to the right Chrome";

  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";

  outputs = { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      # aarch64 only: nixpkgs-unstable dropped x86_64-darwin at 26.11 (Apple silicon only).
      darwin = [ "aarch64-darwin" ];
      # The route is a POSIX sh script, so its tests and lint run on the Linux CI runners too.
      systems = darwin ++ [ "x86_64-linux" "aarch64-linux" ];
      forAll = ss: f: lib.genAttrs ss (system: f nixpkgs.legacyPackages.${system});
      src = lib.fileset.toSource { root = ./.; fileset = lib.fileset.unions [ ./app ./tests ]; };
    in
    {
      # The app bundle, unsigned past the linker's ad hoc signature: $out/Applications/Tsuji.app.
      # app/build-app.sh copies it out of the store and signs it (ad hoc by default).
      packages = forAll darwin (pkgs: rec {
        tsuji = pkgs.swiftPackages.stdenv.mkDerivation {
          pname = "tsuji";
          version = "0.1.0";
          inherit src;
          nativeBuildInputs = [ pkgs.swift ];
          buildPhase = ''
            runHook preBuild
            swiftc -O -o tsuji app/tsuji.swift
            runHook postBuild
          '';
          installPhase = ''
            runHook preInstall
            app=$out/Applications/Tsuji.app
            mkdir -p $app/Contents/MacOS $app/Contents/Resources $out/bin
            cp tsuji $app/Contents/MacOS/tsuji
            cp app/Info.plist $app/Contents/Info.plist
            cp app/route.sh app/app-reuse.ts $app/Contents/Resources/
            chmod +x $app/Contents/Resources/route.sh
            ln -s $app/Contents/MacOS/tsuji $out/bin/tsuji
            runHook postInstall
          '';
          meta.mainProgram = "tsuji";
          meta.license = lib.licenses.mit;
          meta.platforms = lib.platforms.darwin;
        };
        default = tsuji;
      });

      checks = forAll systems (pkgs:
        {
          route-table = pkgs.runCommand "tsuji-route-table" { nativeBuildInputs = [ pkgs.coreutils ]; } ''
            sh ${src}/tests/route-table.sh ${src}/app/route.sh
            touch $out
          '';
          shellcheck = pkgs.runCommand "tsuji-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
            shellcheck -s sh ${src}/app/route.sh ${src}/tests/route-table.sh ${src}/app/build-app.sh
            touch $out
          '';
        }
        // lib.optionalAttrs (lib.elem pkgs.stdenv.hostPlatform.system darwin) {
          package = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
        });

      devShells = forAll systems (pkgs: {
        default = pkgs.mkShell { packages = [ pkgs.shellcheck ] ++ lib.optional pkgs.stdenv.isDarwin pkgs.swift; };
      });
    };
}
