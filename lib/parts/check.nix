# check { run; }: passes when `run` does. What it writes to $out is kept, `parts.name`.
{ lib, pkgs, ... }:
{
  run,
  tools ? [ ],
  # The job of CI that runs it, if it is slow.
  job ? null,
}:
name:
let
  value =
    pkgs.runCommand name
      {
        nativeBuildInputs = tools;
        # A Mac's sandbox lets it talk to itself only when asked.
        __darwinAllowLocalNetworking = true;
      }
      ''
        ${run}
        [ -e "$out" ] || touch "$out"
      '';
in
{
  inherit value;
  checks.${name} = value;
  jobs = lib.optionalAttrs (job != null) { ${job} = [ name ]; };
}
