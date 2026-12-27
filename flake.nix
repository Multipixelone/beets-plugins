{
  description = "Multipixelone beets plugins";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  # FIXME revert to normal nixos-unstable when https://github.com/NixOS/nixpkgs/pull/445208 is merged
  # inputs.nixpkgs.url = "github:doronbehar/nixpkgs/pkg/beets";
  inputs.flake-utils.url = "github:numtide/flake-utils";
  inputs.beets-src = {
    url = "github:beetbox/beets/v2.14.1";
    flake = false;
  };
  inputs.beets-plexsync = {
    url = "github:arsaboo/beets-plexsync";
    flake = false;
  };
  inputs.beets-stylize = {
    url = "github:kergoth/beets-stylize";
    flake = false;
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
      beets-src,
      beets-plexsync,
      beets-stylize,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        # nixpkgs-style version for inputs that track a branch: `release` is the
        # last upstream tag before the locked commit, or "0" if there is none.
        unstableVersion = release: input:
          let
            date = builtins.substring 0 8 input.lastModifiedDate;
            year = builtins.substring 0 4 date;
            month = builtins.substring 4 2 date;
            day = builtins.substring 6 2 date;
          in
          "${release}-unstable-${year}-${month}-${day}";
        pkgs = nixpkgs.legacyPackages.${system};
        # python definitions & modules
        beets = (pkgs.python3Packages.beets.override {
          extraNativeBuildInputs = [
            pkgs.python3Packages.pytest-factoryboy
            pkgs.python3Packages.factory-boy
          ];
        }).overrideAttrs (prev: {
          src = beets-src;
          # Keep in sync with the tag in inputs.beets-src.url.
          version = "2.14.1";
          dontCheckRuntimeDeps = true;
          nativeBuildInputs = prev.nativeBuildInputs ++ [ pkgs.python3Packages.hatchling ];
          # Keep upstream checks enabled, but align nixpkgs' static plugin
          # expectation with beets-src HEAD adding the `tidal` plugin.
          preCheck = builtins.replaceStrings
            [ "echo \"thumbnails\";echo \"titlecase\"" ]
            [ "echo \"thumbnails\";echo \"tidal\";echo \"titlecase\"" ]
            prev.preCheck;
        });
        pythonPackages = pkgs.python3Packages;

        # packages
        # tcp = pkgs.callPackage ./plugins/tcp.nix { inherit beets pythonPackages; };
        stylize = pkgs.callPackage ./plugins/stylize.nix {
          inherit beets-stylize beets pythonPackages;
          version = unstableVersion "1.2.1" beets-stylize;
        };
        savedformats = pkgs.callPackage ./plugins/savedformats.nix { inherit beets pythonPackages; };
        xtractor-gaia = pkgs.callPackage ./plugins/xtractor/gaia.nix { };
        xtractor-essentia = pkgs.callPackage ./plugins/xtractor/essentia { gaia = xtractor-gaia; };
        xtractor-models = pkgs.callPackage ./plugins/xtractor/models.nix {
          # The SVM histories are CC BY-NC-SA; allow only this named fetch.
          fetchzip = (import nixpkgs {
            inherit system;
            config.allowUnfreePredicate = pkg: pkg.name == "essentia-svm-models-2.1_beta5";
          }).fetchzip;
        };
        xtractor = pkgs.callPackage ./plugins/xtractor.nix {
          inherit beets pythonPackages;
          extractor = xtractor-essentia;
          models = xtractor-models;
        };
        yearfixer = pkgs.callPackage ./plugins/yearfixer.nix { inherit beets pythonPackages; };
        autofix = pkgs.callPackage ./plugins/autofix.nix { inherit beets pythonPackages; };
        userrating = pkgs.callPackage ./plugins/userrating { inherit beets pythonPackages; };
        plexsync = pkgs.callPackage ./plugins/plexsync {
          inherit beets-plexsync beets pythonPackages;
          version = unstableVersion "0" beets-plexsync;
        };
        harmony = pkgs.callPackage ./plugins/harmony { inherit beets pythonPackages; };
        embed-models = pkgs.callPackage ./plugins/embed/models.nix { };
        embed-worker = pkgs.callPackage ./plugins/embed/runtime.nix { models = embed-models; };
        beets-embed-worker-rocm = pkgs.callPackage ./plugins/embed/runtime.nix {
          models = embed-models;
          rocmSupport = true;
        };
        beets-embed-style-benchmark = pkgs.callPackage ./plugins/embed/runtime.nix {
          models = embed-models;
          rocmSupport = true;
          benchmark = true;
        };
        beets-album-graph = pkgs.callPackage ./plugins/embed/viewer {
          worker = if system == "x86_64-linux" then embed-worker else null;
        };
        embed = pkgs.callPackage ./plugins/embed {
          inherit beets pythonPackages;
          worker = embed-worker;
          viewer = beets-album-graph;
        };
        mix = pkgs.callPackage ./plugins/mix {
          inherit beets pythonPackages embed;
          worker = embed-worker;
        };

        # beets & plugins
        beets-plugins = (beets.override {
          # FIXME use mapattrs to make this cleaner
          pluginOverrides = {
            # tcp = {
            #   enable = true;
            #   propagatedBuildInputs = [ tcp ];
            # };
            stylize = {
              enable = true;
              propagatedBuildInputs = [ stylize ];
            };
            savedformats = {
              enable = true;
              propagatedBuildInputs = [ savedformats ];
            };
            xtractor = {
              enable = true;
              propagatedBuildInputs = [ xtractor ];
            };
            yearfixer = {
              enable = true;
              propagatedBuildInputs = [ yearfixer ];
            };
            autofix = {
              enable = true;
              propagatedBuildInputs = [ autofix ];
            };
            plexsync = {
              enable = true;
              propagatedBuildInputs = [ plexsync ];
            };
            harmony = {
              enable = true;
              propagatedBuildInputs = [ harmony ];
            };
            embed = {
              enable = system == "x86_64-linux";
              propagatedBuildInputs = pkgs.lib.optionals (system == "x86_64-linux") [ embed ];
            };
            mix = {
              enable = system == "x86_64-linux";
              propagatedBuildInputs = pkgs.lib.optionals (system == "x86_64-linux") [ mix ];
            };
            # filetote = {
            #   enable = true;
            #   propagatedBuildInputs = [
            #     (pkgs.python3.pkgs.beets-filetote.overrideAttrs (prev: {
            #       meta = prev.meta // {
            #         broken = false;
            #       };
            #       pytestCheckHook = false;
            #       version = pins.beets-filetote.revision;
            #       src = pins.beets-filetote;
            #     }))
            #   ];
            # };
            alternatives = {
              enable = true;
              propagatedBuildInputs = [
                pkgs.python3.pkgs.beets-alternatives
              ];
            };
          };
        }).overrideAttrs (prev: {
          makeWrapperArgs = prev.makeWrapperArgs ++ [
            # gst-plugin-scanner inherits this environment; gst-python imports gi.
            "--prefix"
            "PYTHONPATH"
            ":"
            "${pythonPackages.pygobject3}/${pythonPackages.python.sitePackages}"
          ];
        });

        # devEnv
        env = pkgs.mkShell {
          venvDir = "./.venv";
          buildInputs = [
            beets-plugins
            pythonPackages.python
            pythonPackages.venvShellHook
            pkgs.autoPatchelfHook
          ];
          name = "beetsplug";
          DIRENV_LOG_FORMAT = "";
        };
      in
      {
        packages = {
          # tcp = tcp;
          stylize = stylize;
          savedformats = savedformats;
          xtractor = xtractor;
          inherit xtractor-essentia xtractor-models;
          yearfixer = yearfixer;
          autofix = autofix;
          userrating = userrating;
          plexsync = plexsync;
          harmony = harmony;
          inherit embed-models;
          inherit beets-album-graph;

          default = beets-plugins;
        } // pkgs.lib.optionalAttrs (system == "x86_64-linux") {
          inherit embed mix embed-worker beets-embed-worker-rocm beets-embed-style-benchmark;
        };
        checks = pkgs.lib.optionalAttrs (system == "x86_64-linux") {
          inherit mix;
          mix-installed =
            let
              smokePython = pythonPackages.python.withPackages (_: [ beets mix ]);
            in
            pkgs.runCommand "beets-mix-installed-smoke" { } ''
              export HOME="$TMPDIR/home" XDG_CONFIG_HOME="$TMPDIR/xdg-config"
              export XDG_CACHE_HOME="$TMPDIR/xdg-cache" XDG_DATA_HOME="$TMPDIR/xdg-data"
              export BEETSDIR="$XDG_CONFIG_HOME/beets"
              export PYTHONDONTWRITEBYTECODE=1 PYTHONNOUSERSITE=1
              export HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 HF_DATASETS_OFFLINE=1
              export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
              mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$BEETSDIR"
              unset PYTHONPATH PYTHONHOME
              ${smokePython}/bin/python ${./plugins/mix/tests/installed_smoke.py} \
                --mix-out ${mix} \
                --embed-out ${embed} \
                --beet ${beets-plugins}/bin/beet \
                --worker ${embed-worker}/bin/beets-embed-worker
              touch "$out"
            '';
        };
        devShells.default = env;
      }
    );
}
