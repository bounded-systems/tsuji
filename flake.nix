{
  description = "tsuji (辻, crossroads): a macOS http/https handler (systems.bounded.tsuji) that routes each link to the right Chrome";

  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";
  inputs.crane.url = "github:ipetkov/crane";

  outputs = { self, nixpkgs, crane }:
    let
      lib = nixpkgs.lib;
      # aarch64 only: nixpkgs-unstable dropped x86_64-darwin at 26.11 (Apple silicon only).
      darwin = [ "aarch64-darwin" ];
      # The route is a POSIX sh script and the core is plain Rust, so their tests and lint run on the Linux CI runners too.
      systems = darwin ++ [ "x86_64-linux" "aarch64-linux" ];
      forAll = ss: f: lib.genAttrs ss (system: f nixpkgs.legacyPackages.${system});
      src = lib.fileset.toSource { root = ./.; fileset = lib.fileset.unions [ ./app ./tests ]; };
      # The Rust core (core/): only what cargo reads, so editing the route or the docs does not rebuild it.
      coreFor = pkgs:
        let
          craneLib = crane.mkLib pkgs;
          args = { pname = "tsuji-core"; version = "0.1.0"; src = craneLib.cleanCargoSource ./.; strictDeps = true; };
          cargoArtifacts = craneLib.buildDepsOnly args;
        in
        {
          cli = craneLib.buildPackage (args // {
            inherit cargoArtifacts;
            doCheck = false; # `checks.core-test` runs them
            meta.mainProgram = "tsuji";
            meta.license = lib.licenses.mit;
          });
          test = craneLib.cargoTest (args // { inherit cargoArtifacts; });
          clippy = craneLib.cargoClippy (args // {
            inherit cargoArtifacts;
            cargoClippyExtraArgs = "--all-targets -- --deny warnings";
          });
        };
    in
    {
      # The app bundle, unsigned past the linker's ad hoc signature: $out/Applications/Tsuji.app.
      # app/build-app.sh copies it out of the store and signs it (ad hoc by default).
      # tsuji-core: the router alone, `tsuji route <url>`, on every system.
      packages = lib.recursiveUpdate (forAll systems (pkgs: { tsuji-core = (coreFor pkgs).cli; })) (forAll darwin (pkgs: rec {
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
      }));

      checks = forAll systems (pkgs:
        let core = coreFor pkgs; in
        {
          route-table = pkgs.runCommand "tsuji-route-table" { nativeBuildInputs = [ pkgs.coreutils ]; } ''
            sh ${src}/tests/route-table.sh ${src}/app/route.sh
            touch $out
          '';
          # The same table, run against the Rust core: route.sh and the core must agree on every row.
          core-route-table = pkgs.runCommand "tsuji-core-route-table" { nativeBuildInputs = [ pkgs.coreutils ]; } ''
            sh ${src}/tests/route-table.sh ${lib.getExe core.cli} route
            touch $out
          '';
          core-test = core.test;
          core-clippy = core.clippy;
          shellcheck = pkgs.runCommand "tsuji-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
            shellcheck -s sh ${src}/app/route.sh ${src}/tests/route-table.sh ${src}/app/build-app.sh
            touch $out
          '';
        }
        // lib.optionalAttrs (lib.elem pkgs.stdenv.hostPlatform.system darwin) {
          package = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
        });

      devShells = forAll systems (pkgs: {
        default = pkgs.mkShell {
          packages = [ pkgs.shellcheck pkgs.cargo pkgs.rustc pkgs.clippy ]
            ++ lib.optionals pkgs.stdenv.isDarwin [ pkgs.swift pkgs.libiconv ];
        };
      });
    };
}
