# Copcake system settings: boot, static networking, SSH, QEMU guest agent,
# Delta, CLIProxyAPI, and bws. awl comes from ../../modules/nixos/anywherelan.nix.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  # Upstream delta-nix omits libXau and libXdmcp from its runtime library path,
  # leaving the bundled aarch64 libxcb.so.1 unresolved during installCheck.
  deltaPkg = inputs.delta.packages.${pkgs.stdenv.hostPlatform.system}.delta.overrideAttrs (old: {
    postInstall =
      (old.postInstall or "")
      + ''
        if [ -f "$out/opt/delta/lib/libxcb.so.1" ]; then
          patchelf --add-rpath "${lib.makeLibraryPath [pkgs.libxau pkgs.libxdmcp]}" \
            "$out/opt/delta/lib/libxcb.so.1"
        fi
      '';
  });

  # Same as alta: bws reads the sops-decrypted access token on each call.
  bwsCli = pkgs.writeShellScriptBin "bws" ''
    set -euo pipefail
    export BWS_ACCESS_TOKEN="$(${pkgs.coreutils}/bin/cat ${config.sops.secrets.BWS_ACCESS_TOKEN.path})"
    export BWS_SERVER_URL="https://vault.bitwarden.eu"
    exec ${pkgs.bws}/bin/bws "$@"
  '';
in {
  boot.loader = {
    systemd-boot.enable = true;
    # Do not depend on netcup's firmware keeping NVRAM boot entries. bootctl
    # also installs the removable fallback EFI/BOOT/BOOTAA64.EFI, which the
    # firmware boots when it has no entry.
    efi.canTouchEfiVariables = false;
  };

  # netcup assigns static addresses (no DHCP). Match the NIC by MAC so the
  # interface name does not matter.
  networking = {
    useDHCP = false;
    useNetworkd = true;
    nameservers = [
      "46.38.252.230"
      "46.38.225.230"
      "2a03:4000:0:1::e1e6"
    ];
  };

  # Key-only SSH. The firewall stays on: SSH is opened by the openssh module,
  # awl's port by the anywherelan module. CLIProxyAPI stays off the public
  # firewall (reachable on localhost and via the trusted awl0 VPN interface).
  services = {
    qemuGuest.enable = true;
    cliproxyapi.enable = true;
    openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "prohibit-password";
      };
    };
  };
  # Delta's Linux sandbox refuses to run as root, so the runner runs as this
  # normal user. Passwordless sudo lets Unrestricted threads administer the
  # VPS; sandboxed profiles still cannot escalate (NoNewPrivs).
  users = {
    users = {
      root.openssh.authorizedKeys.keys = import ../../modules/_ssh-keys.nix;
      dev = {
        isNormalUser = true;
        uid = 1000;
        description = "Delta runner";
        extraGroups = ["wheel"];
        linger = true;
        openssh.authorizedKeys.keys = import ../../modules/_ssh-keys.nix;
      };
    };
  };
  security.sudo.extraRules = [
    {
      users = ["dev"];
      commands = [
        {
          command = "ALL";
          options = ["NOPASSWD"];
        }
      ];
    }
  ];
  nix.settings.trusted-users = ["dev"]; # merged with the default ["root"]

  # Same Delta (delta.dev) package as nixos, plus git, gh, bubblewrap, bws, and
  # the cliproxyapi CLI (for manual OAuth logins under the cliproxyapi user).
  environment.systemPackages = [
    deltaPkg
    bwsCli
    pkgs.git
    pkgs.gh
    pkgs.bubblewrap
    config.services.cliproxyapi.package
  ];

  systemd = {
    network.networks."10-wan" = {
      matchConfig.MACAddress = "c6:24:89:c6:5c:14";
      address = [
        "152.53.64.197/22"
        "2a0a:4cc0:80:1bd:c424:89ff:fec6:5c14/64"
      ];
      gateway = [
        "152.53.64.1"
        "fe80::1"
      ];
      linkConfig.RequiredForOnline = "routable";
    };

    services = {
      # Keep /var/lib/cliproxyapi/config.yaml mutable on the host (it holds API
      # keys and can be edited via the management UI) instead of regenerating it
      # on every restart. Skip cleanly if the host hasn't been provisioned yet.
      cliproxyapi = {
        preStart = lib.mkForce "";
        unitConfig.ConditionPathExists = "/var/lib/cliproxyapi/config.yaml";
      };

      # Keep this VPS online as a Delta personal runner ("copcake"), using the
      # account credentials signed in under /home/dev/.config/delta.
      delta-runner = {
        description = "Delta personal runner";
        wants = ["network-online.target" "user-runtime-dir@1000.service"];
        after = ["network-online.target" "user-runtime-dir@1000.service"];
        wantedBy = ["multi-user.target"];
        path = ["/run/wrappers" "/nix/var/nix/profiles/default" "/run/current-system/sw"];
        environment = {
          HOME = "/home/dev";
          USER = "dev";
          XDG_RUNTIME_DIR = "/run/user/1000";
        };
        serviceConfig = {
          User = "dev";
          Group = "users";
          ExecStart = "${deltaPkg}/bin/delta runner serve --name copcake";
          WorkingDirectory = "/home/dev";
          Restart = "always";
          RestartSec = 5;
        };
      };
    };
  };

  system.stateVersion = "27.05";
}
