{
  proto,
  kelp,
  flutter,
  machine,
  check,
  task,
  committed,
  release,
  job,
  parts,
  pkgs,
  inputs,
  ...
}:
{
  contract = proto { src = ../proto; };

  greeter = kelp {
    src = ../server;
    main = "Main";
    messages = parts.contract;
    installed = "release";
  };

  app = flutter {
    src = ../app;
    targets = [
      "android"
      "web"
    ];
    messages = parts.contract;
    defines.GREETING = "Hello";
  };

  greets = check {
    tools = [ parts.greeter ];
    run = "greeter Ann | grep -x 'Hello, Ann!'";
  };

  service = machine {
    nodes.machine = {
      imports = [ inputs.self.nixosModules.default ];
      services.greeter.enable = true;
    };
    testScript = ''
      machine.wait_for_unit("greeter.service")
      machine.succeed("journalctl -u greeter | grep 'Hello, machine!'")
    '';
  };

  greet = task {
    about = "Greet somebody";
    tools = [ parts.greeter ];
    run = ''greeter "$@"'';
  };

  # A task that names another one.
  greet-twice = task {
    about = "Greet somebody 100% `twice`";
    tools = [ parts.greet ];
    run = ''
      greet "$@"
      greet "$@"
    '';
  };

  # It says why it does not run elsewhere.
  battery = task {
    about = "Show how full the battery is";
    on = "darwin";
    run = "pmset -g batt";
  };

  # The program and its tests on a Mac too, and then a command there.
  mac = job {
    system = "aarch64-darwin";
    checks = [
      "greeter"
      "greets"
    ];
    runs = [ "battery" ];
  };

  names = committed {
    "app/assets/names.txt" = pkgs.writeText "names.txt" ''
      Ann
      Ben
    '';
  };

  latest = release {
    files."greeter.apk" = parts.app.apk;
  };
}
