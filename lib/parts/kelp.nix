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
  # "linux" or "darwin", where some modules compile only there. The programs are built anywhere.
  testedOn ? null,
  ...
}:
name:
let
  # What a project once said about Kelp's two kinds of build, and of how long the tests of one took.
  gone = lib.attrNames (
    builtins.intersectAttrs {
      installed = null;
      jobs = null;
      releaseJobs = null;
      long = null;
    } settings
  );

  project =
    lib.throwIf (gone != [ ])
      "core-flake: `${name}` has the setting ${lib.concatStringsSep ", " gone}, which is gone: Kelp has one kind of build, which is tested and installed"
      kelp.lib.project
      (
        removeAttrs settings [
          "messages"
          "types"
          "testedOn"
        ]
        // {
          systems = [ system ];
        }
      );
  checks = project.checks.${system};
  tools = kelp.packages.${system};
  pkgs = kelp.inputs.nixpkgs.legacyPackages.${system};

  programs = removeAttrs project.packages.${system} [ "default" ];
  whole = project.packages.${system}.default or null;
  installs = whole != null;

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
    inherit programs;
  };
  packages = lib.optionalAttrs installs { ${name} = whole; };
  checks =
    lib.optionalAttrs installs { ${name} = whole; }
    # The format of the whole tree is a check of its own.
    // lib.optionalAttrs isTested (prefixed (removeAttrs checks [ "format" ]));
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
