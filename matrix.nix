{config, ...}: let
  domain = "jameshollowell.com";

  # Unix-socket peer auth: the dendrite unit runs DynamicUser=true with no
  # explicit User=, so the transient user is named after the unit ("dendrite")
  # and maps to the PostgreSQL role of the same name.
  dbConn = "postgresql:///dendrite?host=/run/postgresql";
in {
  # ---------------------------------------------------------------------------
  # Matrix homeserver.
  #
  # Ported from the old host's /home/jhollowell/docker/matrix/, which ran
  # matrixdotorg/dendrite-monolith:latest pulled in January 2023 against a
  # hand-written monolith.yaml, plus a postgres:14 container and a busybox
  # httpd serving /.well-known (now nginx, see reverse-proxy.nix).
  #
  # Dendrite is upstream-declared "in maintenance mode, meaning only security
  # fixes are being applied". It is kept because migrating to Synapse has no
  # supported path and would mean abandoning the room history.
  # ---------------------------------------------------------------------------

  services.dendrite = {
    enable = true;

    # nginx terminates TLS and proxies /_matrix/ here. Federation arrives on
    # 443 via the well-known delegation, so 8448 is never published.
    #
    # Note the module has no bind-address option -- it passes
    # `--http-bind-address :8008`, so Dendrite listens on every interface and
    # the FIREWALL is what confines it (net.nix opens 80/443 publicly and
    # nothing else). It stays reachable over the tailnet, which is useful for
    # debugging and is not a public exposure. The old host published 8008 and
    # 8448 on 0.0.0.0 with those ports genuinely open to the internet.
    httpPort = 8008;

    # The signing key identifies this homeserver to the federation. It MUST be
    # the existing /home/jhollowell/docker/matrix/config/matrix-key.pem from
    # the old host -- generating a fresh one makes every remote server treat
    # this as a different, untrusted homeserver.
    #
    # Delivered through systemd's credential mechanism rather than a store
    # path, because everything in /nix/store is world-readable.
    loadCredential = ["private_key:${config.age.secrets."dendrite-signing-key".path}"];

    settings = {
      global = {
        server_name = domain;
        private_key = "$CREDENTIALS_DIRECTORY/private_key";
        key_validity_period = "168h0m0s";

        # Unix-socket peer auth against the local PostgreSQL. The old config
        # carried a password in cleartext in both monolith.yaml and the compose
        # file; there is no password to leak here.
        #
        # Note the old create_db.sh also made eight dendrite_* databases, but
        # setting global.database makes the monolith use this one connection
        # for everything -- those eight were empty (8401 kB each) while
        # `dendrite` held all 1.3 GB. Only this database needs restoring.
        database = {
          connection_string = dbConn;
          max_open_conns = 90;
          max_idle_conns = 5;
          conn_max_lifetime = -1;
        };

        cache = {
          # The old host set this to 1gb on a machine with 957 MiB of RAM,
          # which is the direct cause of it sitting in swap at idle. 384 MiB on
          # a 2 GiB instance leaves room for PostgreSQL and nginx.
          max_size_estimated = "384mb";
          max_age = "1h";
        };

        trusted_third_party_id_servers = ["matrix.org" "vector.im"];

        # Federation stays on. It is currently broken on the old host (every
        # remote server gets a 404 on /_matrix/key/v2/server because Traefik
        # cannot read the Docker socket), so verify it explicitly after cutover
        # with the Matrix federation tester rather than assuming.
        disable_federation = false;

        presence = {
          enable_inbound = false;
          enable_outbound = false;
        };

        report_stats.enabled = false;
        server_notices.enabled = false;
        metrics.enabled = false;
        dns_cache.enabled = false;
      };

      # ---------------------------------------------------------------------
      # Every component is pinned to the same PostgreSQL database.
      #
      # This is load-bearing and NOT redundant with global.database above. The
      # NixOS module gives each component its own SQLite default
      # (`file:roomserver.db`, `file:syncserver.db`, ...), and in Dendrite a
      # per-component connection_string takes precedence over the global one.
      # Left alone, this host would quietly run on ten SQLite files and ignore
      # the restored 1.3 GB PostgreSQL database entirely -- a working but empty
      # homeserver, which is a much worse failure than a crash.
      #
      # The old host set only global.database, so all components shared the
      # single `dendrite` database; naming it explicitly here reproduces that.
      #
      # (Note nixpkgs defaults app_service_api to `file:federationapi.db` --
      # a copy-paste in the module. Another reason not to rely on the defaults.)
      # ---------------------------------------------------------------------
      app_service_api.database.connection_string = dbConn;
      key_server.database.connection_string = dbConn;
      mscs.database.connection_string = dbConn;
      relay_api.database.connection_string = dbConn;
      room_server.database.connection_string = dbConn;
      sync_api.database.connection_string = dbConn;
      user_api.account_database.connection_string = dbConn;
      user_api.device_database.connection_string = dbConn;
      client_api = {
        registration_disabled = true;
        guests_disabled = true;
        enable_registration_captcha = false;
        rate_limiting = {
          enabled = true;
          threshold = 20;
          cooloff_ms = 500;
        };
      };

      federation_api = {
        database.connection_string = dbConn;
        send_max_retries = 16;
        disable_tls_validation = false;
        disable_http_keepalives = false;
        prefer_direct_fetch = false;
        key_perspectives = [
          {
            server_name = "matrix.org";
            keys = [
              {
                key_id = "ed25519:auto";
                public_key = "Noi6WqcDj0QmPxCNQqgezwTlBKrfqehY1u2FyWP9uYw";
              }
              {
                key_id = "ed25519:a_RXGa";
                public_key = "l8Hft5qXKn1vfHrg3p4+W8gELQVo8N13JkluMfmn2sQ";
              }
            ];
          }
        ];
      };

      media_api = {
        database.connection_string = dbConn;
        # 264 KiB of media on the old host, at ./media -> /var/dendrite/media.
        # The module's default location is used instead; the rsync target is
        # documented in INVENTORY.md.
        max_file_size_bytes = 10485760;
        dynamic_thumbnails = false;
        max_thumbnail_generators = 10;
      };

      mscs.mscs = [
        "msc2836" # Threading
        "msc2946" # Spaces Summary
      ];

      # Note the key name: this was `enable` in the 2023-era config and the
      # NixOS module asserts on the old spelling.
      sync_api.search.enabled = false;

      user_api.bcrypt_cost = 10;
    };
  };

  age.secrets."dendrite-signing-key".file = ./secrets/dendrite-signing-key.age;

  services.postgresql = {
    enable = true;
    ensureDatabases = ["dendrite"];
    ensureUsers = [
      {
        name = "dendrite";
        ensureDBOwnership = true;
      }
    ];
  };

  systemd.services.dendrite = {
    after = ["postgresql.service"];
    requires = ["postgresql.service"];
  };
}
