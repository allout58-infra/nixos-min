{
  config,
  lib,
  pkgs,
  ...
}: let
  toAddress = "jamesthollowell@gmail.com";
  fromAddress = "jamesthollowell@gmail.com";

  notify = unit: {onFailure = ["notify-failure@${unit}.service"];};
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

  # ASSUMPTION TO VERIFY: this treats the existing `jhollowell-email` agenix
  # secret (nixos-common/secrets/my-email.age) as a Gmail app password for
  # jamesthollowell@gmail.com. If that file actually holds something else, this
  # is the one thing here that needs changing -- test after deploy with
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
      host = "smtp.gmail.com";
      from = fromAddress;
      user = fromAddress;
      passwordeval = "${pkgs.coreutils}/bin/cat ${config.age.secrets."jhollowell-email".path}";
    };
  };

  systemd.services = lib.mkMerge [
    {
      # Templated: `notify-failure@<unit>.service`. systemd substitutes the
      # instance name, so one unit serves every service that references it.
      "notify-failure@" = {
        description = "Email notification for failed unit %i";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = let
            script = pkgs.writeShellScript "notify-failure" ''
              set -euo pipefail
              unit="$1"
              {
                echo "To: ${toAddress}"
                echo "From: min <${fromAddress}>"
                echo "Subject: [min] $unit failed"
                echo
                echo "Unit $unit entered a failed state at $(${pkgs.coreutils}/bin/date -Is)."
                echo
                echo "--- systemctl status ---"
                ${pkgs.systemd}/bin/systemctl status --full --no-pager "$unit" 2>&1 | ${pkgs.coreutils}/bin/head -n 40 || true
                echo
                echo "--- last 50 journal lines ---"
                ${pkgs.systemd}/bin/journalctl -u "$unit" --no-pager --lines 50 2>&1 || true
              } | ${pkgs.msmtp}/bin/msmtp --read-recipients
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
