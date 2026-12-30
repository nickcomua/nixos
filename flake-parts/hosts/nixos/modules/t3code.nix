# T3 Code desktop app (https://github.com/pingdotgg/t3code), plus its Telegram
# notifications.
#
# Releases live in ~/.local/opt/t3-code-<version>, outside the Nix store, so the
# app updates without a rebuild; ~/.local/opt/t3-code links to the current one.
# The timer installs new stable releases daily. It never restarts a running app,
# since that would stop its threads: reopen T3 Code, or run
# `t3-code-update --restart`, to move to the new version.
{
  lib,
  pkgs,
  ...
}: let
  # The unpacked app runs through nix-ld. The AppImage would go through
  # appimage-run, whose mount namespace the agents would inherit.
  launcher = pkgs.writeShellScriptBin "t3-code" ''
    set -euo pipefail
    app="$HOME/.local/opt/t3-code"
    if [ ! -x "$app/t3code.bin" ]; then
      ${lib.getExe updater}
    fi
    APPDIR="$(${lib.getExe' pkgs.coreutils "readlink"} -f "$app")"
    libs=/run/current-system/sw/share/nix-ld/lib
    libsecret=${lib.getLib pkgs.libsecret}/lib
    export APPDIR
    export NIX_LD="''${NIX_LD:-$libs/ld.so}"
    export NIX_LD_LIBRARY_PATH="$libsecret''${NIX_LD_LIBRARY_PATH:+:$NIX_LD_LIBRARY_PATH}:$libs"
    export LD_LIBRARY_PATH="$libsecret''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    export PATH="$APPDIR''${PATH:+:$PATH}"
    exec "$APPDIR/t3code.bin" --password-store=gnome-libsecret --no-sandbox "$@"
  '';

  updater = pkgs.writeShellApplication {
    name = "t3-code-update";
    runtimeInputs = with pkgs; [
      binutils
      coreutils
      curl
      findutils
      gawk
      gnugrep
      gnutar
      jq
      libnotify
      openssl
      procps
      systemd
      util-linux
      xz
      zstd
    ];
    text = builtins.readFile ../assets/t3code-update.sh;
  };

  desktopItem = pkgs.makeDesktopItem {
    name = "t3code";
    desktopName = "T3 Code";
    comment = "Desktop app for coding agents";
    exec = "t3-code %U";
    icon = "t3code";
    startupWMClass = "t3code";
    categories = ["Development"];
    mimeTypes = ["x-scheme-handler/t3code" "x-scheme-handler/t3code-dev"];
  };
in {
  imports = [../../../modules/nixos/t3code-telegram.nix];

  services.t3code-telegram = {
    enable = true;
    user = "nick";
  };

  environment.systemPackages = [launcher updater desktopItem];

  systemd.user = {
    services.t3code-update = {
      description = "Install new T3 Code desktop releases";
      unitConfig.ConditionUser = "nick";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe updater;
        TimeoutStartSec = "2h";
      };
    };

    timers.t3code-update = {
      description = "Update the T3 Code desktop app daily";
      wantedBy = ["timers.target"];
      unitConfig.ConditionUser = "nick";
      timerConfig = {
        OnCalendar = "daily";
        RandomizedDelaySec = "10min";
        Persistent = true;
      };
    };
  };
}
