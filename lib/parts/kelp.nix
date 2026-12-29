# kelp { src; main; }: programs in Kelp. Every setting that is not named here goes to
# `kelp.lib.project` as it is.
{
  lib,
  system,
  relative,
  protocol,
  kelp,
  ...
}:
settings@{
  src,
  # A contract, `parts.contract` or a folder of .proto files, whose messages are committed in `src`.
  messages ? null,
  # The file that names types of the project for them.
  types ? null,
  # What is installed, and tested in that form: "ordinary" builds, or "release" builds.
  installed ? "ordinary",
  # Checks that take long, by the job of CI that is to run them.
  jobs ? { },
  ...
}:
name:
let
  project = kelp.lib.project (
    removeAttrs settings [
      "messages"
      "types"
      "installed"
      "jobs"
    ]
    // {
      systems = [ system ];
    }
  );
  programs = project.packages.${system};
  checks = project.checks.${system};
  tools = kelp.packages.${system};
  pkgs = kelp.inputs.nixpkgs.legacyPackages.${system};

  release =
    if
      lib.elem installed [
        "ordinary"
        "release"
      ]
    then
      installed == "release"
    else
      throw "core-flake: `installed` of `${name}` is \"${installed}\", and may be \"ordinary\" or \"release\"";

  # Kelp has an ordinary and a release build of each program and library.
  each = lib.mapAttrs (
    program: ordinary: if release then programs."${program}-release" else ordinary
  ) (lib.filterAttrs (program: _: programs ? "${program}-release") programs);
  whole = if release then programs.release else programs.default;
  installs = programs ? default;

  # The modules that have tests, by the names of their checks: Core.Rules, Core.Rules.some-test,
  # Core.Rules-other.
  tested = lib.unique (
    map (
      check:
      lib.concatStringsSep "." (
        lib.filter (word: lib.match "[A-Z].*" word != null) (
          lib.splitString "." (lib.removeSuffix "-other" check)
        )
      )
    ) (lib.filter (check: lib.match "[A-Z].*" check != null) (lib.attrNames checks))
  );
  releaseTests = lib.listToAttrs (
    map (
      module:
      lib.nameValuePair "release-${module}" (
        lib.getAttrFromPath (lib.splitString "." module) project.legacyPackages.${system}.test.release
      )
    ) tested
  );

  prefixed = lib.mapAttrs' (check: lib.nameValuePair "${name}-${check}");
  elsewhere = lib.concatLists (lib.attrValues jobs);

  generated = protocol.kelp {
    inherit pkgs name types;
    inherit (tools) kelp;
    generator = tools.protoc-gen-kelp;
    src = messages.src or messages;
  };
in
{
  value = (if installs then whole else { }) // {
    programs = each;
  };
  packages = lib.optionalAttrs installs { ${name} = whole; };
  checks =
    lib.optionalAttrs installs { ${name} = whole; }
    # The format of the whole tree is a check of its own.
    // prefixed (removeAttrs checks [ "format" ] // lib.optionalAttrs release releaseTests);
  jobs =
    lib.mapAttrs (_: map (check: "${name}-${check}")) jobs
    # Each is a build of a whole program.
    // lib.optionalAttrs release {
      "${name}-release" = map (check: "${name}-${check}") (
        lib.subtractLists elsewhere (lib.attrNames releaseTests)
      );
    };
  generated = lib.optional (messages != null) {
    path = relative src;
    committed-as = lib.fileset.toSource {
      root = src;
      fileset = lib.fileset.fileFilter (file: file.hasExt "kelp") src;
    };
    from = generated;
    how = "folders";
  };
  deps = ''
    cd ${lib.escapeShellArg (relative src)}
    ${project.apps.${system}.deps.program}
  '';
  format.kelp = {
    files = [ "*.kelp" ];
    run = "kelp fmt";
    tools = [ tools.kelp ];
  };
  shellFrom = [ project.devShells.${system}.default ];
  legacyPackages = project.legacyPackages.${system};
}
