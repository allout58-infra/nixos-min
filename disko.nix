{...}: {
  # ---------------------------------------------------------------------------
  # !! THIS FILE DESTROYS DATA !!
  #
  # nixos-anywhere runs `disko --mode destroy,format,mount` against this spec
  # with no human in the loop. Everything on the named device is erased.
  #
  # BEFORE RUNNING AN INSTALL, confirm by hand on the target that `/dev/sda` is
  # the intended disk and that the machine is the NEW instance, not the live
  # one. There are no other disks in this layout to get wrong, which is
  # precisely why the device name is the only thing that can be wrong.
  # ---------------------------------------------------------------------------
  disko.devices.disk.main = {
    device = "/dev/sda";
    type = "disk";
    content = {
      type = "gpt";
      partitions = {
        # Legacy BIOS boot: GRUB's core image needs somewhere to live on a GPT
        # disk, since there is no post-MBR gap. 1 MiB, no filesystem.
        boot = {
          size = "1M";
          type = "EF02";
          priority = 1;
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
            # Linode's own image used `errors=remount-ro`; keep that behaviour
            # so a filesystem problem surfaces as read-only rather than as
            # silent corruption on a box nobody is watching.
            mountOptions = ["errors=remount-ro"];
          };
        };
      };
    };
  };

  # No swap partition. The old host had a dedicated 512 MiB /dev/sdb for swap;
  # this one uses zram plus a swapfile instead (see memory.nix), which is
  # resizable without repartitioning.
}
