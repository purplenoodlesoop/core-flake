# machine { nodes; testScript; }: a test on virtual machines, as nixpkgs' runNixOSTest takes it. It is
# there on Linux, and has a job of CI to itself.
{ lib, pkgs, ... }:
test: name:
let
  value = pkgs.testers.runNixOSTest ({ inherit name; } // test);
in
{
  inherit value;
  checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux { ${name} = value; };
  jobs = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux { ${name} = [ name ]; };
}
