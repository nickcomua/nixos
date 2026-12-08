{
  inputs,
  lib,
  pkgs,
  ...
}: let
  arch =
    {
      x86_64-linux = "amd64";
      aarch64-linux = "arm64";
    }.${
      pkgs.stdenv.hostPlatform.system
    };

  # Newest release = first <entry> of the locked release feed.
  feed = builtins.readFile inputs.awl-releases;
  latest = builtins.head (lib.splitString "</entry>" (builtins.elemAt (builtins.split "<entry>" feed) 2));
  capture = what: regex: let
    found = builtins.split regex latest;
  in
    if builtins.length found > 1
    then builtins.head (builtins.elemAt found 1)
    else throw "awl: no ${what} in the latest entry of the awl-releases feed";

  version = capture "version" "Repository/[0-9]+/v([0-9][^<]*)</id>";
  file = "awl-linux-${arch}-v${version}.tar.gz";
  awl = pkgs.stdenvNoCC.mkDerivation {
    pname = "awl";
    inherit version;
    src = pkgs.fetchurl {
      url = "https://github.com/anywherelan/awl/releases/download/v${version}/${file}";
      sha256 = capture "SHA-256 for ${file}" "([0-9a-f]{64})  ${lib.escapeRegex file}";
    };
    sourceRoot = ".";
    dontConfigure = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      install -Dm755 awl "$out/bin/awl"
      runHook postInstall
    '';
    meta = {
      description = "Decentralized peer-to-peer mesh VPN";
      homepage = "https://github.com/anywherelan/awl";
      license = lib.licenses.mpl20;
      platforms = ["x86_64-linux" "aarch64-linux"];
      mainProgram = "awl";
    };
  };
in {
  environment.systemPackages = [awl];
  boot.kernelModules = ["tun"];

  networking.firewall = {
    # Allow paired awl peers to reach all services listening on the VPN interface.
    trustedInterfaces = ["awl0"];
    # awl's peer-to-peer listener (TCP, and UDP for QUIC), so peers can dial in directly.
    allowedTCPPorts = [4363];
    allowedUDPPorts = [4363];
  };

  systemd.services.awl = {
    description = "Anywherelan peer-to-peer mesh VPN";
    wants = ["network-online.target"];
    after = ["network-online.target"];
    wantedBy = ["multi-user.target"];
    environment.AWL_DATA_DIR = "/var/lib/anywherelan";
    path = [pkgs.iproute2 pkgs.iptables pkgs.systemd pkgs.openresolv];
    serviceConfig = {
      ExecStart = "${awl}/bin/awl";
      StateDirectory = "anywherelan";
      StateDirectoryMode = "0700";
      WorkingDirectory = "/var/lib/anywherelan";
      UMask = "0077";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
