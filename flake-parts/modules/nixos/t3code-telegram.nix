# T3 Code has no Telegram or webhook notifications, so this service watches its
# database (read-only) and messages the bot when a thread needs an answer,
# finishes or fails. The tables are T3 internals: if notifications stop after a
# T3 update, check `journalctl -u t3code-telegram`.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.t3code-telegram;
  inherit (config.sops) secrets;
in {
  options.services.t3code-telegram = {
    enable = lib.mkEnableOption "Telegram notifications for T3 Code";
    user = lib.mkOption {
      type = lib.types.str;
      description = "User that runs T3 Code.";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets = {
      "t3code-telegram-bot-token".restartUnits = ["t3code-telegram.service"];
      "telegram-chat-id".restartUnits = ["t3code-telegram.service"];
    };

    systemd.services.t3code-telegram = {
      description = "Telegram notifications for T3 Code";
      wantedBy = ["multi-user.target"];
      wants = ["network-online.target"];
      after = ["network-online.target"];
      # Keep retrying until T3 has created its database.
      startLimitIntervalSec = 0;
      environment = {
        PYTHONUNBUFFERED = "1";
        T3_DB = "${config.users.users.${cfg.user}.home}/.t3/userdata/statev2.sqlite";
      };
      serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 ${./t3code-telegram.py}";
        User = cfg.user;
        LoadCredential = [
          "token:${secrets."t3code-telegram-bot-token".path}"
          "chat-id:${secrets."telegram-chat-id".path}"
        ];
        StateDirectory = "t3code-telegram";
        Restart = "always";
        RestartSec = 30;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "full";
      };
    };
  };
}
