{
  lib,
  modulesPath,
  ...
}: {
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
  ];

  # A Linode Compute Instance is a QEMU/KVM guest: virtio SCSI for the disk,
  # virtio-net for the NIC, QEMU stdvga, and nothing else. `lsusb` on the old
  # host returns no output at all -- there is no USB subsystem to support, no
  # GPU, and no passthrough devices.
  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_scsi"
    "virtio_blk"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [];
  boot.kernelModules = ["kvm-amd"];
  boot.extraModulePackages = [];

  # Linode's serial console (LISH) is the break-glass path into this box now
  # that SSH is tailnet-only, so the kernel must actually talk to ttyS0.
  boot.kernelParams = ["console=ttyS0,19200n8"];
  boot.loader.grub.extraConfig = ''
    serial --speed=19200 --unit=0 --word=8 --parity=no --stop=1;
    terminal_input serial;
    terminal_output serial
  '';

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
