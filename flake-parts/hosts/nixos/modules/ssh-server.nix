# Key-only SSH login as nick. Port 22 is not opened in the firewall: the home
# LAN (networking.nix) and awl peers (awl0 is trusted) can already reach it.
_: {
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = ["nick"];
    };
  };

  users.users.nick.openssh.authorizedKeys.keys = [
    # YubiKeys: backup, main
    "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIEuxsuGRgSwuYMG6qnRfp6PtKJeqiodnoBZfWjr60cVrAAAACnNzaDpiYWNrdXA= mykola.korniichuk.ua@gmail.com"
    "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIBrifBZCQY/7CMq0ilnotbmiwL19La8YEklFFgi+Q6QDAAAACHNzaDptYWlu mykola.korniichuk.ua@gmail.com"
    # copcake: /home/dev/.ssh/id_ed25519_nixos
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINDfr5fjgVgjb0eR1dXHO0jphBw7OQI8q1dWdgMZbQln dev@copcake-to-nixos"
  ];
}
