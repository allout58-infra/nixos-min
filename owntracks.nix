{
  config,
  pkgs,
  ...
}: let
  port = 8083;
  storeDir = "/var/lib/owntracks-recorder/store";
in {
  # ---------------------------------------------------------------------------
  # OwnTracks Recorder.
  #
  # nixpkgs packages `owntracks-recorder` but provides NO NixOS module for it
  # (verified: zero hits for "owntracks" in nixos/modules/module-list.nix on
  # 25.11, 26.05 and unstable), so the unit below is hand-written. That makes
  # it the one bespoke service on this host -- if a module ever lands upstream,
  # this file should be replaced by it.
  #
  # Replaces the owntracks/recorder container from the old host. The recorder
  # does not receive location updates over HTTP: it SUBSCRIBES to the MQTT
  # broker at home.jameshollowell.com, so ingestion does not depend on this
  # host's public endpoint at all. The HTTP side is the map/history UI, which
  # is why putting basic auth in front of it (reverse-proxy.nix) does not break
  # the phones.
  #
  # Configuration is by OTR_* environment variable rather than CLI flags --
  # that is the recorder's own native interface (`ot-recorder --variables`
  # prints what it resolved), and it is how the old container's recorder.conf
  # worked too.
  # ---------------------------------------------------------------------------

  systemd.services.owntracks-recorder = {
    description = "OwnTracks Recorder";
    wantedBy = ["multi-user.target"];
    after = ["network-online.target"];
    wants = ["network-online.target"];

    environment = {
      OTR_STORAGEDIR = storeDir;
      # Bind the UI to loopback; nginx fronts it. The old host published this
      # through Traefik only, but the recorder's default is already localhost
      # and making it explicit means a future change can't silently expose it.
      OTR_HTTPHOST = "127.0.0.1";
      OTR_HTTPPORT = toString port;
    };

    serviceConfig = {
      # OTR_HOST / OTR_USER / OTR_PASS for the MQTT broker. On the old host
      # these sat in a world-readable recorder.conf; the password is rotated
      # and delivered through agenix here.
      EnvironmentFile = config.age.secrets."owntracks-mqtt".path;

      # The recorder does not create its own storage tree.
      ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${storeDir}";

      # --doc-root is deliberately omitted: it already defaults to the
      # package's own htdocs. Topic matches the old container's default.
      ExecStart = "${pkgs.owntracks-recorder}/bin/ot-recorder --quiet 'owntracks/#'";

      Restart = "on-failure";
      RestartSec = 10;

      # 190 MB of location history -- the most sensitive data on this host.
      DynamicUser = true;
      StateDirectory = "owntracks-recorder";
      StateDirectoryMode = "0700";

      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      NoNewPrivileges = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = ["@system-service"];
      RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
      CapabilityBoundingSet = [""];
    };
  };

  age.secrets."owntracks-mqtt".file = ./secrets/owntracks-mqtt.age;

  # `ocat` reads and queries the store by hand, which is the only way to
  # inspect this data without the web UI.
  environment.systemPackages = [pkgs.owntracks-recorder];
}
