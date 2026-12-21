{ pkgs, ... }:
{
  packages = [
    pkgs.deploy-rs
    pkgs.fluxcd
    pkgs.kubectl
    pkgs.kubernetes-helm
    pkgs.kustomize
    pkgs.nixos-anywhere
    pkgs.opentofu
  ];
}
