# Networking, NetworkManager, and declarative nftables firewall rules.
_: {
  networking = {
    hostName = "nixos";
    nftables.enable = true;
    networkmanager = {
      enable = true;
      settings.connection."wifi.powersave" = 2;
    };
    firewall = {
      allowedTCPPorts = [
        9000
        9001
      ];
      # Home LAN (wired + Wi-Fi): accept 192.168.1.0/24 and IPv6 link-local
      # (covers Hermes, Orca, Cactus on LAN); Docker, Tailscale, etc. stay filtered.
      # USB interface: allow only Cactus microphone WebSocket (18765).
      extraInputRules = ''
        iifname { "enp5s0", "wlp6s0" } ip saddr 192.168.1.0/24 accept
        iifname { "enp5s0", "wlp6s0" } ip6 saddr fe80::/10 accept
        iifname "enp8s0f3u*" ip saddr 172.16.42.0/24 tcp dport 18765 accept
      '';
    };
  };
}
