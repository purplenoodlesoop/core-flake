# `own pkgs` is what the project has for the machine.
own:
{
  config,
  lib,
  pkgs,
  ...
}:
{
  options.services.greeter.enable = lib.mkEnableOption "a greeting at every start";

  config = lib.mkIf config.services.greeter.enable {
    systemd.services.greeter = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        DynamicUser = true;
        ExecStart = "${lib.getExe (own pkgs).greeter} machine";
      };
    };
  };
}
