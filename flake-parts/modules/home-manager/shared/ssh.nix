# Shared SSH client configuration for all systems
{pkgs, ...}: let
  # Alta's SSH entries log in as root (UID 0). %i expands to the local UID.
  localGpgExtraSocket =
    if pkgs.stdenv.hostPlatform.isLinux
    then "/run/user/%i/gnupg/S.gpg-agent.extra"
    else "%d/.gnupg/S.gpg-agent.extra";
  gpgRemoteForward = "/run/user/0/gnupg/S.gpg-agent ${localGpgExtraSocket}";
in {
  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    # Include an editable local file for ad-hoc host entries.
    # Create ~/.ssh/config.local and add any Host blocks there;
    # they will be picked up automatically without rebuilding.
    includes = ["~/.ssh/config.local"];
    settings = {
      "alta.local" = {
        hostname = "alta.local";
        user = "root";
        forwardAgent = true;
        forwardX11 = true;
        forwardX11Trusted = true;
        RemoteForward = gpgRemoteForward;
        LocalForward = "33143 localhost:33143";
      };
      # Over the awl mesh VPN, which connects directly over the LAN when both
      # ends are at home and through NAT traversal or a relay elsewhere.
      # Without awl, ssh.kaminazuma.com also reaches alta (the router forwards
      # port 22, flake-parts/hosts/alta/router.nix).
      "alta" = {
        hostname = "alta.awl";
        user = "root";
        forwardAgent = true;
        forwardX11 = true;
        forwardX11Trusted = true;
        RemoteForward = gpgRemoteForward;
        LocalForward = "33143 localhost:33143";
      };
      # netcup VPS (flake-parts/hosts/copcake), over awl. Without awl it is
      # also reachable at root@152.53.64.197. No agent or X11 forwarding to a
      # public server.
      "copcake" = {
        hostname = "copcake.awl";
        user = "root";
      };
    };
  };

  # Force overwrite the existing manually managed ~/.ssh/config
  home.file.".ssh/config".force = true;
}
