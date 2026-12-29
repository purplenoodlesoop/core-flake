# task { about; run; }: a command for people, `nix run .#name`.
{ command, ... }:
{
  about,
  run,
  # Packages on its PATH, other tasks among them.
  tools ? [ ],
  # "darwin" or "linux", where it runs only there.
  on ? null,
}:
name:
let
  value = command {
    inherit
      name
      about
      run
      tools
      on
      ;
  };
in
{
  inherit value;
  commands.${name} = value;
}
