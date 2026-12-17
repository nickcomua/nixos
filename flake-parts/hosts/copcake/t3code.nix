# T3 Code server (https://github.com/pingdotgg/t3code), run as dev so it uses
# the same projects and agent logins as the Delta runner.
#
# T3 updates itself: its releases live in /home/dev/.t3/runtime, outside the Nix
# store, under the t3code.service user unit that `t3 service install` writes.
# The timer below installs it once, then follows the stable channel daily. An
# update restarts the server; T3 then resumes the threads that were running.
#
# Reach it at http://copcake.awl:3773 (the firewall trusts only awl0). Pair a
# device with `ssh dev@copcake.awl .local/bin/t3 pair`, then replace the public
# IP in the printed link with copcake.awl: t3 advertises the blocked address.
{
  lib,
  pkgs,
  ...
}: let
  # Installs the newest stable release, checked against its SHA256SUMS.
  installer = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/pingdotgg/t3code/v0.1.16/scripts/install.sh";
    hash = "sha256-dcIHlq4gxWnVszybKKBrcFHbmAksp9GdZlOEsEt/jTM=";
  };

  path = lib.concatStringsSep ":" [
    "/home/dev/.local/bin"
    "/run/wrappers/bin"
    "/home/dev/.nix-profile/bin"
    "/etc/profiles/per-user/dev/bin"
    "/nix/var/nix/profiles/default/bin"
    "/run/current-system/sw/bin"
  ];
in {
  systemd = {
    # Drop-in for T3's own unit, which inherits the user manager's PATH. That
    # lacks ~/.local/bin, where claude is installed.
    user.services.t3code = {
      overrideStrategy = "asDropin";
      environment.PATH = lib.mkForce path;
    };

    services.t3code-update = {
      description = "Install or update the T3 Code server";
      wants = ["network-online.target"];
      requires = ["user@1000.service"];
      after = ["network-online.target" "user@1000.service"];
      # Wait for the timer instead of updating during a system switch.
      restartIfChanged = false;
      environment = {
        HOME = "/home/dev";
        XDG_RUNTIME_DIR = "/run/user/1000";
        PATH = lib.mkForce path;
      };
      serviceConfig = {
        Type = "oneshot";
        User = "dev";
        Group = "users";
        WorkingDirectory = "/home/dev";
        TimeoutStartSec = "15min";
      };
      script = ''
        t3=/home/dev/.local/bin/t3
        if [ ! -e "$t3" ]; then
          sh ${installer}
        fi
        if [ ! -e /home/dev/.t3/service.env ]; then
          (umask 077; printf 'T3CODE_HOST=0.0.0.0\nT3CODE_PORT=3773\n' > /home/dev/.t3/service.env)
        fi
        if [ ! -e /home/dev/.config/systemd/user/t3code.service ]; then
          "$t3" service install
        fi
        "$t3" update --channel stable --yes
      '';
    };

    timers.t3code-update = {
      description = "Update the T3 Code server daily";
      wantedBy = ["timers.target"];
      timerConfig = {
        # The boot trigger also does the first install on a new machine.
        OnBootSec = "5min";
        OnCalendar = "*-*-* 04:00:00 UTC";
        Persistent = true;
      };
    };
  };
}
