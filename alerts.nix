# Failure alerting, via nixos-common's workloads.alerts (OnFailure= -> msmtp
# -> Fastmail, at most one mail per unit per 6 h; ACME issuance + renewal units
# added automatically). The implementation lived here until it was shared
# with nixos-media.
#
# The old host had none, which is why its reverse proxy could 404 every
# public hostname -- Matrix, photos, auth, track -- and nobody noticed. An
# inventory sweep found it, not an alert.
#
# Test after deploy with `systemctl start notify-failure@nginx.service` and
# check the mail arrives.
{config, ...}: {
  services.failureAlerts = {
    enable = true;
    hostLabel = "min";
    passwordFile = config.age.secrets."fastmail-smtp".path;
    units = [
      # First for a reason: depends on a subnet router this host does not
      # control (`arrs`).
      "restic-backups-min"
      "dendrite"
      "postgresql"
      "nginx"
      "owntracks-recorder"
      "immich-public-proxy"
    ];
  };

  # Fastmail app password (SMTP) -- see secrets/secrets.nix.
  age.secrets."fastmail-smtp".file = ./secrets/fastmail-smtp.age;
}
