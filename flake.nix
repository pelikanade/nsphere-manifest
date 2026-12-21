{
  description = "Neko Sphere homelab";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.zst";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, disko, ... }:
    {
      nixosConfigurations.suzume = nixpkgs.lib.nixosSystem {
        modules = [
          disko.nixosModules.disko
          ./nix/suzume.nix
        ];
      };
    };
}
