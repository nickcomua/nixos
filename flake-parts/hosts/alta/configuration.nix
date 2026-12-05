# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).
{
  config,
  pkgs,
  ...
}: let
  bwsServerUrl = "https://vault.bitwarden.eu";

  bwsCli = pkgs.writeShellScriptBin "bws" ''
    set -euo pipefail
    export BWS_ACCESS_TOKEN="$(${pkgs.coreutils}/bin/cat ${config.sops.secrets.BWS_ACCESS_TOKEN.path})"
    export BWS_SERVER_URL="${bwsServerUrl}"
    exec ${pkgs.bws}/bin/bws "$@"
  '';

  # Headless: no login keyring. The sops file remains the bootstrap token,
  # and the SSH host key decrypts secrets.yaml for the sops provider.
  secretspecCli = pkgs.writeShellScriptBin "secretspec" ''
    set -euo pipefail
    if [[ -z "''${BWS_ACCESS_TOKEN:-}" && -r ${config.sops.secrets.BWS_ACCESS_TOKEN.path} ]]; then
      export BWS_ACCESS_TOKEN="$(${pkgs.coreutils}/bin/cat ${config.sops.secrets.BWS_ACCESS_TOKEN.path})"
    fi
    if [[ -z "''${SOPS_AGE_SSH_PRIVATE_KEY_FILE:-}" && -r /etc/ssh/ssh_host_ed25519_key ]]; then
      export SOPS_AGE_SSH_PRIVATE_KEY_FILE=/etc/ssh/ssh_host_ed25519_key
    fi
    export BWS_SERVER_URL="''${BWS_SERVER_URL:-${bwsServerUrl}}"
    export SECRETSPEC_PROFILE="''${SECRETSPEC_PROFILE:-alta}"
    export PATH="${pkgs.sops}/bin:${pkgs.bws}/bin:$PATH"
    exec ${pkgs.secretspec}/bin/secretspec "$@"
  '';
