# NixOS host configuration
{
  pkgs,
  lib,
  inputs,
  config,
  ...
}: let
  sharedNix = import ../../modules/_shared-nix.nix;
  kleopatra = pkgs.symlinkJoin {
    name = "kleopatra-with-gtk-schemas";
    paths = [pkgs.kdePackages.kleopatra];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      # The desktop's GTK Qt theme needs GTK schemas for native file dialogs.
      wrapProgram "$out/bin/kleopatra" \
        --prefix XDG_DATA_DIRS : "${pkgs.gtk3}/share/gsettings-schemas/${pkgs.gtk3.name}"
    '';
  };
  vlcLaunch = pkgs.writeScript "vlc-ts-tolerant" (
    builtins.replaceStrings
    ["@vlc@" "@python@"]
    [
      (lib.getExe pkgs.vlc)
      "${pkgs.python3}/bin/python3"
    ]
    (builtins.readFile ./assets/vlc-launch.sh)
  );
  # Desktop files call the store path, so the wrapper has to replace that path.
  vlcTsTolerant = pkgs.symlinkJoin {
    name = "vlc-ts-tolerant";
    paths = [pkgs.vlc];
    postBuild = ''
      rm -f "$out/bin/vlc"
      cp ${vlcLaunch} "$out/bin/vlc"
      chmod 0555 "$out/bin/vlc"
      for desktop in "$out"/share/applications/*.desktop; do
        [ -e "$desktop" ] || continue
        tmp=$(mktemp)
        cp -L "$desktop" "$tmp"
        rm -f "$desktop"
        mv "$tmp" "$desktop"
        substituteInPlace "$desktop" \
          --replace-fail "${lib.getExe pkgs.vlc}" "$out/bin/vlc"
      done
    '';
  };
in {
  imports = [
    ./hardware-configuration.nix

    # Host modules
    ./modules/nixarchy.nix
    ./modules/nixarchy-options-doc.nix
    ./modules/networking.nix
    ./modules/security.nix
    ./modules/helium.nix
    ./modules/apfs.nix
    ./modules/os-prober.nix
    ./modules/desktop-memory.nix
    ./modules/gpg-signing.nix
    ./modules/ssh-connection-reuse.nix
    ./modules/iphone-usb-share.nix
    ./modules/wifi-hotspot.nix
    ./modules/anywherelan.nix
    ./modules/waydroid.nix
    ./modules/rea-tools.nix
    ./modules/voice-to-text-bot.nix

    # Flake & program modules
    inputs.determinate.nixosModules.default
    inputs.sops-nix.nixosModules.sops
    ../../modules/_programs/whisper-transcribe
    ../../modules/_programs/tradingview
    ../../modules/_programs/grok-bot
  ];

  # bws 2.1.0 links against SQLite, omitted from the current nixpkgs recipe.
  nixpkgs.overlays = [
    (final: prev: {
      bws = prev.bws.overrideAttrs (old: {
        buildInputs = (old.buildInputs or []) ++ [final.sqlite];
      });
    })
  ];

  nixpkgs.config.allowUnfree = true;

  # Nix settings - caches and experimental features
  nix.settings = {
    inherit (sharedNix.caches) substituters;
    trusted-public-keys = sharedNix.caches.trustedPublicKeys;
    experimental-features = sharedNix.experimentalFeatures;
    trusted-users = ["root" "nick"];
  };

  # Secrets
  sops = {
    defaultSopsFile = ../../../secrets.yaml;
    age.keyFile = "/home/nick/.config/sops/age/keys.txt";
    secrets = {
      "gmail-push-token" = {};
      "telegram-bot-token" = {};
      "BWS_ACCESS_TOKEN" = {
        owner = "nick";
        mode = "0400";
      };
    };
  };

  # Bootloader & emulation
  boot = {
    extraModprobeConfig = ''
      options iwlmvm power_scheme=1
    '';
    binfmt.emulatedSystems = ["aarch64-linux"];
    loader.grub = {
      enable = true;
      devices = ["nodev"];
      efiInstallAsRemovable = true;
      efiSupport = true;
      useOSProber = true;
      theme = pkgs.stdenv.mkDerivation {
        pname = "distro-grub-themes";
        version = "3.1";
        src = pkgs.fetchFromGitHub {
          owner = "AdisonCavani";
          repo = "distro-grub-themes";
          rev = "v3.1";
          hash = "sha256-ZcoGbbOMDDwjLhsvs77C7G7vINQnprdfI37a9ccrmPs=";
        };
        installPhase = "cp -r customize/nixos $out";
      };
    };
  };

  time.timeZone = "Europe/Amsterdam";
  i18n = {
    defaultLocale = "en_US.UTF-8";
    extraLocaleSettings = {
      LC_ADDRESS = "nl_NL.UTF-8";
      LC_IDENTIFICATION = "nl_NL.UTF-8";
      LC_MEASUREMENT = "nl_NL.UTF-8";
      LC_MONETARY = "nl_NL.UTF-8";
      LC_NAME = "nl_NL.UTF-8";
      LC_NUMERIC = "nl_NL.UTF-8";
      LC_PAPER = "nl_NL.UTF-8";
      LC_TELEPHONE = "nl_NL.UTF-8";
      LC_TIME = "nl_NL.UTF-8";
    };
  };

  xdg.portal.extraPortals = [
    pkgs.xdg-desktop-portal-gnome
    pkgs.xdg-desktop-portal-luminous
  ];

  # System services
  services = {
    flatpak.enable = true;
    xserver = {
      enable = true;
      xkb = {
        layout = "us";
        variant = "";
      };
    };
    displayManager = {
      defaultSession = "omarchy";
      ly.enable = false;
    };
    desktopManager.gnome.enable = false;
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
    printing.enable = true;
    power-profiles-daemon.enable = true;
    upower.enable = true;
    pulseaudio.enable = false;
    pipewire = {
      enable = true;
      alsa = {
        enable = true;
        support32Bit = true;
      };
      pulse.enable = true;
    };
    tailscale.enable = true;
    seatd.enable = true;
    # gnome-keyring owns org.freedesktop.secrets; stays secrets-only so gcr-ssh-agent owns SSH.
    gnome.gnome-keyring.enable = true;
    pcscd.enable = true;

    udev.extraRules = ''
      # Allow i2c group to access I2C devices for DDC/CI monitor control
      SUBSYSTEM=="i2c-dev", GROUP="i2c", MODE="0666"
      KERNEL=="i2c-[0-9]*", GROUP="i2c", MODE="0666"

      # Grant battery_ctl group write access to IdeaPad battery conservation mode
      SUBSYSTEM=="power_supply", KERNEL=="BAT0", RUN+="${pkgs.coreutils}/bin/chgrp battery_ctl /sys%p/extensions/ideapad_laptop/conservation_mode", RUN+="${pkgs.coreutils}/bin/chmod g+w /sys%p/extensions/ideapad_laptop/conservation_mode"

      ACTION=="remove",\
        ENV{ID_BUS}=="usb",\
        ENV{ID_MODEL_ID}=="0407",\
        ENV{ID_VENDOR_ID}=="1050",\
        ENV{ID_VENDOR}=="Yubico",\
        RUN+="${pkgs.systemd}/bin/loginctl lock-sessions"
    '';
    udev.packages = [
      pkgs.yubikey-personalization
      # Set uaccess before 73-seat-late.rules schedules the active-seat ACL.
      (pkgs.writeTextDir "lib/udev/rules.d/70-tobii-4c.rules" ''
        SUBSYSTEM=="usb", ATTR{idVendor}=="2104", ATTR{idProduct}=="0127", MODE="0660", TAG+="uaccess"
        SUBSYSTEM=="usb", ATTR{idVendor}=="2104", ATTR{idProduct}=="0102", MODE="0660", TAG+="uaccess"
      '')
    ];
  };

  # Hardware
  hardware = {
    graphics.enable32Bit = true;
    openrazer = {
      enable = true;
      # OpenRazer copies .ko files instead of modules_install, bypassing module signing.
      packages.kernel = config.boot.kernelPackages.openrazer.overrideAttrs (old: {
        postInstall =
          (old.postInstall or "")
          + ''
            for module in "$out/lib/modules/${config.boot.kernelPackages.kernel.modDirVersion}/kernel/drivers/hid/"*.ko; do
              ${lib.getExe pkgs.buildPackages.kmodigest} "$module"
            done
          '';
      });
    };
    bluetooth = {
      enable = true;
      powerOnBoot = true;
      settings.General.DeviceID = "bluetooth:004C:0000:0000";
    };
  };

  systemd.services.fix-i2c-permissions = {
    description = "Fix I2C device permissions for ddcutil";
    wantedBy = ["multi-user.target"];
    serviceConfig.Type = "oneshot";
    script = ''
      chmod 666 /dev/i2c-* 2>/dev/null || true
      chgrp i2c /dev/i2c-* 2>/dev/null || true
    '';
  };

  systemd.tmpfiles.rules = [
    # Clear stale /.host-etc so Steam's FHS wrapper exposes the real /etc.
    "r! /.host-etc - - - - -"
  ];

  # Programs
  programs = {
    whisper-transcribe.enable = true;
    nix-ld = {
      enable = true;
      libraries = with pkgs; [
        dbus
        libsecret
        at-spi2-core
        cups
        cairo
        gtk3
        pango
        libxcomposite
        libxdamage
        libxfixes
        libgbm
        expat
      ];
    };
    hyprland = {
      enable = true;
      xwayland.enable = true;
    };
    kdeconnect.enable = true;
    zsh.enable = true;
    firefox.enable = true;
    seahorse.enable = true;
    gnupg.agent = {
      enable = true;
      enableExtraSocket = true;
      # enableSSHSupport breaks FIDO SSH signing.
    };
  };

  # Users & virtualization
  users = {
    groups.i2c = {};
    groups.battery_ctl = {};
    users.nick = {
      isNormalUser = true;
      description = "Nick";
      shell = pkgs.zsh;
      extraGroups = [
        "networkmanager"
        "wheel"
        "i2c"
        "docker"
        "battery_ctl"
        "openrazer"
      ];
    };
  };

  home-manager = {
    backupFileExtension = "hm-backup";
    users.nick = import ./nick.nix;
  };

  virtualisation.docker.enable = true;

  # Environment & packages
  environment = {
    localBinInPath = true;
    pathsToLink = ["/share/omarchy"];
    variables = {
      XDG_RUNTIME_DIR = "/run/user/$UID";
      BROWSER = "helium";
      BWS_SERVER_URL = "https://vault.bitwarden.eu";
    };
    etc."inputrc".text = ''
      $include /etc/inputrc.default
      set enable-bracketed-paste off
    '';
    systemPackages = with pkgs; [
      kdePackages.krfb
      sshfs
      yubioath-flutter
      kleopatra
      floorp-bin
      inputs.delta.packages.${pkgs.stdenv.hostPlatform.system}.delta
      inputs.horse-browser.packages.${pkgs.stdenv.hostPlatform.system}.default
      (inputs.prismlauncher-cracked.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
        jdks = [jdk25 jdk21 jdk17 jdk8];
      })
      direnv
      bubblewrap
      fnm
      zellij
      jujutsu
      iw
      pkg-config
      llvmPackages.bintools
      glibc.dev
      glib.dev
      openssl
      gg-jj
      libsecret
      telegram-desktop
      google-cloud-sdk
      super-productivity
      discord
      bluetui
      pavucontrol
      qt6.qtwebsockets
      kdePackages.krdp
      kdePackages.ark
      kdePackages.partitionmanager
      bitwarden-cli
      secretspec
      sops
      openrazer-daemon
      polychromatic
      age
      proton-vpn
      qbittorrent
      vlcTsTolerant
    ];
  };

  fonts.packages = with pkgs; [
    nerd-fonts.droid-sans-mono
    nerd-fonts.jetbrains-mono
  ];

  system.stateVersion = "25.11";
}
