{config, ...}: let
  # Ports every backend listens on. owntracks and immich-public-proxy bind
  # loopback; dendrite listens on :8008 but its port is not opened publicly
  # (see net.nix). The old host published 8008/8448/3000 to the internet.
  dendritePort = 8008;
  owntracksPort = 8083;
  immichProxyPort = 3000;

  domain = "jameshollowell.com";

  # Matrix federation delegation. The homeserver's server_name is the apex
  # domain, and /.well-known/matrix/server tells other homeservers to actually
  # talk to matrix.<domain>:443. On the old host this was served by a busybox
  # httpd container; here it is two static responses.
  wellKnownServer = ''{"m.server": "matrix.${domain}:443"}'';
  wellKnownClient = ''{"m.homeserver": {"base_url": "https://matrix.${domain}"}}'';
in {
  security.acme = {
    acceptTerms = true;
    # DNS-01, not the TLS-ALPN-01 the old Traefik used.
    #
    # This is what makes the cutover safe: TLS-ALPN-01 requires port 443 to
    # already point at this machine, so certificates could only be issued
    # AFTER the IP swap -- with the site down while Let's Encrypt is retried.
    # DNS-01 proves control of the zone instead, so the new instance can hold
    # valid certificates for all four names before it ever serves traffic.
    defaults = {
      email = "jamesthollowell@gmail.com";
      dnsProvider = "cloudflare";
      # LEGO must be pointed at an external resolver, or it treats
      # `home.jameshollowell.com` as a valid zone and the challenge fails.
      # See https://github.com/go-acme/lego/issues/570
      dnsResolver = "1.1.1.1:53";
      environmentFile = config.age.secrets."cloudflare-dns-challenge".path;
    };
  };

  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;
    recommendedGzipSettings = true;
    recommendedOptimisation = true;

    virtualHosts = let
      acmeSSL = {
        forceSSL = true;
        enableACME = true;
        # enableACME alone gives every cert an HTTP-01 webroot, and a cert with
        # a webroot ignores security.acme.defaults.dnsProvider -- so the
        # DNS-01 setup above would be silently bypassed and certs could only
        # issue after the IP swap. null means "inherit from security.acme".
        acmeRoot = null;
      };
    in {
      # Apex. Serves the Matrix delegation and nothing else -- anything else
      # 404s, which is what the old host effectively did too.
      "${domain}" =
        acmeSSL
        // {
          locations = {
            # extraConfig here because Content-Type has no typed NixOS
            # option and the Matrix spec requires application/json. See
            # AGENTS.md "Style" for the full list of extraConfig uses.
            "= /.well-known/matrix/server" = {
              extraConfig = ''
                add_header Content-Type application/json;
                add_header Access-Control-Allow-Origin *;
                return 200 '${wellKnownServer}';
              '';
            };
            "= /.well-known/matrix/client" = {
              extraConfig = ''
                add_header Content-Type application/json;
                add_header Access-Control-Allow-Origin *;
                return 200 '${wellKnownClient}';
              '';
            };
          };
        };

      # Matrix client API and federation. Federation arrives here on 443
      # because the delegation above points at matrix.<domain>:443, so there is
      # no need to expose 8448 the way the old host did.
      #
      # No CORS middleware: Dendrite sets its own Access-Control-* headers on
      # /_matrix/ responses. The Traefik middleware that did this was belt and
      # braces, and reproducing it here would mean overriding Dendrite's own.
      "matrix.${domain}" =
        acmeSSL
        // {
          locations."/_matrix/" = {
            proxyPass = "http://127.0.0.1:${toString dendritePort}";
            # Media uploads are capped at 10 MiB by media_api.max_file_size_bytes.
            extraConfig = ''
              client_max_body_size 12M;
            '';
          };
        };

      # Immich share links. See photos.nix -- the upstream is reached over
      # Tailscale MagicDNS.
      "photos.${domain}" =
        acmeSSL
        // {
          locations."/" = {
            proxyPass = "http://127.0.0.1:${toString immichProxyPort}";
            proxyWebsockets = true;
          };
        };

      # OwnTracks Recorder. Holds the location history, so it keeps HTTP basic
      # auth -- with new credentials, since the old hash sat in a world-readable
      # compose file. Authelia used to be the intended replacement for this
      # stopgap; Authelia is gone, so the stopgap is now the design.
      "track.${domain}" =
        acmeSSL
        // {
          basicAuthFile = config.age.secrets."owntracks-basicauth".path;
          locations."/" = {
            proxyPass = "http://127.0.0.1:${toString owntracksPort}";
            proxyWebsockets = true;
          };
        };
    };
  };

  # nginx must be able to read the htpasswd file; agenix defaults to 0400 root.
  age.secrets."owntracks-basicauth" = {
    file = ./secrets/owntracks-basicauth.age;
    owner = config.services.nginx.user;
    group = config.services.nginx.group;
    mode = "0400";
  };
}
