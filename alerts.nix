{
  config,
  lib,
  pkgs,
  ...
}: let
  toAddress = "james@jbhollowell.com";
  fromAddress = "james@jbhollowell.com";

  notify = unit: {onFailure = ["notify-failure@${unit}.service"];};

  # At most one email per unit per window. With Restart=on-failure, systemd
  # passes through the failed state -- and fires OnFailure= -- on EVERY
  # restart, so a crash-looping service would otherwise mail every ~30s
  # forever. Failures inside the window are counted and reported in the next
  # email rather than dropped silently.
  cooldownSeconds = 6 * 60 * 60;
in {
  # ---------------------------------------------------------------------------
  # Failure alerting.
  #
  # The old host had none, which is why its reverse proxy could 404 every
  # public hostname -- Matrix, photos, auth, track -- and nobody noticed. An
  # inventory sweep found it, not an alert.
  #
  # This is deliberately low-tech: one systemd OnFailure= template that mails
  # out, attached to every unit whose silent failure would matter. It covers
  # backups (which fail silently when `arrs` is down), ACME renewal, and the
  # services themselves, without standing up any monitoring infrastructure on
  # a 2 GiB box.
  # ---------------------------------------------------------------------------

  # Sends through Fastmail. `fastmail-smtp` is a Fastmail app password with SMTP
  # access (Settings -> Privacy & Security -> App passwords). The From address
  # must be an address or alias on that account. Test after deploy with
  # `systemctl start notify-failure@nginx.service` and check the mail arrives.
  programs.msmtp = {
    enable = true;
    setSendmail = true;
    defaults = {
      port = 587;
      tls = true;
      tls_starttls = true;
      auth = "on";
    };
    accounts.default = {
      host = "smtp.fastmail.com";
      from = fromAddress;
      user = fromAddress;
      passwordeval = "${pkgs.coreutils}/bin/cat ${config.age.secrets."fastmail-smtp".path}";
    };
  };

  age.secrets."fastmail-smtp".file = ./secrets/fastmail-smtp.age;

  systemd.services = lib.mkMerge [
    {
      # Templated: `notify-failure@<unit>.service`. systemd substitutes the
      # instance name, so one unit serves every service that references it.
      "notify-failure@" = {
        description = "Email notification for failed unit %i";
        serviceConfig = {
          Type = "oneshot";
          # /var/lib/notify-failure: per-unit "last sent" stamps and suppressed
          # counts, persisted so a reboot does not reset the cooldown.
          StateDirectory = "notify-failure";
          ExecStart = let
            script = pkgs.writeShellScript "notify-failure" ''
              set -euo pipefail
              PATH=${lib.makeBinPath [pkgs.coreutils]}
              unit="$1"
              sent="$STATE_DIRECTORY/$unit.sent"
              count="$STATE_DIRECTORY/$unit.suppressed"

              now=$(date +%s)
              if [ -e "$sent" ] && [ $(( now - $(stat -c %Y "$sent") )) -lt ${toString cooldownSeconds} ]; then
                echo $(( $(cat "$count" 2>/dev/null || echo 0) + 1 )) > "$count"
                echo "suppressed: $unit failed within the cooldown window"
                exit 0
              fi
              suppressed=$(cat "$count" 2>/dev/null || echo 0)

              {
                echo "To: ${toAddress}"
                echo "From: min <${fromAddress}>"
                echo "Subject: [min] $unit failed"
                echo
                echo "Unit $unit entered a failed state at $(date -Is)."
                if [ "$suppressed" -gt 0 ]; then
                  echo "It also failed $suppressed more time(s) since the last email (at most one per ${toString (cooldownSeconds / 3600)}h per unit)."
                fi
                echo
                echo "--- systemctl status ---"
                ${pkgs.systemd}/bin/systemctl status --full --no-pager "$unit" 2>&1 | ${pkgs.coreutils}/bin/head -n 40 || true
                echo
                echo "--- last 50 journal lines ---"
                ${pkgs.systemd}/bin/journalctl -u "$unit" --no-pager --lines 50 2>&1 || true
              } | ${pkgs.msmtp}/bin/msmtp --read-recipients

              # Only reached if msmtp succeeded (set -e + pipefail), so a failed
              # send does not start a cooldown that hides the next failure.
              touch "$sent"
              rm -f "$count"
            '';
          in "${script} %i";
        };
      };
    }

    # Units whose silent failure is the actual risk. restic is first for a
    # reason: it depends on a subnet router this host does not control.
    (lib.genAttrs [
        "restic-backups-min"
        "dendrite"
        "postgresql"
        "nginx"
        "owntracks-recorder"
        "immich-public-proxy"
      ]
      notify)

    # One ACME unit per certificate. A silent failure there is only noticed
    # when the certificate expires, which would break every public hostname at
    # once with no warning.
    (lib.genAttrs
      (map (d: "acme-${d}") (builtins.attrNames config.security.acme.certs))
      notify)
  ];
}
