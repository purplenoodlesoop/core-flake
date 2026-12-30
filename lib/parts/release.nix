# release { files; }: what is published on GitHub, by the name it has there.
#
# On "main" the release called `name` always has what was built from the newest commit. On a "tag" each
# tag `v...` gets a release of its own, with the files of every system that has some. By "hand" it is as on
# "main", except that no job of CI publishes it, for a project that keeps its key away from GitHub, and that
# other files in the release stay.
{
  lib,
  pkgs,
  command,
  ...
}:
{
  files,
  on ? "main",
}:
name:
let
  here = lib.filterAttrs (_: from: !(from ? absent)) files;

  # An APK for people has the number of the commit; what it was made of is told without it.
  made = lib.hashString "sha256" (
    lib.concatStrings (
      lib.mapAttrsToList (
        file: from: "${file' file} ${builtins.unsafeDiscardStringContext "${from}"}\n"
      ) here
    )
  );
  # The name of a file may have a number too, which is no change of the file.
  file' = lib.replaceStrings (map toString (lib.range 0 9)) (lib.genList (_: "") 10);
in
{
  value = null;
  commands = lib.optionalAttrs (here != { }) {
    ${name} = command {
      inherit name;
      about =
        if on != "tag" then
          "Publish the release ${name}, if what it is made of has changed: needs GH_TOKEN, and SIGNING for an APK"
        else
          "Publish the release of a tag: needs GH_TOKEN, and SIGNING for an APK";
      inTree = true;
      tools = [
        pkgs.apksigner
        pkgs.coreutils
        pkgs.findutils
        pkgs.gh
        pkgs.git
        pkgs.gnugrep
      ];
      run = ''
        export RELEASE=${name} ON=${on} MADE=${made}
        exec ${pkgs.bash}/bin/bash ${../release.sh} "$@"
      '';
    };
  };
  release = {
    on =
      if
        lib.elem on [
          "main"
          "tag"
          "hand"
        ]
      then
        on
      else
        throw "core-flake: `on` of `${name}` is \"${on}\", and may be \"main\", \"tag\" or \"hand\"";
    hasFiles = here != { };
    # The job of CI that builds an APK of it.
    part = lib.findFirst (part: part != "") "" (map (from: from.job or "") (lib.attrValues here));
    built = pkgs.runCommandLocal "${name}-files" { } (
      ''
        mkdir "$out"
      ''
      + lib.concatStrings (
        lib.mapAttrsToList (file: from: ''
          from=${from.numbered or from}
          # A package with one file is that file.
          [ -f "$from" ] || from=$(find -L "$from" -type f)
          cp "$from" "$out"/${lib.escapeShellArg file}
        '') here
      )
    );
  };
}
