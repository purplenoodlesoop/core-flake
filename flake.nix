{
  description = "A flake made of the parts that a project consists of.";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    # These two keep their own nixpkgs: the binary cache of Kelp goes on working, and the patch of the
    # generator is tested with its own pins.
    kelp.url = "github:purplenoodlesoop/kelp";
    protoc-gen-dart-adt.url = "github:purplenoodlesoop/protoc-gen-dart-adt";
  };

  outputs =
    {
      self,
      nixpkgs,
      kelp,
      protoc-gen-dart-adt,
    }@inputs:
    let
      project = import ./lib/project.nix {
        core = self;
        inherit nixpkgs kelp protoc-gen-dart-adt;
      };
    in
    project {
      inherit inputs;
      parts = [
        ./nix/checks.nix
        ./nix/numbered.nix
      ];
      ci.branch = "master";
      flake = {
        lib = {
          inherit project;
          # What there was before `project`, for the projects that are not converted yet. It goes, with
          # the modules, when the last one is.
          evalFlake = import ./lib/evalFlake.nix { inherit nixpkgs; };
        };
        nixosModules = {
          tasks = ./lib/modules/tasks.nix;
          compose = ./lib/modules/compose.nix;
          ci = ./lib/modules/ci.nix;
        };
        overlays.fvm = import ./packages/fvm/overlay.nix;
        templates.default = {
          description = "A project with one program in Kelp";
          path = ./template;
        };
      };
    };
}
