---
name: merge
description: Validates, commits, rebases, and lands changes directly to origin/main in the nixos repository. Use when merging or landing changes via Delta's Merge button or `/merge`.
metadata:
  delta-action: land
---

# Merge changes into `origin/main`

Validate the current workspace changes, commit and rebase them onto `origin/main`, push directly to `origin/main`, verify the commit on the remote, and report the outcome with Delta's `report-landed` skill.

## Constraints

- Use `git` directly (not `jj`) inside Delta worktrees so commits and pushes stay consistent with Delta's Git-backed worktree state.
- Always prefix Git commands that may open an editor (`commit`, `rebase`, `merge`, `tag`) with `GIT_EDITOR=true `.
- Never push to the `local` backlink remote — always push to `origin` (`https://github.com/nickcomua/nixos`).
- Never force-push `main`.
- Never run `sudo nixos-rebuild switch` or `darwin-rebuild switch`; applying the configuration to a live machine is a separate step.
- Always pass `.` to `nix fmt` (`nix fmt -- --check .` and `nix fmt .`) because `formatter = pkgs.alejandra` in `flake-parts/formatter.nix` reads stdin and hangs if invoked without a path.

## 1. Preflight

1. Fetch the latest default branch and inspect workspace state:
   ```sh
   git fetch origin main
   git --no-optional-locks status
   git log --oneline origin/main..HEAD
   ```
2. If there are no uncommitted changes and `origin/main..HEAD` is empty, stop and inform the user in ordinary prose that there is nothing new to merge (do not emit `<land-result>` for a no-op).
3. Review modified and untracked files before staging:
   - Abort and report failure if any plaintext secret, private key (e.g., `keys.txt`, `*.key`, `.env` with credentials), or stray build symlink (`result`, `result-*`) would be committed.
   - `secrets.yaml` is encrypted with sops-nix and is safe to commit only when it remains sops-encrypted (contains a top-level `sops:` metadata block).
4. Stage intended new untracked files (`git add <paths>`) before running Nix commands, because Nix flake evaluation ignores untracked files.

## 2. Local Verification

Run checks aligned with `.github/workflows/ci.yml` and `flake-parts/desktop-checks.nix`:

1. **Formatting (required):**
   ```sh
   nix fmt -- --check .
   ```
   If formatting fails, run `nix fmt .`, review the diff to ensure only formatting changed, and re-run `nix fmt -- --check .`.

2. **Linting (required):**
   ```sh
   statix check .
   ```
   If `statix` is not on `PATH`, run:
   ```sh
   nix run nixpkgs#statix -- check .
   ```
   Fix or stop on any blocking `statix` error that would fail CI's `check` job.

3. **Flake evaluation (affected hosts):**
   Determine which hosts are affected by the diff against `origin/main` (staged + unstaged + commits ahead) and evaluate each affected host:
   - **NixOS (`nixos`)** — evaluate when `flake.nix`, `flake.lock`, `flake-parts/hosts/default.nix`, `flake-parts/hosts/nixos/**`, `flake-parts/modules/_shared-nix.nix`, `flake-parts/modules/nixos/**`, `flake-parts/modules/home-manager/**`, or `flake-parts/modules/_programs/**` changed:
     ```sh
     nix eval .#nixosConfigurations.nixos.config.system.build.toplevel.drvPath
     ```
   - **Raspberry Pi (`alta`)** — evaluate when `flake.nix`, `flake.lock`, `flake-parts/hosts/default.nix`, `flake-parts/hosts/alta/**`, `flake-parts/modules/_shared-nix.nix`, or `flake-parts/modules/nixos/**` changed:
     ```sh
     nix eval .#nixosConfigurations.alta.config.system.build.toplevel.drvPath
     ```
   - **macOS (`Mykolas-MacBook-Pro`)** — evaluate when `flake.nix`, `flake.lock`, `flake-parts/hosts/default.nix`, `flake-parts/hosts/darwin/**`, `flake-parts/modules/_shared-nix.nix`, `flake-parts/modules/darwin/**`, `flake-parts/modules/home-manager/shared/**`, or `flake-parts/modules/home-manager/darwin/**` changed:
     ```sh
     nix eval .#darwinConfigurations.Mykolas-MacBook-Pro.system.drvPath
     ```

4. **Fast unit checks (on `x86_64-linux` when relevant files changed):**
   - `tests/**`, `flake-parts/desktop-checks.nix`, `flake-parts/hosts/nixos/assets/**`, `flake-parts/hosts/nixos/plugins/**`, or desktop/omarchy config:
     ```sh
     nix build .#checks.x86_64-linux.desktop-config --no-link
     ```
   - SSH agent/config or `tests/test_ssh_*.py`:
     ```sh
     nix build .#checks.x86_64-linux.ssh-agent-config --no-link
     ```
   - GPG/pinentry config:
     ```sh
     nix build .#checks.x86_64-linux.gpg-signing --no-link
     ```
   - Skip the heavy VM check (`desktop-plugins`) and full local system builds (`nixos-rebuild build` / `nix build ...toplevel`) unless the user explicitly asks for them.

## 3. Commit and Rebase

1. If there are uncommitted changes (including formatting fixes from Step 2), stage only the intended changes and create a clear, concise commit:
   ```sh
   GIT_EDITOR=true git commit -m "<concise summary>"
   ```
2. Fetch and rebase onto the latest `origin/main`:
   ```sh
   git fetch origin main
   GIT_EDITOR=true git rebase origin/main
   ```
3. If rebase hits a conflict:
   - Only resolve trivial, unambiguous conflicts; after resolving, re-run Step 2 verification before pushing.
   - For non-trivial conflicts, run `git rebase --abort` and report failure rather than guessing.

## 4. Push and Verify

1. Push the rebased commits directly to `origin/main`:
   ```sh
   git push origin HEAD:main
   ```
2. If the push is rejected as non-fast-forward because `origin/main` moved, fetch and rebase onto `origin/main` again (re-verifying if any files changed during rebase) and retry up to 2 times.
3. Verify the commit reached `origin/main`:
   ```sh
   git rev-parse HEAD
   git ls-remote origin refs/heads/main
   ```
   Confirm the remote SHA matches `HEAD`.
4. Do not wait for the cross-platform GitHub Actions builds (`build-nixos`, `build-alta`, `build-macos`) to finish; CI will run asynchronously and update `stable-nixos`, `stable-alta`, and `stable-darwin` on success.

## 5. Report Result

Load the built-in `report-landed` skill and follow its exact `<land-result>` specification:

- **On verified push to `origin/main`:** emit `<land-result>` with `outcome="landed"`, `target="main"`, `target-url="https://github.com/nickcomua/nixos/tree/main"`, `commit="<short-sha>"`, and `commit-url="https://github.com/nickcomua/nixos/commit/<short-sha>"`. Omit `ci-status` and `ci-url` unless you actually observed a completed CI outcome (never invent a status or URL).
- **On a blocking failure:** emit `<land-result outcome="failed" target="main">` with a concise body explaining the blocker and any action needed from the user.
