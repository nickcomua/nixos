# T3 Code server (https://github.com/pingdotgg/t3code), run as dev so it uses
# the same projects and agent logins as the Delta runner.
#
# T3 updates itself: its releases live in /home/dev/.t3/runtime, outside the Nix
# store, under the t3code.service user unit that `t3 service install` writes.
# The timer below installs it once, then follows the stable channel daily. An
# update restarts the server; T3 then resumes the threads that were running.
#
# Reach it at http://copcake.awl:3773 (the firewall trusts only awl0). Pair a
# device with `ssh dev@copcake.awl t3 pair`, then replace the public IP in the
# printed link with copcake.awl: t3 advertises the blocked address.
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

  # Expose the self-updated launcher on the system PATH so `t3` also works from
  # root shells and services with the default system PATH (e.g. delta-runner).
  # As root, drop to dev so commands target dev's running server and never leave
  # root-owned files in /home/dev/.t3.
  t3Bin = pkgs.writeShellScriptBin "t3" ''
    t3=/home/dev/.local/bin/t3
    if [ ! -x "$t3" ]; then
      echo "t3 is not installed yet (run: systemctl start t3code-update)" >&2
      exit 1
    fi
    if [ "$(${lib.getExe' pkgs.coreutils "id"} -u)" -eq 0 ]; then
      if ! ${lib.getExe' pkgs.util-linux "runuser"} -u dev -- ${lib.getExe' pkgs.coreutils "test"} -r . -a -x .; then
        cd /home/dev
      fi
      exec ${lib.getExe' pkgs.util-linux "runuser"} -u dev -- \
        ${lib.getExe' pkgs.coreutils "env"} \
          HOME=/home/dev \
          XDG_RUNTIME_DIR=/run/user/1000 \
          DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
          T3CODE_HOME="''${T3CODE_HOME:-/home/dev/.t3}" \
          PATH="${path}" \
          "$t3" "$@"
    fi
    exec "$t3" "$@"
  '';
in {
  imports = [../../modules/nixos/t3code-telegram.nix];

  services.t3code-telegram = {
    enable = true;
    user = "dev";
  };

  environment.systemPackages = [t3Bin];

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

    # Keep the T3 server alive under memory pressure; its agents and their
    # builds are what should go. T3's own unit sets OOMScoreAdjust=100, and a
    # user unit cannot go below its manager's value, so root lowers the score
    # of the server's processes (launcher, server, process launcher, resource
    # monitor) and re-checks every few seconds to catch restarts and updates.
    # Agents are unaffected: T3 starts each one in a scope that raises its own
    # oom_score_adj to 300, and earlyoom ignores t3 by name (configuration.nix).
    services.t3code-oom-protect = {
      description = "Protect the T3 Code server from the OOM killer";
      wantedBy = ["multi-user.target"];
      after = ["user@1000.service"];
      path = [pkgs.coreutils];
      serviceConfig = {
        Restart = "always";
        RestartSec = 5;
        OOMScoreAdjust = -900;
        MemoryMax = "32M";
      };
      script = ''
        cg=/sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/app.slice/t3code.service
        while true; do
          if [ -r "$cg/cgroup.procs" ]; then
            while read -r pid; do
              comm=$(cat "/proc/$pid/comm" 2>/dev/null) || continue
              case "$comm" in
                t3 | t3-resource-mon) ;;
                *) continue ;;
              esac
              adj=$(cat "/proc/$pid/oom_score_adj" 2>/dev/null) || continue
              if [ "$adj" != -900 ]; then
                echo -900 > "/proc/$pid/oom_score_adj" 2>/dev/null \
                  && echo "set oom_score_adj -900 on $pid ($comm, was $adj)"
              fi
            done < "$cg/cgroup.procs"
          fi
          sleep 5
        done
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
