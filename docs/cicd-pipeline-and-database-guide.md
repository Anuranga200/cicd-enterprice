# CI/CD Pipeline & Database Integration — Intern's Complete Guide

> **Written by:** Senior DevOps Engineer perspective
> **Audience:** Interns / junior developers with zero CI/CD experience
> **Project:** `cicd-enterprice` — Enterprise-grade multi-environment CI/CD on AWS
> **Stack:** GitHub Actions · Node.js (Express) · React (Vite) · Amazon RDS MySQL 8 · AWS CodeDeploy · Terraform

---

## Table of Contents

1. [The Big Picture — What Is CI/CD?](#1-the-big-picture)
2. [This Project's Architecture at a Glance](#2-architecture-at-a-glance)
3. [Branch Strategy and Environment Mapping](#3-branch-strategy-and-environment-mapping)
4. [Full Pipeline Flow — Every Stage Explained](#4-full-pipeline-flow)
   - 4a. Pull Request (PR) CI Gate
   - 4b. Dev Deployment (push to develop)
   - 4c. QA Deployment (push to qa)
   - 4d. Production Deployment (push to main)
5. [How the Database Fits Into The Pipeline](#5-database-in-the-pipeline)
   - 5a. Infrastructure Provisioning (Terraform)
   - 5b. Password Management via SSM
   - 5c. Database Migrations — The Hard Part Explained
   - 5d. The Distributed Migration Lock
6. [Blue/Green Deployment — What Happens to the DB?](#6-bluegreen-deployment-and-database)
7. [Security Model — Layer by Layer](#7-security-model)
8. [Best Practices Alignment](#8-best-practices-alignment)
9. [Common Intern Questions and Answers](#9-common-questions)
10. [Glossary](#10-glossary)

---

## 1. The Big Picture

### What problem does CI/CD solve?

Without CI/CD, deploying code looks like this:

```
Developer writes code
      |
Developer manually SSHs into server
      |
Copies files by hand (or runs git pull)
      |
Restarts the app manually
      |
Prays nothing breaks
      |
Logs in 3 AM to fix the database that got corrupted
```

**CI/CD replaces ALL of that** with an automated, repeatable, auditable pipeline triggered by a simple `git push`.

```
Developer writes code -> git push -> GitHub Actions runs automatically
      |
Tests pass?  ->  Auto-deploy to Dev
      |
QA approves?  ->  Auto-deploy to QA
      |
Humans review + approve  ->  Deploy to Production
```

**CI (Continuous Integration)** = every code change is automatically tested.
**CD (Continuous Deployment)** = tested code is automatically deployed.

---

## 2. Architecture at a Glance

Here is the complete system, from developer's laptop to the database:

```
+--------------------------------------------------------------------------+
|                        DEVELOPER'S WORKSTATION                           |
|                        git push origin develop                           |
+-------------------------------------+------------------------------------+
                                      |
                                      v
+--------------------------------------------------------------------------+
|                          GITHUB (Source Control)                         |
|                                                                          |
|   Branches:  develop -----> dev env                                      |
|              qa      -----> qa env                                       |
|              main    -----> prod env (with approval gate)                |
|                                                                          |
|   Pull Request -----> CI Gate only (no deploy, no infra changes)         |
+-------------------------------------+------------------------------------+
                                      |
                             GitHub Actions triggers
                                      |
         +---------------------------+--------------------------+
         |                           |                          |
         v                           v                          v
  +-------------+          +------------------+       +------------------+
  |  CI JOBS    |          |  TERRAFORM       |       |  CD JOBS         |
  |             |          |  (infra only)    |       |  (app only)      |
  | * lint      |          |                  |       |                  |
  | * tests     |          | * provisions     |       | * builds Docker  |
  | * audit     |          |   RDS MySQL      |       |   image          |
  | * CodeQL    |          | * VPC/subnets    |       | * deploys to S3  |
  | * Trivy     |          | * EC2 + ASG      |       | * triggers       |
  +-------------+          | * IAM roles      |       |   CodeDeploy     |
                           +------------------+       +--------+---------+
                                                               |
                                   +---------------------------+
                                   |
         +-------------------------+--------------------------+
         |                         |                          |
         v                         v                          v
  +-------------+        +------------------+       +------------------+
  | Amazon ECR  |        |  Amazon S3       |       |  AWS CodeDeploy  |
  | (Docker     |        |  (React build    |       |  (orchestrates   |
  |  images)    |        |   dist/ files)   |       |   Blue->Green)   |
  +-------------+        +------------------+       +--------+---------+
                                   |                         |
                                   v                         v
                         +------------------+       +------------------+
                         |  CloudFront CDN  |       |  EC2 ASG         |
                         |  (global HTTPS   |       |  (Blue TG +      |
                         |   delivery)      |       |   Green TG)      |
                         +------------------+       +--------+---------+
                                   |                         |
                                   |                         v
                                   |                +------------------+
                                   |                |  ALB             |
                                   |                |  (load balancer) |
                                   |                +--------+---------+
                                   |                         |
                                   +----------+--------------+
                                              |
                                              v
                                   +---------------------+
                                   |  Amazon RDS MySQL   |
                                   |  (private subnet,   |
                                   |  no internet access)|
                                   +---------------------+
```

> **Key insight for interns:** The database is **never touched by GitHub Actions directly**. It lives behind layers of security inside a private subnet. The pipeline talks to the database only indirectly — through the Docker container running on EC2, which fetches the password from SSM at startup.

---

## 3. Branch Strategy and Environment Mapping

This project uses a **3-tier environment model** — a best practice for enterprise software.

```
+------------------------------------------------------------------------+
|                   BRANCH -> ENVIRONMENT MAPPING                        |
|                                                                        |
|  develop ----------------------------------------- dev               |
|      |                                              |                 |
|      | (merge when feature is ready for QA)         |  Auto-deploys  |
|      v                                              |  No approval   |
|  qa ---------------------------------------------- qa               |
|      |                                              |                 |
|      | (merge when QA sign-off is complete)         |  Auto-deploys  |
|      v                                              |  No approval   |
|  main -------------------------------------------- prod             |
|                                               Requires human        |
|                                               approval gate !!!      |
+------------------------------------------------------------------------+
```

| Branch | Environment | Database | Auto-deploy | Approval needed |
|--------|-------------|----------|-------------|-----------------|
| `develop` | `dev` | dev MySQL (small) | Yes | No |
| `qa` | `qa` | qa MySQL (small) | Yes | No |
| `main` | `prod` | prod MySQL (larger, Multi-AZ) | Yes (after approval) | **Required** |

**Why separate databases per environment?**
Because you never, ever want a developer accidentally running a test that deletes production data. Each environment is completely isolated — separate AWS VPC, separate RDS instance, separate passwords.

---

## 4. Full Pipeline Flow

### 4a. Pull Request (PR) CI Gate

**Trigger:** Any PR opened against `develop`, `qa`, or `main`
**File:** `.github/workflows/pr.yml`

```
Developer opens a Pull Request
              |
              v
+------------------------------------------------------------------+
|                   pr.yml (runs in parallel)                      |
|                                                                  |
|   +-----------------+   +-----------------+                      |
|   |  Frontend CI    |   |  Backend CI     |                      |
|   |                 |   |                 |                      |
|   |  1. ESLint      |   |  1. ESLint      |  (parallel)          |
|   |  2. Prettier    |   |  2. Prettier    |                      |
|   |  3. Vitest      |   |  3. Vitest      |                      |
|   |  4. Vite build  |   |  4. npm audit   |                      |
|   +--------+--------+   +--------+--------+                      |
|            |                     |                               |
|   +--------v---------------------v------+                        |
|   |  Terraform Plan (dev, qa, prod)     |  (parallel)            |
|   |  Shows infra changes in PR comments |                        |
|   +-------------------------------------+                        |
|                                                                  |
|   +-------------------------------------+                        |
|   |  CodeQL Security Analysis           |  (parallel)            |
|   |  Scans for injection, XSS, etc.     |                        |
|   +-------------------------------------+                        |
|                                                                  |
|   ALL must pass  -> PR can be merged                             |
|   ANY fails      -> PR is blocked from merging                   |
+------------------------------------------------------------------+
```

**What the database-related thing does here:**
The **Terraform Plan** shows a "diff" of what infrastructure would change — including the database. For example, if you changed the RDS instance class, the plan would show `~ instance_class: db.t3.micro -> db.t3.small`. This lets reviewers see database changes **before** they're applied.

**Important:** No database changes happen at this stage. It's read-only planning.

---

### 4b. Dev Deployment (push to `develop`)

**Trigger:** `git push origin develop`
**File:** `.github/workflows/cd-dev.yml`

```
git push origin develop
         |
         v
+--------------------------------------------------------------------------+
|                         cd-dev.yml                                       |
|                                                                          |
|  PHASE 1 — CI Gates (parallel, ~4 min)                                   |
|  +------------------------+  +------------------------+                  |
|  |  frontend-ci           |  |  backend-ci            |                  |
|  |  lint + test + build   |  |  lint + test + audit   |                  |
|  +------------------------+  +-----------+------------+                  |
|           |                              |                               |
|           v                              v                               |
|  PHASE 2 — Build & Deploy (after CI passes)                              |
|                                                                          |
|  +---------------------------+   +---------------------------+           |
|  |  deploy-frontend          |   |  build-backend            |           |
|  |  (after frontend-ci)      |   |  (after backend-ci)       |           |
|  |                           |   |                           |           |
|  |  1. Build React with      |   |  1. Build Docker image    |           |
|  |     VITE_API_BASE_URL=DEV |   |  2. Trivy security scan   |           |
|  |  2. aws s3 sync dist/->S3 |   |  3. Push to ECR           |           |
|  |  3. CloudFront invalidate |   +-------------+-------------+           |
|  +---------------------------+                 |                         |
|                                                v                         |
|                                    +---------------------------+          |
|                                    |  deploy-backend           |          |
|                                    |  (CodeDeploy B/G)         |          |
|                                    |                           |          |
|                                    |  <- DB migrations here!   |          |
|                                    +---------------------------+          |
+--------------------------------------------------------------------------+

Total time: ~10-15 minutes
Approval: NONE (speed matters in dev)
Cancelled if new push comes in: YES (cancel-in-progress: true)
```

**In dev, deployment is intentionally fast and disposable.** If something breaks, the next `git push` will kick off a new deployment and override it. Data loss in dev is acceptable.

---

### 4c. QA Deployment (push to `qa`)

**Trigger:** `git push origin qa`
**File:** `.github/workflows/cd-qa.yml`

Identical structure to dev, with two key differences:

| Difference | Dev | QA |
|---|---|---|
| `cancel-in-progress` | `true` (fast iteration) | `false` (queue, don't cancel) |
| Approval | None | None (but could be added) |
| Data | Disposable | Regression test data — protected |

**Why does QA not cancel in-progress deployments?**
QA often runs automated test suites after deployment (e.g., Cypress, Playwright). Cancelling a deployment mid-way leaves the QA environment in an unknown state — half on the old version, half on the new. Queuing ensures clean sequential deployments.

---

### 4d. Production Deployment (push to `main`)

**Trigger:** `git push origin main` (typically via a merged PR)
**File:** `.github/workflows/cd-prod.yml`

```
git push origin main (PR merged)
            |
            v
+---------------------------------------------------------------------------+
|                          cd-prod.yml                                      |
|                                                                           |
|  PHASE 1 — CI (parallel, mandatory — must pass before approval)           |
|  +-----------------+  +-----------------+                                 |
|  |  frontend-ci    |  |  backend-ci     |                                 |
|  +--------+--------+  +--------+--------+                                 |
|           |                    |                                          |
|           v                    v                                          |
|  PHASE 2 — Build Docker Image (Trivy scans shown to reviewers)            |
|  +--------------------------------------------------+                    |
|  |  build-backend                                   |                    |
|  |  Docker build -> Trivy scan -> Push to ECR       |                    |
|  +---------------------------------+----------------+                    |
|                                    |                                      |
|                                    v                                      |
|  +-----------------------------------------------------------------------+|
|  |                   !!! APPROVAL GATE !!!                               ||
|  |                                                                       ||
|  |  GitHub PAUSES here and notifies required reviewers                   ||
|  |  Reviewers can see:                                                   ||
|  |    - Which commit is being deployed (SHA)                             ||
|  |    - Who triggered it                                                 ||
|  |    - Trivy scan results                                               ||
|  |    - CI test results                                                  ||
|  |                                                                       ||
|  |  Reviewer clicks "Approve and deploy" in GitHub UI                    ||
|  |  Audit log: who approved, when, which SHA                             ||
|  +-----------------------------------+-----------------------------------+|
|                                      |                                    |
|                                      v                                    |
|  PHASE 3 — Deploy Backend FIRST (then frontend)                           |
|  +--------------------------------------------------+                    |
|  |  deploy-backend (CodeDeploy Blue/Green)          |                    |
|  |  <- DB migrations run HERE on Green instances    |                    |
|  |  <- ALB shifts traffic only after /ping = 200    |                    |
|  +---------------------------------+----------------+                    |
|                                    |                                      |
|                                    v                                      |
|  PHASE 4 — Deploy Frontend AFTER backend is live                          |
|  +--------------------------------------------------+                    |
|  |  deploy-frontend                                 |                    |
|  |  Rebuilds React with prod ALB URL                |                    |
|  |  Syncs to S3 -> CloudFront invalidation          |                    |
|  +--------------------------------------------------+                    |
|                                                                           |
|  concurrency: cancel-in-progress: false  <- NEVER cancel prod deploys    |
+---------------------------------------------------------------------------+
```

**Why does the backend deploy before the frontend?**
The frontend calls backend API endpoints. If you deployed the new frontend first, users would immediately start calling new API routes that don't exist yet (the old backend doesn't know about them). This causes errors. Always deploy the API first, then the client.

---

## 5. Database in the Pipeline

This is where most interns get confused, so pay close attention. The database integration in this project is split into **three distinct concerns**:

```
+------------------------------------------------------------------------+
|             HOW THE DATABASE CONNECTS TO THE PIPELINE                  |
|                                                                        |
|  1. PROVISION ---------------------- Terraform                         |
|     "Create the database and store its password"                       |
|                                                                        |
|  2. MIGRATE ----------------------- CodeDeploy AfterInstall hook       |
|     "Update the database schema when new code is deployed"             |
|                                                                        |
|  3. CONNECT ----------------------- Runtime (app startup)              |
|     "App reads password from SSM and connects to RDS"                  |
|                                                                        |
|  CI/CD PIPELINE NEVER touches the DB directly. <- CRITICAL RULE        |
+------------------------------------------------------------------------+
```

### 5a. Infrastructure Provisioning (Terraform)

**File:** `terraform/modules/database/main.tf`

Before your app can talk to a database, the database must exist. Terraform creates it:

```
terraform apply (runs in terraform.yml workflow)
         |
         v
+--------------------------------------------------------------------------+
|                 Terraform creates (one time):                            |
|                                                                          |
|  1. random_password.db                                                   |
|     -> Generates a secure 32-char password (no special chars             |
|        to avoid URL encoding issues)                                     |
|                                                                          |
|  2. aws_db_subnet_group.main                                             |
|     -> Tells RDS which PRIVATE subnets it can live in                    |
|        (these subnets have no internet gateway route)                    |
|                                                                          |
|  3. aws_security_group.rds                                               |
|     -> Firewall rule: ONLY EC2 instances can connect on port 3306        |
|        Nobody else (not GitHub, not developers, not the internet)        |
|                                                                          |
|  4. aws_db_parameter_group.mysql8                                        |
|     -> Custom MySQL config: slow query log, utf8mb4 charset              |
|                                                                          |
|  5. aws_db_instance.main  (the actual MySQL RDS)                         |
|     -> engine: mysql 8.0                                                 |
|     -> storage_encrypted: true                                           |
|     -> publicly_accessible: false   <- can't reach from internet         |
|     -> deletion_protection: true in prod                                 |
|     -> backup_retention: 7 days in prod                                  |
|                                                                          |
|  6. aws_ssm_parameter.database_url                                       |
|     -> Stores: mysql://user:password@host:3306/database                  |
|     -> Type: SecureString (encrypted at rest with KMS)                   |
|     -> Path: /anu-app/prod/database-url                                  |
+--------------------------------------------------------------------------+
```

**Per-environment configuration:**

| Config | dev | qa | prod |
|--------|-----|----|------|
| Instance class | `db.t3.micro` (~$15/mo) | `db.t3.micro` | `db.t3.small` (~$30/mo) |
| Multi-AZ | `false` | `false` | `true` (high availability) |
| Backup retention | 1 day | 1 day | 7 days |
| Deletion protection | `false` | `false` | `true` |
| Final snapshot | No | No | Yes (before destroy) |

---

### 5b. Password Management via SSM

**This is the most important security pattern in this project — memorize it.**

```
BAD PATTERN (never do this):
   DATABASE_URL=mysql://user:password@host:3306/db   <- hardcoded in code
   DATABASE_URL=${{ secrets.DB_PASSWORD }}            <- appears in GH logs

GOOD PATTERN (what this project does):

   TERRAFORM TIME:                    RUNTIME:
   +---------------------+           +-------------------------+
   | Terraform generates  |           | EC2 instance (via IAM)  |
   | random password      |  -------> | calls SSM GetParameter  |
   | Stores in SSM as     |           | --with-decryption       |
   | SecureString         |           |                         |
   | /anu-app/prod/       |           | DATABASE_URL is NOW in  |
   |   database-url       |           | memory only, never on   |
   | (KMS encrypted)      |           | disk, never in logs     |
   +---------------------+           +-------------------------+
```

The password flow in detail:

```
Terraform generates password
        |
        v
RDS created with that password
        |
        v
Password stored in SSM: /anu-app/{env}/database-url
(SecureString = encrypted at rest with AWS KMS)
        |
        v
GitHub Actions: NEVER sees this password
        |
        v
CodeDeploy AfterInstall script (runs ON the EC2 instance):
  DATABASE_URL=$(aws ssm get-parameter \
    --name "/anu-app/prod/database-url" \
    --with-decryption \         <- decrypts using KMS
    --query "Parameter.Value" \
    --output text)
        |
        v
Password exists only in memory of the EC2 instance
Never written to disk, never appears in CloudWatch logs,
never visible in GitHub Actions UI
```

---

### 5c. Database Migrations

**What is a database migration?**

A migration is a controlled, versioned change to your database schema. Instead of manually running SQL like `ALTER TABLE...`, you write a JavaScript file that describes the change. Knex tracks which migrations have run.

```
migrations/
|-- 20240101000000_create_request_table.js
    |
    |  exports.up = async (knex) => {
    |    await knex.schema.createTableIfNotExists("request", (table) => {
    |      table.bigIncrements("id").primary();
    |      table.string("api_name", 50).notNullable().index();
    |      table.timestamp("created_at")...;
    |    });
    |  };
    |
    +-- The timestamp prefix (20240101000000) ensures ordering.
        If two developers create migrations simultaneously,
        they won't conflict because timestamps differ.
```

**Knex tracking table (`knex_migrations`):**

After the first migration runs, Knex creates this table automatically:

| id | name | batch |
|----|------|-------|
| 1 | 20240101000000_create_request_table.js | 1 |

`batch 1` means it was run in the first deployment. `knex migrate:latest` is idempotent — if this row exists, it won't run again.

**When do migrations run in this project?**

```
CodeDeploy AfterInstall hook (after_install.sh)
         |
         v
+------------------------------------------------------------------------+
|  after_install.sh — the "migration runner"                             |
|                                                                        |
|  Step 1: Authenticate to ECR                                           |
|  Step 2: docker pull the NEW image version                             |
|  Step 3: Acquire S3 migration lock (explained next)                    |
|  Step 4: docker run --rm IMAGE knex migrate:latest                     |
|          +----------------------------------------------------------+  |
|          |  Same Docker image as the app                            |  |
|          |  env var DATABASE_URL fetched from SSM                   |  |
|          |  Runs: node_modules/.bin/knex migrate:latest             |  |
|          |        --knexfile knexfile.js                            |  |
|          |                                                          |  |
|          |  Knex connects to RDS MySQL                              |  |
|          |  Checks knex_migrations table                            |  |
|          |  Runs any migrations not yet applied                     |  |
|          |  Marks them as done in knex_migrations                   |  |
|          +----------------------------------------------------------+  |
|  Step 5: Release lock                                                  |
|  Step 6: ApplicationStart runs (starts the actual app)                 |
+------------------------------------------------------------------------+
```

**Why run migrations IN the Docker image instead of a separate tool?**

```
Anti-pattern:
  - Install knex on the host EC2 directly
  - Run migrations from outside Docker
  - Risk: knex version on host != knex version app expects
  - Risk: migration code is different version than app code

This project's pattern:
  docker run --rm IMAGE knex migrate:latest
  |
  +-- "IMAGE" is the EXACT same Docker image that will run the app.
      Migration code and app code are ALWAYS the same commit SHA.
      Zero version mismatch risk.
```

---

### 5d. The Distributed Migration Lock

**This is advanced — but it's critical for production safety.**

**The Problem:** In Blue/Green deployments, CodeDeploy launches **multiple new (Green) EC2 instances** at the same time. If all of them tried to run migrations simultaneously, you'd get race conditions and duplicate errors.

**The Solution: S3 Conditional Write as a Distributed Lock**

```
+--------------------------------------------------------------------------+
|                      MIGRATION LOCK FLOW                                 |
|                                                                          |
|  Green Instance A                    Green Instance B                    |
|  (launches first)                    (launches ~same time)               |
|         |                                    |                           |
|         v                                    v                           |
|  aws s3api put-object                aws s3api put-object                |
|    --if-none-match "*"                 --if-none-match "*"               |
|    --key locks/prod/migration-d123     --key locks/prod/migration-d123   |
|         |                                    |                           |
|         |<-- S3 accepts ONE winner -->       |                           |
|         |    (atomic conditional write)      |                           |
|         |                                    |                           |
|  LOCK_ACQUIRED=true               LOCK_ACQUIRED=false                    |
|         |                                    |                           |
|         v                                    v                           |
|  Fetch DB URL from SSM            while lock_key_exists in S3:           |
|  docker run IMAGE knex migrate    |  sleep 10 seconds                    |
|  (runs migrations once)           |  check again...                      |
|         |                         +-- Lock deleted -> continues          |
|  Delete lock from S3              without re-running migrations           |
+--------------------------------------------------------------------------+
```

**Why S3 and not a database lock?**

Because if migrations fail, the database might be in an inconsistent state. You don't want your lock mechanism to depend on the thing you're trying to fix. S3 is completely independent.

**The `--if-none-match "*"` flag** means "only write if this key does NOT already exist." Amazon S3 introduced this in December 2024 as an atomic conditional write — only one caller wins the race, making it a reliable distributed lock without any extra tooling.

---

## 6. Blue/Green Deployment and Database

**What is Blue/Green?**

```
BEFORE DEPLOYMENT:
+-----------------+
|  ALB (router)   |
+--------+--------+
         |  100% traffic
         v
+-----------------+
|  Blue Fleet     |  <- Currently running app v1
|  EC2 instances  |     Connected to RDS
+-----------------+

DURING DEPLOYMENT (CodeDeploy provisions Green):
+-----------------+
|  ALB (router)   |
+--------+--------+
         |  100% traffic (Blue still serving)
         v
+-----------------+             +-----------------+
|  Blue Fleet     |             |  Green Fleet    |
|  App v1 (live)  |             |  App v2 (NEW)   |
|  EC2 instances  |             |  EC2 instances  |
+-----------------+             +--------+--------+
                                         |
                                         v
                               Runs AfterInstall:
                               * docker pull v2 image
                               * knex migrate:latest  <- DB schema updated
                               * ApplicationStart starts v2
                               * ValidateService: GET /ping -> 200 OK?

AFTER SUCCESSFUL VALIDATION:
+-----------------+
|  ALB (router)   |
+-----+-----+-----+
      |     |
   0% |     | 100%
      v     v
  Blue     Green    <- Traffic atomically shifted
  (idle)   (new)
   |
   +-- Blue instances terminated after delay
```

**The critical database consideration:**

When migrations run on Green instances, they're modifying the **same RDS database** that Blue instances are still reading from. This means your migrations must be **backwards compatible**:

```
Safe migration pattern (additive):
   - Add a new nullable column:  ALTER TABLE users ADD COLUMN phone VARCHAR(20)
   - Add a new table
   - Add an index
   -> Old (Blue) app ignores the new column; new (Green) app uses it

Dangerous migration pattern (breaking):
   - Rename a column: ALTER TABLE users RENAME COLUMN name TO full_name
   -> Blue app still looks for `name` column -> 500 errors!

Dangerous migration pattern (destructive):
   - DROP TABLE old_table
   -> If rollback is needed, data is gone forever!
```

**Best practice for production-safe migrations (expand-contract pattern):**

```
STEP 1 (Deploy 1): Add new column, keep old column
  ALTER TABLE users ADD COLUMN full_name VARCHAR(255);

STEP 2 (Deploy 2): Backfill data, update app to write to both columns
  UPDATE users SET full_name = name WHERE full_name IS NULL;

STEP 3 (Deploy 3): Remove old column after all instances use new column
  ALTER TABLE users DROP COLUMN name;
```

---

## 7. Security Model

```
+--------------------------------------------------------------------------+
|                     SECURITY LAYERS (Onion Model)                        |
|                                                                          |
|  +----------------------------------------------------------------------+|
|  |  LAYER 1: GitHub OIDC (no long-lived AWS keys)                       ||
|  |  GitHub Actions assumes an IAM role via OIDC federation.             ||
|  |  No AWS_ACCESS_KEY_ID stored in GitHub secrets.                      ||
|  |  Each job gets a 1-hour temporary token.                             ||
|  |  Audit: every assume-role is logged in CloudTrail.                   ||
|  +----------------------------------------------------------------------+|
|                                                                          |
|  +----------------------------------------------------------------------+|
|  |  LAYER 2: Trivy Container Scanning                                   ||
|  |  Every Docker image is scanned for known CVEs BEFORE pushing         ||
|  |  to ECR. CRITICAL vulnerabilities block the deployment.              ||
|  |  A vulnerable image NEVER reaches production.                        ||
|  +----------------------------------------------------------------------+|
|                                                                          |
|  +----------------------------------------------------------------------+|
|  |  LAYER 3: VPC Private Subnets for RDS                                ||
|  |  RDS lives in DB subnets with no internet gateway route.             ||
|  |  publicly_accessible = false (Terraform enforced).                   ||
|  |  Security group: only EC2's security group can reach port 3306.      ||
|  |  Even if an attacker knows the hostname, they can't connect.         ||
|  +----------------------------------------------------------------------+|
|                                                                          |
|  +----------------------------------------------------------------------+|
|  |  LAYER 4: SSM SecureString for DB Password                           ||
|  |  Password is KMS-encrypted at rest.                                  ||
|  |  Only EC2 instances with the correct IAM role can decrypt it.        ||
|  |  Never appears in GitHub logs, never in environment variables.       ||
|  |  Fetched by the app at RUNTIME, not build time.                      ||
|  +----------------------------------------------------------------------+|
|                                                                          |
|  +----------------------------------------------------------------------+|
|  |  LAYER 5: GitHub Environment Approval Gate (production)              ||
|  |  A human must approve before ANY production deployment.              ||
|  |  Audit log: who approved, when, for exactly which SHA.               ||
|  |  Even if a developer account is compromised, they can't              ||
|  |  deploy to prod alone — a second person must approve.                ||
|  +----------------------------------------------------------------------+|
|                                                                          |
|  +----------------------------------------------------------------------+|
|  |  LAYER 6: No SSH Access (SSM Session Manager only)                   ||
|  |  No port 22 open on EC2 instances.                                   ||
|  |  Developers access instances via AWS SSM Session Manager             ||
|  |  (browser-based shell, requires IAM auth, fully audited).            ||
|  +----------------------------------------------------------------------+|
+--------------------------------------------------------------------------+
```

---

## 8. Best Practices Alignment

### CI/CD Best Practices

| Practice | How This Project Implements It | File |
|---|---|---|
| **Fail Fast** | Frontend and backend CI run in parallel. ~4 min feedback instead of ~12 min. | `pr.yml` |
| **Reusable Workflows** | CI logic defined once in `reusable/`. Called by dev, qa, prod. No duplication. | `reusable/` |
| **Immutable Artifacts** | Docker images tagged with `git-<sha>`. Same image goes to dev->qa->prod. | `build-push-backend.yml` |
| **Environment Isolation** | 3 completely separate AWS environments. Dev can't touch prod data. | Branch strategy |
| **Concurrency Control** | One deployment per environment at a time. Queue, don't cancel in QA/prod. | `concurrency:` block |
| **Production Approval Gate** | GitHub Environment required reviewers. Audited in GitHub UI. | `cd-prod.yml` |

### Database Best Practices

| Practice | How This Project Implements It | File |
|---|---|---|
| **Never expose DB to internet** | `publicly_accessible = false`. Private subnet only. | `database/main.tf` |
| **Encrypt everything** | `storage_encrypted = true`. SSM SecureString. KMS encryption. | `database/main.tf` |
| **No hardcoded passwords** | Random password by Terraform. Stored only in SSM. Never in code. | `database/main.tf` |
| **Automated backups** | 1-day retention in dev/qa, 7-day in prod. Backup window: 3-4 AM UTC. | `database/main.tf` |
| **Deletion protection in prod** | `deletion_protection = true`. Final snapshot before destroy. | `database/main.tf` |
| **Versioned migrations** | Knex with timestamp-prefixed filenames. Idempotent `migrate:latest`. | `knexfile.js` |
| **Single migration runner** | S3 distributed lock ensures exactly one EC2 runs migrations per deploy. | `after_install.sh` |
| **Zero-downtime schema changes** | Blue instances keep serving old schema while Green migrates. | Additive-only migrations |
| **Performance monitoring** | RDS Performance Insights enabled (7-day free retention). Slow query log on. | `database/main.tf` |

### Infrastructure as Code (IaC) Best Practices

| Practice | Implementation |
|---|---|
| **State locking** | S3 native locking (Terraform 1.10). No DynamoDB needed. |
| **Separate Terraform from app deploys** | `terraform.yml` is independent of `cd-*.yml`. Different risk profiles. |
| **Plan before apply** | Every PR shows `terraform plan` output. Reviewers see infra changes. |
| **Environment-specific configs** | `terraform/environments/dev|qa|prod` — no shared state between envs. |

---

## 9. Common Questions

**Q: Why don't we run migrations in CI (GitHub Actions) directly?**

A: CI doesn't have access to the production database, and it shouldn't. The database is in a private subnet accessible only from EC2 instances in the same VPC. GitHub Actions runs on GitHub's cloud infrastructure — it's outside our VPC. The migration runs inside CodeDeploy's deployment process on the EC2 instance, which IS in the VPC.

---

**Q: What happens if a migration fails in production?**

A:
1. The `after_install.sh` script exits with a non-zero code.
2. CodeDeploy sees the AfterInstall hook failed.
3. CodeDeploy automatically keeps 100% of traffic on the **Blue fleet** (old version).
4. Green instances are terminated.
5. The migration that failed is **not marked as run** in `knex_migrations` (it was a `--rm` container, nothing persisted).
6. Developers fix the migration code, push again, and a new deployment starts.
7. RDS still has a point-in-time backup you can restore to if data was corrupted.

---

**Q: Why rebuild the Docker image for production instead of promoting the QA image?**

A: The project's comments in `cd-prod.yml` explain this. The `main` branch represents exact production code. Building from `main` is simpler. In a more mature setup, you'd promote (retag) the exact QA image — but that requires tracking which QA image corresponds to the `main` merge, which adds workflow complexity.

---

**Q: Why does the frontend get rebuilt per environment?**

A: React/Vite bakes `VITE_API_BASE_URL` **at compile time** into the JavaScript bundle. The ALB URL is different for dev, qa, and prod. You need a separate build per environment. The source code is identical (same git SHA), only `VITE_API_BASE_URL` changes. See `deploy-frontend.yml` for the explanation.

---

**Q: What is OIDC and why don't we use AWS access keys?**

A: OIDC (OpenID Connect) lets GitHub Actions get **temporary AWS credentials** by proving "I am GitHub Actions running on repo X, branch Y." AWS trusts GitHub's identity token (like a JWT) and issues short-lived credentials. The alternative — static access keys — are dangerous because they don't expire and can be stolen if leaked in logs. With OIDC, there are no long-lived secrets to steal.

---

**Q: Why is `index.html` uploaded with `no-cache` but JS/CSS with `immutable`?**

A: The JS and CSS filenames are **content-hashed** by Vite (e.g., `main.a3bc89d.js`). If the content changes, the filename changes. So it's safe to cache forever — you'll always get the right file. `index.html`, however, always has the same URL (`/index.html`) but changes on every deployment (it references the new hashed JS/CSS files). If it was cached, users would load the old `index.html` and reference JS files that no longer exist on S3, causing a broken app.

---

**Q: What exactly happens if two deployments hit production at the same time?**

A: The `concurrency` block in `cd-prod.yml` handles this:
```yaml
concurrency:
  group: deploy-prod
  cancel-in-progress: false   # QUEUE the second one, never cancel
```
The second deployment waits in a queue until the first one fully completes (including CodeDeploy's health checks). This is different from dev where `cancel-in-progress: true` kills the old run immediately.

---

## 10. Glossary

| Term | Definition |
|------|-----------|
| **CI (Continuous Integration)** | Every code push is automatically tested. Catches bugs before they reach humans. |
| **CD (Continuous Deployment)** | Tested code is automatically deployed to an environment. |
| **Blue/Green Deployment** | Running two identical fleets (Blue=current, Green=new). Traffic switches atomically. Zero downtime. |
| **CodeDeploy** | AWS service that orchestrates the deployment to EC2 instances. Runs lifecycle hooks. |
| **EC2 ASG** | Auto Scaling Group — a managed pool of EC2 virtual machines that scales automatically. |
| **ALB** | Application Load Balancer — distributes incoming HTTP traffic across EC2 instances. |
| **ECR** | Elastic Container Registry — AWS's private Docker image storage (like private Docker Hub). |
| **OIDC** | OpenID Connect — a standard for identity federation. Lets GitHub prove who it is to AWS without static secrets. |
| **RDS** | Relational Database Service — AWS managed MySQL/Postgres/etc. No OS patching, automated backups. |
| **SSM Parameter Store** | AWS secret storage. SecureString values are encrypted with KMS. Accessible only via IAM. |
| **Knex** | JavaScript SQL query builder and migration runner. Used here only as a migration runner. |
| **Migration** | A versioned, idempotent script that modifies the database schema in a controlled way. |
| **Distributed Lock** | A mechanism to ensure only one process in a cluster runs a critical section (here: migrations). |
| **Terraform** | Infrastructure as Code tool. Defines AWS resources in `.tf` files. `apply` creates/updates them. |
| **CloudFront** | AWS CDN. Serves static files (HTML, JS, CSS) from edge locations close to users. |
| **OAC (Origin Access Control)** | CloudFront feature that gives only CloudFront permission to read from a private S3 bucket. |
| **SARIF** | Static Analysis Results Interchange Format. How CodeQL and Trivy report security findings to GitHub. |
| **Trivy** | Open-source container vulnerability scanner. Checks Docker images for known CVEs. |
| **CVE** | Common Vulnerability and Exposure — a known security vulnerability with an ID number. |
| **IMDSv2** | Instance Metadata Service v2 — requires a token to access EC2 metadata. Prevents SSRF attacks. |
| **Concurrency group** | GitHub Actions feature to prevent multiple pipeline runs targeting the same environment simultaneously. |
| **Idempotent** | An operation that produces the same result whether you run it once or 10 times. `knex migrate:latest` is idempotent. |
| **Expand-Contract pattern** | Safe DB schema migration strategy: add new structure, migrate data, remove old structure across 3 separate deployments. |

---

*Document created by: Senior DevOps Engineer*
*For: Enterprise CI/CD Platform (cicd-enterprice)*
*Last updated: 2026-08-22*
