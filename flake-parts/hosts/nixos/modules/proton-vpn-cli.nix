# Proton VPN CLI (`protonvpn`) with the free-plan location lock made to match
# the GUI: upstream refuses --country/--city/--server/--random for every free
# account, while the GUI only does so when Proton's "FreeRescope" feature flag
# is on. Server features (P2P, Secure Core, Tor) and paid servers stay refused.
# See proton-vpn-cli-free-tier-location.patch. Used by the omaproton-vpn bar plugin.
{pkgs, ...}: {
  environment.systemPackages = [
    (pkgs.proton-vpn-cli.overridePythonAttrs (old: {
      patches = (old.patches or []) ++ [./proton-vpn-cli-free-tier-location.patch];
    }))
  ];
}
