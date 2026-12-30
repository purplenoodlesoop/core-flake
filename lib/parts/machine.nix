# machine { nodes; testScript; }: a test on virtual machines, as nixpkgs' runNixOSTest takes it. It is
# there on Linux, and has a job of CI to itself, or shares the one that `job` names with others.
{ lib, pkgs, ... }:
{
  job ? null,
  ...
}@settings:
name:
let
  value = pkgs.testers.runNixOSTest ({ inherit name; } // removeAttrs settings [ "job" ]);
in
{
  inherit value;
  checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux { ${name} = value; };
  jobs = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
    ${if job == null then name else job} = [ name ];
  };
  machines = lib.optional pkgs.stdenv.hostPlatform.isLinux name;
}
