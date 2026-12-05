# Nixarchy desktop configuration. App, service and advanced selections come
# from the omarchy panel: edit ~/.config/nixarchy/*.nix (or use the panel),
# then `nixarchy-apply` copies them into ../../../../nixarchy/.
{
  inputs,
  pkgs,
  ...
}: {
  imports = [
    inputs.nixarchy.nixosModules.nixarchy
    ../../../../nixarchy-apps.nix
  ];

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
          ${pkgs.python3}/bin/python3 ${../assets/patch-omarchy-auth.py} .
        '';
      # Run after Nixarchy's own notification patches, not before their anchors.
      postInstall =
        (old.postInstall or "")
        + ''
          ${pkgs.python3}/bin/python3 ${../assets/patch-omarchy-auth.py} --notifications "$out/share/omarchy"
          # Keep nixos-fleet skill description within the 1024-byte agent frontmatter limit.
          if grep -qF 'this skill owns the shape of a multi-host flake.' \
            "$out/share/omarchy/default/agents/skills/nixos-fleet/SKILL.md"; then
            substituteInPlace "$out/share/omarchy/default/agents/skills/nixos-fleet/SKILL.md" \
              --replace-fail 'this skill owns the shape of a multi-host flake.' \
                             'this skill owns multi-host layout.'
          fi
        '';
    });
  };
}
