# nixos

Multi-system Nix flake for NixOS (`nixos`), ARM Linux (`alta`), and macOS (`Mykolas-MacBook-Pro`).

## Commands

```bash
# NixOS
sudo nixos-rebuild switch --flake ~/.config/nixos/#nixos

# macOS
darwin-rebuild switch --flake ~/.config/nixos/#Mykolas-MacBook-Pro

# Checks & formatting
nix fmt .
nix fmt -- --check .
nix run nixpkgs#statix -- check .
nix flake update [input]
```

## Layout

- `flake.nix` — inputs and flake-parts entrypoint
- `flake-parts/hosts/` — host definitions (`nixos`, `alta`, `darwin/mykolas-macbook-pro`)
- `flake-parts/modules/` — shared system and home-manager modules
- `secrets.yaml` — sops-nix age-encrypted secrets (`sops secrets.yaml`)
- `.github/workflows/ci.yml` — CI checks, builds, and `stable-*` branch promotion

Version control uses [Jujutsu](https://martinvonz.github.io/jj/) (`jj status`, `jj commit -m "..."`, `jj git push`).
