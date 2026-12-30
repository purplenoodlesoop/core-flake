# What a project has on one system: its parts, and what follows from all of them together.
{
  core,
  nixpkgs,
  kelp,
  protoc-gen-dart-adt,
  inputs,
  parts,
  format,
  system,
  workflow,
}:
let
  inherit (nixpkgs) lib;
  pkgs = nixpkgs.legacyPackages.${system};

  root = /. + builtins.unsafeDiscardStringContext (toString inputs.self.outPath);

  context = {
    inherit
      lib
      pkgs
      nixpkgs
      system
      inputs
      root
      kelp
      protoc-gen-dart-adt
      ;
    # Where something of the project lies in the working tree.
    relative =
      path:
      let
        below = lib.removePrefix (toString root) (builtins.unsafeDiscardStringContext (toString path));
      in
      if below == "" then
        "."
      else if lib.hasPrefix (toString root) (toString path) then
        lib.removePrefix "/" below
      else
        throw "core-flake: ${toString path} is not in the project";
    protocol = import ./protocol.nix { inherit lib; };
    flutterSdk = import ./flutter-sdk.nix { inherit lib pkgs; };
    android = import ./android.nix { inherit pkgs nixpkgs kelp; };
    command = import ./command.nix { inherit lib pkgs; };
  };

  # A kind makes a part of its settings and its name.
  kinds =
    lib.mapAttrs
      (_: file: settings: {
        corePart = import file context settings;
      })
      {
        proto = ./parts/proto.nix;
        kelp = ./parts/kelp.nix;
        flutter = ./parts/flutter.nix;
        machine = ./parts/machine.nix;
        check = ./parts/check.nix;
        job = ./parts/job.nix;
        task = ./parts/task.nix;
        committed = ./parts/committed.nix;
        release = ./parts/release.nix;
      };

  given =
    kinds
    // {
      flutter = {
        __functor = _: kinds.flutter;
        # `flutter` and `dart` for the tools of a task, on a Mac too.
        sdk = context.flutterSdk;
        # The same for some platforms alone, which is gigabytes less to fetch: [ "macos" ].
        sdkFor = platforms: import ./flutter-sdk.nix { inherit lib pkgs platforms; };
        # Android's compilers, for a library that the app brings along.
        ndk = "${context.android.sdk}/ndk/${context.android.ndkVersion}";
      };
    }
    // {
      inherit
        lib
        pkgs
        system
        inputs
        ;
      parts = lib.mapAttrs (_: part: part.value) made;
    };

  files = map (
    file:
    let
      from = if lib.isFunction file then "a function in `parts`" else context.relative file;
      function = if lib.isFunction file then file else import file;
      wanted = lib.functionArgs function;
      unknown = lib.attrNames (lib.filterAttrs (name: optional: !optional && !(given ? ${name})) wanted);
    in
    {
      inherit from;
      parts =
        if unknown != [ ] then
          throw "core-flake: ${from} asks for ${lib.concatStringsSep ", " unknown}; there is ${lib.concatStringsSep ", " (lib.attrNames given)}"
        else
          function (builtins.intersectAttrs wanted given);
    }
  ) parts;

  # These names are the project's as a whole.
  reserved = [
    "checks"
    "ci"
    "deps"
    "format"
    "generate"
    "generated"
  ];

  package = _: value: name: {
    inherit value;
    packages.${name} = value;
    checks.${name} = value;
  };

  made =
    lib.zipAttrsWith
      (
        name: found:
        let
          inherit (lib.head found) from part;
        in
        if lib.length found > 1 then
          throw "core-flake: two parts are called `${name}`, in ${
            lib.concatMapStringsSep " and in " (each: each.from) found
          }"
        else if lib.elem name reserved then
          throw "core-flake: the part `${name}` in ${from} needs another name, since every project has a `${name}`"
        else
          builtins.addErrorContext "while making the part `${name}` of ${from}" (
            {
              packages = { };
              checks = { };
              commands = { };
              # Checks by the job of CI that runs them; the others are in the job `checks`.
              jobs = { };
              # Those of the checks that are tests on virtual machines.
              machines = [ ];
              # Files for the working tree: { path; from; how; }.
              generated = [ ];
              # Commands that `generate` runs at its end, and those of `deps`.
              afterwards = "";
              deps = "";
              format = { };
              shell = [ ];
              shellFrom = [ ];
              legacyPackages = { };
              # What writes the lock file of what Gradle fetches, for `deps`.
              gradle = { };
              release = null;
              # Jobs of CI on other machines.
              elsewhere = { };
            }
            // (
              if part ? corePart then
                part.corePart name
              else if lib.isDerivation part then
                package null part name
              else
                throw "core-flake: `${name}` in ${from} is neither a part nor a derivation"
            )
          )
      )
      (
        map (
          file:
          lib.mapAttrs (_: part: {
            inherit part;
            inherit (file) from;
          }) file.parts
        ) files
      );

  all = lib.attrValues made;

  # Joins one output of every part. Names meet when a part is called what another one derives.
  join =
    what:
    lib.zipAttrsWith (
      name: values:
      if lib.length values == 1 then
        lib.head values
      else
        throw "core-flake: two parts have the ${what} `${name}`; give one of them another name"
    );

  packages = join "package" (map (part: part.packages) all);
  elsewhere = join "CI job" (map (part: part.elsewhere) all);
  # Several checks may share one.
  jobs = lib.zipAttrsWith (_: lib.concatLists) (map (part: part.jobs) all);

  formatters =
    lib.foldl' (sum: part: sum // part.format) {
      nix = {
        files = [ "*.nix" ];
        run = "nixfmt";
        tools = [ pkgs.nixfmt ];
      };
    } all
    // format pkgs;
  formatting = import ./format.nix context formatters;

  generated = import ./generate.nix context {
    entries =
      lib.concatMap (part: part.generated) all
      ++ lib.optional (workflow != null) {
        path = ".github/workflows/ci.yml";
        from = pkgs.writeText "ci.yml" workflow;
        how = "file";
      };
    afterwards = lib.concatMapStrings (part: part.afterwards) all;
  };

  checks = join "check" (
    [
      { format = formatting.check; }
      { generated = generated.check; }
    ]
    ++ map (part: part.checks) all
  );

  # The jobs that do nothing but test on virtual machines.
  machines = lib.attrNames (
    lib.filterAttrs (
      _: names: names != [ ] && lib.subtractLists (lib.concatMap (part: part.machines) all) names == [ ]
    ) jobs
  );

  named = lib.concatLists (lib.attrValues jobs);
  absent = lib.subtractLists (lib.attrNames checks) named;
  ci =
    if absent != [ ] then
      throw "core-flake: a CI job names the checks ${lib.concatStringsSep ", " absent}, which are not there"
    else
      lib.mapAttrs (
        job: names:
        pkgs.linkFarm "ci-${job}" (
          lib.genAttrs names (name: checks.${name})
          # What such a job runs is kept like what it checks.
          // lib.genAttrs (elsewhere.${job}.runs or [ ]) (name: commands.${name})
        )
      ) (jobs // { checks = lib.subtractLists named (lib.attrNames checks); });

  commands = join "command" (map (part: part.commands) all) // {
    generate = generated.command;
    deps = context.command {
      name = "deps";
      about = "Bring all lock files up to date, or only those of the parts that are named";
      run = ''
        of() { [ "''${#only[@]}" = 0 ] || [[ " ''${only[*]} " == *" $1 "* ]]; }
        only=("$@")
        top=$PWD
      ''
      + lib.concatStrings (
        lib.mapAttrsToList (
          name: part:
          lib.optionalString (part.deps != "") ''
            if of ${name}; then
              ${part.deps}
              cd "$top"
            fi
          ''
        ) made
      );
      inTree = true;
    };
    ci = context.command {
      name = "ci";
      about = "Run a job of CI: ci <job> <directory that keeps what was built> [all jobs, as JSON] [directory with more that was built]";
      tools = [
        # The one of macOS does not know the functions of this one.
        pkgs.bash
        pkgs.coreutils
        pkgs.curl
        pkgs.findutils
        pkgs.gnugrep
        pkgs.jq
        pkgs.zstd
      ];
      run = ''
        export PARTS=${lib.escapeShellArg (builtins.toJSON (lib.attrNames ci))}
        export MACHINES=${lib.escapeShellArg (builtins.toJSON machines)}
        export SYSTEM=${system}
        exec ${pkgs.bash}/bin/bash ${./modules/ci.sh} "$@"
      '';
    };
  };

  kelpParts = lib.filterAttrs (_: part: part.legacyPackages != { }) made;
