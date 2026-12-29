# committed { "path" = file; }: files that are made and also committed. `generate` writes them, and
# the check `generated` compares them.
{ lib, ... }:
files: _: {
  value = files;
  generated = lib.mapAttrsToList (path: from: {
    inherit path from;
    how = "whole";
  }) files;
}
