{
  description = "tsuji (辻, crossroads): a macOS http/https handler (systems.bounded.tsuji) that routes each link to the right browser";

  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";
  inputs.crane.url = "github:ipetkov/crane";

  outputs = { self, nixpkgs, crane }:
    let
      lib = nixpkgs.lib;
      # aarch64 only: nixpkgs-unstable dropped x86_64-darwin at 26.11 (Apple silicon only).
      darwin = [ "aarch64-darwin" ];
      # The route is a POSIX sh script and the Rust handler's non-macOS stub compiles, so tests and lint run on the Linux CI runners too.
      systems = darwin ++ [ "x86_64-linux" "aarch64-linux" ];
      forAll = ss: f: lib.genAttrs ss (system: f nixpkgs.legacyPackages.${system});
      src = lib.fileset.toSource { root = ./.; fileset = lib.fileset.unions [ ./app ./tests ]; };
      craneFor = pkgs: crane.mkLib pkgs;
      # Only what cargo reads, so editing the route or the docs does not rebuild the binary.
      rustSrc = craneLib: craneLib.cleanCargoSource ./.;
      commonArgs = craneLib: {
        pname = "tsuji";
        version = "0.1.0";
        src = rustSrc craneLib;
        strictDeps = true;
      };
    in
    {
      # The app bundle, unsigned past the linker's ad hoc signature: $out/Applications/Tsuji.app.
      # app/build-app.sh copies it out of the store and signs it (ad hoc by default).
      packages = forAll darwin (pkgs:
        let
          craneLib = craneFor pkgs;
          args = commonArgs craneLib;
          cargoArtifacts = craneLib.buildDepsOnly args;
        in
        rec {
          tsuji = craneLib.buildPackage (args // {
            inherit cargoArtifacts;
            doCheck = false; # `checks.cargo-test` runs them
            postInstall = ''
              app=$out/Applications/Tsuji.app
              mkdir -p $app/Contents/MacOS $app/Contents/Resources
              mv $out/bin/tsuji $app/Contents/MacOS/tsuji
              cp ${src}/app/Info.plist $app/Contents/Info.plist
              cp ${src}/app/route.sh ${src}/app/app-reuse.ts $app/Contents/Resources/
              chmod +x $app/Contents/Resources/route.sh
              ln -s $app/Contents/MacOS/tsuji $out/bin/tsuji
            '';
            meta.mainProgram = "tsuji";
            meta.license = lib.licenses.mit;
            meta.platforms = lib.platforms.darwin;
          });
          default = tsuji;
        });

      checks = forAll systems (pkgs:
        let
          craneLib = craneFor pkgs;
          args = commonArgs craneLib;
          cargoArtifacts = craneLib.buildDepsOnly args;
        in
        {
          route-table = pkgs.runCommand "tsuji-route-table" { nativeBuildInputs = [ pkgs.coreutils ]; } ''
            sh ${src}/tests/route-table.sh ${src}/app/route.sh
            touch $out
          '';
          shellcheck = pkgs.runCommand "tsuji-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
            shellcheck -s sh ${src}/app/route.sh ${src}/tests/route-table.sh ${src}/app/build-app.sh
            touch $out
          '';
          cargo-test = craneLib.cargoTest (args // { inherit cargoArtifacts; });
          clippy = craneLib.cargoClippy (args // {
            inherit cargoArtifacts;
            cargoClippyExtraArgs = "--all-targets -- --deny warnings";
          });
        }
        // lib.optionalAttrs (lib.elem pkgs.stdenv.hostPlatform.system darwin) {
          package = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
        });

      devShells = forAll systems (pkgs: {
        default = pkgs.mkShell {
          packages = [ pkgs.shellcheck pkgs.cargo pkgs.rustc pkgs.clippy ] ++ lib.optional pkgs.stdenv.isDarwin pkgs.libiconv;
        };
      });
    };
}
