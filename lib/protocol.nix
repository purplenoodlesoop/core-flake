# Contracts in protobuf: which files there are, and the code that is made from them. Reading a folder
# of the source is no import-from-derivation.
{ lib }:
let
  filesOf =
    src:
    let
      below = "${toString src}/";
    in
    map (file: builtins.unsafeDiscardStringContext (lib.removePrefix below (toString file))) (
      lib.filter (file: lib.hasSuffix ".proto" (toString file)) (lib.filesystem.listFilesRecursive src)
    );
in
{
  inherit filesOf;

  dart =
    {
      pkgs,
      generator,
      name,
      src,
    }:
    pkgs.runCommand "${name}-dart"
      {
        nativeBuildInputs = [
          pkgs.protobuf
          generator
        ];
      }
      ''
        mkdir "$out"
        cd ${src}
        # The generated code imports Google's own messages from beside itself.
        google=$(grep -rhoE '"google/protobuf/[a-z_]+\.proto"' . | tr -d '"' | sort -u || true)
        # shellcheck disable=SC2086
        protoc --plugin=protoc-gen-dart=${lib.getExe' generator "protoc-gen-dart"} \
          --dart_out=grpc:"$out" -I . -I ${pkgs.protobuf}/include \
          ${lib.escapeShellArgs (filesOf src)} $google
      '';

  kelp =
    {
      # Those that Kelp was made with.
      pkgs,
      kelp,
      generator,
      name,
      src,
      types,
    }:
    pkgs.runCommandLocal "${name}-messages"
      {
        nativeBuildInputs = [
          pkgs.protobuf
          kelp
          generator
        ];
      }
      ''
        mkdir "$out"
        cd ${src}
        protoc -I . -I ${pkgs.protobuf}/include --kelp_out="$out" \
          ${lib.optionalString (types != null) "--kelp_opt=types=${types}"} \
          ${lib.escapeShellArgs (filesOf src)}
        kelp fmt "$out"
      '';
}
