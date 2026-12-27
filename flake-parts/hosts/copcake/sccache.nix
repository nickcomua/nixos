# Rust compile cache (sccache) shared by every cargo build dev runs, so agent
# worktrees with separate target folders reuse each other's compiled libraries.
#
# The settings live in a wrapper around sccache instead of in the environment:
# whatever starts cargo (login shells, T3, Delta, user units, `nix develop`)
# gets them, and so does the server, also when a client has to start it.
#
# Not managed here, both in /home/dev/.cargo/config.toml:
# - rustc-wrapper = "/run/current-system/sw/bin/sccache"
# - sccache never caches incremental compiles, and cargo compiles crates inside
#   a checkout incrementally. crm-chat's largest library, tdlib-rs, is one, so
#   [profile.dev.package.tdlib-rs] turns that off for it alone.
#
# Notes: /home/dev/notes/cargo-build-folders.md
{
  lib,
  pkgs,
  ...
}: let
  minVersion = "0.21.0";

  # Before 0.20 sccache has no base folders for Rust, and 0.19 shared almost
  # nothing between target folders. Until flake.lock has a new enough nixpkgs,
  # take only sccache from a newer one (it is in cache.nixos.org).
  newerPkgs =
    import (builtins.fetchTarball {
      url = "https://github.com/NixOS/nixpkgs/archive/08188e72276848880a783b2a36619fe3766f3173.tar.gz";
      sha256 = "05hb68adgdddsb2vdy62pfarwnpq1rxnibb9xc0j46jwbx7rfaj7";
    }) {
      inherit (pkgs.stdenv.hostPlatform) system;
    };
  sccachePkg =
    if lib.versionAtLeast pkgs.sccache.version minVersion
    then pkgs.sccache
    else newerPkgs.sccache;

  # Paths under these are hashed relative to them (the longest match wins).
  # With any base folder set, sccache also ignores the target folder in OUT_DIR.
  baseDirs = lib.concatStringsSep ":" [
    "/home/dev/.t3/worktrees/crm-chat"
    "/home/dev/src/crm-chat"
    "/home/dev/src/crm-chat-work"
    "/var/cache/cargo"
  ];

  # The settings are defaults, so a test can point SCCACHE_DIR and the rest
  # elsewhere.
  sccache = pkgs.writeShellScriptBin "sccache" ''
    export SCCACHE_DIR="''${SCCACHE_DIR-/var/cache/sccache}"
    export SCCACHE_CACHE_SIZE="''${SCCACHE_CACHE_SIZE-100G}"
    if [ -z "''${SCCACHE_BASEDIRS+set}" ]; then
      # The folders above still leave each checkout's own name in the key. For
      # a crate inside a checkout, add the checkout itself.
      root=$PWD
      while [ -n "$root" ] && [ ! -e "$root/.git" ]; do root=''${root%/*}; done
      export SCCACHE_BASEDIRS="''${root:+$root:}${baseDirs}"
      # A crate that records its source folder is not shared between checkouts.
      export SCCACHE_BASEDIRS_VERBATIM_ENV_DEPS=CARGO_MANIFEST_DIR
    fi
    exec ${lib.getExe' sccachePkg "sccache"} "$@"
  '';
in {
  environment.systemPackages = [sccache];

  # The server runs every cached rustc as its child. As a unit of its own it
  # outlives the agent session whose build happened to need it first.
  systemd.user.services.sccache = {
    description = "sccache server (shared Rust compile cache)";
    wantedBy = ["default.target"];
    unitConfig.ConditionUser = "dev";
    # A restart breaks running builds: a new version waits for the next boot or
    # a manual `systemctl --user restart sccache` at a quiet moment.
    restartIfChanged = false;
    environment = {
      SCCACHE_START_SERVER = "1";
      SCCACHE_NO_DAEMON = "1";
      SCCACHE_IDLE_TIMEOUT = "0";
    };
    serviceConfig = {
      ExecStart = lib.getExe sccache;
      Restart = "always";
      RestartSec = 5;
      # One rustc killed for memory must not take the server with it.
      OOMPolicy = "continue";
    };
  };
}
