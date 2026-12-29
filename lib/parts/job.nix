# job { system; }: a job of CI on a machine of another kind than the one for all else, x86_64-linux.
{
  lib,
  pkgs,
  ...
}:
{
  system,
  # What `runs-on` says, where one of GitHub's usual machines will not do.
  machine ? null,
  # The checks that it builds, and then the commands that it runs, by their names.
  checks ? [ ],
  runs ? [ ],
}@job:
name:
let
  usual = {
    aarch64-darwin = "macos-15";
    aarch64-linux = "ubuntu-24.04-arm";
    x86_64-linux = "ubuntu-24.04";
  };
in
{
  value = null;
  jobs = lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == job.system) { ${name} = checks; };
  elsewhere.${name} = {
    inherit runs;
    machine =
      if machine != null then
        machine
      else
        usual.${job.system}
          or (throw "core-flake: GitHub has no usual machine for ${job.system}, so `${name}` has to say its `machine`");
  };
}
