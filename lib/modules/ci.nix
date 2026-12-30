# The checks in parts, which jobs of CI run side by side. The task `ci` runs one and keeps what it
# built, so that the next run builds only what has changed. .github/workflows/check.yml calls it.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    attrNames
    concatLists
    attrValues
    mkOption
    subtractLists
    types
    ;
  cfg = config.ci;
  checks = config.flake.output.checks or { };
  named = concatLists (attrValues cfg.parts);
  parts = cfg.parts // {
    rest = subtractLists named (attrNames checks);
  };
in
{
  imports = [
    ./flake.nix
    ./tasks.nix
  ];

  options.ci.parts = mkOption {
    type = types.attrsOf (types.listOf types.str);
    default = { };
    example = {
      machines = [ "server-vm" ];
    };
    description = "Checks by the job that runs them. Those in none of the parts are the part `rest`.";
  };

  config = {
    flake.output.ci = lib.mapAttrs (
      part: names: pkgs.linkFarm "ci-${part}" (lib.genAttrs names (name: checks.${name}))
    ) parts;

    tasks.ci = {
      description = "Run a part of the checks: ci <part> <directory that keeps what was built> [all parts, as JSON]";
      body = ''
        export PATH=${
          lib.makeBinPath [
            pkgs.coreutils
            pkgs.curl
            pkgs.findutils
            pkgs.gnugrep
            pkgs.jq
            pkgs.zstd
          ]
        }:$PATH
        export PARTS=${lib.escapeShellArg (builtins.toJSON (attrNames parts))}
        export SYSTEM=${pkgs.stdenv.hostPlatform.system}
        exec ${pkgs.bash}/bin/bash ${./ci.sh} "$@"
      '';
    };
  };
}
