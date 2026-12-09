# Cloudflare DNS as code, with DNSControl. Records live in zones.nix.
#   nix run .#cloudflare-dns                  show what would change
#   nix run .#cloudflare-dns -- apply         make Cloudflare match
#   nix run .#cloudflare-dns -- export [zone] print the live zone, to import it
#   nix run .#cloudflare-dns -- check         validate zones.nix offline
_: let
  zones = import ./zones.nix;
  # Bitwarden Secrets Manager secret (project "alta") holding a Cloudflare API
  # token with Zone:Read, DNS:Edit and SSL and Certificates:Edit.
  tokenSecretKey = "CLOUDFLARE_DNS_API_TOKEN";
in {
  perSystem = {pkgs, ...}: let
    dnsconfig =
      pkgs.writeText "dnsconfig.js"
      ("var ZONES = ${builtins.toJSON zones};\n" + builtins.readFile ./dnsconfig.js);

    tool = pkgs.writeShellApplication {
      name = "cloudflare-dns";
      # bws is not bundled (it is unfree): the one on PATH is used, which on
      # the nixos host reads its access token from the login keyring.
      runtimeInputs = [pkgs.dnscontrol pkgs.jq pkgs.coreutils];
      text = ''
        export BWS_SERVER_URL=''${BWS_SERVER_URL:-https://vault.bitwarden.eu}
        config=${dnsconfig}

        # Fetch the token here rather than in a `--creds !program`, because
        # DNSControl hides a credentials program's error messages.
        load_creds() {
          local token
          token=$(bws secret list --output json --color no \
            | jq -r --arg key ${tokenSecretKey} '[.[] | select(.key == $key)] | if length == 1 then .[0].value else empty end')
          if [ -z "$token" ]; then
            echo "cloudflare-dns: expected one bws secret named ${tokenSecretKey}." >&2
            echo "Create a Cloudflare API token with Zone:Read, DNS:Edit and SSL and Certificates:Edit" >&2
            echo "for the zone, and store it in Bitwarden Secrets Manager under that name." >&2
            exit 1
          fi
          CLOUDFLARE_DNS_CREDS=$(jq -n --arg token "$token" '{cloudflare: {TYPE: "CLOUDFLAREAPI", apitoken: $token}}')
          export CLOUDFLARE_DNS_CREDS
        }
        creds='!printenv CLOUDFLARE_DNS_CREDS'

        cmd=''${1:-plan}
        if [ $# -gt 0 ]; then shift; fi
        case $cmd in
          # --no-populate: never create a zone at Cloudflare for a mistyped name.
          plan) load_creds && exec dnscontrol preview --config "$config" --creds "$creds" --no-populate "$@" ;;
          apply) load_creds && exec dnscontrol push --config "$config" --creds "$creds" --no-populate "$@" ;;
          check) exec dnscontrol check --config "$config" "$@" ;;
          export) load_creds && exec dnscontrol get-zones --creds "$creds" --format js cloudflare "''${@:-all}" ;;
          *)
            echo "usage: cloudflare-dns [plan | apply | export [zone...] | check] [dnscontrol options]" >&2
            exit 2
            ;;
        esac
      '';
    };
  in {
    packages.cloudflare-dns = tool;
    apps.cloudflare-dns = {
      type = "app";
      program = "${tool}/bin/cloudflare-dns";
      meta.description = "Sync Cloudflare DNS records with flake-parts/dns/zones.nix";
    };
    checks.cloudflare-dns = pkgs.runCommand "cloudflare-dns-check" {} ''
      ${tool}/bin/cloudflare-dns check > /dev/null
      touch "$out"
    '';
  };
}
