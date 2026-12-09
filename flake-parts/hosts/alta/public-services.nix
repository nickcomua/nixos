# Alta's services on the internet, served directly (no Cloudflare Tunnel):
#   home.kaminazuma.com   -> Home Assistant
#   money.kaminazuma.com  -> Actual Budget
#   webdav.kaminazuma.com -> rclone WebDAV
#   cache.kaminazuma.com  -> Attic Nix binary cache (attic.nix)
#   ssh.kaminazuma.com    -> sshd (port 22, forwarded by the router)
#
# The router forwards ports 22, 80 and 443 to alta (router.nix). DNS: those
# names are CNAMEs to alta.kaminazuma.com (flake-parts/dns/zones.nix), whose A
# record cloudflare-ddns keeps at the home connection's current IP. nginx
# terminates TLS with a wildcard Let's Encrypt certificate obtained over DNS,
# so issuing it needs neither port 80 nor the records above.
{
  config,
  lib,
  pkgs,
  ...
}: let
  domain = "kaminazuma.com";
  # Local ports behind each public name.
  sites = {
    home = 8123;
    money = 5006;
    webdav = 8080;
    cache = 8090;
  };

  # Bitwarden Secrets Manager secret CLOUDFLARE_DNS_API_TOKEN (project "alta"):
  # Zone:Read and DNS:Edit on kaminazuma.com.
  tokenSecretId = "6bf64559-2770-4dd7-947f-b51a00f3e8a1";
  tokenDir = "/run/cloudflare-dns";

  fetchToken = pkgs.writeShellScript "fetch-cloudflare-dns-token" ''
    set -euo pipefail
    export BWS_ACCESS_TOKEN="$(${pkgs.coreutils}/bin/cat ${config.sops.secrets.BWS_ACCESS_TOKEN.path})"
    export BWS_SERVER_URL=https://vault.bitwarden.eu
    for delay in 1 2 4 8 16 0; do
      if token=$(${pkgs.bws}/bin/bws secret get ${tokenSecretId} --output json \
        | ${pkgs.jq}/bin/jq -er '.value | select(type == "string" and length > 0)'); then
        printf '%s' "$token" > ${tokenDir}/token
        printf 'CLOUDFLARE_API_TOKEN=%s\n' "$token" > ${tokenDir}/ddns.env
        exit 0
      fi
      ${pkgs.coreutils}/bin/sleep "$delay"
    done
    echo "Failed to fetch the Cloudflare DNS token from BWS" >&2
    exit 1
  '';
  tokenUnit = "cloudflare-dns-token.service";
  needsToken = {
    requires = [tokenUnit];
    after = [tokenUnit];
  };
in {
  systemd.services = {
    cloudflare-dns-token = {
      description = "Fetch the Cloudflare DNS API token from Bitwarden Secrets Manager";
      wants = ["network-online.target"];
      after = ["network-online.target" "sops-nix.service"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = fetchToken;
        # Root-only; ACME and cloudflare-ddns read it through systemd.
        RuntimeDirectory = "cloudflare-dns";
        RuntimeDirectoryMode = "0700";
        UMask = "0077";
      };
    };
    "acme-order-renew-${domain}" = needsToken;
    cloudflare-ddns = needsToken;
  };

  # Keeps alta.kaminazuma.com at the home connection's public IPv4 address.
  # The provider gives no IPv6.
  services.cloudflare-ddns = {
    enable = true;
    credentialsFile = "${tokenDir}/ddns.env";
    domains = ["alta.${domain}"];
    provider.ipv6 = "none";
    recordComment = "Managed by cloudflare-ddns on alta";
  };

  security.acme = {
    acceptTerms = true;
    certs.${domain} = {
      domain = "*.${domain}";
      dnsProvider = "cloudflare";
      credentialFiles.CLOUDFLARE_DNS_API_TOKEN_FILE = "${tokenDir}/token";
      inherit (config.services.nginx) group;
      reloadServices = ["nginx.service"];
    };
  };

  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;
    recommendedOptimisation = true;
    virtualHosts =
      {
        # Anything else, such as scanners hitting the bare IP, gets nothing.
        "_" = {
          default = true;
          rejectSSL = true;
          locations."/".return = "444";
        };
      }
      // lib.mapAttrs' (name: port:
        lib.nameValuePair "${name}.${domain}" {
          forceSSL = true;
          useACMEHost = domain;
          locations."/" = {
            proxyPass = "http://127.0.0.1:${toString port}";
            proxyWebsockets = true;
            # Stream uploads of any size (WebDAV files, Home Assistant
            # backups, Nix store paths pushed to Attic). After a large
            # upload, the backend can take minutes to answer (Attic chunks
            # and compresses it on alta's CPU), so wait up to an hour.
            extraConfig = ''
              client_max_body_size 0;
              proxy_request_buffering off;
              proxy_read_timeout 1h;
              proxy_send_timeout 1h;
            '';
          };
        })
      sites;
  };
}
