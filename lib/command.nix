# A command of a project. It starts at the root, where flake.nix is, and $OLDPWD is where the caller
# stood. Outside of a project it starts where it is called, unless it is about the tree.
{ lib, pkgs }:
{
  name,
  about,
  run,
  tools ? [ ],
  on ? null,
  inTree ? false,
}:
let
  machines = {
    darwin = "a Mac";
    linux = "Linux";
  };
  machine =
    machines.${on} or (throw "core-flake: `on` of `${name}` is \"${toString on}\", and may be ${
      lib.concatMapStringsSep " or " (each: "\"${each}\"") (lib.attrNames machines)
    }");
  runsHere = on == null || pkgs.stdenv.hostPlatform.parsed.kernel.name == on;
in
pkgs.writeShellApplication {
  inherit name;
  runtimeInputs = lib.optionals runsHere tools;
  meta.description = about;
  text =
    if on != null && builtins.seq machine (!runsHere) then
      ''
        echo ${lib.escapeShellArg "${name} needs ${machine}."} >&2
        exit 1
      ''
    else
      ''
        root() {
          local at=$PWD
          until [ -e "$at/flake.nix" ]; do
            [ "$at" != / ] || return 1
            at=$(${pkgs.coreutils}/bin/dirname "$at")
          done
          printf %s "$at"
        }
        if at=$(root); then
          cd "$at"
        else
          ${
            if inTree then
              ''
                echo "${name}: there is no flake.nix here or above" >&2
                exit 1
              ''
            else
              ''
                cd "$PWD"
              ''
          }
        fi
        unset at

      ''
      + run;
}
