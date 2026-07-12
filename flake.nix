{
  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable-small/nixexprs.tar.xz";
    flake-compat.url = "https://flakehub.com/f/edolstra/flake-compat/1.tar.gz";
  };

  outputs =
    {
      self,
      nixpkgs,
      ...
    }:
    let
      inherit (nixpkgs) lib;

      makePkgs = system: import nixpkgs { inherit system; };
      forAllSystems = lib.genAttrs lib.systems.flakeExposed;

      configBase = ./configurations;
      makeSystem =
        name: module:
        self.lib.nixbsdSystem {
          modules = [
            module
            { networking.hostName = "nixbsd-${name}"; }
          ];
        };

      makeImage =
        buildPlatform: conf:
        let
          extended = conf.extendModules {
            modules = [
              {
                config.nixpkgs.buildPlatform = buildPlatform;
              }
            ];
          };
        in
        extended.config.system.build
        // {
          # appease `nix flake show`
          type = "derivation";
          name = "system-build";

          closureInfo = extended.pkgs.closureInfo {
            rootPaths = [ extended.config.system.build.toplevel.drvPath ];
          };
          vmClosureInfo = extended.pkgs.closureInfo {
            rootPaths = [ extended.config.system.build.vm.drvPath ];
          };
          system = extended.config.system.build.toplevel;
          inherit (extended) pkgs config;
        };
    in
    {
      lib.nixbsdSystem =
        args:
        import ./lib/eval-config.nix (
          args
          // {
            inherit (nixpkgs) lib;
            nixpkgsPath = nixpkgs.outPath;
          }
          // lib.optionalAttrs (!args ? system) { system = null; }
        );

      nixosConfigurations = lib.mapAttrs (name: _: makeSystem name (configBase + "/${name}")) (
        builtins.readDir configBase
      );

      packages = forAllSystems (
        system:
        lib.mapAttrs (name: makeImage system) self.nixosConfigurations
        // {
          tools = nixpkgs.legacyPackages.${system}.callPackages ./modules/installer/tools/package.nix { };
        }
      );

      formatter = forAllSystems (system: (makePkgs system).nixfmt-tree);

      checks.x86_64-linux = {
        treefmt = self.formatter.x86_64-linux.check self;
      }
      //
        # use toplevel to avoid building the vm images
        lib.mapAttrs' (name: attrs: lib.nameValuePair "${name}-toplevel" attrs.toplevel) (
          lib.filterAttrs (
            name: attrs:
            attrs ? toplevel
            && !(builtins.elem name
              # broken configurations
              [
                "freebsd-jails"
                "graphical"
                "openbsd-base"
                "openbsd-nginx"
              ]
            )
          ) self.packages.x86_64-linux
        )
      // {
        # build the netboot vm, it doesn't use an image,
        # also ensures that the vm deps of the other configurations build
        freebsd-netboot-vm = self.packages.x86_64-linux.freebsd-netboot.vm;
      };

      hydraJobs = lib.mapAttrs (
        name: attrs:
        {
        }
        // lib.optionalAttrs (attrs ? vm && attrs.vm != null) {
          inherit (attrs) vm;
        }
        // lib.optionalAttrs (attrs ? systemImage && attrs.systemImage != null) {
          inherit (attrs) systemImage;
        }
      ) self.packages.x86_64-linux;
    };
}
