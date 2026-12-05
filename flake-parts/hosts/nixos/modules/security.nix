# PAM U2F, Polkit helper sandbox overrides, and GCR SSH agent with FIDO touch prompts.
{
  lib,
  pkgs,
  ...
}: let
  sshAgentEnvironment = ''
    # Preserve forwarded/custom agents; publish GCR before desktop apps start.
    if [ -z "''${SSH_AUTH_SOCK:-}" ] && [ -n "''${XDG_RUNTIME_DIR:-}" ]; then
      export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/gcr/ssh"
    fi
  '';
  sshAskpass = pkgs.writeShellScript "ssh-askpass-with-touch" (
    builtins.replaceStrings
    ["@askpass@" "@notify@" "@gdbus@" "@sleep@"]
    ["${pkgs.seahorse}/libexec/seahorse/ssh-askpass" "${pkgs.libnotify}/bin/notify-send" "${pkgs.glib.bin}/bin/gdbus" "${pkgs.coreutils}/bin/sleep"]
    (builtins.readFile ../assets/ssh-askpass.sh)
  );
  # OpenSSH otherwise forgets the notifier when signing retries after a PIN.
  sshAgent = pkgs.openssh.overrideAttrs (old: {
    patches = (old.patches or []) ++ [../assets/openssh-touch-retry.patch];
  });
in {
  security = {
    rtkit.enable = true;
    pki.certificateFiles = [];
    pam.u2f.settings.cue = true;
    pam.services = {
      hyprlock.u2fAuth = true;
      polkit-1.u2fAuth = true;
      # Key-only stack run in parallel with password auth; never add nouserok.
      omarchy-lock-u2f = {
        u2fAuth = true;
        unixAuth = false;
        fprintAuth = false;
      };
      # Unlock login keyring on graphical SDDM login.
      sddm.enableGnomeKeyring = true;
      login.u2fAuth = true;
      sudo.u2fAuth = true;
    };
    polkit = {
      enable = true;
      enablePkexecWrapper = true;
    };
  };

  services.gnome.gcr-ssh-agent.package = pkgs.gcr_4.override {openssh = sshAgent;};

  # Publish GCR's SSH socket before compositor/apps start and recover in existing sessions.
  environment = {
    etc."xdg/uwsm/env.d/ssh-agent.sh".text = sshAgentEnvironment;
    extraInit = sshAgentEnvironment;
  };
  programs = {
    zsh.shellInit = sshAgentEnvironment;
    ssh.extraConfig = ''
      Match exec "test -z \"$SSH_AUTH_SOCK\""
        IdentityAgent /run/user/%i/gcr/ssh
      Match all
    '';
  };

  systemd = {
    # Upstream polkit enables HID/urandom access when polkit-1.u2fAuth is true;
    # tighten ProtectHome from read-only to tmpfs exposing only u2f_keys.
    services."polkit-agent-helper@".serviceConfig = {
      ProtectHome = lib.mkForce "tmpfs";
      BindReadOnlyPaths = ["/home/nick/.config/Yubico/u2f_keys"];
    };
    user = {
      services.gcr-ssh-agent = {
        wantedBy = lib.mkForce ["graphical-session.target"];
        after = ["graphical-session-pre.target" "wayland-session-waitenv.service"];
        partOf = ["graphical-session.target"];
        environment = {
          SSH_ASKPASS = "${sshAskpass}";
          SSH_ASKPASS_REQUIRE = "force";
        };
      };
      sockets.gcr-ssh-agent = {
        wantedBy = lib.mkForce ["graphical-session.target"];
        partOf = ["graphical-session.target"];
      };
    };
  };
}
