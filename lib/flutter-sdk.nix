# `flutter` and `dart` for the working tree.
{
  lib,
  pkgs,
  # What apps are built for there; null for all that the machine can.
  platforms ? null,
}:
let
  flutter =
    if platforms == null then
      pkgs.flutter
    else
      pkgs.flutter.override { supportedTargetFlutterPlatforms = [ "universal" ] ++ platforms; };

  # Flutter's build for macOS thins FlutterMacOS.framework where it lies, which in the store is
  # read-only. So on a Mac the SDK is a writable copy, under the name of the store path that it is of.
  prepare = pkgs.writeShellApplication {
    name = "flutter-root";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.rsync
    ];
    text = ''
      copy="''${XDG_CACHE_HOME:-$HOME/.cache}/core-flake/flutter/${baseNameOf flutter.outPath}"
      if [ ! -d "$copy" ]; then
        echo "Copying the Flutter SDK into $copy" >&2
        staging="$copy.staging.$$"
        trap 'rm -rf "$staging"' EXIT
        mkdir -p "$staging"
        # The links into the store are followed, and those within a framework stay: codesign refuses a
        # framework without them.
        rsync --archive --copy-unsafe-links --chmod=Du+rwx,Fu+rw ${flutter}/ "$staging/"
        rm -f "$staging/bin/dart"
        ln -s cache/dart-sdk/bin/dart "$staging/bin/dart"
        # Another one may have been quicker.
        [ -d "$copy" ] || mv "$staging" "$copy"
      fi
      printf %s "$copy"
    '';
  };
  through =
    program:
    pkgs.writeShellScriptBin program ''
      FLUTTER_ROOT=$(${lib.getExe prepare}) || exit
      export FLUTTER_ROOT
      exec ${flutter}/bin/${program} "$@"
    '';
in
if pkgs.stdenv.hostPlatform.isDarwin then
  pkgs.symlinkJoin {
    name = "flutter-${flutter.version}";
    paths =
      map through [
        "flutter"
        "dart"
      ]
      # For what Xcode is asked without Flutter: FLUTTER_ROOT=$(flutter-root).
      ++ [ prepare ];
  }
else
  flutter
