# Neko Sphere

Start with `nix/suzume.nix` for the single-node K3s server. It defines the
hardware, Disko layout, static network, SSH access and services. Read
`flake.nix` for the `nixosConfigurations.suzume` entry point and NixOS 26.11
inputs. The `devenv.*` files configure the local development shell.

## Editing

- Write all repository content in English, including documentation, code
  comments, configuration descriptions, dashboard text and commit messages.
- Keep each host in `nix/<hostname>.nix`. Register it explicitly in `flake.nix`.
  Extract a shared module only when multiple hosts need the same policy.
- Keep disk IDs, interfaces and addresses with the host. Explain unusual
  settings where they appear. For example, `cni0` and `flannel.1` are trusted
  for K3s pod traffic.
- Use the versions pinned in `flake.lock`. Limit lock changes to intentional
  input updates. Preserve `system.stateVersion` across NixOS upgrades.
- Keep tests out of declarative configuration. Use `nix flake check` only
  for linting and configuration validation. Do not add NixOS `assertions`.

## Commits

- Commit completed changes locally when appropriate without asking first.
  Review the staged diff and keep unrelated edits out of the commit.
- Use a single line in the form `scope: message`, for example
  `suzume: enable disk monitoring`. Leave the commit body empty.

## Pre-commit checks

Run `devenv shell` from the repository root in each worktree to install
the Git hook. Edit `git-hooks.hooks` in `devenv.nix` and re-enter the shell
to regenerate `.pre-commit-config.yaml`. Keep the generated file out of Git.

`git commit` runs the checks automatically. To run them manually inside
the shell, choose the command that matches the scope of your changes.

```sh
prek run                    # Staged changes
prek run --all-files        # All tracked files
prek run statix --all-files # One hook

# Check standalone Kubernetes manifests and rendered modules together.
prek run kubeconform kustomize-build --all-files
```

`gitleaks` scans only staged changes, even with `--all-files`.
`kubeconform` checks standalone manifests. `kustomize-build` renders all
app and system modules on every commit and pipes them through kubeconform.
The hooks skip the full bootstrap render. To check it locally, run
`kustomize build --enable-helm kubernetes/bootstrap`.

If a hook fails, fix the issue and review any automatic edits with
`git diff`. Stage only the intended changes, rerun `prek run` and retry
the commit.

## Local verification

Run from the repository root after changing NixOS configuration. Format
changed Nix files with `nixfmt`. Make new files referenced by the flake
visible to Git with `git add -N <path>` before building.

```sh
nix build --no-link .#nixosConfigurations.suzume.config.system.build.toplevel
```

For disk layout changes, also build the partitioning script locally.

```sh
nix build --no-link .#nixosConfigurations.suzume.config.system.build.diskoScript
```

These commands leave the running host untouched. Report what built and
which runtime behavior still needs verification.

## 1Password and SecretSpec

For new or updated secrets, prefer 1Password for storage and SecretSpec
for runtime injection. Keep only references and configuration in
`secretspec.toml`, never secret values.

Use the system 1Password CLI (`op`) with access to the `Neko Sphere` vault.
The default profile in the repository's `secretspec.toml` maps
`CLOUDFLARE_API_TOKEN`, `OP_SERVICE_ACCOUNT_TOKEN`,
`TF_VAR_state_passphrase` and the R2 state credentials
(`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_ENDPOINT_URL_S3`) from
that vault (`onepassword://Neko Sphere`) for OpenTofu. Keep cluster runtime secrets in the separate
`Neko Sphere Kubernetes` vault.

Use `secretspec run --reason "..." -- <command>` so only the wrapped
command and its child processes receive the token. Never print the token,
export it in the parent shell or assign it to `env.*` in Nix. Nix
assignments can leave plaintext in the Nix store and shell cache.

## K3s access from the LAN

Use the `suzume` SecretSpec profile for cluster admin access to
`https://10.0.0.21:6443` from `10.0.0.0/24`. It reads `suzume-kubeconfig.yaml`
from the `suzume kubeconfig` document in the `Neko Sphere` vault.
`inherit = false` keeps the default profile's Cloudflare token out of this
profile.

If `kubectl` is missing, run `nix shell .#nixosConfigurations.suzume.pkgs.kubectl`
from the repository root. Run each authorized command through SecretSpec.

```sh
secretspec run -P suzume --reason "Check K3s node status" -- kubectl get nodes
```

With `as_path = true`, `secretspec run` sets `KUBECONFIG` to a temporary
file path for the command and removes the file on normal exit. Never print
the kubeconfig or put it in Git, the Nix store or logs. Keep the original
`/etc/rancher/k3s/k3s.yaml` on suzume pointed at loopback.

## Cloudflare

Run these commands in `terraform/cloudflare` from the devenv shell. State
lives encrypted in the `nsphere-tofu-state` R2 bucket, locked with an S3
lockfile. `r2-state.tf` manages the bucket and its bucket-scoped R2 API
token. The OpenTofu service account cannot reach the `Neko Sphere` vault, so
the `OpenTofu R2 State` item there, holding the token's S3 credentials and
the account's R2 endpoint, is written by hand with `op`. Rotate the token in
two applies and update the item in between; replacing it in one apply
breaks the final state write. Backend initialization, planning and apply need
the R2 credentials and encryption passphrase from SecretSpec; use
`tofu init -backend=false` for offline validation.

```sh
secretspec run --reason "Initialize Cloudflare backend" -- tofu init
tofu fmt -check
tofu validate
secretspec run --reason "Preview Cloudflare changes" -- tofu plan
```

Review the plan before applying authorized changes with
`secretspec run --reason "Apply approved Cloudflare changes" -- tofu apply`.

Commit `.terraform.lock.hcl` and keep credentials, state and saved plans
out of Git.

## Remote deployment

Use deploy-rs for updates to installed hosts. Reserve `nixos-anywhere` for
initial installation or an explicitly requested reinstall.

Run from the repository root. The first command copies the profile and
previews activation on suzume. The second activates it.

```sh
devenv shell -- deploy .#suzume --dry-activate
devenv shell -- deploy .#suzume
```

Target the requested node explicitly. Keep automatic rollback and SSH
confirmation enabled. After activation, verify a fresh SSH connection,
`systemctl --failed`, `k3s kubectl get nodes` and the affected services.

## Host operations

- Keep installer passwords, private keys and cluster tokens out of Git,
  the Nix store and logs.
- Only access or change a live host within the scope the user authorized.
  Before applying network, firewall or SSH changes, identify a recovery path.
- Running Disko can erase the existing PVE volumes on suzume. Before
  repartitioning, verify the target disk by ID and confirm the user has
  authorized erasing its contents.
