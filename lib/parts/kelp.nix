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
  # "linux" or "darwin", where some modules compile only there. The programs are built anywhere.
  testedOn ? null,
  ...
}:
name:
let
  # What a project once said about how long its tests take.
  gone = lib.attrNames (
    builtins.intersectAttrs {
      jobs = null;
      releaseJobs = null;
      long = null;
    } settings
  );

  project =
    lib.throwIf (gone != [ ])
      "core-flake: `${name}` has the setting ${lib.concatStringsSep ", " gone}, which is gone: the release tests are spread over CI's jobs without it"
      kelp.lib.project
      (
        removeAttrs settings [
          "messages"
          "types"
          "installed"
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

  jobs = lib.optionalAttrs (isTested && release) (
    lib.mapAttrs (_: map (module: "${name}-release-${module}")) (
      import ../spread.nix { inherit lib; } {
        texts = lib.listToAttrs (
          map (
            file:
            lib.nameValuePair (lib.replaceStrings [ "/" ] [ "." ] (
              lib.removeSuffix ".kelp" (lib.removePrefix "${toString src}/" (toString file))
            )) (builtins.readFile file)
          ) (lib.filter (lib.hasSuffix ".kelp") (lib.filesystem.listFilesRecursive src))
        );
        tests = modules;
        name = "${name}-release";
      }
    )
  );

  prefixed = lib.mapAttrs' (check: lib.nameValuePair "${name}-${check}");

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
  inherit jobs;
  large = lib.attrNames jobs;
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
