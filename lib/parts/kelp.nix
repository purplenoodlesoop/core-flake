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
  # The release tests that no job is named for are spread over so many jobs, and those of the modules
  # in `long` begin one each.
  releaseJobs ? 1,
  long ? [ ],
  # "linux" or "darwin", where some modules compile only there. The programs are built anywhere.
  testedOn ? null,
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
      "releaseJobs"
      "long"
      "testedOn"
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
  modules = lib.unique (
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
    ) modules
  );

  isTested =
    testedOn == null
    || (
      if
        lib.elem testedOn [
          "darwin"
          "linux"
        ]
      then
        lib.hasSuffix "-${testedOn}" system
      else
        throw "core-flake: `testedOn` of `${name}` is \"${testedOn}\", and may be \"darwin\" or \"linux\""
    );

  spread =
    let
      first = map (module: "release-${module}") long;
      left = lib.subtractLists elsewhere (lib.attrNames releaseTests);
      inOrder = lib.intersectLists left first ++ lib.subtractLists first left;
    in
    if releaseJobs == 1 then
      { "${name}-release" = left; }
    else
      lib.listToAttrs (
        lib.genList (
          part:
          lib.nameValuePair "${name}-release-${toString (part + 1)}" (
            lib.concatLists (lib.imap0 (at: check: lib.optional (lib.mod at releaseJobs == part) check) inOrder)
          )
        ) releaseJobs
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
    # The everyday builds, whatever is installed.
    ordinary = builtins.intersectAttrs each programs;
  };
  packages = lib.optionalAttrs installs { ${name} = whole; };
  checks =
    lib.optionalAttrs installs { ${name} = whole; }
    # The format of the whole tree is a check of its own.
    // lib.optionalAttrs isTested (
      prefixed (removeAttrs checks [ "format" ] // lib.optionalAttrs release releaseTests)
    );
  jobs = lib.optionalAttrs isTested (
    lib.mapAttrs (_: map (check: "${name}-${check}")) (
      jobs
      # Each is a build of a whole program.
      // lib.optionalAttrs release spread
    )
  );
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
