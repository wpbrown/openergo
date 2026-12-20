{
  description = "openergo workspace";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    crane.url = "github:ipetkov/crane";
    fenix.url = "github:nix-community/fenix";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      self,
      nixpkgs,
      crane,
      fenix,
      flake-utils,
      ...
    }:
    {
      nixosModules.openergo =
        { pkgs, lib, ... }:
        {
          imports = [ ./nix/module.nix ];
          services.openergo.package =
            lib.mkDefault
              self.packages.${pkgs.stdenv.hostPlatform.system}.openergo-server;
          services.openergo.client.package =
            lib.mkDefault
              self.packages.${pkgs.stdenv.hostPlatform.system}.openergo-client;
          services.openergo.cli.package =
            lib.mkDefault
              self.packages.${pkgs.stdenv.hostPlatform.system}.openergo-cli;
        };
      nixosModules.default = self.nixosModules.openergo;
    }
    // flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" ] (
      system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        inherit (pkgs) lib;

        fenixPkgs = fenix.packages.${system};
        rustToolchain = fenixPkgs.stable.defaultToolchain;
        nightlyFmtToolchain = fenixPkgs.latest.withComponents [
          "cargo"
          "rustfmt"
        ];
        cargo-nightly = pkgs.writeShellScriptBin "cargo-nightly" ''
          export PATH="${nightlyFmtToolchain}/bin:$PATH"
          exec "${nightlyFmtToolchain}/bin/cargo" "$@"
        '';
        craneLib = (crane.mkLib pkgs).overrideToolchain rustToolchain;
        src = lib.cleanSourceWith {
          src = ./.;
          filter = path: type: (craneLib.filterCargoSources path type) || (lib.hasInfix "/assets/" path);
          name = "source";
        };
        fetchedCargoVendor = pkgs.rustPlatform.fetchCargoVendor {
          inherit src;
          hash = "sha256-aJG8qFsNRZfg4cmPLM9zCXXDsT3RkRcdu52hmuVxF0U=";
        };
        cargoVendorDir = "${fetchedCargoVendor}/source-registry-0";

        commonArgs = {
          inherit src cargoVendorDir;
          strictDeps = true;

          nativeBuildInputs = [
            pkgs.pkg-config
            # for udev
            pkgs.autoPatchelfHook
          ];

          buildInputs = [
            pkgs.alsa-lib
            pkgs.udev
            pkgs.stdenv.cc.cc.lib
          ];
        };

        cargoArtifacts = craneLib.buildDepsOnly commonArgs;

        individualCrateArgs = commonArgs // {
          inherit cargoArtifacts;
          inherit (craneLib.crateNameFromCargoToml { inherit src; }) version;
          doCheck = false;
        };

        fileSetForCrate =
          crate:
          lib.fileset.unions [
            ./.cargo
            ./Cargo.toml
            ./Cargo.lock
            (craneLib.fileset.commonCargoSources ./crates/shared)
            (craneLib.fileset.commonCargoSources crate)
          ];

        srcForFileSet =
          fileset:
          lib.fileset.toSource {
            root = ./.;
            inherit fileset;
          };

        openergo-server = craneLib.buildPackage (
          individualCrateArgs
          // {
            pname = "openergo-server";
            cargoExtraArgs = "-p openergo-server";
            src = srcForFileSet (fileSetForCrate ./crates/server);
            meta = with lib; {
              description = "Openergo server";
              license = licenses.gpl3Only;
              platforms = platforms.linux;
            };
          }
        );

        openergo-client = craneLib.buildPackage (
          individualCrateArgs
          // {
            pname = "openergo-client";
            cargoExtraArgs = "-p openergo-client";
            src = srcForFileSet (lib.fileset.union (fileSetForCrate ./crates/client) ./crates/client/assets);
            meta = with lib; {
              description = "Openergo client";
              license = licenses.gpl3Only;
              platforms = platforms.linux;
            };
          }
        );

        openergo-cli = craneLib.buildPackage (
          individualCrateArgs
          // {
            pname = "openergo-cli";
            cargoExtraArgs = "-p openergo-cli";
            src = srcForFileSet (fileSetForCrate ./crates/cli);
            meta = with lib; {
              description = "Openergo CLI";
              license = licenses.gpl3Only;
              platforms = platforms.linux;
              mainProgram = "openergo";
            };
          }
        );
      in
      {
        checks = {
          inherit openergo-server openergo-client openergo-cli;

          config-nix = craneLib.mkCargoDerivation (
            commonArgs
            // {
              inherit cargoArtifacts;
              pnameSuffix = "-config-nix";
              doInstallCargoArtifacts = false;
              src = srcForFileSet (lib.fileset.union (lib.fileset.fromSource src) ./nix/config.generated.nix);
              buildPhaseCargoCommand = "cargoWithProfile run --locked -p xtask -- generate-config-nix --check";
            }
          );

          nixos-module = craneLib.cargoNextest (
            commonArgs
            // {
              inherit cargoArtifacts;
              pname = "openergo-nixos-module";
              doInstallCargoArtifacts = false;
              cargoExtraArgs = "--locked -p xtask";
              cargoNextestExtraArgs = "--no-tests fail -- --ignored --exact config_schema::nix::tests::nixos_module_config_files";
              OPENERGO_CONFIG_CASES = builtins.toJSON (
                import ./nix/module-test.nix {
                  inherit pkgs;
                  inherit (nixpkgs.lib) nixosSystem;
                  module = self.nixosModules.default;
                }
              );
            }
          );

          workspace-nextest = craneLib.cargoNextest (
            commonArgs
            // {
              inherit cargoArtifacts;
              doInstallCargoArtifacts = false;
              cargoExtraArgs = "--locked --workspace";
            }
          );

          workspace-clippy = craneLib.cargoClippy (
            commonArgs
            // {
              inherit cargoArtifacts;
              cargoClippyExtraArgs = "--all-targets -- --deny warnings";
            }
          );

          workspace-fmt = craneLib.cargoFmt {
            inherit src;
          };
        };

        packages = {
          inherit openergo-server openergo-client openergo-cli;
          default = openergo-cli;
        };

        apps.openergo-server = flake-utils.lib.mkApp {
          drv = openergo-server;
        };

        apps.openergo-client = flake-utils.lib.mkApp {
          drv = openergo-client;
        };

        apps.openergo = flake-utils.lib.mkApp {
          drv = openergo-cli;
          name = "openergo";
        };
        apps.default = self.apps.${system}.openergo;

        devShells.default = craneLib.devShell {
          checks = self.checks.${system};

          packages = [
            cargo-nightly
            pkgs.pkg-config
            pkgs.turso
          ];

          LD_LIBRARY_PATH = lib.makeLibraryPath [
            pkgs.alsa-lib
            pkgs.udev
          ];

          # for rust-analyzer
          RUST_SRC_PATH = "${fenixPkgs.stable.rust-src}/lib/rustlib/src/rust/library";
        };
      }
    );
}
