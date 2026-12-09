# NixOS home-manager config for user nick
{
  lib,
  pkgs,
  ...
}: {
  # Note: shared and Nixarchy modules are loaded automatically via sharedModules
  # in hosts/default.nix - don't import them here to avoid duplicate declarations

  home = {
    stateVersion = "24.05";
    username = "nick";
    homeDirectory = "/home/nick";
    packages = let
      keyring = import ./modules/bitwarden-keyring.nix {inherit lib pkgs;};
    in [
      pkgs.kubo
      (import ./modules/ipfs-desktop.nix {inherit pkgs;})
      keyring.bw
      keyring.bws
      keyring.secretspec
      # Client for alta's Attic cache. Log in with the bws secret ATTIC_TOKEN:
      #   attic login alta https://cache.kaminazuma.com "$(bws secret get c3403550-78d3-4fdf-843e-b51a015f0377 --output json | jq -r .value)"
      pkgs.attic-client
    ];
  };

  xdg.configFile = {
    # Desktop user defaults. Project aliases in a repo win over this file.
    # The bws alias reads the machine token from the login keyring so nix develop
    # and other stock secretspec binaries do not need BWS_ACCESS_TOKEN in the environment.
    "secretspec/config.toml".text = ''
      #:schema https://secretspec.dev/schema/config.schema.json

      [defaults]
      profile = "nixos"

      [defaults.providers.bws]
      uri = "bws://vault.bitwarden.eu@2c5e48e2-fca9-43de-a82f-b4b300e34a75"

      [defaults.providers.bws.credentials]
      access_token = { provider = "keyring", ref = { item = "bitwarden", field = "BWS_ACCESS_TOKEN" } }
    '';

    "xdg-desktop-portal/hyprland-portals.conf".text = ''
      [preferred]
      default=hyprland;gtk
      org.freedesktop.impl.portal.FileChooser=folio
      org.freedesktop.impl.portal.Secret=gnome-keyring
      org.freedesktop.impl.portal.RemoteDesktop=luminous
    '';

    # Custom Omarchy agents plugin (tracks Claude, Codex, Fireworks, Grok, Muse).
    "omarchy/plugins/nick.agents".source = ./plugins/nick.agents;
  };

  # Omarchy owns mutable application defaults and Hyprland Lua settings.
  services.nixi.enable = false;
}
