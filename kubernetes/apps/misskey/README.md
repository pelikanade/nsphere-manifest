# Misskey on suzume

The permanent origin is https://misskey.nvirellia.im/. Changing it after
initialization breaks ActivityPub identity. Use the login in the
`Neko Sphere` vault under `Misskey - misskey.nvirellia.im`. The root
account is `pelikanade`. Public signup must stay disabled.

## Access and deployment

Use the repository development shell. Wrap cluster commands with
`secretspec run -P suzume --reason "..." --` and keep credentials out of
arguments, command output and shell history. External Secrets reads
`Misskey PostgreSQL` and `Misskey Setup` from `Neko Sphere Kubernetes`.
The setup password protects a fresh database even if routing is enabled
by mistake. The application uses a database owner role without superuser
privileges. PostgreSQL administration uses the pod's local Unix socket.
Redis listens on loopback in the Misskey pod and uses AOF plus RDB.

Deploy the private stack first. For a rebuild, remove the `misskey-public`
Flux entry before applying any change that might present an empty database.
Restore the original identity and files before allowing federation. For an
initial install only, use a loopback-only kubectl port-forward to the
Misskey pod. Supply the setup password through the initial setup form and
use a separate generated password for the first account. Verify administrator
login, closed registration, Drive upload and a backup before adding the
public entry. Do not set up another account when restoring a server.

The server uses federation mode `all`. New installations default to
`none`, which returns 403 for WebFinger and ActivityPub. After creating
the administrator, select full federation in the control panel and
confirm that public registration remains disabled. Set federation back
to `none` to disable discovery and federation. On recovery, confirm
the setting before restoring public access.

The public module admits only the Cloudflare Tunnel proxy on port 3000.
The tunnel terminates HTTPS and forwards the entire hostname, including
WebSocket upgrades, uploads, WebFinger and ActivityPub. Keep
`appProtocol: kubernetes.io/ws` on the shared HTTP port. Keep API requests
uncached. The application upload limit is 80 MiB. PostgreSQL has a
ClusterIP only. The Gateway admits routes from monitoring and misskey.

## Backup and recovery

At 02:15 Asia/Shanghai the backup CronJob writes a PostgreSQL custom dump,
a Drive archive, the most recent Redis RDB and checksums to a separate
local volume. The Redis init container reads the private snapshot as
UID 999 and passes a group-readable copy to UID 991 in a temporary volume.
The job retains three completed snapshots. Check free space on
`/persist`, job results and snapshot ages. The volumes share one disk.
Copy a verified snapshot to separate encrypted storage for disk failure
protection. Keep all files private, including database dumps and Redis
snapshots. Never use the OpenTofu state bucket for these files.

The daily snapshot is online and the components can differ slightly in
time. Before an upgrade or planned recovery, stop incoming traffic, let
queues drain, run Redis SAVE and make a fresh backup. For example, from
the repository root run the following in a SecretSpec-wrapped shell.

```sh
kubectl -n misskey exec deployment/misskey -c redis -- redis-cli SAVE
job="backup-$(date +%s)"
kubectl -n misskey create job "$job" --from=cronjob/backup
kubectl -n misskey wait --for=condition=Complete "job/$job" --timeout=2h
```

1. Withdraw the public module. Confirm both HTTPRoute and the public
   NetworkPolicy are absent. Suspend the private Flux Kustomization
   while performing manual changes and scale Misskey to zero.
2. Preserve the old claims. Mount the backup read-only in a private job
   as UID 991, run `sha256sum -c SHA256SUMS` in the chosen directory and
   inspect the dump with `pg_restore -l database.dump`. Restore into a
   new database owned by misskey. Use the backup job's PG environment and
   `pg_restore --exit-on-error --no-owner --no-privileges -h postgres -U misskey -d <new-db> database.dump`.
3. Extract `files.tar` to a fresh files claim as UID 991. With Redis
   stopped, seed an empty queue volume with `queue.rdb` as `dump.rdb`
   owned by UID 999. Start Redis with AOF disabled and no external
   clients. Enable AOF with `CONFIG SET appendonly yes` and wait for a
   successful rewrite before restarting with the normal arguments.
   Review pending deliveries before allowing outbound traffic.
4. Point the private manifests at the recovered claims and database.
   Resume reconciliation. Verify the original root account, closed
   registration, Drive bytes and queue state after restarting pods.
   Restore the public entry only after validation. Keep the original
   volumes until recovery is confirmed.

## Updates and rollback

Review the [upstream release notes](https://github.com/misskey-dev/misskey/releases)
and [installation guide](https://misskey-hub.net/en/docs/for-admin/install/guides/docker/).
Test pinned images in isolation, check database migration requirements
and take a fresh backup. Update image tags and digests together, including
the backup client. The official entrypoint migrates before startup.
Keep PostgreSQL major upgrades separate and use a supported migration.
Run the repository hooks before pushing. Check Flux readiness, the
login flow, HTTP redirect, TLS, `/healthz`, `/api/meta`, `/streaming`,
WebFinger and the ActivityPub actor after deployment.

For an emergency withdrawal run these commands in a SecretSpec-wrapped
shell, then remove the public Flux entry in Git so it stays closed.

```sh
flux suspend kustomization misskey-public
kubectl -n misskey delete httproute/misskey networkpolicy/public --ignore-not-found
```

Revert the dedicated DNS record with a reviewed OpenTofu plan if needed.
Revert application changes only if the schema remains compatible.
Otherwise restore the matching backup. Keep the namespace and PVCs,
which are excluded from Flux pruning. Deleting them manually can destroy
data because local-path uses the Delete reclaim policy.