in {
  imports = [
    ./hardware-configuration.nix
  ];

  # The Raspberry Pi 4 USB-C power connector also supports USB 2 gadget mode.
  # Present it as an Ethernet adapter whenever Alta is powered over USB-C.
  boot = {
    kernelModules = [
      "dwc2"
      "g_ether"
    ];
    extraModprobeConfig = ''
      options g_ether dev_addr=02:00:00:00:07:02 host_addr=02:00:00:00:07:01
    '';
    loader = {
      grub.enable = false;
      generic-extlinux-compatible.enable = true;
    };
  };

  services = {
    avahi = {
      enable = true;
      nssmdns4 = true;
      openFirewall = true;
      settings.publish = {
        disable-publishing = false;
        disable-user-service-publishing = false;
        publish-addresses = true;
      };
    };
    resolved.enable = true;

    actual = {
      enable = true;
      settings = {
        hostname = "127.0.0.1";
        port = 5006;
      };
    };

    # Assign the USB host 192.168.7.1 so Alta is always reachable at
    # 192.168.7.2 without relying on Ethernet, mDNS, or internet access.
    dnsmasq = {
      enable = true;
      settings = {
        interface = "usb0";
        bind-dynamic = true;
        dhcp-range = "192.168.7.1,192.168.7.1,255.255.255.0,1h";
        # Alta is also the PC's internet gateway over Type-C (NAT usb0 -> end0).
        dhcp-option = [
          "option:router,192.168.7.2"
          "option:dns-server,192.168.7.2"
        ];
      };
    };

    openssh = {
      enable = true;
      settings = {
        # Allow GUI applications on this headless host over SSH; NixOS also
        # supplies the matching xauth store path to sshd.
        X11Forwarding = true;
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "yes";
        # Replace stale Unix sockets when reconnecting with GPG forwarding.
        StreamLocalBindUnlink = "yes";
      };
    };
  };

  systemd.services = {
    # On Alta (unlike the Pi 4) the Type-C port is dual-role and boots in host
    # mode, so the g_ether gadget never attaches. Flip it to device mode so the
    # PC sees usb0 (USB-A ports and the Tobii are on a separate hub, unaffected).
    usb-c-device-mode = {
      description = "Put the Type-C port in USB device mode for g_ether";
      wantedBy = ["multi-user.target"];
      after = ["systemd-modules-load.service"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        for i in $(seq 1 20); do
          if [ -w /sys/class/usb_role/ffe09000.usb-role-switch/role ]; then
            echo device > /sys/class/usb_role/ffe09000.usb-role-switch/role
            exit 0
          fi
          sleep 0.5
        done
        echo "usb role switch not found" >&2
        exit 1
      '';
    };

    cloudflared-services = {
      description = "Cloudflare Tunnel for hosted services";
      after = ["network-online.target"];
      wants = ["network-online.target"];
      wantedBy = ["multi-user.target"];
      serviceConfig = {
        ExecStart = "${pkgs.cloudflared}/bin/cloudflared tunnel --no-autoupdate run --token-file %d/tunnel-token";
        LoadCredential = "tunnel-token:/var/lib/cloudflared/vaultwarden.token";
        Restart = "on-failure";
        RestartSec = "5s";
        DynamicUser = true;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
      };
    };
  };

  networking = {
    hostName = "alta";
    interfaces = {
      end0.useDHCP = true;
      usb0 = {
        useDHCP = false;
        ipv4.addresses = [
          {
            address = "192.168.7.2";
            prefixLength = 24;
          }
        ];
      };
    };
    nameservers = [
      "127.0.0.53"
      "8.8.8.8"
      "8.8.4.4"
    ];
    # Share Alta's Ethernet uplink with the USB-connected PC.
    nat = {
      enable = true;
      internalInterfaces = ["usb0"];
      externalInterface = "end0";
    };
    firewall = {
      enable = true;
      trustedInterfaces = ["usb0"];
      allowedTCPPortRanges = [
        {
          from = 0;
          to = 65535;
        }
      ];
      allowedUDPPortRanges = [
        {
          from = 0;
          to = 65535;
        }
      ];
    };
  };

  environment = {
    systemPackages = with pkgs; [
      bwsCli
      secretspecCli
      sops
      git
      jujutsu
      gg-jj
      dnsmasq
      iptables
      nftables
    ];

    etc = {
      # The remaining Home Assistant YAML is intentionally user-managed.
      "home-assistant/http.yaml".text = ''
        use_x_forwarded_for: true
        trusted_proxies:
          - 127.0.0.1
          - "::1"
      '';

      # Do not let remote GPG spawn an agent over the forwarded socket.
      "gnupg/gpg.conf".text = ''
        no-autostart
      '';
    };
  };

  programs = {
    direnv.enable = true;
    nix-ld.enable = true;
    gnupg.agent = {
      enable = true;
      enableExtraSocket = true;
    };
  };

  users = {
    groups.bws = {};
    users.alta = {
      isNormalUser = true;
      extraGroups = [
        "bws"
        "wheel"
      ];
      password = "     ";
    };
    extraUsers = {
      alta.openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHwmEAgq2ywgSznk9GKaXlcE8X/+dfX4HKdR1BL/5C0R cactus-maintenance"
        "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIEuxsuGRgSwuYMG6qnRfp6PtKJeqiodnoBZfWjr60cVrAAAACnNzaDpiYWNrdXA= mykola.korniichuk.ua@gmail.com"
        "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIBrifBZCQY/7CMq0ilnotbmiwL19La8YEklFFgi+Q6QDAAAACHNzaDptYWlu mykola.korniichuk.ua@gmail.com"
      ];
      root.openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHwmEAgq2ywgSznk9GKaXlcE8X/+dfX4HKdR1BL/5C0R cactus-maintenance"
        "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIEuxsuGRgSwuYMG6qnRfp6PtKJeqiodnoBZfWjr60cVrAAAACnNzaDpiYWNrdXA= mykola.korniichuk.ua@gmail.com"
        "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIBrifBZCQY/7CMq0ilnotbmiwL19La8YEklFFgi+Q6QDAAAACHNzaDptYWlu mykola.korniichuk.ua@gmail.com"
      ];
    };
  };

  time.timeZone = "Europe/Amsterdam";

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  system.stateVersion = "25.05";
}
