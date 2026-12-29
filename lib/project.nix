# core-flake.lib.project: a flake made of the parts that a project consists of (README.md).
{
  # core-flake itself, nixpkgs, Kelp and the Dart generator.
  core,
  nixpkgs,
  kelp,
  protoc-gen-dart-adt,
}:
let
  inherit (nixpkgs) lib;
in
{
  # The inputs of the project's flake, `self` among them.
  inputs,
  # Files of parts, or functions as they would stand in one.
  parts,
  # The project's modules for NixOS and for home-manager: `own: { config, ... }: ...`, where `own pkgs`
  # is what the project has for that machine.
  nixos ? null,
  home ? null,
  # Formatters of languages that no part brings: pkgs: { name = { files; run; tools; rules; }; }.
  format ? _: { },
  # {} for GitHub's machines, { runner = "name"; } for one of the project's own, null for no workflow.
  # With { branch = "name"; } it is about another branch than main, and { branches = [ "pattern" ]; }
  # are more of them that are checked.
  ci ? { },
  systems ? [
    "aarch64-darwin"
    "aarch64-linux"
    "x86_64-linux"
  ],
  # What else a flake may say: lib, templates.
  flake ? { },
}:
let
  each = lib.genAttrs systems (
    system:
    import ./system.nix {
      inherit
        core
        nixpkgs
        kelp
        protoc-gen-dart-adt
        inputs
        parts
        format
        system
        workflow
        ;
    }
  );

  workflow =
    if ci == null then
      null
    else
      import ./workflow.nix {
        inherit lib core each;
        own = toString inputs.self.outPath == toString core.outPath;
      } ci;

  output = name: lib.mapAttrs (_: outputs: outputs.${name}) each;

  own =
    pkgs:
    let
      inherit (pkgs.stdenv.hostPlatform) system;
    in
    (each.${system} or (throw "core-flake: this project is not made for ${system}")).packages;
  module = file: {
    default = lib.setDefaultModuleLocation file (import file own);
  };

  made = {
    packages = output "packages";
    checks = output "checks";
    apps = output "apps";
    devShells = output "devShells";
    formatter = output "formatter";
    legacyPackages = output "legacyPackages";
    ci = output "ci";
  }
  // lib.optionalAttrs (nixos != null) { nixosModules = module nixos; }
  // lib.optionalAttrs (home != null) { homeManagerModules = module home; };

  twice = lib.attrNames (builtins.intersectAttrs made flake);
in
if twice != [ ] then
  throw "core-flake: `flake` says ${lib.concatStringsSep ", " twice}, which follows from the parts"
else
  made // flake
