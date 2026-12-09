#!/usr/bin/env bash
# Pushes every store path this CI job added to the Attic cache on alta
# (flake-parts/hosts/alta/attic.nix). Attic skips paths that cache.nixos.org
# already has. Usage: attic-push.sh <file listing the store before the build>
set -euo pipefail

before=$1
if [ -z "${ATTIC_TOKEN:-}" ]; then
  echo "ATTIC_TOKEN is not set (e.g. a pull request from a fork); not pushing."
  exit 0
fi

attic=$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#attic-client)/bin/attic
"$attic" login alta https://cache.kaminazuma.com "$ATTIC_TOKEN"

new=$RUNNER_TEMP/new-store-paths
nix path-info --all | sort | comm -13 <(sort "$before") - | grep -v '\.drv$' > "$new" || true
echo "$(wc -l < "$new" | tr -d ' ') new store paths"
"$attic" push alta:nickcomua --stdin < "$new"
