#!/bin/bash
# qc/mutate-shard.sh K/N ID... — print the ids of shard K of N, one per line (single owner
# of the split; CI runs shards 1/N..N/N as separate jobs).
# Ids are dealt out in turn, so neighbours that share a slow suite land in different shards.
# Every id is in exactly one shard. Exit 2 on a bad K/N, or more shards than ids: an empty
# shard would pass without testing anything.
set -u

spec="${1:-}"
[ $# -gt 0 ] && shift
if ! [[ "$spec" =~ ^([1-9][0-9]?)/([1-9][0-9]?)$ ]]; then
  echo "qc/mutate.sh: bad shard '$spec' (want K/N, e.g. 1/4)" >&2
  exit 2
fi
k="${BASH_REMATCH[1]}"
n="${BASH_REMATCH[2]}"
if [ "$k" -gt "$n" ] || [ "$n" -gt $# ]; then
  echo "qc/mutate.sh: bad shard '$spec' for $# mutation(s)" >&2
  exit 2
fi

i=0
for id in "$@"; do
  if [ $((i % n)) -eq $((k - 1)) ]; then
    echo "$id"
  fi
  i=$((i + 1))
done
