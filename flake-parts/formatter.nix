# --- flake-parts/formatter.nix
_: {
  perSystem = {pkgs, ...}: {
    # alejandra, skipping the files nixarchy-apply copies verbatim from
    # ~/.config/nixarchy: reformatting them would make the next apply see
    # them as edited in the flake.
    formatter = pkgs.writeShellApplication {
      name = "alejandra";
      runtimeInputs = [pkgs.alejandra];
      text = ''
        exec alejandra --exclude ./nixarchy --exclude ./nixarchy-apps.nix "$@"
      '';
    };
  };
}
