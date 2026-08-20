#!/bin/bash
# before_install.sh
#
# CodeDeploy lifecycle hook: BeforeInstall
#
# Runs BEFORE the revision files are copied to the instance.
# At this point, image.env has NOT yet been copied (that happens in Install).
# Only safe tasks: ensure Docker is running, create required directories.

set -euo pipefail

echo "[before_install] Ensuring Docker is running..."
systemctl is-active docker || systemctl start docker
echo "[before_install] Docker status: $(systemctl is-active docker)"

echo "[before_install] Creating deployment directories..."
mkdir -p /opt/anu-app
chmod 755 /opt/anu-app

echo "[before_install] Pruning dangling Docker images to free disk space..."
docker image prune -f || true

echo "[before_install] Done."
