#!/bin/bash
# validate_service.sh
#
# CodeDeploy lifecycle hook: ValidateService
#
# Verifies the new container is healthy BEFORE CodeDeploy shifts traffic
# to this instance. If this script exits non-zero:
#   - CodeDeploy marks the deployment as failed
#   - Traffic stays on the Blue target group
#   - CodeDeploy rolls back automatically
#
# Health check strategy:
#   Uses /ping (lightweight, no DB) for the deployment gate.
#   /ping returns 200 "pong" if the Node.js process is alive, regardless
#   of database state. This is intentional: DB health is monitored by
#   CloudWatch alarms on RDS, not the deployment gate.

set -euo pipefail

PORT=3000
MAX_ATTEMPTS=18      # 18 × 5s = 90s max wait
SLEEP_SECONDS=5
ATTEMPT=0

echo "[validate_service] Waiting for /ping to return HTTP 200..."

while [ "${ATTEMPT}" -lt "${MAX_ATTEMPTS}" ]; do
  ATTEMPT=$((ATTEMPT + 1))

  HTTP_STATUS=$(curl \
    --silent \
    --output /dev/null \
    --write-out "%{http_code}" \
    --max-time 3 \
    "http://127.0.0.1:${PORT}/ping" || echo "000")

  echo "[validate_service] Attempt ${ATTEMPT}/${MAX_ATTEMPTS} — HTTP ${HTTP_STATUS}"

  if [ "${HTTP_STATUS}" = "200" ]; then
    echo "[validate_service] Health check PASSED. Service is healthy."
    exit 0
  fi

  sleep "${SLEEP_SECONDS}"
done

echo "[validate_service] FAILED: /ping did not return 200 after ${MAX_ATTEMPTS} attempts."
echo "[validate_service] Printing container logs for diagnostics:"
docker logs anu-app-api-node --tail 50 || true
exit 1
