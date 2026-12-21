{ pkgs, ... }:
{
  packages = [
    pkgs.deploy-rs
    pkgs.nixos-anywhere
    pkgs.opentofu
  ];

  # Linux desktop integration needs the system CLI's setgid permissions.
  scripts.op.exec = ''
    for cli in /run/wrappers/bin/op /usr/bin/op; do
      if [ -x "$cli" ] && [ -g "$cli" ]; then
        exec "$cli" "$@"
      fi
    done
    exec ${pkgs._1password-cli}/bin/op "$@"
  '';

  enterShell = ''
    if [ -z "''${CLOUDFLARE_API_TOKEN:-}" ]; then
      if CLOUDFLARE_API_TOKEN="$(op read 'op://Neko Sphere/Cloudflare OpenTofu/credential')"; then
        export CLOUDFLARE_API_TOKEN
      else
        unset CLOUDFLARE_API_TOKEN
      fi
    fi
  '';
}
