# One machine-wide pool of cargo jobs, shared by every cargo build run by dev
# (agents, terminals, ssh). Without it, each worktree is capped at `jobs = 2`
# (~/.local/bin/cargo-worktree-folder), so a lone build uses 2 of 16 cores.
#
# cargo joins a GNU make jobserver named by CARGO_MAKEFLAGS and then ignores its
# own -j / `jobs`; each cargo also has one implicit token, so N cargos run up to
# 16 + N jobs. If the FIFO is missing, cargo warns and falls back to its own
# `jobs`. CARGO_MAKEFLAGS rather than MAKEFLAGS, so plain make is untouched.
#
# A killed cargo or rustc (agent timeouts, earlyoom, cgroup OOM) never returns
# its tokens. The service below therefore refills the pool to 16 whenever no
# other process has the FIFO open: a client holding a token keeps it open, so
# at that moment every token must be back.
#
# Notes: /home/dev/notes/cargo-build-folders.md
{
  lib,
  pkgs,
  ...
}: let
  dir = "/run/cargo-jobserver";
  fifo = "${dir}/fifo";
  tokens = 16; # one per core
  makeflags = "-j --jobserver-auth=fifo:${fifo}";
in {
  # Login and interactive shells, and new agent sessions, which take their
  # environment from a login shell.
  environment.variables.CARGO_MAKEFLAGS = makeflags;

  # The T3 server's own environment, from its next restart (updates restart
  # it daily). Its agents inherit it.
  systemd.user.services.t3code.environment.CARGO_MAKEFLAGS = makeflags;

  # Other user units and `systemd-run --user`. nixos-activation.service runs
  # this in each user manager at start and on every switch, so the live
  # manager gets it without a restart.
  system.userActivationScripts.cargoJobserver = ''
    ${pkgs.systemd}/bin/systemctl --user set-environment ${lib.escapeShellArg "CARGO_MAKEFLAGS=${makeflags}"} || true
  '';

  systemd.services.cargo-jobserver = {
    description = "Shared cargo jobserver pool (${toString tokens} tokens)";
    wantedBy = ["multi-user.target"];
    path = [pkgs.coreutils pkgs.findutils];
    serviceConfig = {
      # Root, so it can see every process's open files when checking whether
      # the pool is idle.
      RuntimeDirectory = "cargo-jobserver";
      RuntimeDirectoryMode = "0755";
      Restart = "always";
      RestartSec = 5;
      Nice = -5;
      OOMScoreAdjust = -900;
      MemoryMax = "32M";
    };
    script = ''
      fifo=${fifo}
      full=${lib.concatStrings (lib.replicate tokens "+")}
      rm -f "$fifo"
      mkfifo -m 0600 "$fifo"
      chown dev:users "$fifo"
      # Hold the FIFO open read-write: a FIFO drops its tokens when the last
      # open file closes. The holder checks close this fd first (with exec: a
      # redirection on a function call would keep a saved copy open), so
      # only this shell shows up as a holder.
      exec 3<>"$fifo"
      printf %s "$full" >&3
      echo "pool ready: ${toString tokens} tokens in $fifo"

      # Process ids other than this shell that have the FIFO open.
      holders() {
        find /proc/[0-9]*/fd -lname "$fifo" 2>/dev/null |
          cut -d/ -f3 | grep -vx "$$"
      }

      while sleep 10 3>&-; do
        [ -z "$(exec 3>&-; holders)" ] || continue
        # Idle: every token should be in the pipe. Take them all out ...
        n=$(dd iflag=nonblock bs=4096 count=1 status=none <&3 2>/dev/null | wc -c) || true
        if [ -n "$(exec 3>&-; holders)" ]; then
          # ... unless a build started meanwhile: then put back what was
          # taken and check again next time.
          head -c "$n" /dev/zero | tr '\0' + >&3
          continue
        fi
        # ... and put back exactly ${toString tokens}.
        printf %s "$full" >&3
        [ "$n" -eq ${toString tokens} ] || echo "refilled the pool: $n -> ${toString tokens} tokens"
      done
    '';
  };
}
