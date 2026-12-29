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

  # A change of one platform's folder is nothing to the other builds.
  sourceFor =
    target:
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
          && !(lib.elem (lib.removePrefix "${toString src}/" (toString path)) others);
      };
    in
    pkgs.runCommandLocal "${name}-source" { } ''
      cp -r ${tree} "$out"
      chmod -R u+w "$out"
      ${lib.concatStrings (
        lib.mapAttrsToList
          (
            path: file:
            let
              into = "\"$out\"/${lib.escapeShellArg path}";
            in
            ''
              rm -rf ${into}
              mkdir -p "$(dirname ${into})"
              cp -r ${file} ${into}
            ''
          )
          (
            lib.filterAttrs (
              path: _:
              lib.elem (platformOf path) [
                null
                target
              ]
            ) laid
          )
      )}
    '';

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

  tests = build {
    pname = "${name}-tests";
    src = sourceFor null;
    # The one that needs no desktop, so that it is the same on Linux and on a Mac.
    targetFlutterPlatform = "web";
    # Packages may compile a library for the machine that runs the tests, and ask Xcode for its SDK. Dart
    # lets hardly a variable through to them, so that the answer has to be in the program.
    nativeBuildInputs = lib.optional pkgs.stdenv.hostPlatform.isDarwin (
      pkgs.writeShellScriptBin "xcrun" ''
        DEVELOPER_DIR=${pkgs.apple-sdk} exec ${pkgs.xcbuild.xcrun}/bin/xcrun "$@"
      ''
    );
    buildPhase = ''
      runHook preBuild
      ${lib.optionalString (libraries != [ ]) ''
        export ${
          if pkgs.stdenv.hostPlatform.isDarwin then "DYLD_LIBRARY_PATH" else "LD_LIBRARY_PATH"
        }=${lib.makeLibraryPath libraries}
      ''}
      # Here and not with the format of the tree, since it goes by the app's version of Dart.
      find . -regex './\(lib\|test\|tool\|bin\)/.*\.dart' -not -path './lib/gen/*' -print0 |
        xargs -0 -r dart format --output=none --set-exit-if-changed
      dart analyze
      if [ -d test ]; then flutter test --no-pub --reporter expanded; fi
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      touch "$out"
      runHook postInstall
    '';
  };

  linux = build {
    src = sourceFor "linux";
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = libraries;
    runtimeDependencies = libraries;
    flutterBuildFlags = defineFlags;
    meta.platforms = lib.platforms.linux;
  };

  web = build {
    pname = "${name}-web";
    src = sourceFor "web";
    targetFlutterPlatform = "web";
    flutterBuildFlags = [
      "--wasm"
      "--no-web-resources-cdn"
    ]
    ++ defineFlags;
  };

  # A lock file that is not there yet is empty, so that `deps` can write the first one.
  gradleLock = src + "/android/deps.json";
  apkWith =
    number:
    android.apk {
      inherit
        name
        defines
        customSourceBuilders
        number
        ;
      src = sourceFor "android";
      lock = lockJson;
      gradleLock =
        if builtins.pathExists gradleLock then
          gradleLock
        else
          throw "core-flake: ${at}/android/deps.json is not there yet: echo '{}' > ${at}/android/deps.json, git add it, and nix run .#deps -- ${name}";
    };
  # A release has a number that grows, the time of the commit, and is built only for that: each commit
  # would build another APK otherwise.
  apk = apkWith null // {
    numbered = apkWith (inputs.self.lastModified or 1);
  };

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
    // lib.optionalAttrs (has "android" && system == "x86_64-linux") { inherit apk; };
  packages = lib.mapAttrs' (target: lib.nameValuePair "${name}-${target}") built;

  generatesCode = lock.packages ? build_runner;
in
{
  value =
    lib.genAttrs [ "linux" "web" "apk" ] absent
    // built
    // {
      inherit tests lay;
    };
  inherit packages;
  checks = packages // {
    ${name} = tests;
  };
  jobs = lib.mapAttrs (check: _: [ check ]) (packages // { ${name} = tests; });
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
  '';
  deps = ''
    (
      cd ${lib.escapeShellArg at}
      ${flutterSdk}/bin/flutter pub get
      ${lib.getExe pkgs.yq} . pubspec.lock >pubspec.lock.json
    )
  ''
  # What Gradle fetches goes by the packages, so it is read once their lock file is written.
  + lib.optionalString (has "android") ''
    nix run ".#gradle.${name}"
  '';
  gradle = lib.optionalAttrs (has "android") {
    ${name} = pkgs.writeShellScriptBin "gradle-lock" "exec ${(apkWith null).mitmCache.updateScript}";
  };
  shell = [ flutterSdk ];
}
