#!/bin/sh
set -eu
umask 077
cd /backups
stamp=$(date -u +%Y%m%dT%H%M%SZ)
work=$(mktemp -d .partial.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
pg_dump -Fc -h postgres -U misskey -f "$work/database.dump" misskey
pg_restore -l "$work/database.dump" >/dev/null
tar -C /files -cf "$work/files.tar" .
cp /queue/dump.rdb "$work/queue.rdb"
(cd "$work" && sha256sum database.dump files.tar queue.rdb > SHA256SUMS)
mv "$work" "$stamp"
trap - EXIT
# Keep three complete daily snapshots. Leave failed runs out of rotation.
ls -d 20??????T??????Z | sort -r | tail -n +4 | while read -r old; do
  rm -rf -- "$old"
done
echo "Completed $stamp"
