# core-flake

## Creating from a template 

## CI

The module `ci` puts the checks into parts, and `.github/workflows/check.yml` runs each part in a job
of its own. What a run built and no public cache has is kept, so the next run builds only what changed.

```nix
perSystem = {
  imports = with nixosModules; [ tasks ci ];
  # All other checks are the part `rest`.
  ci.parts.machines = [ "server-vm" ];
};
```

```yaml
jobs:
  check:
    uses: purplenoodlesoop/core-flake/.github/workflows/check.yml@<commit>
    with:
      parts: '["machines", "rest"]'
```

`nix run .#ci -- rest /tmp/built` does the same from a terminal.