in
{
  inherit checks ci;
  packages =
    packages
    // lib.optionalAttrs (lib.length (lib.attrNames packages) == 1 && !(packages ? default)) {
      default = lib.head (lib.attrValues packages);
    };
  apps = lib.mapAttrs (_: command: {
    type = "app";
    program = lib.getExe command;
    meta = { inherit (command.meta) description; };
  }) commands;
  formatter = formatting.command;
  devShells.default = pkgs.mkShell {
    name = "default";
    packages =
      lib.concatMap (part: part.shell) all
      ++ lib.concatMap (each: each.tools or [ ]) (lib.attrValues formatters);
    inputsFrom = lib.concatMap (part: part.shellFrom) all;
  };
  legacyPackages =
    # Kelp's own commands, .#check and .#test.<Module>, are found where its guide says.
    (
      if lib.length (lib.attrNames kelpParts) == 1 then
        (lib.head (lib.attrValues kelpParts)).legacyPackages
      else
        lib.mapAttrs (_: part: part.legacyPackages) kelpParts
    )
    // {
      gradle = join "app" (map (part: part.gradle) all);
      releases = lib.mapAttrs (_: part: part.release.built) (
        lib.filterAttrs (_: part: part.release != null) made
      );
    };

  # For the workflow, which is written from the names alone.
  jobNames = lib.naturalSort (
    [ "checks" ] ++ lib.subtractLists (lib.attrNames elsewhere) (lib.attrNames jobs)
  );
  inherit elsewhere;
  releases = lib.mapAttrs (_: part: part.release) (
    lib.filterAttrs (_: part: part.release != null) made
  );
}
