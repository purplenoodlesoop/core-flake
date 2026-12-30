# An app for Android as a package: built without the network, from a lock file of what Gradle
# fetches, and without a key.
{
  pkgs,
  nixpkgs,
  kelp,
}:
let
  inherit (pkgs) lib;

  # Without what it has for a Linux desktop, a whole compiler among it.
  flutter = pkgs.flutter.override {
    supportedTargetFlutterPlatforms = [
      "universal"
      "android"
    ];
  };

  # The licence of the SDK is accepted here, and not by whoever builds.
  androidPkgs = import nixpkgs {
    inherit (pkgs.stdenv.hostPlatform) system;
    config = {
      allowUnfree = true;
      android_sdk.accept_license = true;
    };
  };

  # patchelf 0.19.2 breaks the ninja of Android's cmake (NixOS/nixpkgs#577387), so an older one adapts
  # the packages where nixpkgs has that one.
  compose =
    if androidPkgs.patchelf.version != "0.19.2" then
      androidPkgs.androidenv.composeAndroidPackages
    else
      androidPkgs.androidenv.composeAndroidPackages.override {
        callPackage = androidPkgs.newScope {
          autoPatchelfHook = androidPkgs.makeSetupHook {
            name = "auto-patchelf-hook-with-older-patchelf";
            propagatedBuildInputs = [
              (androidPkgs.patchelf.overrideAttrs (
                after: _: {
                  version = "0.15.2";
                  src = androidPkgs.fetchurl {
                    url = "https://github.com/NixOS/patchelf/releases/download/${after.version}/patchelf-${after.version}.tar.bz2";
                    hash = "sha256-F3RfVkFZyOIo/EEtplogSLhGxLa0Igt3y/IkFuAvLXw=";
                  };
                }
              ))
              androidPkgs.autoPatchelfHook
            ];
          } (androidPkgs.writeText "nothing.sh" "");
        };
      };

  # What the pinned Flutter asks for (`ndkVersion` and `compileSdkVersion` in its
  # FlutterExtension.kt), and the older and newer platforms that plugins are compiled against. The SDK
  # is read-only, so that what is not here cannot be fetched later.
  ndkVersion = "28.2.13676358";
  buildTools = "36.0.0";
  composed = compose {
    platformVersions = [
      "34"
      "35"
      "36"
      "37.0"
    ];
    buildToolsVersions = [
      "35.0.0"
      buildTools
    ];
    includeNDK = true;
    ndkVersions = [ ndkVersion ];
    includeCmake = true;
    cmakeVersions = [ "3.22.1" ];
    includeEmulator = false;
    includeSystemImages = false;
  };
  sdk = "${composed.androidsdk}/libexec/android-sdk";

  # Writes another number into a manifest, and is built only for an APK.
  program =
    (kelp.lib.project {
      src = ../packages/numbered;
      main = "Main";
      systems = [ pkgs.stdenv.hostPlatform.system ];
    }).packages.${pkgs.stdenv.hostPlatform.system}.default;

  jdk = pkgs.jdk17;
  gradle = pkgs.gradle_9;

  # Flutter's own Gradle plugin would sign with a key that it makes for debugging, and take along what
  # plugins have for processors that the app itself is not built for.
  settings =
    platforms:
    pkgs.writeText "settings.gradle" ''
      settingsEvaluated { settings ->
        settings.buildCache.local.directory = new File(System.getenv("NIX_BUILD_TOP"), "gradle-results")
      }
      allprojects {
        plugins.withId("com.android.application") {
          extensions.getByName("androidComponents").finalizeDsl({ app ->
            app.buildTypes.getByName("release").signingConfig = null
            app.defaultConfig.ndk.abiFilters.clear()
            app.defaultConfig.ndk.abiFilters.addAll(${
              builtins.toJSON (
                map (
                  platform:
                  {
                    android-arm = "armeabi-v7a";
                    android-arm64 = "arm64-v8a";
                    android-x64 = "x86_64";
                  }
                  .${platform}
                ) platforms
              )
            })
          } as org.gradle.api.Action)
        }
      }
    '';

  prepareOwn = ''
    # Flutter wants a wrapper to be there, and does not run it.
    printf '#!%s\nexit 1\n' ${pkgs.runtimeShell} >android/gradlew
    chmod +x android/gradlew
    flutter build apk --release --config-only

    # Gradle writes beside the sources of a plugin.
    if [ -e .flutter-plugins-dependencies ]; then
      plugins="$NIX_BUILD_TOP/plugins"
      mkdir -p "$plugins"
      jq -r '.plugins.android[] | "\(.name)\t\(.path)"' .flutter-plugins-dependencies |
        while IFS=$'\t' read -r plugin path; do
          cp -rL "$path" "$plugins/$plugin"
          chmod -R u+w "$plugins/$plugin"
        done
      jq --arg plugins "$plugins" \
        '.plugins.android |= map(.path = "\($plugins)/\(.name)/")' \
        .flutter-plugins-dependencies >"$NIX_BUILD_TOP/plugins.json"
      mv "$NIX_BUILD_TOP/plugins.json" .flutter-plugins-dependencies
    fi
  '';

  # Pub's packages that come with an SDK.
  fromSdk =
    roots: name:
    pkgs.runCommandLocal "flutter-sdk-${name}" { passthru.packageRoot = "."; } ''
      for root in ${lib.escapeShellArgs roots}; do
        if [ -d "$root/${name}" ]; then
          ln -s "$root/${name}" "$out"
          exit 0
        fi
      done
      echo "The SDK has no package ${name}." >&2
      exit 1
    '';
