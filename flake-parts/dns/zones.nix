# DNS zones on Cloudflare, applied with `nix run .#cloudflare-dns -- apply`
# (see default.nix).
#
# Each record is { type; name; ... } plus the fields for its type:
#   A, AAAA, ALIAS, CNAME, NS, TXT: target
#   MX: priority, target
#   SRV: priority, weight, port, target
#   CAA: tag, target, and optionally flag (default 0; 128 is "critical")
# and optionally ttl (seconds; default is Cloudflare's "auto") and, for
# A, AAAA, ALIAS and CNAME, proxied (default false). Names are relative to the
# zone ("@" is the zone itself); hostname targets end with a dot.
#
# deleteUnmanaged: delete records at Cloudflare that are not listed here.
# ignore: records left alone even then, as { name; type; target; } globs.
{
  "kaminazuma.com" = {
    deleteUnmanaged = true;

    ignore = [
      # alta's public IPv4 address, kept current by cloudflare-ddns on alta
      # (flake-parts/hosts/alta/public-services.nix).
      {
        name = "alta";
        type = "A";
      }
    ];

    records =
      # Alta's public services, straight to the home connection (not through
      # Cloudflare's proxy). The router forwards 22, 80 and 443 to alta.
      map (name: {
        type = "CNAME";
        inherit name;
        target = "alta.kaminazuma.com.";
      }) ["home" "money" "webdav" "cache" "ssh"]
      ++ [
        # Only Let's Encrypt, which issues alta's certificate, may issue.
        {
          type = "CAA";
          name = "@";
          tag = "issue";
          target = "letsencrypt.org";
        }

        # Google Search Console ownership.
        {
          type = "TXT";
          name = "@";
          target = "google-site-verification=Z9bm2xk878i6yrAsI2eGIseBqCKeMJm8lQ6DjrDy93o";
        }
      ];
  };
}
