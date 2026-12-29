# What is made and also committed: `generate` writes it, and the check compares it.
#
# An entry has a `path`, what it is made as (`from`), and how it is laid there:
#   file     one file
#   whole    a folder, or a file, that takes the place of what was there
#   folders  each folder in it that has files, which is then the generator's alone
{
  lib,
  pkgs,
  root,
  command,
  ...
}:
{ entries, afterwards }:
let
  committed =
    path:
    if builtins.pathExists (root + "/${path}") then
      builtins.path {
        name = "committed";
        path = root + "/${path}";
      }
    else
      "/nothing";
in
{
  command = command {
    name = "generate";
    about = "Write all generated files into the tree";
    tools = [
      pkgs.coreutils
      pkgs.findutils
    ];
    inTree = true;
    run = ''
      file() { install -D -m 644 "$2" "$1"; }
      whole() {
        rm -rf "$1"
        mkdir -p "$(dirname "$1")"
        cp -rL "$2" "$1"
        chmod -R u+w "$1"
      }
      folders() {
        (cd "$2" && find . -type f -printf '%h\n' | sort -u) | while read -r folder; do
          whole "$1/$folder" "$2/$folder"
        done
      }
    ''
    + lib.concatMapStrings (
      entry: "${entry.how} ${lib.escapeShellArg entry.path} ${entry.from}\n"
    ) entries
    + afterwards;
  };

  check = pkgs.runCommandLocal "generated" { nativeBuildInputs = [ pkgs.findutils ]; } ''
    stale=
    file() { diff -ruN "$2" "$3" || stale+=" $1"; }
    whole() { file "$@"; }
    folders() {
      for folder in $(cd "$3" && find . -type f -printf '%h\n' | sort -u); do
        file "$1/$folder" "$2/$folder" "$3/$folder"
      done
    }
    ${lib.concatMapStrings (
      entry:
      "${entry.how} ${lib.escapeShellArg entry.path} ${
        entry.committed-as or (committed entry.path)
      } ${entry.from}\n"
    ) entries}
    if [ -n "$stale" ]; then
      echo "Not as they are made:$stale. Run: nix run .#generate"
      exit 1
    fi
    touch $out
  '';
}