in
{
  inherit
    composed
    sdk
    ndkVersion
    jdk
    ;

  # Passes when Android's own tool signs the APK, with a key for this alone, and then finds it whole.
  signs =
    { name, apk }:
    pkgs.runCommand "${name}-apk-signs"
      {
        nativeBuildInputs = [
          pkgs.apksigner
          jdk
        ];
      }
      ''
        keytool -genkeypair -keystore keystore -storepass check-password -alias check \
          -keyalg RSA -keysize 2048 -validity 1 -dname CN=check
        apksigner sign --ks keystore --ks-pass pass:check-password --out signed.apk ${apk}/${name}.apk
        apksigner verify --print-certs signed.apk | tee "$out"
        grep -q "CN=check" "$out"
      '';

  # An APK under another number, by which Android compares two builds. That is all that a release differs in
  # from what was tested, and no reason to build the app again.
  numbered =
    {
      name,
      apk,
      number,
    }:
    pkgs.runCommand "${name}-apk-${toString number}"
      {
        nativeBuildInputs = [
          program
          pkgs.unzip
          pkgs.zip
        ];
        tools = "${
          lib.findFirst (
            tools: tools.version == buildTools
          ) (throw "core-flake: no build tools") composed.build-tools
        }/libexec/android-sdk/build-tools/${buildTools}";
      }
      ''
        mkdir "$out"
        # The manifest keeps its time and its place, and no other entry is packed again.
        export TZ=UTC
        manifest=AndroidManifest.xml
        unzip -q ${apk}/${name}.apk "$manifest"
        numbered "$manifest" ${toString number} other.xml
        touch -r "$manifest" other.xml
        mv other.xml "$manifest"
        install -m644 ${apk}/${name}.apk made.apk
        zip -q -X made.apk "$manifest"
        # As Gradle does it: Android maps libraries into memory from the file.
        "$tools/zipalign" -P 16 4 made.apk "$out/${name}.apk"

        # Entry by entry: what it is called, how it is packed, how large it is so, its time and its checksum.
        for each in ${apk} "$out"; do
          unzip -v "$each/${name}.apk" |
            awk 'NF >= 8 { if ($8 == "AndroidManifest.xml") $1 = $3 = $4 = $7 = ""; print }' >"$(basename "$each").entries"
          unzip -p "$each/${name}.apk" -x "$manifest" >"$(basename "$each").content"
        done
        grep "$manifest" "$(basename "$out").entries"
        diff "$(basename ${apk}).entries" "$(basename "$out").entries"
        cmp "$(basename ${apk}).content" "$(basename "$out").content"

        for each in ${apk} "$out"; do
          "$tools/aapt2" dump badging "$each/${name}.apk" >"$(basename "$each").txt"
        done
        grep "^package: .* versionCode='${toString number}'" "$(basename "$out").txt"
        diff <(sed "s/versionCode='[0-9]*'//" "$(basename ${apk}).txt") \
          <(sed "s/versionCode='[0-9]*'//" "$(basename "$out").txt")
      '';

  apk =
    {
      name,
      # `src`, and `sourceRoot` where the app is one folder of it.
      source,
      # The same without the app's own Dart code, which changes most often. What Gradle makes of that, its
      # plugins and those of the app, is kept by itself.
      bare,
      # Where the Gradle project is, seen from the app. One that is not the app's own `android` has the app
      # as a part of it, and Flutter does not prepare it.
      project ? "android",
      # pubspec.lock as JSON.
      lock,
      # The lock file of Gradle's dependencies, in the source.
      gradleLock,
      # The processors it is for.
      platforms ? [ "android-arm64" ],
      # What the Dart code reads with `String.fromEnvironment`, and variables for Gradle.
      defines ? { },
      env ? { },
      # A shell command that runs in the app before it is built.
      prepare ? "",
      customSourceBuilders ? { },
    }:
    let
      build =
        {
          source,
          # What was kept of the build without the app's own code.
          before ? null,
          keeps ? false,
        }:
        (pkgs.buildDartApplication.override { dart = flutter; }) (
          finalAttrs:
          source
          // {
            pname = "${name}-apk${lib.optionalString keeps "-before"}";
            version = "0";
            inherit customSourceBuilders;

            pubspecLock = lib.importJSON lock;
            sdkSourceBuilders = {
              flutter = fromSdk [
                "${flutter}/packages"
                "${flutter}/bin/cache/pkg"
              ];
              dart = fromSdk [ "${flutter.dart}/pkg" ];
            };
            sdkSetupScript = ''
              export HOME="$NIX_BUILD_TOP"
              flutter config --no-analytics >/dev/null 2>&1
            '';

            nativeBuildInputs = [
              gradle
              pkgs.jq
            ];

            mitmCache = gradle.fetchDeps {
              pkg = finalAttrs.finalPackage;
              data = gradleLock;
              useBwrap = false;
            };

            env = env // {
              ANDROID_HOME = sdk;
              ANDROID_SDK_ROOT = sdk;
              JAVA_HOME = "${jdk}";
              NIX_AAPT2_BINARY_PATH = "${sdk}/build-tools/${buildTools}/aapt2";
            };

            gradleFlags = [
              "-Dorg.gradle.java.home=${jdk}"
              "-Pandroid.aapt2FromMavenOverride=${sdk}/build-tools/${buildTools}/aapt2"
              "-Pkotlin.compiler.execution.strategy=in-process"
              "-Ptarget-platform=${lib.concatStringsSep "," platforms}"
              "-Ptree-shake-icons=true"
              "--init-script=${settings platforms}"
              "--build-cache"
            ];

            gradleBuildTask = "assembleRelease";
            gradleUpdateTask = "assembleRelease";
            enableParallelBuilding = false;
            enableParallelUpdating = false;

            preBuild = ''
              ${prepare}
              gradleFlagsArray+=(
                "--project-cache-dir=$NIX_BUILD_TOP/gradle-project"
                "-Pkotlin.project.persistent.dir=$NIX_BUILD_TOP/kotlin"
                # The app's own settings are for a machine that does nothing else.
                "-Dorg.gradle.jvmargs=-Xmx3G -XX:MaxMetaspaceSize=1G -XX:ReservedCodeCacheSize=256m"
              )
              defines=()
              for define in ${
                lib.escapeShellArgs (lib.mapAttrsToList (define: value: "${define}=${value}") defines)
              }; do
                defines+=("$(printf %s "$define" | base64 --wrap 0)")
              done
              if [ "''${#defines[@]}" != 0 ]; then
                gradleFlagsArray+=("-Pdart-defines=$(IFS=,; echo "''${defines[*]}")")
              fi
              ${
                if project == "android" then
                  prepareOwn
                else
                  ''
                    # Only the app's own folder may be written to from the start.
                    chmod -R u+w ./${lib.concatMapStrings (_: "../") (lib.tail (lib.splitString "/" source.sourceRoot))}
                    version=$(sed -n 's/^version: *//p' pubspec.yaml)
                    printf '%s\n' "flutter.sdk=${flutter}" "sdk.dir=${sdk}" "flutter.versionName=''${version%+*}" \
                      flutter.versionCode=1 >${project}/local.properties
                  ''
              }
              ${lib.optionalString (before != null) ''
                cp -r --no-preserve=mode ${before}/results "$NIX_BUILD_TOP/gradle-results"
                mkdir -p .dart_tool/hooks_runner
                cp -r --no-preserve=mode ${before}/hooks/. .dart_tool/hooks_runner/
              ''}
              app=$PWD
              cd ${project}
            '';
            postBuild = ''cd "$app"'';

            dontDartBuild = true;
            dontDartInstall = true;
            # It is for a phone, and nothing in it is for this machine.
            dontFixup = true;
            installPhase = ''
              runHook preInstall
            ''
            + (
              if keeps then
                ''
                  mkdir -p "$out/hooks"
                  mv "$NIX_BUILD_TOP/gradle-results" "$out/results"
                  if [ -e .dart_tool/hooks_runner ]; then mv .dart_tool/hooks_runner/* "$out/hooks/"; fi
                  find "$out" \( -name '*.lock' -o -name gc.properties \) -delete
                ''
              else
                ''
                  install -Dm644 ${
                    if project == "android" then "build/app/outputs" else "${project}/app/build/outputs"
                  }/apk/release/app-release-unsigned.apk "$out/${name}.apk"
                ''
            )
            + "runHook postInstall";
          }
        );
      warm = build {
        source = bare;
        keeps = true;
      };
    in
    build {
      inherit source;
      before = warm;
    }
    // {
      inherit warm;
      # What writes the lock file has to ask for everything that Gradle fetches.
      inherit (build { inherit source; }) mitmCache;
    };
}
