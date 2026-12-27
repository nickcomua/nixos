# Copcake: netcup ARM VPS (aarch64, 152.53.64.197). Runs OpenSSH, awl, QEMU
# guest agent, Delta, T3 Code, CLIProxyAPI, and bws. Installed over its Debian image with nixos-anywhere:
#   nix run github:nix-community/nixos-anywhere -- --flake .#copcake \
#     --generate-hardware-config nixos-generate-config \
#     ./flake-parts/hosts/copcake/hardware-configuration.nix root@152.53.64.197
# Later changes: nixos-rebuild switch --flake .#copcake --target-host root@copcake.awl
{inputs, ...}: let
  sharedNix = import ../../modules/_shared-nix.nix;
in {
  imports = [
    inputs.disko.nixosModules.disko
    ./disk-config.nix
    ./hardware-configuration.nix
    ./configuration.nix
    ./t3code.nix
    ./cargo-jobserver.nix
    ./sccache.nix
    ../../modules/nixos/anywherelan.nix
    inputs.sops-nix.nixosModules.sops
  ];

  # secrets.yaml is decrypted with the SSH host key (age recipient &copcake
  # in .sops.yaml), as on alta.
  sops = {
    defaultSopsFile = ../../../secrets.yaml;
    age.sshKeyPaths = ["/etc/ssh/ssh_host_ed25519_key"];
    secrets.BWS_ACCESS_TOKEN = {};
  };

  nix.settings = {
    inherit (sharedNix.caches) substituters;
    trusted-public-keys = sharedNix.caches.trustedPublicKeys;
    experimental-features = sharedNix.experimentalFeatures;
  };
}
