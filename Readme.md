# core-flake

You say what a project consists of: a contract, a program in Kelp, an app in Flutter, a machine test, a
command. Its packages, checks, formatting, generated code, lock files, CI and releases follow from that.

```nix
{
  inputs.core-flake.url = "github:purplenoodlesoop/core-flake";

  outputs =
    inputs:
    inputs.core-flake.lib.project {
      inherit inputs;
      parts = [ ./nix/greeter.nix ];
    };
}
```

```nix
# nix/greeter.nix
{ proto, kelp, flutter, parts, ... }:
{
  contract = proto { src = ../proto; };

  greeter = kelp {
    src = ../server;
    main = "Main";
    messages = parts.contract;
  };

  app = flutter {
    src = ../app;
    targets = [ "android" "web" ];
    messages = parts.contract;
  };
}
```

A file of parts is a function from what it uses to the parts it has. The name on the left is the name
everywhere: the package, the check, the command, the job of CI. A new project with one Kelp program:
`nix flake init -t github:purplenoodlesoop/core-flake`. Every kind of part stands once in
[`example/`](./example).

## Commands, the same in every project

| | |
|---|---|
| `nix build .#name`, `nix run .#name` | One part |
| `nix flake check` | Everything |
| `nix fmt` | Formats every language of the project |
| `nix run .#generate` | Writes all generated files into the tree |
| `nix run .#deps` | Brings the lock files up to date: Go's, Dart's, Gradle's. `-- name` does one part |
| `nix develop` | The tools, without the tasks |
| `nix flake show` | What there is, the commands with their description |

Kelp's own commands are where its guide says: `.#check`, `.#test.<Module>`, `.#doc`, `.#bench.<Module>`. In a
project with two Kelp parts the part's name comes first.

## The project

| Setting | |
|---|---|
| `inputs` | The flake's inputs, with `self` |
| `parts` | Files of parts |
| `nixos` | The project's module for NixOS, which becomes `nixosModules.default` |
| `home` | The one for home-manager, `homeManagerModules.default` |
| `format` | Formatters of languages that no part brings: `pkgs: { haskell = { files = "*.hs"; run = "fourmolu --mode inplace"; tools = [ pkgs.fourmolu ]; }; }`. `rules` are the files that tell one its rules, by their paths |
| `ci` | `{ }` for GitHub's machines, `{ runner = "name"; }` for the project's own, `null` for no workflow. `branch` is the one that is checked and released from, if it is not `main`, and `branches` has patterns of others that are checked |
| `systems` | aarch64-darwin, aarch64-linux and x86_64-linux, unless it says otherwise |
| `flake` | What else a flake may say: `lib`, `templates` |

A module is a file `own: { config, lib, pkgs, ... }: { ... }`. `own pkgs` is what the project has for that
machine, so an option's default is `(own pkgs).greeter`.

## The parts

A file may ask for the kinds below, for the finished `parts`, and for `pkgs`, `lib`, `system` and `inputs`.
**Any derivation is a part as well**: a package, and the check that it builds.

### `proto { src; }`

The project's own contract. `src` is the folder that its imports start from, with a `buf.yaml` if it has
rules of its own. The check is `buf lint`, and with `released`, an image of the version in use, that
nothing in it breaks. `parts.name.dart` is its code for Dart.

### `kelp { src; main; }`

