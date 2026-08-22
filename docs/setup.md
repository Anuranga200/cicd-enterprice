# CI/CD Platform — Setup Guide

This guide covers everything you need to do **once** before the automated pipelines take over.

---

## Prerequisites

| Tool | Required Version | Install |
|---|---|---|
| AWS CLI | >= 2.x | [docs.aws.amazon.com/cli](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) |
| Terraform | ~> 1.10 | [developer.hashicorp.com/terraform](https://developer.hashicorp.com/terraform/install) |
| Docker | >= 24 | [docs.docker.com](https://docs.docker.com/get-docker/) |
| Node.js | 24.x | [nodejs.org](https://nodejs.org) |
| Git | any | — |

---

## Step 1 — Bootstrap the S3 Terraform State Bucket

Terraform needs an S3 bucket to store state files **before** it can create anything else. Create it once manually:

```bash
# Replace us-east-1 and your-bucket-name with your values
aws s3api create-bucket \
  --bucket <YOUR_TF_STATE_BUCKET> \
  --region us-east-1

# Enable versioning (allows state rollback)
aws s3api put-bucket-versioning \
  --bucket <YOUR_TF_STATE_BUCKET> \
  --versioning-configuration Status=Enabled

# Enable encryption
aws s3api put-bucket-encryption \
  --bucket <YOUR_TF_STATE_BUCKET> \
  --server-side-encryption-configuration '{
    "Rules": [{"ApplyServerSideEncryptionByDefault": {"SSEAlgorithm": "AES256"}}]
  }'

# Block all public access
aws s3api put-public-access-block \
  --bucket <YOUR_TF_STATE_BUCKET> \
  --public-access-block-configuration \
    "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"
```

Then update **all three** `backend.tf` files with your bucket name:
- [`terraform/environments/dev/backend.tf`](../terraform/environments/dev/backend.tf)
- [`terraform/environments/qa/backend.tf`](../terraform/environments/qa/backend.tf)
- [`terraform/environments/prod/backend.tf`](../terraform/environments/prod/backend.tf)
- [`terraform/shared/ecr/backend.tf`](../terraform/shared/ecr/backend.tf)

---

## Step 2 — Configure GitHub OIDC (Keyless AWS Authentication)

> [!IMPORTANT]
> You said you already have an OIDC role ARN. Skip to the trust policy check below.

The GitHub Actions workflows authenticate to AWS using **OIDC** — no long-lived access keys are stored in GitHub Secrets.

### 2a. Verify your OIDC trust policy

Your existing IAM role must trust GitHub Actions:

```json
{
  "Effect": "Allow",
  "Principal": {
    "Federated": "arn:aws:iam::<ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com"
  },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": {
    "StringEquals": {
      "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
    },
    "StringLike": {
      "token.actions.githubusercontent.com:sub": "repo:Anuranga200/cicd-enterprice:*"
    }
  }
}
```

### 2b. Verify your role has the required permissions

The role needs:
- `ecr:*` on `arn:aws:ecr:*:<ACCOUNT_ID>:repository/anu-app-*`
- `ecr:GetAuthorizationToken` on `*`
- `s3:*` on the frontend buckets and deployment buckets
- `cloudfront:CreateInvalidation`, `cloudfront:GetDistribution` on your distributions
- `codedeploy:CreateDeployment`, `codedeploy:GetDeployment`, `codedeploy:GetDeploymentConfig`
- `ssm:GetParameter` on `arn:aws:ssm:*:<ACCOUNT_ID>:parameter/anu-app/*`
- `sts:GetCallerIdentity`

---

## Step 3 — Add the GitHub Repository Secret

In your GitHub repository:
1. Go to **Settings → Secrets and variables → Actions → Secrets**
2. Create: `AWS_ROLE_ARN` = `arn:aws:iam::<ACCOUNT_ID>:role/<YOUR_ROLE_NAME>`

---

## Step 4 — Deploy Shared ECR

ECR repositories are shared across all environments. Deploy them first:

```bash
cd terraform/shared/ecr

terraform init
terraform plan
terraform apply
```

Note the `api_node_repository_url` output. You do not need to set this anywhere manually — the GitHub Actions workflow resolves the registry from ECR login.

---

## Step 5 — Deploy Infrastructure Per Environment

Deploy environments in order: **dev → qa → prod**.

```bash
# Dev
cd terraform/environments/dev
terraform init
terraform plan
terraform apply

# Note the outputs and add them to GitHub (Step 6 below)
terraform output
```

Repeat for `qa` and `prod`.

> [!CAUTION]
> Production apply will prompt for GitHub approval via the `production` environment protection rule. Configure this first (Step 7).

---

## Step 6 — Configure GitHub Environment Variables

After each `terraform apply`, add the outputs as **GitHub Environment Variables** (not Secrets — they are not sensitive):

### Development Environment (`development`)
| Variable | Terraform Output |
|---|---|
| `DEV_ALB_DNS` | `alb_dns_name` |
| `DEV_S3_BUCKET` | `s3_bucket_name` |
| `DEV_CLOUDFRONT_ID` | `cloudfront_distribution_id` |
| `DEV_DEPLOYMENT_BUCKET` | `deployment_bucket` |

### QA Environment (`qa`)
| Variable | Terraform Output |
|---|---|
| `QA_ALB_DNS` | `alb_dns_name` |
| `QA_S3_BUCKET` | `s3_bucket_name` |
| `QA_CLOUDFRONT_ID` | `cloudfront_distribution_id` |
| `QA_DEPLOYMENT_BUCKET` | `deployment_bucket` |

### Production Environment (`production`)
| Variable | Terraform Output |
|---|---|
| `PROD_ALB_DNS` | `alb_dns_name` |
| `PROD_S3_BUCKET` | `s3_bucket_name` |
| `PROD_CLOUDFRONT_ID` | `cloudfront_distribution_id` |
| `PROD_DEPLOYMENT_BUCKET` | `deployment_bucket` |
| `AWS_ACCOUNT_ID` | your AWS account ID (for security scan) |

**How to set GitHub Environment Variables:**
1. Go to **Settings → Environments**
2. Click the environment name
3. Under "Environment variables" click **Add variable**

---

## Step 7 — Configure Production Environment Protection

1. Go to **Settings → Environments → production**
2. Enable **Required reviewers** and add yourself (or your team)
3. Optionally enable **Wait timer** (e.g., 5 minutes) for a cool-down period

This ensures every production deployment pauses for explicit human approval.

---

## Step 8 — First Deployment

Push to the `develop` branch to trigger the dev deployment:

```bash
git checkout develop
git push origin develop
```

Watch the **Actions** tab. The pipeline order is:
1. Frontend CI + Backend CI (parallel)
2. Build & Push Docker image to ECR (after backend CI passes)
3. Deploy frontend to S3/CloudFront
4. Deploy backend via CodeDeploy Blue/Green

---

## Step 9 — Verify

After the dev deploy succeeds:

```bash
# Get the CloudFront URL from Terraform output
terraform -chdir=terraform/environments/dev output cloudfront_domain_name

# Test the frontend
curl -s https://<cloudfront-domain>/

# Test the backend API (via ALB)
terraform -chdir=terraform/environments/dev output alb_dns_name
curl -s http://<alb-dns>/ping        # should return "pong"
curl -s http://<alb-dns>/health      # should return {"status":"ok","db":"connected"}
curl -s http://<alb-dns>/            # should return JSON with api, currentTime, requestCount
```

---

## Troubleshooting

### CodeDeploy deployment fails at ValidateService

```bash
# SSH into the instance via SSM (no bastion needed)
aws ssm start-session --target <instance-id>

# Check the container
docker ps
docker logs anu-app-api-node --tail 50

# Check CodeDeploy agent
sudo systemctl status codedeploy-agent
sudo tail -f /var/log/aws/codedeploy-agent/codedeploy-agent.log
```

### Migrations fail

```bash
# On the EC2 instance, check after_install.sh log
sudo cat /opt/codedeploy-agent/deployment-root/<deployment-id>/AfterInstall.log

# Run migrations manually (with DATABASE_URL from SSM)
DATABASE_URL=$(aws ssm get-parameter \
  --name /anu-app/dev/database-url \
  --with-decryption \
  --query Parameter.Value \
  --output text)
docker run --rm -e DATABASE_URL="$DATABASE_URL" \
  <IMAGE_URI> node_modules/.bin/knex migrate:latest
```

### npm ci fails in CI (package-lock.json mismatch)

```bash
# Regenerate lock files
cd services/node/api-node && npm install
cd services/react/client-react && npm install
git add package-lock.json && git commit -m "chore: update package-lock.json"
```
