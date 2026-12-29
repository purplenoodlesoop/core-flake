{
  description = "Every kind of part, once";

  inputs.core-flake.url = "github:purplenoodlesoop/core-flake";

  outputs =
    inputs:
    inputs.core-flake.lib.project {
      inherit inputs;
      parts = [ ./nix/parts.nix ];
      nixos = ./nix/module.nix;
      # No workflow, since GitHub looks for one at the root of the repository alone.
      ci = null;
    };
}
