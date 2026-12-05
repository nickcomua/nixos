{
  config,
  lib,
  pkgs,
  inputs,
  osConfig,
  ...
}: let
  omarchyTree = osConfig.programs.nixarchy.tree or "${config.programs.nixarchy.package}/share/omarchy";
  logindLock = pkgs.writeShellApplication {
    name = "omarchy-logind-lock";
    runtimeInputs = [pkgs.dbus pkgs.systemd];
    text = ''
      # Follow only this graphical session, not another user's lock requests.
      session="''${XDG_SESSION_ID:?Missing graphical session ID}"
      session_path=$(busctl call org.freedesktop.login1 /org/freedesktop/login1 \
        org.freedesktop.login1.Manager GetSession s "$session")
      session_path="''${session_path#o \"}"
      session_path="''${session_path%\"}"
      dbus-monitor --system \
        "type='signal',sender='org.freedesktop.login1',path='$session_path',interface='org.freedesktop.login1.Session',member='Lock'" \
        | while IFS= read -r event; do
          if [[ "$event" == signal\ * && "$event" == *"interface=org.freedesktop.login1.Session; member=Lock" ]]; then
            /run/current-system/sw/bin/omarchy-shell lock lock
          fi
        done
    '';
  };
in {
  imports = [inputs.nixarchy.homeManagerModules.nixarchy];

  programs.nixarchy = {
    enable = true;
    defaultTheme = "tokyo-night";
    # Share the patched Omarchy package defined at the NixOS host level.
    inherit (osConfig.programs.nixarchy) package;
    defaultPlugins = {
      herdr = false;
      microvm = false;
      gliff-manager = false;
    };
  };

  home = {
    sessionVariables = {
      NIXARCHY_FLAKE = "/home/nick/.config/nixos";
      NH_ELEVATION_STRATEGY = "/run/wrappers/bin/pkexec";
      ELECTRON_OZONE_PLATFORM_HINT = "wayland";
    };

    # Point the live Hyprland/systemd session at this generation's Omarchy tree
    # after a switch and restart the shell onto it (best-effort).
    activation.nixarchySessionEnv = lib.hm.dag.entryAfter ["writeBoundary"] ''
      runtimeDir="/run/user/$(id -u)"
      export XDG_RUNTIME_DIR="$runtimeDir"
      export DBUS_SESSION_BUS_ADDRESS="unix:path=$runtimeDir/bus"
      systemctl=${pkgs.systemd}/bin/systemctl
      currentOmarchyPath=$($systemctl --user show-environment 2>/dev/null | sed -n 's/^OMARCHY_PATH=//p' | tail -n 1)
      if [[ "$currentOmarchyPath" != "${omarchyTree}" ]]; then
        if [[ -n "$currentOmarchyPath" && -d "$currentOmarchyPath/shell" ]]; then
          while timeout 5 /run/current-system/sw/bin/quickshell kill -p "$currentOmarchyPath/shell" --any-display >/dev/null 2>&1; do :; done
        fi
        currentPath=$($systemctl --user show-environment 2>/dev/null | sed -n 's/^PATH=//p' | tail -n 1)
        newPath="${omarchyTree}/bin"
        IFS=: read -r -a pathParts <<< "$currentPath"
        for part in "''${pathParts[@]}"; do
          if [[ -n "$part" && "$part" != *nixarchy-omarchy-tree/bin ]]; then
            newPath="$newPath:$part"
          fi
        done
        $systemctl --user set-environment "OMARCHY_PATH=${omarchyTree}" "PATH=$newPath" || true
        hyprDir=$(find "$runtimeDir/hypr" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -n 1 | cut -d' ' -f2-)
        if [[ -n "$hyprDir" ]]; then
          export HYPRLAND_INSTANCE_SIGNATURE="''${hyprDir##*/}"
          /run/current-system/sw/bin/hyprctl eval "hl.env('OMARCHY_PATH', '${omarchyTree}')" >/dev/null 2>&1 || true
          /run/current-system/sw/bin/hyprctl eval "hl.env('PATH', '$newPath')" >/dev/null 2>&1 || true
          env "OMARCHY_PATH=${omarchyTree}" "PATH=$newPath" "${omarchyTree}/bin/omarchy-restart-shell" >/dev/null 2>&1 || true
        fi
      fi
    '';

    # Seed the default agent once; subsequent UI changes belong to the user.
    activation.nixarchyDefaultAgent = lib.mkForce (lib.hm.dag.entryAfter ["writeBoundary"] "");
  };

  # Repository uses jj; disable upstream's Git setup wizard on login.
  xdg.configFile."omarchy/hooks/post-boot.d/config-repo".enable = false;

  # Mask Omarchy's Discord web app shortcut in favor of the native client.
  xdg.desktopEntries."omarchy-Discord" = {
    name = "Discord";
    settings.Hidden = "true";
  };

  systemd.user.services.omarchy-logind-lock = {
    Unit = {
      Description = "Forward logind lock requests to the Omarchy lock screen";
      After = ["graphical-session.target"];
      PartOf = ["graphical-session.target"];
    };
    Service = {
      ExecStart = "${logindLock}/bin/omarchy-logind-lock";
      Restart = "on-failure";
      RestartSec = 2;
    };
    Install.WantedBy = ["graphical-session.target"];
  };
}
