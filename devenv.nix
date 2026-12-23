{ pkgs, lib, ... }:
let
  # Keep the schemas used by our Flux modules available offline.
  catalog = "https://raw.githubusercontent.com/datreeio/CRDs-catalog/6e41066928e40c53fca051e347546547ec96bb43";
  schemas = pkgs.linkFarm "kubernetes-crd-schemas" (
    lib.mapAttrs
      (
        name: hash:
        pkgs.fetchurl {
          url = "${catalog}/${name}";
          inherit hash;
        }
      )
      {
        "cert-manager.io/clusterissuer_v1.json" = "sha256-qvQgdTNYmO9YieA3C+yEMlET44hjW+G49yDRFpHN/Lo=";
        "external-secrets.io/clustersecretstore_v1.json" =
          "sha256-RmPuws4oklCjGPKYwxzOedbimfn+qX8lxVE/doGi39s=";
        "external-secrets.io/externalsecret_v1.json" =
          "sha256-djSqcRmXxQ6VKXC8FJ+tSyrJ4fvJAEe8Q+KOjCaC1XA=";
        "gateway.networking.k8s.io/gateway_v1.json" = "sha256-5P2drvxGXBPOfzyl50PObA6xkl3Lx1wmEfHAiqeg9OI=";
        "gateway.networking.k8s.io/httproute_v1.json" =
          "sha256-ShWfoS2uKy1ftGFEnVNolSXqBFxlNXMg0Usx8mch/GU=";
        "helm.toolkit.fluxcd.io/helmrelease_v2.json" =
          "sha256-OS/Era7OlWZSgTn+SZCtT8d+1QYNYH9Y9Ybt00kANf4=";
        "kustomize.toolkit.fluxcd.io/kustomization_v1.json" =
          "sha256-QxAWcB4bQcfYbn/Y6oMQ4wuH3w+M/POu5P0Z/L7omVI=";
        "source.toolkit.fluxcd.io/gitrepository_v1.json" =
          "sha256-hI0dofCopPqL+NBnrcjdz5o5Q8ekaIE3nq0dsuVCfYo=";
        "source.toolkit.fluxcd.io/helmrepository_v1.json" =
          "sha256-NlQnjjUVAWkwwsqNvQBVyUSoEXb2JjdWhkZ2PRRSFds=";
        "source.toolkit.fluxcd.io/ocirepository_v1.json" =
          "sha256-UnZCzLzbQzWfGOg9kG9h0RwhlepAPHsRQp8v5uHDWz8=";
      }
  );
  kubeconform = pkgs.writeShellScript "validate-manifests" ''
    exec ${pkgs.kubeconform}/bin/kubeconform -strict -summary \
      -schema-location '${schemas}/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
      -schema-location default -kubernetes-version 1.36.0 "$@"
  '';
in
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

  git-hooks.hooks = {
    statix.enable = true;
    deadnix.enable = true;
    nixfmt.enable = true;
    terraform-format.enable = true;
    check-toml.enable = true;
    gitleaks.enable = true;
    trim-trailing-whitespace.enable = true;
    end-of-file-fixer.enable = true;
    yamllint = {
      enable = true;
      settings.configuration = ''
        extends: default
        rules:
          document-start: disable
          line-length: disable
      '';
    };

    # Validate standalone manifests directly. Kustomize and Helm inputs
    # are not Kubernetes resources, and bootstrap pulls remote releases.
    kubeconform = {
      enable = true;
      entry = toString kubeconform;
      files = "^kubernetes/.*\\.ya?ml$";
      excludes = [
        "/(kustomization|values)\\.ya?ml$"
        # Module subdirectories are validated after rendering below.
        "^kubernetes/(apps|system)/[^/]+/[^/]+/"
      ];
    };
    kustomize-build = {
      enable = true;
      # A deleted manifest is absent from the hook's file list but can
      # still be referenced by its module's kustomization.yaml.
      always_run = true;
      pass_filenames = false;
      entry = toString (
        pkgs.writeShellScript "validate-modules" ''
          set -eo pipefail
          shopt -s globstar nullglob
          for file in kubernetes/{apps,system}/*/**/{kustomization.yaml,kustomization.yml,Kustomization}; do
            dir="''${file%/*}"
            echo "Checking $dir"
            ${pkgs.kustomize}/bin/kustomize build "$dir" | ${kubeconform}
          done
        ''
      );
    };
  };
}
