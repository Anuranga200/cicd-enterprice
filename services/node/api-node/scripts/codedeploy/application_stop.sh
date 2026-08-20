#!/bin/bash
# application_stop.sh
#
# CodeDeploy lifecycle hook: ApplicationStop
#
# Runs BEFORE the new revision is downloaded. Its job is to gracefully stop
# the currently running Docker container so the port (3000) is free for the
# new container to bind.
#
# If the container is not running (first deploy), this script exits 0.
# CodeDeploy will mark the deployment as failed if this script exits non-zero.

set -euo pipefail

CONTAINER_NAME="anu-app-api-node"

echo "[application_stop] Checking for running container: ${CONTAINER_NAME}"

if docker inspect "${CONTAINER_NAME}" &>/dev/null; then
  echo "[application_stop] Stopping container ${CONTAINER_NAME}..."
  # Send SIGTERM and wait up to 30 s for graceful shutdown
  docker stop --time 30 "${CONTAINER_NAME}" || true
  docker rm --force "${CONTAINER_NAME}" || true
  echo "[application_stop] Container stopped and removed."
else
  echo "[application_stop] Container not found — nothing to stop."
fi
