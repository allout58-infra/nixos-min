# agenix rules for secrets specific to the `min` host.
#
# Shared secrets (cloudflare-dns-challenge, restic-repo-password,
# tailscale-auth) live in nixos-common/secrets/ and are not
# repeated here.
#
# Workflow (see nixos-common/secrets/secrets.nix for the same notes):
#   cd into THIS directory, then
#   nix run github:ryantm/agenix -- -e "<file>.age"     # create or edit
#   nix run github:ryantm/agenix -- -r                  # rekey after editing this file
#
# min's SSH host key was generated off-host BEFORE install and placed with
# `nixos-anywhere --extra-files`, so it is already in secret-inputs.nix and
# these decrypt on first boot. This ordering is load-bearing: SSH is
# tailnet-only, and tailscale-auth.age must be readable by the host for it to
# join the tailnet at all. Re-installing means reusing that same key (or
# adding the new one and rekeying) BEFORE the install, not after.
let
  inputs = import ../../nixos-common/secrets/secret-inputs.nix;

  # min's host key is pre-generated and installed via nixos-anywhere --extra-files.
  recipients = [inputs.min] ++ inputs.allUsers;
in {
  # The Matrix signing key. MUST be the existing matrix-key.pem migrated from
  # the old host -- a fresh key makes every remote homeserver treat this as a
  # different server and silently breaks federation for existing rooms.
  "dendrite-signing-key.age".publicKeys = recipients;

  # OTR_HOST / OTR_USER / OTR_PASS for the MQTT broker, in EnvironmentFile
  # format. Rotate OTR_PASS -- the old value sat in a world-readable
  # recorder.conf.
  "owntracks-mqtt.age".publicKeys = recipients;

  # htpasswd-format file for nginx basicAuth on track.jameshollowell.com.
  # Generate with: htpasswd -nbB <user> <password>
  "owntracks-basicauth.age".publicKeys = recipients;

  # OpenSSH private key for the restic SFTP user on the TrueNAS box. Generate a
  # dedicated keypair; the public half must be authorized for the `restic` user
  # on 192.168.2.20.
  "restic-ssh-key.age".publicKeys = recipients;

  # Fastmail app password (SMTP access) for alerts.nix. The file contains just
  # the password. Create at Fastmail -> Settings -> Privacy & Security ->
  # App passwords.
  "fastmail-smtp.age".publicKeys = recipients;
}
