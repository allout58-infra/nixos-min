{pkgs, ...}: {
  # ---------------------------------------------------------------------------
  # Memory resilience on a 2 GiB instance.
  #
  # The host this replaces was a 1 GiB Nanode sitting 206 MiB deep in swap at
  # idle, with Dendrite configured for a 1 GiB cache on a 957 MiB machine. The
  # cache is capped properly in matrix.nix; this file is the safety net for
  # when something else misbehaves.
  #
  # Shaped after nixos-media/memory.nix -- see that repo's AGENTS.md "The
  # 19-hour freeze" for why earlyoom is here rather than systemd-oomd.
  # ---------------------------------------------------------------------------

  boot.kernel.sysctl = {
    # 1 = enable ALL sysrq functions, so the serial console (LISH) can actually
    # diagnose and recover a wedged box. The commonly cited "safe" value 438
    # omits bit 8 (debug dumps) and bit 64 (manual OOM kill), which are the two
    # that matter when you are staring at an unresponsive machine.
    "kernel.sysrq" = 1;

    # Bias reclaim toward pushing anonymous pages to zram rather than evicting
    # file-backed executable pages that are immediately faulted back in.
    "vm.swappiness" = 100;
  };

  # Tier 1: compressed RAM swap, no disk I/O. ~1 GiB of device backed by
  # roughly 300 MiB of real RAM at zstd's usual ratio.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
    priority = 5;
  };

  # Tier 2: real overflow on disk, so cold pages can leave RAM entirely and the
  # OOM killer has room to act. Root is ext4, so a swapfile needs no special
  # handling and NixOS creates it at activation. 4 GiB out of a 25 GiB disk.
  # Priority is below zram's, so zram is preferred.
  swapDevices = [
    {
      device = "/var/swapfile";
      size = 4096; # MiB
      priority = 1;
    }
  ];

  services.earlyoom = {
    enable = true;
    # Both memory AND swap must be below their threshold before earlyoom acts.
    freeMemThreshold = 10;
    freeSwapThreshold = 10;
    reportInterval = 0; # log on action only, not hourly
    extraArgs = [
      # These regexes match /proc/<pid>/comm, which the kernel truncates to 15
      # characters -- hence "systemd-journal", not "systemd-journald".
      #
      # sshd-session and tailscaled are the critical entries: SSH here is
      # tailnet-only, so killing either costs us every way into the box except
      # Linode's serial console.
      "--avoid"
      "^(sshd|sshd-session|systemd|systemd-journal|systemd-logind|dbus-broker|dbus-broker-lau|tailscaled|postgres|nginx)$"
      # Dendrite is both the largest consumer and the most restartable thing
      # here. earlyoom picks by oom_score rather than largest RSS, so stating a
      # preference does real work.
      "--prefer"
      "^(dendrite|restic)$"
    ];
  };

  # The journal stops when a box wedges, which is the biggest gap when working
  # out what memory was doing beforehand. sar snapshots memory, swap, load and
  # I/O every 10 minutes into /var/log/sa/, which survives a hard power cut.
  services.sysstat.enable = true;

  # The sysstat module installs the collector but not the CLI, so everything it
  # gathers is unreadable without hunting the binary out of /nix/store by hand.
  environment.systemPackages = [pkgs.sysstat];
}
