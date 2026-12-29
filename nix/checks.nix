# core-flake is tried on its example, which has every kind of part, and on the template.
{
  check,
  lib,
  pkgs,
  system,
  inputs,
  ...
}:
let
  outputsOf =
    folder:
    let
      self =
        (import (folder + "/flake.nix")).outputs {
          inherit self;
          core-flake = inputs.self;
        }
        // {
          outPath = folder;
          lastModified = 1;
        };
    in
    self;
  example = outputsOf ../example;
  program = name: example.apps.${system}.${name}.program;

  checksOf =
    prefix: outputs:
    lib.mapAttrs' (
      name: made:
      lib.nameValuePair "${prefix}-${name}" (check {
        run = "ln -s ${made} $out";
        job =
          if lib.hasPrefix "app" name then
            "${prefix}-${name}"
          else if name == "service" then
            "${prefix}-machine"
          else
            null;
      })
    ) outputs.checks.${system};

  inherit (inputs.self.lib) project evalFlake;

  # An app that is the whole repository.
  alone = project {
    inputs.self.outPath = ../example/app;
    ci = null;
    parts = [
      (
        { flutter, ... }:
        {
          app = flutter {
            src = ../example/app;
            messages = ../example/proto;
          };
        }
      )
    ];
  };
  refuses =
    settings:
    let
      made = project (
        {
          inputs.self.outPath = ../example;
          ci = null;
        }
        // settings
      );
    in
    !(builtins.tryEval (
      builtins.deepSeq [
        (lib.mapAttrsToList (_: made: made.outPath) made.checks.${system})
        (lib.mapAttrsToList (_: made: made.program) made.apps.${system})
      ] true
    )).success;
  some = _: { some = pkgs.hello; };
  wrong = lib.attrNames (
    lib.filterAttrs (_: refused: !refused) {
      "two parts of one name" = refuses {
        parts = [
          some
          some
        ];
      };
      "a name that every project has" = refuses { parts = [ (_: { format = pkgs.hello; }) ]; };
      "what is no part" = refuses { parts = [ (_: { some = "text"; }) ]; };
      "a tool that is not there" = refuses { parts = [ ({ kepl, ... }: { some = kepl; }) ]; };
      "a machine that nobody has" = refuses {
        parts = [
          (
            { task, ... }:
            {
              some = task {
                about = "";
                run = "";
                on = "windows";
              };
            }
          )
        ];
      };
      "a target that nobody has" = refuses {
        parts = [
          (
            { flutter, ... }:
            {
              some = flutter {
                src = ../example/app;
                targets = [ "fuchsia" ];
              };
            }
          )
        ];
      };
      "a system that no part is tested on" = refuses {
        parts = [
          (
            { kelp, ... }:
            {
              some = kelp {
                src = ../example/server;
                main = "Main";
                testedOn = "windows";
              };
            }
          )
        ];
      };
      "how long tests take" = refuses {
        parts = [
          (
            { kelp, ... }:
            {
              some = kelp {
                src = ../example/server;
                main = "Main";
                releaseJobs = 2;
              };
            }
          )
        ];
      };
      "an output that follows from the parts" = refuses {
        parts = [ some ];
        flake.packages = { };
      };
    }
  );

  old = evalFlake {
    perSystem = {
      imports = [
        inputs.self.nixosModules.tasks
        inputs.self.nixosModules.ci
      ];
      tasks.hello = {
        description = "Say hello";
        body = "echo hello";
      };
      flake.packages.some = pkgs.hello;
      flake.output.checks.some = pkgs.hello;
      ci.parts.slow = [ "some" ];
    };
    topLevel.lib.answer = 42;
  };

  workflow =
    settings:
    pkgs.writeText "ci.yml" (
      import ../lib/workflow.nix {
        inherit lib;
        core.rev = "0123456789012345678901234567890123456789";
        own = false;
        each.x86_64-linux = {
          jobNames = [
            "app-apk"
            "checks"
          ];
          elsewhere = {
            mac = {
              machine = "macos-15";
              runs = [ "test" ];
            };
          };
          releases = {
            latest.on = "main";
            own.on = "hand";
            version = {
              on = "tag";
              hasFiles = true;
            };
          };
        };
      } settings
    );
