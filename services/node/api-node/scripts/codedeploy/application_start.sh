#!/bin/bash
# application_start.sh
#
# CodeDeploy lifecycle hook: ApplicationStart
#
# Starts the new Docker container using the image pulled in AfterInstall.
# The container is configured to:
#   - Restart unless stopped (survive OS-level restarts)
#   - Send logs to CloudWatch via the awslogs Docker log driver
#   - Receive the DATABASE_URL from SSM (not from image or environment)
#   - Bind to port 3000 (matched by the ALB target group health check)

set -euo pipefail

echo "[application_start] Sourcing deployment configuration..."
# shellcheck source=/dev/null
source /opt/anu-app/image.env

CONTAINER_NAME="anu-app-api-node"
INSTANCE_ID=$(curl -s http://169.254.169.254/latest/meta-data/instance-id)

echo "[application_start] Starting container: ${CONTAINER_NAME}"
echo "  IMAGE_URI:   ${IMAGE_URI}"
echo "  DEPLOY_ENV:  ${DEPLOY_ENV}"

# Retrieve DB connection string from SSM Parameter Store
echo "[application_start] Fetching DATABASE_URL from SSM..."
DATABASE_URL=$(aws ssm get-parameter \
  --name "/${APP_NAME}/${DEPLOY_ENV}/database-url" \
  --with-decryption \
  --query "Parameter.Value" \
  --output text \
  --region "${AWS_REGION}")

# Start the container
docker run -d \
  --name "${CONTAINER_NAME}" \
  --restart unless-stopped \
  -p 3000:3000 \
  -e NODE_ENV=production \
  -e DATABASE_URL="${DATABASE_URL}" \
  -e PORT=3000 \
  --log-driver awslogs \
  --log-opt awslogs-region="${AWS_REGION}" \
  --log-opt awslogs-group="/${APP_NAME}/${DEPLOY_ENV}/api-node" \
  --log-opt awslogs-stream="${INSTANCE_ID}" \
  --log-opt awslogs-create-group=true \
  "${IMAGE_URI}"

echo "[application_start] Container started. Waiting for process to initialise..."
sleep 5

# Verify the process started (quick sanity check before ValidateService)
if ! docker inspect --format="{{.State.Running}}" "${CONTAINER_NAME}" | grep -q "true"; then
  echo "[application_start] ERROR: Container is not running after start."
  docker logs "${CONTAINER_NAME}" || true
  exit 1
fi

echo "[application_start] Container is running."
