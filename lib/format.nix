# One formatter for the tree, and the check that it would change nothing.
{
  lib,
  pkgs,
  root,
  command,
  ...
}:
formatters:
let
  tools = lib.concatMap (each: each.tools or [ ]) (lib.attrValues formatters);
  patterns = each: lib.toList each.files;

  inherit (lib.fileset) fileFilter toSource unions;
  # `*.kelp`, as git and the shell read it. Only names are matched.
  matches =
    pattern: file:
    if lib.hasPrefix "*" pattern then
      lib.hasSuffix (lib.removePrefix "*" pattern) file.name
    else
      file.name == pattern;
  # The files that a formatter is told its rules by come along.
  rules = lib.concatMap (each: each.rules or [ ]) (lib.attrValues formatters);
  source = toSource {
    inherit root;
    fileset = unions (
      map (rule: root + "/${rule}") rules
      ++ lib.concatMap (each: map (pattern: fileFilter (matches pattern) root) (patterns each)) (
        lib.attrValues formatters
      )
    );
  };

  # Each formatter gets files as its arguments and changes them in place.
  runAll =
    list:
    lib.concatStrings (
      lib.mapAttrsToList (_: each: ''
        ${list (patterns each)} | xargs -0 -r ${each.run}
      '') formatters
    );
in
{
  command = command {
    name = "fmt";
    about = "Format every language of the project";
    tools = tools ++ [
      pkgs.git
      pkgs.findutils
    ];
    inTree = true;
    # Nix sees only what git knows.
    run = runAll (
      files: "git ls-files -z --cached --others --exclude-standard -- ${lib.escapeShellArgs files}"
    );
  };

  check =
    pkgs.runCommandLocal "format"
      {
        nativeBuildInputs = tools ++ [ pkgs.findutils ];
      }
      ''
        export HOME=$TMPDIR
        cp -r ${source} formatted
        chmod -R u+w formatted
        cd formatted
        ${runAll (
          files:
          "find . -type f \\( ${
            lib.concatMapStringsSep " -o " (file: "-name ${lib.escapeShellArg file}") files
          } \\) -print0"
        )}
        diff -ru ${source} . || {
          echo "These are not formatted: nix fmt"
          exit 1
        }
        touch $out
      '';
}