in
checksOf "example" example
# A new project writes its workflow itself, at the revision of core-flake that it has then.
// removeAttrs (checksOf "template" (outputsOf ../template)) [ "template-generated" ]
// {
  refused = check {
    run = lib.optionalString (wrong != [ ]) ''
      echo ${lib.escapeShellArg "accepted: ${lib.concatStringsSep "; " wrong}"}
      exit 1
    '';
  };

  app-alone = alone.checks.${system}.app;

  # What there was before, until the last project is converted.
  evalFlake-stays = check {
    run = ''
      [ "$(${old.apps.${system}.hello.program})" = hello ]
      ${old.apps.${system}.tasks-help.program} | grep "Say hello"
      ls ${old.ci.${system}.slow}/some ${old.packages.${system}.some}
      [ ${toString old.lib.answer} = 42 ]
    '';
  };

  commands = check {
    tools = [ pkgs.nixfmt ];
    run = ''
      mkdir -p project/inner
      touch project/flake.nix
      cd project/inner

      # From anywhere, a task that names another.
      [ "$(${program "greet-twice"} Ann)" = "Hello, Ann!
      Hello, Ann!" ]
      cd "$TMPDIR"
      [ "$(${program "greet"} Ann)" = "Hello, Ann!" ]

      # What writes into the tree says so where there is none.
      ! ${program "generate"} 2>said
      grep "no flake.nix" said
    ''
    + lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
      ! ${program "battery"} 2>said
      grep "battery needs a Mac" said
    '';
  };

  spread = check {
    run =
      let
        named = prefix: count: lib.genList (at: "${prefix}${toString at}Test") count;
        large = named "Large" 5;
        spreadOver =
          small:
          import ../lib/spread.nix { inherit lib; } {
            name = "job";
            tests = large ++ small;
            texts =
              lib.genAttrs small (_: "import Std.Test\n")
              // lib.genAttrs large (_: "/// Of all.\nimport Std.Test\nimport Whole.Program (Shop)\n")
              // {
                "Whole.Program" = "import Whole.Rest";
                "Whole.Rest" = lib.concatStrings (lib.genList (_: "// It is long.\n") 20000);
              };
          };
        jobs = spreadOver (named "Small" 45);
        says = {
          "three jobs" =
            lib.attrNames jobs == [
              "job-1"
              "job-2"
              "job-3"
            ];
          "every test in one of them" =
            lib.naturalSort (lib.concatLists (lib.attrValues jobs)) == large ++ named "Small" 45;
          "two large ones in each at most" = lib.all (
            tests: lib.length (lib.intersectLists large tests) <= 2
          ) (lib.attrValues jobs);
          "a new one leaves the others where they are" =
            lib.mapAttrs (_: lib.remove "Small45Test") (spreadOver (named "Small" 46)) == jobs;
        };
        broken = lib.attrNames (lib.filterAttrs (_: holds: !holds) says);
      in
      lib.optionalString (broken != [ ]) ''
        echo ${lib.escapeShellArg "not so: ${lib.concatStringsSep "; " broken}"}
        exit 1
      '';
  };

  # Everything that is generated comes back as it is committed, and nothing else changes.
  generates = check {
    run = ''
      cp -r ${../example} project
      chmod -R u+w project
      cd project
      rm -r server/Greeting app/assets
      echo "stale" >app/pubspec.lock.json
      mkdir -p app/lib/gen/old
      ${program "generate"}
      [ -e app/lib/gen/greeting/v1/greeting.pb.dart ] && [ ! -e app/lib/gen/old ]
      rm -r app/lib/gen
      diff -r ${../example} .
    '';
  };

  releases = check {
    tools = [
      pkgs.apksigner
      pkgs.jdk17
    ];
    # The APK is there where it can be built, and is then signed too.
    run = ''
      ${lib.optionalString (system == "x86_64-linux")
        "export APK=${example.packages.${system}.app-apk}/app.apk"
      }
      bash ${./release-test.sh} ${../lib/release.sh}
    '';
    job = "example-app-apk";
  };

  workflows = check {
    tools = [ pkgs.actionlint ];
    run = ''
      mkdir -p .github/workflows
      cp ${../.github/workflows}/*.yml .github/workflows
      cp ${workflow { }} .github/workflows/made.yml
      if grep "own:" .github/workflows/made.yml; then exit 1; fi
      cp ${
        workflow {
          runner = "own";
          branch = "trunk";
          branches = [ "try-*" ];
          signing = {
            keystore = "OWN_KEYSTORE";
            password = "OWN_PASSWORD";
          };
        }
      } .github/workflows/made-own.yml
      grep -q secrets.OWN_KEYSTORE .github/workflows/made-own.yml
      actionlint .github/workflows/*.yml
    '';
  };
}
