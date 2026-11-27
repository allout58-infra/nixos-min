{...}: {
  networking.hostName = "min";
  networking.domain = "jameshollowell.com";

  # Linode boots this instance with its configuration profile's kernel set to
  # "Direct Disk", which runs the GRUB we install to the disk's boot sector.
  # (The "GRUB 2" mode does NOT work: Linode's own GRUB expects grub.cfg on an
  # unpartitioned disk and stops at a `grub>` prompt on this GPT layout.) The
  # instance is legacy BIOS -- /sys/firmware/efi does not exist -- so this is
  # grub-pc on the raw device, not systemd-boot like the rest of the fleet.
  # The install target device is NOT set here: disko derives
  # `boot.loader.grub.devices` from the EF02 partition in disko.nix, and
  # setting it in both places produces "duplicated devices in mirroredBoots".
  boot.loader.grub = {
    enable = true;
    efiSupport = false;
  };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken.
  #
  # Deliberately NOT the "24.05" copied across the rest of the fleet: this is a
  # fresh install on a new machine, and claiming an older release here would
  # silently select stale defaults for things like PostgreSQL's major version.
  system.stateVersion = "26.05";

  programs.nh.flake = "github:allout58-infra/nixos-min";

  # Lets `nixos-rebuild --target-host jhollowell@min` copy a closure built on
  # the laptop; without it the daemon rejects unsigned paths from non-root
  # users. Trusted Nix users are root-equivalent, which adds nothing here:
  # jhollowell already has NOPASSWD sudo (nixos-common users module).
  nix.settings.trusted-users = ["jhollowell"];
}
