# flutter { src; targets; }: an app in Flutter, or a package without targets.
#
# The check `name` is its analysis and its tests. Each target is a package, `name-linux`, `name-web` and
# `name-apk`, and for macOS a command, `nix run .#name-macos`, since Xcode is a machine's and no package.
{
  lib,
  pkgs,
  system,
  inputs,
  relative,
  protocol,
  command,
  flutterSdk,
  android,
  protoc-gen-dart-adt,
  ...
}:
{
  src,
  targets ? [ ],
  # A contract, `parts.contract` or a folder of .proto files. Its code is lib/gen, never committed.
  messages ? null,
  # What is laid into the app before it is built, by its place there. What lies in the folder of a
  # platform is for that one alone.
  files ? { },
  # Packages of pub that need a change: a script that runs in the package, by its name.
  patches ? { },
  # What the code reads with `String.fromEnvironment`.
  defines ? { },
  # C libraries that the app loads on Linux, and its tests everywhere.
  libraries ? [ ],
  # Other parts of this kind that it depends on by their path.
  packages ? [ ],
  # The folder of the Gradle project, if that is an app of its own around this one and not the folder
  # `android`.
  gradleProject ? src + "/android",
  # The processors that an APK is for, as Flutter calls them.
  processors ? [ "android-arm64" ],
  # A script that runs in the package right before its tests, in the same shell.
  beforeTests ? "",
  # How many parts its tests are split into, by their files, each with a job of CI to itself. The first one has
  # the format and the analysis too, and `beforeTests` knows from $part which it is in.
  testParts ? 1,
}:
name:
let
  unknown = lib.subtractLists [
    "android"
    "linux"
    "macos"
    "web"
  ] targets;
  has =
    target:
    if unknown == [ ] then
      lib.elem target targets
    else
      throw "core-flake: `${name}` has the target ${lib.head unknown}; there is android, linux, macos and web";

  at = relative src;
  lockJson = src + "/pubspec.lock.json";
  lock = lib.importJSON lockJson;

  platforms = [
    "android"
    "ios"
    "linux"
    "macos"
    "web"
    "windows"
  ];
  platformOf = path: lib.findFirst (platform: lib.hasPrefix "${platform}/" path) null platforms;

  # Its bindings and its files, for every build and, by `generate`, for the working tree.
  laid =
    files
    // lib.optionalAttrs (messages != null) {
      "lib/gen" = protocol.dart {
        inherit pkgs name;
        src = messages.src or messages;
        generator = protoc-gen-dart-adt.packages.${system}.default;
      };
    };

  # The same for the working tree, for tasks that build there. An APK never is.
  lay = command {
    name = "lay-${name}";
    about = "Lay the bindings and files of ${name} into the tree";
    inTree = true;
    run = ''
      ${lib.concatMapStrings (package: "${lib.getExe package.lay}\n") packages}
      cd ${lib.escapeShellArg at}
    ''
    + lib.concatStrings (
      lib.mapAttrsToList (path: file: ''
        rm -rf ${lib.escapeShellArg path}
        mkdir -p "$(dirname ${lib.escapeShellArg path})"
        cp -rL ${file} ${lib.escapeShellArg path}
        chmod -R u+w ${lib.escapeShellArg path}
      '') (lib.filterAttrs (path: _: platformOf path != "android") laid)
    );
  };

  # A source with files laid into it.
  sourceWith =
    tree: files:
    pkgs.runCommandLocal "${name}-source" { } ''
      cp -r ${tree} "$out"
      chmod -R u+w "$out"
      ${lib.concatStrings (
        lib.mapAttrsToList (
          path: file:
          let
            into = "\"$out\"/${lib.escapeShellArg path}";
          in
          ''
            rm -rf ${into}
            mkdir -p "$(dirname ${into})"
            cp -r ${file} ${into}
          ''
        ) files
      )}
    '';

  # A change of one platform's folder is nothing to the other builds.
  ownSource =
    target: without:
    let
      others = lib.remove target platforms ++ [
        ".dart_tool"
        "build"
      ];
      tree = lib.cleanSourceWith {
        name = "${name}-source";
        inherit src;
        filter =
          path: type:
          lib.cleanSourceFilter path type
          && !(lib.elem (lib.removePrefix "${toString src}/" (toString path)) (others ++ without));
      };
    in
    sourceWith tree (
      lib.filterAttrs (
        path: _:
        lib.elem (platformOf path) [
          null
          target
        ]
        && !(lib.any (folder: lib.hasPrefix "${folder}/" path) without)
      ) laid
    );

  # Without what is written in Dart here. Each program of it does nothing, so that what stays, the packages
  # and the platform's own part, is built as it is for the app.
  dartFolders = [
    "lib"
    "server_test"
    "test"
    "tool"
  ];
  programs = lib.filter (lib.hasSuffix ".dart") (lib.attrNames (builtins.readDir (src + "/lib")));
  bareSource =
    target:
    sourceWith (ownSource target dartFolders) (
      lib.genAttrs (map (program: "lib/${program}") programs) (
        _: pkgs.writeText "nothing.dart" "void main() {}\n"
      )
    );

  # Packages that it needs stand where they do in the project, and so does an Android app around it.
  gradleAt = relative gradleProject;
  around = gradleAt != relative (src + "/android");
  below = lib.attrValues (
    lib.listToAttrs (
      map (package: lib.nameValuePair package.at package) (
        lib.concatMap (package: package.below ++ [ package ]) packages
      )
    )
  );
  isAlone = packages == [ ] && !around;
  upwards = lib.concatMapStrings (_: "../") (lib.splitString "/" at);
  sourceFor =
    target: bare:
    let
      own = if bare then bareSource target else ownSource target [ ];
    in
    if isAlone then
      own
    else
      pkgs.linkFarm "source-of-${name}" (
        map (package: {
          name = package.at;
          path = if bare then package.bare else package.source;
        }) below
        ++ [
          {
            name = at;
            path = own;
          }
        ]
        ++ lib.optional (target == "android" && around) {
          name = gradleAt;
          path = sourceWith (lib.cleanSource gradleProject) (
            lib.mapAttrs' (path: lib.nameValuePair (lib.removePrefix "android/" path)) (
              lib.filterAttrs (path: _: platformOf path == "android") files
            )
          );
        }
      );
  placed = target: placedWith target false;
  placedWith =
    target: bare:
    if isAlone then
      { src = sourceFor target bare; }
    else
      {
        src = pkgs.runCommandLocal "source" { } ''
          cp -rL ${sourceFor target bare} "$out"
        '';
        sourceRoot = "source/${at}";
      };

  customSourceBuilders = lib.mapAttrs (
    package: change:
    { version, src, ... }:
    pkgs.stdenvNoCC.mkDerivation {
      pname = package;
      inherit version src;
      inherit (src) passthru;
      postPatch = change;
      installPhase = ''
        runHook preInstall
        cp -r . "$out"
        runHook postInstall
      '';
    }
  ) patches;

  defineFlags = lib.mapAttrsToList (define: value: "--dart-define=${define}=${value}") defines;

  build =
    settings:
    pkgs.flutter.buildFlutterApplication (
      {
        pname = name;
        version = "0";
        pubspecLock = lock;
        inherit customSourceBuilders;
      }
      // settings
    );

  # `name` is the first, and `name-tests-2` the next.
  testsIn = part: if part == 1 then name else "${name}-tests-${toString part}";
  tests = lib.genAttrs' (lib.range 1 testParts) (
    part: lib.nameValuePair (testsIn part) (testsOf part)
  );
  testsOf =
    part:
    build (
      placed null
      // {
        pname = "${name}-tests${lib.optionalString (part != 1) "-${toString part}"}";
        # The one that needs no desktop, so that it is the same on Linux and on a Mac.
        targetFlutterPlatform = "web";
        # A Mac's sandbox lets it talk to itself only when asked.
        __darwinAllowLocalNetworking = true;
        # Packages may compile a library for the machine that runs the tests, and ask Xcode for its SDK. Dart
        # lets hardly a variable through to them, so that the answer has to be in the program.
        nativeBuildInputs = [
          pkgs.jq
        ]
        ++ lib.optional pkgs.stdenv.hostPlatform.isDarwin (
          pkgs.writeShellScriptBin "xcrun" ''
            export DEVELOPER_DIR=${pkgs.apple-sdk}
            ${pkgs.xcbuild.xcrun}/bin/xcrun "$@" && exit
            # Packages that also ask for the SDK of iOS know that it is not there by Apple's status and words.
            echo "xcrun: error: SDK cannot be located" >&2
            exit 1
          ''
        );
        buildPhase = ''
            runHook preBuild
            part=${toString part}
            ${lib.optionalString (libraries != [ ]) ''
              export ${
                if pkgs.stdenv.hostPlatform.isDarwin then "DYLD_LIBRARY_PATH" else "LD_LIBRARY_PATH"
              }=${lib.makeLibraryPath libraries}
            ''}
            # Here and not with the format of the tree, since it goes by the package's version of Dart, which the
            # builder does not write down for the package itself.
            version=$(sed -nE 's/^  sdk: *["^>= ]*([0-9]+\.[0-9]+).*/\1/p' pubspec.yaml)
            name=$(sed -n 's/^name: *//p' pubspec.yaml)
          jq --arg version "$version" --arg name "$name" \
            '(.packages[] | select(.name == $name)).languageVersion = $version' \
              .dart_tool/package_config.json >"$TMPDIR/package_config.json"
            rm -f .dart_tool/package_config.json
            cp "$TMPDIR/package_config.json" .dart_tool/
            ${lib.optionalString (part == 1) ''
              find . -regex './\(lib\|test\|tool\|bin\)/.*\.dart' -not -path './lib/gen/*' -print0 |
                xargs -0 -r dart format --output=none --set-exit-if-changed
              dart analyze --fatal-infos
            ''}
            ${lib.optionalString (beforeTests != "") ''
              # What it starts ends with the build, which would wait for it.
              endStarted() { jobs -p | xargs -r kill; }
              exitHooks+=(endStarted)
              failureHooks+=(endStarted)
              ${beforeTests}
            ''}
            if [ -d test ]; then
              tests=(${
                lib.optionalString (testParts != 1) ''
                  $(find test -name '*_test.dart' | LC_ALL=C sort | awk 'NR % ${toString testParts} == ${toString (part - 1)}')
                ''
              })
              ${
                # The builder's `dart run`, which asks nobody for the packages.
                if lock.packages ? flutter_test then "flutter test --no-pub" else "packageRun test"
              } --reporter expanded "''${tests[@]}"
            fi
            runHook postBuild
        '';
        installPhase = ''
          runHook preInstall
          touch "$out"
          runHook postInstall
        '';
      }
    );

  linux = build (
    placed "linux"
    // {
      nativeBuildInputs = [ pkgs.pkg-config ];
      buildInputs = libraries;
      runtimeDependencies = libraries;
      flutterBuildFlags = defineFlags;
      meta.platforms = lib.platforms.linux;
    }
  );

  web = build (
    placed "web"
    // {
      pname = "${name}-web";
      targetFlutterPlatform = "web";
      flutterBuildFlags = [
        "--wasm"
        "--no-web-resources-cdn"
      ]
      ++ defineFlags;
    }
  );

  # A lock file that is not there yet is empty, so that `deps` can write the first one.
  gradleLock = gradleProject + "/deps.json";
  apk = android.apk {
    inherit name defines customSourceBuilders;
    source = placed "android";
    bare = placedWith "android" true;
    platforms = processors;
    project = if around then upwards + gradleAt else "android";
    lock = lockJson;
    gradleLock =
      if builtins.pathExists gradleLock then
        gradleLock
      else
        throw "core-flake: ${gradleAt}/deps.json is not there yet: echo '{}' > ${gradleAt}/deps.json, git add it, and nix run .#deps -- ${name}";
  };
  # A release has a number that grows, the time of the commit.
  apkNumbered = number: android.numbered { inherit name apk number; };

  macos = command {
    name = "${name}-macos";
    about = "Build ${name} for macOS, and print where the app is";
    on = "darwin";
    inTree = true;
    tools = [
      flutterSdk
      lay
      pkgs.git
    ];
    run = ''
      if ! /usr/bin/xcodebuild -version >/dev/null 2>&1; then
        echo "${name}-macos needs Xcode, and /usr/bin/xcodebuild does not answer." >&2
        exit 1
      fi
      lay-${name}
      cd ${lib.escapeShellArg at}
      flutter pub get >&2
      flutter build macos --release --build-number="$(git log -1 --format=%ct)" ${lib.escapeShellArgs defineFlags} >&2
      apps=("$PWD"/build/macos/Build/Products/Release/*.app)
      printf '%s\n' "''${apps[@]}"
    '';
  };

  # A target that this system cannot build. `release` leaves it out.
  absent = target: {
    absent = true;
    outPath = throw "core-flake: `${name}` has no ${target} on ${system}";
  };
  built =
    lib.optionalAttrs (has "linux" && pkgs.stdenv.hostPlatform.isLinux) { inherit linux; }
    // lib.optionalAttrs (has "web") { inherit web; }
    // lib.optionalAttrs (has "android" && system == "x86_64-linux") {
      apk = apk // {
        numbered = apkNumbered (inputs.self.lastModified or 1);
        job = "${name}-apk";
      };
    };
  outputs = lib.mapAttrs' (target: lib.nameValuePair "${name}-${target}") built;

  generatesCode = lock.packages ? build_runner;

  # In the package, of the lock file that is there now.
  lockAsJson = "${lib.getExe pkgs.yq} . pubspec.lock >pubspec.lock.json";
in
{
  value =
    lib.genAttrs [ "linux" "web" "apk" ] absent
    // built
    // {
      inherit
        lay
        at
        below
        ;
      tests = tests.${name};
      source = ownSource null [ ];
      bare = bareSource null;
    };
  packages = outputs;
  checks =
    outputs
    // tests
    # As it is published, here with the largest number that there is.
    // lib.optionalAttrs (built ? apk) {
      "${name}-apk-signs" = android.signs {
        inherit name;
        apk = apkNumbered 2100000000;
      };
    };
  jobs =
    lib.mapAttrs (check: _: [ check ]) (outputs // tests)
    // lib.optionalAttrs (built ? apk) {
      "${name}-apk" = [
        "${name}-apk"
        "${name}-apk-signs"
      ];
    };
  commands = lib.optionalAttrs (has "macos") { "${name}-macos" = macos; };

  # Nix reads JSON alone.
  generated = [
    {
      path = "${at}/pubspec.lock.json";
      from = pkgs.runCommandLocal "pubspec.lock.json" { nativeBuildInputs = [ pkgs.yq ]; } ''
        yq . ${src + "/pubspec.lock"} >"$out"
      '';
      how = "file";
    }
  ];
  afterwards = ''
    ${lib.getExe lay}
  ''
  + lib.optionalString generatesCode ''
    (
      cd ${lib.escapeShellArg at}
      ${flutterSdk}/bin/flutter pub get
      ${flutterSdk}/bin/dart run build_runner build
    )
  ''
  # `pub get` writes the version of a package that lies beside this one into its lock file.
  + ''
    (
      cd ${lib.escapeShellArg at}
      ${lockAsJson}
    )
  '';
  deps = ''
    (
      cd ${lib.escapeShellArg at}
      ${flutterSdk}/bin/flutter pub get
      ${lockAsJson}
    )
  ''
  # What Gradle fetches goes by the packages, so it is read once their lock file is written.
  + lib.optionalString (has "android") ''
    nix run ".#gradle.${name}"
  '';
  gradle = lib.optionalAttrs (has "android") {
    # Google writes its lists of all versions there are anew every few weeks, so that their hashes would soon
    # be wrong. Only lint asks for them, and does without.
    ${name} = pkgs.writeShellScriptBin "gradle-lock" ''
      set -euo pipefail
      ${apk.mitmCache.updateScript}
      lock=${lib.escapeShellArg "${gradleAt}/deps.json"}
      ${lib.getExe pkgs.jq} --indent 1 'with_entries(.value |=
        if type == "object" then
          with_entries(select(.key | test("(^|/)(group-index|master-index|index/snapshot)$") | not))
        else . end) | with_entries(select(.value != {}))' "$lock" >"$lock.new"
      mv "$lock.new" "$lock"
    '';
  };
  shell = [ flutterSdk ];
}