Programs in Kelp. Every setting not named here goes to
[`kelp.lib.project`](https://github.com/purplenoodlesoop/kelp) as it is. Each test is a check, `name-Module.test`.

| | |
|---|---|
| `messages` | A contract, `parts.contract` or a folder of `.proto` files. Its modules are committed; `generate` writes them and a check compares them. The folders they lie in are the generator's alone |
| `types` | The file that names types of the project for the messages |
| `testedOn` | `"linux"` or `"darwin"`, where some modules compile only there. The programs are built anywhere |

`parts.name.programs` has each program by its name. What is tested is what is installed.

### `flutter { src; targets; }`

An app, or without `targets` a package. The check `name` is its format, analysis and tests.

| Target | |
|---|---|
| `"linux"` | The package `name-linux` |
| `"web"` | The package `name-web` |
| `"android"` | The package `name-apk`, on x86_64-linux, built without the network and without a key |
| `"macos"` | The command `nix run .#name-macos`, since Xcode belongs to a machine |

| | |
|---|---|
| `messages` | A contract, whose code for Dart is laid into `lib/gen` and not committed |
| `files` | `{ "place/in/app" = file; }`, laid into the app before each build. What lies in a platform's folder is for that one alone |
| `patches` | `{ package = "script"; }`: packages of pub that need a change |
| `defines` | What the code reads with `String.fromEnvironment` |
| `libraries` | C libraries that the app and its tests load |
| `packages` | Other parts of this kind that it depends on by their path |
| `gradleProject` | The folder of the Gradle project, where that is an Android app of its own around this one and not the folder `android` |
| `processors` | Those that an APK is for, `[ "android-arm64" ]` unless it says otherwise. Flutter has `"android-arm"` and `"android-x64"` too |
| `beforeTests` | A script that runs in the package right before its tests, in the same shell |
| `testParts` | How many jobs of CI its tests are spread over, by their files. `beforeTests` finds in `$part` which one it is in |

`pubspec.lock.json` and `android/deps.json` are the lock files that Nix reads, and `deps` writes both. The
first `android/deps.json` is `{}`. A task that needs Flutter in the working tree has `flutter.sdk` among its
`tools`, which on a Mac is a copy that Xcode's build may write to, and `parts.name.lay`, whose program `lay-name`
puts the bindings and `files` there. `flutter.sdkFor [ "macos" ]` is the same for some platforms alone, and gigabytes smaller. For what Xcode is asked directly, `flutter-root` prints where that copy is.
`flutter.ndk` has Android's compilers, for a library that the app brings along.

### `machine { nodes; testScript; }`

A test on virtual machines, as nixpkgs' `runNixOSTest` takes it. It is there on Linux and has a job of its
own. Several share one with `job = "machines";`: its programs are then built once, and the tests run one
after another.

### `check { run; }`

Any other check: it passes when `run` does. `tools` are on its PATH, and `job` is the job of CI for a slow
one.

### `task { about; run; }`

A command for people, `nix run .#name`. It starts at the root of the project, strict, with `tools` on its
PATH; where the caller stood is `$OLDPWD`. A task that uses another has it among its `tools`: `parts.other`.
With `on = "darwin"` or `"linux"` it refuses elsewhere and says why.

### `job { system; }`

A job of CI on a machine of another kind, since all else is checked on x86_64-linux. It builds the `checks` and
then runs the commands in `runs`, by their names: `job { system = "aarch64-darwin"; runs = [ "test" ]; }`.
`machine` is what `runs-on` says, where one of GitHub's usual machines will not do.

### `committed { "path" = file; }`

Files that are made and also committed. `generate` writes them, and the check `generated` compares them.

### `release { files; }`

What is published on GitHub, by its name there. With `on = "main"`, which is the default, the release `name`
always has what was built from the newest commit, and nothing happens when what its files are made
of did not change. With `on = "tag"` each tag `v...` gets a release with the files of every system, an early
one if the tag has a hyphen. With `on = "hand"` it is as on main, but CI has no job for it: whoever holds the
key runs `nix run .#name`, and what else was put into the release stays there.

An APK is signed when it is published and has the time of the commit as its number. The key is a folder
that `SIGNING` names, with `keystore.jks` and `password`. On GitHub it is made of the secrets
`SIGNING_KEYSTORE`, the keystore in base64, and `SIGNING_PASSWORD`. A project that has them by other names
says so: `ci.signing = { keystore = "NAME"; password = "NAME"; }`.

## CI

`generate` writes `.github/workflows/ci.yml`. Each machine, each app and each of its packages, and the release
builds of a Kelp part have a job of their own; all else is the job `checks`. What a run built and no public
cache has is kept, so the next run builds only what changed. An APK is built in two steps, the second of which
has only the Dart code of the app itself.

Nothing is checked twice either: a job that passed says so by its derivation, with what it built, and no later run
repeats it, on whatever branch, nor on main after a merge. A tag, and a run that somebody starts, take nobody's word
and test on all machines again. A release takes its APK from the job that checked it, by the same derivation, be it in
this run or in the one that it passed in, and fails where there is none.

The workflow calls core-flake at the revision in the project's `flake.lock`, so after `nix flake update
core-flake` comes `nix run .#generate`.

## One input

core-flake brings nixpkgs, Kelp and the generator for Dart, in versions that its example was built with. So a
project has one input for them, and moves to the newest Kelp by `nix flake update`. One that has to be ahead
says `inputs.core-flake.inputs.kelp.url = "..."`. Another input's nixpkgs follows with
`inputs.nixpkgs.follows = "core-flake/nixpkgs"`.

Nix takes the address of a binary cache only from the project's own `flake.nix`, so the lines for Kelp's
stand there: see [`template/flake.nix`](./template/flake.nix).

## What holds without being written

- What is built is checked.
- A part that cannot be on a system is not there.
- Two parts of one name are an error, and so are a setting, a tool or a target that nobody knows.

## Before

`lib.evalFlake` and the modules `tasks`, `compose` and `ci` are what there was before. They stay until the last
project has been converted, and get nothing new.
