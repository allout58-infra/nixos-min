{...}: {
  # ---------------------------------------------------------------------------
  # Public Immich share-link proxy.
  #
  # This is NOT Immich -- Immich runs on nixos-media. This is the public front
  # door that lets shared albums be opened from the internet without exposing
  # the Immich instance itself.
  #
  # The old host ran ghcr.io/tomleb/immich-proxy, whose upstream
  # (tomleb/proxy-for-immich) was last touched in November 2024 -- abandoned
  # software serving the public internet. Swapped for the maintained
  # alangrainger/immich-public-proxy, which nixpkgs has an in-tree module for.
  #
  # Behavioural caveat: it is a different implementation, so share-link URL
  # format and UI differ from the old proxy. Links handed out previously may
  # need re-sharing.
  # ---------------------------------------------------------------------------
  services.immich-public-proxy = {
    enable = true;

    # Reached over Tailscale MagicDNS. This is the one cross-host runtime
    # dependency on this box: resolving `nixos-media` requires tailscaled to be
    # up and MagicDNS working, so the unit waits for it. If photos 502s after
    # cutover, check `tailscale status` and MagicDNS before anything else.
    immichUrl = "http://nixos-media:2283";

    # Localhost; nginx fronts it (see reverse-proxy.nix).
    port = 3000;
  };

  systemd.services.immich-public-proxy = {
    after = ["tailscaled.service" "network-online.target"];
    wants = ["tailscaled.service" "network-online.target"];
  };
}
