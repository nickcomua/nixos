# Local Voice-to-Text Telegram bot service (runs from local checkout).
{pkgs, ...}: {
  systemd.services.voice-to-text-bot = {
    description = "Voice-to-Text Telegram Bot using Whisper";
    after = ["network-online.target"];
    wants = ["network-online.target"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "simple";
      User = "nick";
      Group = "users";
      WorkingDirectory = "/home/nick/projects/voice-to-text-rs";
      Restart = "on-failure";
      RestartSec = "10s";
      EnvironmentFile = "/home/nick/.secrets/voice-to-text-bot.env";
      ExecStart = "${pkgs.nix}/bin/nix run /home/nick/projects/voice-to-text-rs";
    };
  };
}
