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
  boot = {
    loader = {
      systemd-boot.enable = true;
      # Do not depend on netcup's firmware keeping NVRAM boot entries. bootctl
      # also installs the removable fallback EFI/BOOT/BOOTAA64.EFI, which the
      # firmware boots when it has no entry.
      efi.canTouchEfiVariables = false;
    };
    kernel.sysctl = {
      # Prefer compressing cold anonymous pages into zram before evicting hot
      # executable/page-cache pages (prevents page-fault thrashing livelocks).
      "vm.swappiness" = 100;
      # Optimal for zram and SSDs: avoid wasteful multi-page swap readahead.
      "vm.page-cluster" = 0;
      "vm.watermark_boost_factor" = 0;
      "vm.watermark_scale_factor" = 125;
    };
  };

  # Two-tier swap on 62.6 GiB RAM: fast compressed zram (31.3 GiB) first,
  # spilling to a 16 GiB ext4 swapfile only when zram fills.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
    priority = 100;
  };
  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 16 * 1024; # 16 GiB
      priority = 10;
    }
  ];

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
    # Proactive per-process OOM killer: acts before RAM + swap exhaustion causes
    # page-cache thrashing. Uses --sort-by-rss so high-oom_score_adj small
    # processes do not distract from multi-GiB build processes, and --ignore so
    # the T3 Code server (t3, t3-resource-mon), delta/delta-app and core host
    # daemons are never killed while runaway child builds under them still can
    # be. With --sort-by-rss, --prefer counts compilers, linkers and the JVM
    # (Gradle) as 3 GiB larger than they are, so a build is killed before the
    # agent that started it, and --avoid counts claude as 3 GiB smaller.
    earlyoom = {
      enable = true;
      freeMemThreshold = 10;
      freeMemKillThreshold = 5;
      freeSwapThreshold = 20;
      freeSwapKillThreshold = 10;
      reportInterval = 0;
      extraArgs = [
        "--sort-by-rss"
        "--prefer"
        "^(rustc|cc1|cc1plus|cc1obj|clang|clang[+][+]|ld|ld[.]bfd|ld[.]gold|ld[.]lld|lld|mold|java)$"
        "--avoid"
        "^claude$"
        "--ignore"
        "^(t3|t3-resource-mon|delta|delta-app|sshd|awl|cliproxyapi|nix-daemon|systemd|systemd-journal|systemd-network|systemd-resolve|systemd-logind|systemd-timesyn|systemd-udevd|dbus-broker|dbus-broker-lau|nsncd|qemu-ga)$"
      ];
    };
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
  nix.settings = {
    trusted-users = ["dev"]; # merged with the default ["root"]
    # No cap on concurrent builds: a fixed job count leaves the host idle on
    # small derivations and still cannot bound memory (max-jobs counts per
    # client, so two agents building at once already doubled it). Memory is the
    # real risk, and nix-daemon's cgroup (below) handles it: MemoryHigh pushes
    # builds into swap, MemoryMax / MemorySwapMax kill a build process inside
    # the cgroup before builds can take the RAM and swap that T3, Delta and the
    # host daemons need, and CPUWeight / Nice keep the builds' CPU share low.
    # Each build may use all cores (0 = as many as the host has);
    # oversubscribing the CPU only slows the builds themselves.
    max-jobs = "auto";
    cores = 0;
  };

  # Put ~/.local/bin on PATH for login shells, non-interactive SSH (PAM), and
  # systemd user services so dev's self-updated binaries (t3, claude, etc.) work
  # everywhere without shadowing /run/wrappers/bin.
  environment.sessionVariables.PATH = ["$HOME/.local/bin"];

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

  # Allow running prebuilt dynamically linked Linux binaries (e.g. Claude Code).
  programs.nix-ld.enable = true;

  systemd = {
    # Replace idle cgroup-based systemd-oomd with per-process earlyoom above
    # (cgroup killing would terminate delta-runner along with any runaway child).
    oomd.enable = false;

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
      # Keep VPN and API proxy alive alongside Delta under memory pressure.
      awl.serviceConfig = {
        OOMScoreAdjust = -800;
        MemoryLow = "128M";
      };

      # Keep /var/lib/cliproxyapi/config.yaml mutable on the host (it holds API
      # keys and can be edited via the management UI) instead of regenerating it
      # on every restart. Skip cleanly if the host hasn't been provisioned yet.
      cliproxyapi = {
        preStart = lib.mkForce "";
        unitConfig.ConditionPathExists = "/var/lib/cliproxyapi/config.yaml";
        serviceConfig = {
          OOMScoreAdjust = -500;
          MemoryLow = "192M";
        };
      };

      # Deprioritize Nix builds relative to Delta/infrastructure and throttle
      # before they crowd out the whole host. Above MemoryHigh the kernel
      # reclaims and swaps builds out. Once builds reach MemoryMax of RAM (of
      # 62.6 GiB, leaving about 14 GiB for T3, agents and host daemons) and
      # MemorySwapMax of swap (half of zram, of 47.3 GiB in all), the cgroup's
      # own OOM killer kills the largest build process, so a runaway set of
      # builds fails instead of taking the T3 Code server with it.
      # OOMPolicy=continue keeps the daemon up when that happens.
      nix-daemon.serviceConfig = {
        Nice = 10;
        CPUWeight = 50;
        IOWeight = 50;
        OOMScoreAdjust = 200;
        OOMPolicy = "continue";
        MemoryHigh = "40G";
        MemoryMax = "48G";
        MemorySwapMax = "16G";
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
          # Priority 1 service: protect delta-runner from kernel OOM and
          # memory-reclaim starvation without using -1000 (which child builds
          # would inherit and become unkillable). OOMPolicy=continue prevents a
          # killed child process from taking down the runner itself.
          OOMScoreAdjust = -500;
          OOMPolicy = "continue";
          MemoryLow = "512M";
          CPUWeight = 200;
          IOWeight = 200;
        };
      };
    };
  };

  system.stateVersion = "27.05";
}
