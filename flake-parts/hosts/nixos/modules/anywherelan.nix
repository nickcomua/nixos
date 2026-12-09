{
  lib,
  pkgs,
  ...
}: let
  desktop = pkgs.makeDesktopItem {
    name = "anywherelan";
    desktopName = "Anywherelan";
    comment = "Manage the Anywherelan mesh VPN";
    exec = "${pkgs.xdg-utils}/bin/xdg-open http://127.0.0.1:8639";
    icon = "network-vpn";
    categories = ["Network"];
  };
in {
  imports = [../../../modules/nixos/anywherelan.nix];
  environment.systemPackages = [desktop];
  # Split DNS: private mesh names go to AWL; DHCP still supplies other DNS.
  networking.networkmanager.dns = "dnsmasq";
  environment.etc."NetworkManager/dnsmasq.d/awl.conf".text = ''
    server=/awl/127.0.0.66
  '';

  # Alta's Attic cache over awl (flake-parts/hosts/alta/attic.nix): directly
  # over the LAN at home. Listed before its public address
  # (https://cache.kaminazuma.com/nickcomua, same signing key), which Nix
  # falls back to when awl cannot reach alta.
  nix.settings.substituters = lib.mkBefore ["http://alta.awl/nickcomua"];
}
