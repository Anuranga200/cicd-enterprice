#!/bin/bash
# after_install.sh
#
# CodeDeploy lifecycle hook: AfterInstall
#
# Runs AFTER the revision files have been copied to the instance.
# image.env is now at /opt/anu-app/image.env.
#
# Responsibilities:
#   1. Authenticate to Amazon ECR
#   2. Pull the new Docker image
#   3. Run database migrations with a distributed S3 lock to ensure
#      exactly one instance per deployment runs migrations.
#
# Migration lock strategy:
#   AWS S3 conditional writes (if-none-match: *) provide atomic lock acquisition.
#   This was introduced in S3 in December 2024 and is reliable for this pattern.
#   - First instance to write the lock file runs migrations
#   - Other instances wait (max 5 min) until the lock is released
#   - Lock is released by deleting the S3 object after migrations succeed
#   - If migration fails, the deployment fails, CodeDeploy rolls back

set -euo pipefail

echo "[after_install] Sourcing deployment configuration..."
# shellcheck source=/dev/null
source /opt/anu-app/image.env

# Required variables from image.env:
#   IMAGE_URI              — full ECR image URI with SHA tag
#   DEPLOY_ENV             — dev | qa | prod
#   MIGRATION_LOCK_BUCKET  — S3 bucket for migration lock objects
#   AWS_REGION             — AWS region (e.g., us-east-1)
#   APP_NAME               — e.g., anu-app

echo "[after_install] Deployment config:"
echo "  IMAGE_URI:              ${IMAGE_URI}"
echo "  DEPLOY_ENV:             ${DEPLOY_ENV}"
echo "  AWS_REGION:             ${AWS_REGION}"
echo "  MIGRATION_LOCK_BUCKET:  ${MIGRATION_LOCK_BUCKET}"

# ── Step 1: Authenticate to Amazon ECR ──────────────────────────────────────
echo "[after_install] Authenticating to Amazon ECR..."
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text --region "${AWS_REGION}")
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"

aws ecr get-login-password --region "${AWS_REGION}" | \
  docker login --username AWS --password-stdin "${ECR_REGISTRY}"

echo "[after_install] ECR authentication successful."

# ── Step 2: Pull the new Docker image ───────────────────────────────────────
echo "[after_install] Pulling image: ${IMAGE_URI}"
docker pull "${IMAGE_URI}"
echo "[after_install] Image pulled successfully."

# ── Step 3: Run database migrations with distributed S3 lock ────────────────
echo "[after_install] Attempting to acquire migration lock..."

# DEPLOYMENT_ID is injected by the CodeDeploy agent into every lifecycle script
LOCK_KEY="locks/${DEPLOY_ENV}/migration-${DEPLOYMENT_ID}.lock"
INSTANCE_ID=$(curl -s http://169.254.169.254/latest/meta-data/instance-id)
LOCK_BODY="{\"instance\":\"${INSTANCE_ID}\",\"deployment\":\"${DEPLOYMENT_ID}\",\"time\":\"$(date -Iseconds)\"}"
LOCK_ACQUIRED=false

# Atomic conditional write — only succeeds if the key does NOT exist
if aws s3api put-object \
  --bucket "${MIGRATION_LOCK_BUCKET}" \
  --key "${LOCK_KEY}" \
  --body <(echo "${LOCK_BODY}") \
  --if-none-match "*" \
  --region "${AWS_REGION}" 2>/dev/null; then
  LOCK_ACQUIRED=true
fi

if [ "${LOCK_ACQUIRED}" = "true" ]; then
  echo "[after_install] Migration lock acquired. Running migrations..."

  # Retrieve DB connection string from SSM Parameter Store
  DATABASE_URL=$(aws ssm get-parameter \
    --name "/${APP_NAME}/${DEPLOY_ENV}/database-url" \
    --with-decryption \
    --query "Parameter.Value" \
    --output text \
    --region "${AWS_REGION}")

  # Run Knex migrations using the same Docker image being deployed.
  # This guarantees migration code and application code are always in sync.
  MIGRATION_EXIT=0
  docker run --rm \
    --name "anu-app-migrator-${DEPLOYMENT_ID}" \
    -e NODE_ENV=production \
    -e DATABASE_URL="${DATABASE_URL}" \
    "${IMAGE_URI}" \
    node_modules/.bin/knex migrate:latest --knexfile knexfile.js \
    || MIGRATION_EXIT=$?

  # Release the lock
  aws s3api delete-object \
    --bucket "${MIGRATION_LOCK_BUCKET}" \
    --key "${LOCK_KEY}" \
    --region "${AWS_REGION}"

  if [ "${MIGRATION_EXIT}" -ne 0 ]; then
    echo "[after_install] ERROR: Migrations failed with exit code ${MIGRATION_EXIT}"
    exit "${MIGRATION_EXIT}"
  fi

  echo "[after_install] Migrations completed successfully."
else
  echo "[after_install] Another instance is running migrations. Waiting..."
  MAX_WAIT=300
  ELAPSED=0

  while aws s3api head-object \
    --bucket "${MIGRATION_LOCK_BUCKET}" \
    --key "${LOCK_KEY}" \
    --region "${AWS_REGION}" 2>/dev/null; do

    if [ "${ELAPSED}" -ge "${MAX_WAIT}" ]; then
      echo "[after_install] ERROR: Migration wait timeout after ${MAX_WAIT}s"
      exit 1
    fi

    echo "[after_install]   Still waiting... (${ELAPSED}s / ${MAX_WAIT}s)"
    sleep 10
    ELAPSED=$((ELAPSED + 10))
  done

  echo "[after_install] Migrations completed by another instance. Continuing."
fi

echo "[after_install] Done."
