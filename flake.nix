{
  description = "Neko Sphere homelab";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.zst";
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
      ...
    }:
    {
      nixosConfigurations.suzume = nixpkgs.lib.nixosSystem {
        modules = [
          disko.nixosModules.disko
          ./nix/suzume.nix
        ];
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
