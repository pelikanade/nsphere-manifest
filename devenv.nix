{ pkgs, ... }:
{
  packages = [
    pkgs.deploy-rs
    pkgs.nixos-anywhere
    pkgs.opentofu
  ];
}
