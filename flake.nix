{
  description = "min - public edge host for jameshollowell.com";

  # The current NixOS stable release. Note 25.11 went EOL on 2026-06-30; this
  # host deliberately does NOT follow nixos-hosts' nixos-unstable pin, because
  # it is internet-facing and an unannounced breaking change here is downtime
  # discovered by someone else.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  # region AgeNix
  inputs.agenix.url = "github:ryantm/agenix";
  inputs.agenix.inputs.nixpkgs.follows = "nixpkgs";
  inputs.agenix.inputs.darwin.follows = "";
  # endregion

  # Declarative partitioning. Consumed by nixos-anywhere at install time; it
  # repartitions unattended, so disko.nix must be right on the first attempt.
  inputs.disko = {
    url = "github:nix-community/disko";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  inputs.nixos-common = {
    url = "github:allout58-infra/nixos-common";
    inputs.agenix.follows = "agenix";
  };

  outputs = {
    self,
    nixpkgs,
    agenix,
    disko,
    nixos-common,
    ...
  }: let
    system = "x86_64-linux";
  in {
    # Used with `nixos-rebuild --flake .#min`
    nixosConfigurations.min = nixpkgs.lib.nixosSystem {
      system = "${system}";
      modules = [
        ./configuration.nix
        ./hardware.nix
        ./disko.nix
        ./memory.nix
        ./net.nix
        ./reverse-proxy.nix
        ./matrix.nix
        ./owntracks.nix
        ./photos.nix
        ./backup.nix
        ./alerts.nix

        disko.nixosModules.disko
        agenix.nixosModules.default

        nixos-common.nixosModules.secrets
        nixos-common.nixosModules.users
        nixos-common.nixosModules.workloads.ssh
        nixos-common.nixosModules.workloads.diag
        nixos-common.nixosModules.env.common
        nixos-common.nixosModules.net.firewall
        nixos-common.nixosModules.net.tailscale
        nixos-common.nixosModules.security.audit
        nixos-common.nixosModules.workloads.alerts
      ];
    };

    # format the nix code in this flake
    formatter."${system}" = nixpkgs.legacyPackages.${system}.alejandra;
  };
}
