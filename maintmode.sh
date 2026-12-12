#!/usr/bin/env bash
# Evacuates an OpenStack compute node: disables nova-compute, live-migrates
# running VMs and cold-migrates stopped ones.
# Default is DRY_RUN=1 (only shows what would happen).
# For real: DRY_RUN=0 ./maintmode.sh <compute-host>
# Requires: python-openstackclient, jq, admin credentials (source your openrc).
set -uo pipefail

HOST="${1:?Usage: $0 <compute-host>}"
DRY_RUN="${DRY_RUN:-1}"
LOG="/tmp/evacuate_${HOST%%.*}_$(date +%F_%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1

run() {
  if [ "$DRY_RUN" = "1" ]; then
    echo "[DRY] $*"
  else
    "$@"
  fi
}

[ -n "$HOST" ] || { echo "HOST is empty, aborting" >&2; exit 1; }
echo "== Node: $HOST | DRY_RUN=$DRY_RUN | $(date -Is)"

# Only list orphaned VMs (host empty or None); sort these out manually before the run
echo "-- Orphans:"
openstack server list --all-projects --long -f json \
  | jq -r '.[] | select(.Host == null or .Host == "" or .Host == "None") | "\(.ID) \(.Name) \(.Status)"' \
  || echo "Orphan check failed"

# Stop scheduling new VMs to this node
run openstack compute service set --disable --disable-reason "RL10 upgrade" "$HOST" nova-compute

# VMs on the node (read-only, also in dry-run). Output: "ID STATUS"
LIST=$(openstack server list --all-projects --host "$HOST" -f value -c ID -c Status) \
  || { echo "Server list failed, aborting" >&2; exit 1; }
echo "-- VMs on $HOST: $(printf '%s\n' "$LIST" | sed '/^$/d' | wc -l | tr -d ' ')"

FAILED=0
while read -r id status; do
  [ -n "$id" ] || continue
  case "$status" in
    ACTIVE|PAUSED)
      echo "LIVE  $id ($status)"
      run openstack server migrate --live-migration --wait "$id" \
        || { echo "ERROR live migration: $id" >&2; FAILED=$((FAILED+1)); }
      ;;
    SHUTOFF)
      echo "COLD  $id (SHUTOFF)"
      if run openstack server migrate --wait "$id"; then
        if [ "$DRY_RUN" = "0" ]; then
          cur_status=$(openstack server show "$id" -f value -c status)
          if [ "$cur_status" = "VERIFY_RESIZE" ]; then
            echo "CONFIRM resize for $id"
            openstack server resize confirm "$id" \
              || { echo "ERROR resize confirm: $id" >&2; FAILED=$((FAILED+1)); }
          fi
        fi
      else
        echo "ERROR cold migration: $id" >&2
        FAILED=$((FAILED+1))
      fi
      ;;
    *)
      echo "SKIP  $id ($status), sort out manually" >&2
      FAILED=$((FAILED+1))
      ;;
  esac
done <<< "$LIST"

# Final check
REST=$(openstack server list --all-projects --host "$HOST" -f value -c ID -c Name -c Status)
REST_COUNT=$(printf '%s\n' "$REST" | sed '/^$/d' | wc -l | tr -d ' ')
echo "== Errors: $FAILED | Remaining on $HOST: $REST_COUNT"
if [ "$REST_COUNT" -gt 0 ]; then
  printf '%s\n' "$REST" | sed '/^$/d'
fi
