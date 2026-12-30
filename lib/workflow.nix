# .github/workflows/ci.yml, from the names of the jobs and releases alone.
{
  lib,
  core,
  each,
  # Whether this is core-flake itself.
  own,
}:
{
  # The label of a machine of the project's own; GitHub's are used otherwise.
  runner ? null,
  # Each of its commits is checked, and released from.
  branch ? "main",
  # Patterns for other branches, each push of which is checked too.
  branches ? [ ],
  # The secrets on GitHub with the key that signs an APK and its password, by their names.
  signing ? {
    keystore = "SIGNING_KEYSTORE";
    password = "SIGNING_PASSWORD";
  },
}:
let
  json = value: "'${builtins.toJSON value}'";

  # The same revision as in the project's lock file. A checkout beside the project has none.
  called =
    file:
    if own then
      "./.github/workflows/${file}.yml"
    else
      "purplenoodlesoop/core-flake/.github/workflows/${file}.yml@${core.rev or "master"}";
  withRunner = space: lib.optionalString (runner != null) "\n${space}runner: ${runner}";

  linux = each.x86_64-linux;
  onTag = release: release.on == "tag";
  releases = lib.filterAttrs (_: release: release.on != "hand") linux.releases;
  listed = names: "[${lib.concatStringsSep ", " names}]";

  elsewhereJob = name: job: ''

    ${name}:
      uses: ${called "elsewhere"}
      with:
        name: ${name}
        machine: ${job.machine}
        runs: ${json job.runs}
  '';

  releaseJob =
    name: release:
    let
      systems =
        if onTag release then
          lib.filter (system: each.${system}.releases.${name}.hasFiles) (lib.attrNames each)
        else
          [ "x86_64-linux" ];
    in
    ''

      ${name}:
        needs: ${listed ([ "check" ] ++ lib.attrNames linux.elsewhere)}
        if: github.event_name == 'push' && ${
          if onTag release then
            "startsWith(github.ref, 'refs/tags/v')"
          else
            "github.ref == 'refs/heads/${branch}'"
        }
        concurrency: release-${name}
        permissions:
          actions: read
          contents: write
        uses: ${called "release"}
        with:
          name: ${name}
          systems: ${json systems}${
            lib.optionalString ((release.part or "") != "") "\n    part: ${release.part}"
          }${withRunner "    "}
        secrets:
          SIGNING_KEYSTORE: ''${{ secrets.${signing.keystore} }}
          SIGNING_PASSWORD: ''${{ secrets.${signing.password} }}
    '';
  indent = lib.concatMapStringsSep "\n" (line: if line == "" then line else "  ${line}");
in
''
  # Written by `nix run .#generate` from the parts of the flake.
  name: ci

  on:
    push:
      branches: ${
        listed ([ branch ] ++ map (pattern: "\"${pattern}\"") branches)
      }${lib.optionalString (lib.any onTag (lib.attrValues releases)) "\n    tags: [v*]"}
    pull_request:
    workflow_dispatch:

  # What passed in another run is asked of its artifacts.
  permissions:
    actions: read
    contents: read

  # A newer push ends the run of a branch. Each commit of ${branch} has a run of its own, and waits for none.
  concurrency:
    group: ci-''${{ github.ref == 'refs/heads/${branch}' && github.sha || github.ref }}
    cancel-in-progress: true

  jobs:
    check:
      uses: ${called "check"}
      with:
        parts: ${json linux.jobNames}${
          # No public cache has the Android SDK, so that GitHub's machines make it each time.
          lib.optionalString (lib.any (lib.hasSuffix "-apk") linux.jobNames) "\n      minutes: 45"
        }${withRunner "      "}
''
+ indent (
  lib.splitString "\n" (
    lib.concatStrings (
      lib.mapAttrsToList elsewhereJob linux.elsewhere ++ lib.mapAttrsToList releaseJob releases
    )
  )
)
