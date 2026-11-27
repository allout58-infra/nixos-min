{lib, ...}: {
  # Linode hands out IPv4 by DHCP and IPv6 by SLAAC. The old host did this with
  # netplan + systemd-networkd and a bare `dhcp4: yes`; this is the same thing
  # declared properly. Matching on "en*" rather than a fixed name avoids
  # depending on whether the virtio NIC comes up as eth0 or enp0s3.
  systemd.network = {
    enable = true;
    networks."10-wan" = {
      matchConfig.Name = "en*";
      networkConfig = {
        DHCP = "ipv4";
        IPv6AcceptRA = true;
      };
      linkConfig.RequiredForOnline = "routable";
    };
  };
  networking.useNetworkd = true;
  networking.useDHCP = false;

  # nftables rather than the legacy iptables backend. The old box ran ufw with
  # a ruleset nobody could read back (it needed root, and the effective policy
  # was permissive enough that 80/443/22/8008/8448/3000 were all world-open).
  networking.nftables.enable = true;

  networking.firewall = {
    # Public surface is exactly the reverse proxy. Nothing else.
    #
    # Note what is NOT here: 22 (SSH is tailnet-only, see below), and the
    # application ports. Dendrite still listens on :8008 -- its NixOS module
    # has no bind-address option -- but with that port absent from this list
    # it is reachable only over the trusted tailscale0 interface, never from
    # the internet.
    #
    # This is also why there is no container runtime on this host. A container
    # engine inserts its own DNAT and FORWARD rules ABOVE the firewall's, so a
    # published port silently defeats the rules below. With everything running
    # as a native service, this list is the whole story.
    allowedTCPPorts = [80 443];
  };

  # SSH is reachable over Tailscale only.
  #
  # This is done with the firewall, not `listenAddresses`: binding sshd to the
  # tailnet address would mean sshd cannot start until tailscaled has brought
  # the interface up and assigned it, which is a boot-order race on a box whose
  # only other way in is a serial console. Instead sshd listens everywhere and
  # port 22 is simply never opened on a public interface -- net/tailscale.nix
  # already sets trustedInterfaces = ["tailscale0"], which accepts everything
  # arriving over the tailnet.
  #
  # `nixos-common.workloads.ssh` sets openFirewall = true, which would punch 22
  # through on every interface, so it has to be forced back off here.
  #
  # The old host had PasswordAuthentication yes on a public IP and accumulated
  # 217 MB of failed-login records in btmp. Linode's LISH serial console is the
  # break-glass path if Tailscale ever fails to come up.
  services.openssh.openFirewall = lib.mkForce false;

  # Accept the 192.168.0.0/16 subnet route that `arrs` advertises. Without it
  # the NAS (backups) and the home LAN's split-DNS resolver are unreachable --
  # Tailscale leaves RouteAll off by default on Linux. extraSetFlags (not
  # extraUpFlags) so it is re-applied on every start, not only at first login;
  # "client" also loosens rp_filter, which subnet routes need.
  #
  # Set here rather than in nixos-common's net.tailscale: hosts that sit ON the
  # LAN (nixos-media) must not route their own subnet via the tailnet.
  services.tailscale = {
    useRoutingFeatures = "client";
    extraSetFlags = ["--accept-routes"];
  };

  # /var/log/journal reached 1.2 GB on a 25 GB disk. Cap it.
  services.journald.extraConfig = ''
    SystemMaxUse=512M
    MaxRetentionSec=1month
  '';
}
