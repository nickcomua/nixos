# Attic, the Nix binary cache at https://cache.kaminazuma.com/nickcomua.
# CI pushes what it builds (.github/workflows/ci.yml), every host pulls from it
# (flake-parts/modules/_shared-nix.nix), and nginx proxies to it
# (public-services.nix). The cache is public for reading; pushing needs a
# token from `atticd-atticadm make-token`.
#
# Everything lives on the external SSD next to WebDAV (/srv/webdav/attic): the
# chunks in storage/ and the SQLite database in db/. atticd makes a synced
# database write for every 64 KiB chunk, which the SD card was too slow for
# (uploads ~2 MiB/s, card 70% busy) and which would wear out alta's system
# card. exFAT has no journal, so a power cut can damage the cache; CI refills
# it. exFAT has no per-file owners either: the whole drive belongs to
# webdav:webdav with group access (webdav.nix), so atticd joins that group.
{pkgs, ...}: let
  storage = "/srv/webdav/attic";
  db = "${storage}/db/server.db";
  secretDir = "/var/lib/atticd-secret";
  secretEnv = "${secretDir}/env";

  # atticd never collects SQLite statistics, so SQLite picks the wrong index
  # for its chunk lookup and scans every chunk per uploaded chunk: uploads
  # crawl at ~200 KiB/s with atticd at 100% CPU (upstream issue
  # zhaofengli/attic#377). A bounded ANALYZE before each start fixes the plan.
  analyze = pkgs.writeShellScript "atticd-analyze" ''
    set -euo pipefail
    if [ -e ${db} ]; then
      ${pkgs.sqlite}/bin/sqlite3 ${db} 'PRAGMA analysis_limit=1000; ANALYZE;'
    fi
  '';

  prepare = pkgs.writeShellScript "prepare-atticd" ''
    set -euo pipefail
    # Never create a fallback data directory on the internal SD card.
    ${pkgs.util-linux}/bin/mountpoint -q /srv/webdav
    mkdir -p ${storage}/storage ${storage}/db
  '';
in {
  services = {
    atticd = {
      enable = true;
      environmentFile = secretEnv;
      settings = {
        listen = "127.0.0.1:8090";
        api-endpoint = "https://cache.kaminazuma.com/";
        storage = {
          type = "local";
          path = "${storage}/storage";
        };
        database.url = "sqlite://${db}?mode=rwc";
        # Remove store paths that nobody uploaded or downloaded for this long.
        garbage-collection.default-retention-period = "6 months";
      };
    };

    # A newly attached drive starts atticd again after a missing-drive boot.
    udev.extraRules = ''
      ACTION=="add", SUBSYSTEM=="block", ENV{ID_FS_UUID}=="69BC-736E", TAG+="systemd", ENV{SYSTEMD_WANTS}+="atticd.service"
    '';

    # The cache for machines on the awl mesh VPN (modules/nixos/anywherelan.nix)
    # at http://alta.awl/nickcomua. awl encrypts and authenticates the traffic
    # itself and connects directly over the LAN when both ends are at home, so
    # plain HTTP is enough here.
    nginx.virtualHosts."alta.awl" = {
      # Only awl peers (awl's 10.64.0.0/11 network): port 80 is also forwarded
      # from the internet.
      extraConfig = ''
        allow 10.64.0.0/11;
        deny all;
      '';
      locations."/" = {
        proxyPass = "http://127.0.0.1:8090";
        extraConfig = ''
          client_max_body_size 0;
          proxy_request_buffering off;
          proxy_read_timeout 1h;
          proxy_send_timeout 1h;
        '';
      };
    };
  };

  systemd.services = {
    # The key that signs atticd's access tokens (the cache's Nix signing key
    # is separate and lives in atticd's database). Created once, here on
    # alta; if it is lost, only tokens need reissuing.
    atticd-secret = {
      description = "Create atticd's token signing key";
      requiredBy = ["atticd.service"];
      before = ["atticd.service"];
      unitConfig.ConditionPathExists = "!${secretEnv}";
      path = [pkgs.openssl pkgs.coreutils];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
      };
      script = ''
        set -o pipefail
        mkdir -p ${secretDir}
        key=$(openssl genrsa -traditional 4096 | base64 -w0)
        printf 'ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64=%s\n' "$key" > ${secretEnv}.new
        mv ${secretEnv}.new ${secretEnv}
      '';
    };

    # A separate unit, because systemd sets up atticd's sandbox (which needs
    # the storage directory to exist) before any of atticd's own commands run.
    atticd-storage = {
      description = "Create atticd's storage directory on the SSD";
      requiredBy = ["atticd.service"];
      before = ["atticd.service"];
      bindsTo = ["srv-webdav.mount"];
      after = ["srv-webdav.mount"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = prepare;
      };
    };

    atticd = {
      # Runs only while the SSD is mounted, like WebDAV.
      bindsTo = ["srv-webdav.mount"];
      after = ["srv-webdav.mount"];
      serviceConfig = {
        SupplementaryGroups = ["webdav"];
        # The database directory (the module only opens up storage/).
        ReadWritePaths = ["${storage}/db"];
        # Runs as atticd, inside its sandbox, while atticd is not yet running.
        ExecStartPre = [analyze];
      };
    };
  };

  # Reach the cache through alta's own nginx, instead of out through the
  # router and back in via the public address.
  networking.hosts."127.0.0.1" = ["cache.kaminazuma.com"];

  # `attic` for managing caches (`attic login local http://127.0.0.1:8090 <token>`).
  environment.systemPackages = [pkgs.attic-client];
}
