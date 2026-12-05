# Nixarchy desktop configuration and declarative app selection.
{
  inputs,
  pkgs,
  ...
}: {
  imports = [inputs.nixarchy.nixosModules.nixarchy];

  programs.nixarchy = {
    enable = true;
    user = "nick";
    flake = "/home/nick/.config/nixos";
    defaultAgent = null;
    preinstalls = true;
    displayManager = true;
    bootSplash = "force";
    shellIntegration = false;
    bashIntegration = false;
    binaryCaches = false;
    package = (pkgs.extend inputs.nixarchy.overlays.default).omarchy.overrideAttrs (old: {
      postPatch =
        (old.postPatch or "")
        + ''
          substituteInPlace default/sddm/omarchy/Main.qml \
            --replace-fail 'Keys.onPressed: {' 'Keys.onPressed: function(event) {'
          ${pkgs.python3}/bin/python3 ${../assets/patch-omarchy-auth.py} .
        '';
      # Run after Nixarchy's own notification patches, not before their anchors.
      postInstall =
        (old.postInstall or "")
        + ''
          ${pkgs.python3}/bin/python3 ${../assets/patch-omarchy-auth.py} --notifications "$out/share/omarchy"
        '';
    });

    apps = {
      # Services
      bitwarden.enable = true;
      nordvpn.enable = true;

      # Utilities
      aether.enable = true;
      android-tools.enable = true;
      omacalc.enable = true;
      omacut.enable = true;
      omawrite.enable = true;
      scrcpy.enable = true;

      # Terminal & AI
      ghostty.enable = true;
      codex.enable = true;
      dictation.enable = true;

      # Browsers
      chrome.enable = true;
      firefox.enable = true;

      # Development & Editors
      uv.enable = true;
      cursor.enable = true;
      vscode.enable = true;
      zed.enable = true;

      # Gaming
      heroic.enable = true;
      steam = {
        enable = true;
        settings = {
          package = pkgs.steam.override {
            extraEnv = {
              SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
              SSL_CERT_DIR = "/etc/ssl/certs";
              CURL_CA_BUNDLE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
            };
            extraProfile = ''
              rm -rf /etc/ssl/certs /etc/pki
              mkdir -p /etc/ssl/certs /etc/pki/tls/certs
              ln -sf ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt /etc/ssl/certs/ca-certificates.crt
              ln -sf ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt /etc/ssl/certs/ca-bundle.crt
              ln -sf ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt /etc/pki/tls/certs/ca-bundle.crt
            '';
          };
          remotePlay.openFirewall = true;
          dedicatedServer.openFirewall = true;
        };
      };

      # Notes
      obsidian.enable = true;
    };
  };
}
