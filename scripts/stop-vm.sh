#!/usr/bin/env bash
set -euo pipefail

# Stops a VM, shutting its GitHub runner service down first so the runner can close its
# session. After a bare `limactl stop`, GitHub can keep the old session open: the runner gets
# "A session for this runner already exists" after the restart, and jobs sit queued.
# The service starts again by itself at the next login. Does nothing if the VM is stopped.
#
# Refuses while a job is running; FORCE=1 stops anyway, which fails that job.
#
# Usage: stop-vm.sh <instance> [limactl]

INSTANCE="${1:?Usage: $0 INSTANCE_NAME [LIMACTL_PATH]}"
LIMACTL="${2:-limactl}"

log() { echo "[stop-vm] $*"; }

status=$("$LIMACTL" list "$INSTANCE" --format '{{.Status}}')
if [[ "$status" == "Stopped" ]]; then
    log "$INSTANCE is already stopped"
    exit 0
fi

# Runs in the guest. Exit 3: a job is running.
guest_stop='
cd /opt/actions-runner 2>/dev/null && [ -f .service ] || { echo "no runner installed"; exit 0; }
if pgrep -qf "bin/Runner\.Worker" && [ "$1" != 1 ]; then exit 3; fi
./svc.sh stop >/dev/null || exit 1
i=0
while pgrep -qf "bin/Runner\.Listener"; do
    i=$((i + 1)); [ "$i" -gt 30 ] && { echo "runner still running after 30s"; exit 1; }
    sleep 1
done
echo "runner service stopped"
'
if [[ "$status" == "Running" ]]; then
    rc=0
    "$LIMACTL" shell --workdir / "$INSTANCE" -- sh -c "$guest_stop" stop-vm "${FORCE:-0}" </dev/null || rc=$?
    if [[ $rc -eq 3 ]]; then
        log "$INSTANCE is running a CI job; not stopping it (FORCE=1 to stop anyway)" >&2
        exit 1
    elif [[ $rc -ne 0 ]]; then
        log "could not stop the runner cleanly (rc=$rc); stopping $INSTANCE anyway" >&2
    fi
fi

"$LIMACTL" stop "$INSTANCE"
