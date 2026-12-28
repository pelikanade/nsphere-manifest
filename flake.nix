{
  description = "Neko Sphere homelab";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.zst";
    preservation.url = "github:nix-community/preservation";
    deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      deploy-rs,
      disko,
      preservation,
      ...
    }:
    {
      packages.x86_64-linux.dn42-router = import ./kubernetes/apps/dn42/image.nix {
        inherit (self.nixosConfigurations.suzume) pkgs;
      };

      nixosConfigurations.suzume = nixpkgs.lib.nixosSystem {
        modules = [
          disko.nixosModules.disko
          preservation.nixosModules.default
          ./nix/suzume.nix
        ];
      };

      nixosConfigurations.edge = nixpkgs.lib.nixosSystem {
        modules = [
          disko.nixosModules.disko
          preservation.nixosModules.default
          ./nix/edge.nix
        ];
      };

      deploy.nodes.edge = {
        hostname = "203.88.112.220";
        sshUser = "root";
        profiles.system = {
          user = "root";
          path = deploy-rs.lib.x86_64-linux.activate.nixos self.nixosConfigurations.edge;
        };
      };

      deploy.nodes.suzume = {
        hostname = "10.0.0.21";
        sshUser = "root";
        fastConnection = true;
        profiles.system = {
          user = "root";
          path = deploy-rs.lib.x86_64-linux.activate.nixos self.nixosConfigurations.suzume;
        };
      };
    };
}
