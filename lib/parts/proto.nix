# proto { src; }: the project's own contract. `src` is the folder that its imports start from, with a
# buf.yaml if it has rules of its own.
{
  lib,
  pkgs,
  system,
  protocol,
  protoc-gen-dart-adt,
  ...
}:
{
  src,
  # An image of the version that is in use (`buf build -o`), which this one must not break.
  released ? null,
}:
name: {
  value = {
    outPath = "${src}";
    inherit src;
    dart = protocol.dart {
      inherit pkgs name src;
      generator = protoc-gen-dart-adt.packages.${system}.default;
    };
  };
  checks.${name} = pkgs.runCommandLocal name { nativeBuildInputs = [ pkgs.buf ]; } ''
    export HOME=$TMPDIR
    cd ${src}
    buf lint
    buf build -o /dev/null
    ${lib.optionalString (released != null) "buf breaking --against ${released}"}
    touch $out
  '';
  # It takes one file at a time.
  format.proto = {
    files = [ "*.proto" ];
    run = "-n 1 buf format --write";
    tools = [ pkgs.buf ];
  };
  shell = [ pkgs.buf ];
}
