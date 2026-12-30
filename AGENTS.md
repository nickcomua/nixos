# AGENTS.md

Multi-system Nix flake (`flake-parts`) managing four hosts:

- `nixos` (`x86_64-linux`) — main NixOS desktop with home-manager and Determinate Nix
- `alta` (`aarch64-linux`) — headless ARM server (no home-manager; Determinate Nix disabled pending upstream CI fix)
- `copcake` (`aarch64-linux`) — netcup ARM VPS running SSH, awl, QEMU guest agent, a Delta runner and a self-updating T3 Code server (as user `dev`, passwordless sudo), CLIProxyAPI, and bws (token via sops with the SSH host key); installed with nixos-anywhere + disko, reached as `root@copcake.awl`
- `Mykolas-MacBook-Pro` (`aarch64-darwin`) — macOS with `nix-darwin`, home-manager, and Determinate Nix (`nix.enable = false`)

## Commands

```bash
# Format (always pass `.` — alejandra reads stdin without a path)
nix fmt .
nix fmt -- --check .

# Lint
nix run nixpkgs#statix -- check .
nix run nixpkgs#deadnix -- .

# Evaluate host derivations
nix eval .#nixosConfigurations.nixos.config.system.build.toplevel.drvPath
nix eval .#nixosConfigurations.alta.config.system.build.toplevel.drvPath
nix eval .#darwinConfigurations.Mykolas-MacBook-Pro.system.drvPath

# Build NixOS without switching
nix build .#nixosConfigurations.nixos.config.system.build.toplevel --no-link
```

VCS is **Jujutsu (`jj`)** (`jj status`, `jj commit -m "..."`, `jj git push`), except when landing with the `merge` skill (`/merge`), which uses `git`.

## Conventions

- **Auto-loader (`flake-parts/_bootstrap.nix`)**: imports all `.nix` files under `flake-parts/`. Entries starting with `_` are ignored; if `dir/default.nix` exists, only `default.nix` is loaded (children are not recursed). Keep `default.nix` stub files in `modules/nixos/` and `modules/darwin/` so `_bootstrap.nix` does not load host modules as flake-parts modules.
- **Home-manager loading**: `flake-parts/hosts/default.nix` auto-loads all `flake.homeModules` (from `flake-parts/modules/home-manager/default.nix`) plus `sops` into NixOS hosts with `withHomeManager = true`. Darwin hosts do **not** auto-load `flake.homeModules`; each user config under `flake-parts/hosts/darwin/<host>/<user>.nix` imports its own modules explicitly.
- **T3 Code**: `hosts/nixos/modules/t3code.nix` (desktop app) and `hosts/copcake/t3code.nix` (server) update T3 daily outside the Nix store. Both import `modules/nixos/t3code-telegram.nix`, which sends Telegram notifications.
- **Shared Nix caches**: configured once in `flake-parts/modules/_shared-nix.nix` and imported by all hosts.
- **Secrets (`sops-nix`)**: encrypted in `secrets.yaml` using keys in `.sops.yaml` (edit with `sops secrets.yaml`). Never commit plaintext secrets or `~/.config/sops/age/keys.txt`.
- **CI (`.github/workflows/ci.yml`)**: runs `nix fmt -- --check .`, `statix`, and host builds; successful `main` builds promote to `stable-nixos` and `stable-alta`. macOS CI (`build-macos`, `promote-darwin`) is off at the user's request.
