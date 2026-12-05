{pkgs, ...}: {
  programs.gnupg.agent.pinentryPackage = pkgs.pinentry-qt;

  home-manager.users.nick.programs.gpg = {
    enable = true;
    # pcscd manages this host's smartcard reader; avoid competing via scdaemon's CCID driver.
    scdaemonSettings.disable-ccid = true;
  };
}
