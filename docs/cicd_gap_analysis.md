# CI/CD Gap Analysis — Current vs. Senior Architect Best Practice

> **Scope**: GitHub Actions pipeline in `cicd-enterprice`  
> **Evaluated**: All 12 workflow files across PR, dev, QA, and prod pipelines  
> **Rating**: 🟢 Strong · 🟡 Gap · 🔴 Critical Gap

---

## Executive Summary

Your pipeline is **well above average** for a team-built CI/CD system. It correctly implements:
OIDC keyless auth, immutable SHA-tagged images, Blue/Green deployment, reusable workflows, concurrency
safety, Trivy scanning, CodeQL, and manual approval gates. This is production-grade work.

However, a Senior Architect would identify **9 concrete gaps** that separate this from a truly
enterprise-grade, observable, and resilient pipeline.

---

## What Your Pipeline Does Right ✅

| Capability | Your Implementation |
|---|---|
| Keyless AWS Auth | OIDC via `aws-actions/configure-aws-credentials@v4` ✅ |
| Immutable artifacts | SHA-tagged ECR images (`git-<sha>`) ✅ |
| Reusable workflows | `_*.yml` shared across all environments ✅ |
| Concurrency control | Dev cancels, QA/prod queues — per-env groups ✅ |
| Least-privilege permissions | `contents: read` at workflow level, `id-token: write` scoped to jobs ✅ |
| Blue/Green deployment | CodeDeploy + ALB target group swap ✅ |
| Manual approval gate | `environment: production` with required reviewers ✅ |
| Container security | Trivy blocks CRITICAL CVEs before ECR push ✅ |
| Static analysis | CodeQL on every PR + weekly deep scan ✅ |
| IaC safety | `terraform fmt -check`, `validate`, plan-before-apply ✅ |
| No hardcoded secrets | All via `secrets.*` and SSM ✅ |
| Path filtering | Terraform workflow only fires on `terraform/**` changes ✅ |

---

## Gap Analysis 🟡🔴

---

### 1. 🔴 No Artifact Promotion — Every Environment Rebuilds from Source

**What you do:**  
`cd-dev.yml`, `cd-qa.yml`, and `cd-prod.yml` each call `_build-push-backend.yml`, which
**rebuilds the Docker image from source** for every environment.

**What a senior architect does:**  
Build **once** in dev/CI. **Promote** the same immutable image through environments by retagging
in ECR. The artifact that was tested in QA is the exact bit-for-bit artifact deployed to production.

```
Current:   dev-source → build → ECR:dev-tag
           qa-source  → build → ECR:qa-tag     ← different build from different commit state
           prod-source → build → ECR:prod-tag  ← "same code" but fresh build — not guaranteed

Best:      PR/dev source → build once → ECR:git-sha
           QA gate passes → retag git-sha as qa-latest  (no rebuild)
           Prod approval  → retag git-sha as prod-latest (no rebuild)
```

**Your own comment in `cd-prod.yml` (line 19–25) acknowledges this exact gap:**
> *"In a more mature setup, you would promote the QA-validated image by retagging in ECR"*

**Risk:** A subtle env-variable, dependency, or build-tool difference between the QA build and
the prod build can cause prod to behave differently despite passing QA.

**Fix:** Add a `promote-image` reusable workflow that runs `docker manifest inspect` + ECR
`put-image` to retag `git-<sha>` → `prod-latest` without a rebuild.

---

### 2. 🔴 No Integration / E2E Tests in the Pipeline

**What you do:**  
Unit tests only (`Vitest`). Tests run with mocked DB. No real service is exercised.

**What a senior architect does:**
- **Integration tests** against a live (ephemeral) database in CI using Docker Compose or a
  GitHub Actions service container (`services:` block with `mysql:8.0`)
- **Smoke/health tests** after every deployment (`curl /ping`, `curl /health/deep`)  
  *(Your `ValidateService` in CodeDeploy's `appspec.yml` is a good start — but it only checks
  the `/ping` route, and the result is not reported back to GitHub Actions summary)*
- **E2E tests** (Playwright/Cypress) against the deployed dev/QA URL after deploy

**Current test pyramid:**
```
       [  E2E  ]  ← Missing entirely
      [ Integ  ]  ← Missing entirely  
     [ Unit    ]  ← ✅ Present (Vitest, mocked)
```

**Risk:** A bug in DB query logic, API contract mismatch, or environment config error will not
be caught until it reaches production.

---

### 3. 🟡 No Coverage Enforcement / Quality Gate

**What you do:**  
Coverage reports are uploaded as artifacts (`backend-coverage-${{ github.run_id }}`).
The pipeline **never fails** if coverage drops to 0%.

**What a senior architect does:**  
Enforce a minimum coverage threshold that blocks merges:
```yaml
- name: Run Vitest with coverage
  run: npm run test:coverage -- --coverage.thresholds.lines=80
```
Or use Codecov/Coveralls to post coverage diffs as PR comments and fail the check on regression.

**Risk:** Coverage can silently erode over time. Tests become decorative.

---

### 4. 🔴 No Observability / Deployment Telemetry

**What you do:**  
Deployment success/failure is logged to GitHub Actions console. That's it.

**What a senior architect does:**  
Every deployment event emits a structured telemetry record to your observability stack:
- **Deployment markers in APM** (Datadog deploy tracking, New Relic change tracking, or Grafana
  annotations) — so you can correlate a latency spike with a specific deploy
- **Slack/Teams notifications** on success _and_ failure with: commit SHA, deployer name, diff link,
  CodeDeploy deployment ID
- **GitHub Deployment API** (`gh api /repos/.../deployments`) — creates an official deployment
  record in GitHub with environment URL, status, and SHA. Enables the GitHub Environments dashboard.
- **DORA metrics** tracking (deploy frequency, lead time, MTTR) via a pipeline observer job

```yaml
# Example: Post Slack notification after every deploy
- name: Notify Slack
  if: always()
  uses: slackapi/slack-github-action@v1
  with:
    payload: |
      {
        "text": "${{ job.status == 'success' && '✅' || '❌' }} Deploy ${{ inputs.deploy-env }}: ${{ github.sha }} by ${{ github.actor }}"
      }
  env:
    SLACK_WEBHOOK_URL: ${{ secrets.SLACK_WEBHOOK_URL }}
```

**Risk:** A failed deployment in prod is silent unless someone is watching the GitHub Actions UI.
Mean Time To Detect (MTTD) is hours instead of minutes.

---

### 5. 🟡 Single AWS Region — No Multi-Region or DR Strategy in the Pipeline

**What you do:**  
All workflows hardcode `aws-region: us-east-1`. No DR workflow exists.

**What a senior architect does:**  
- Parametrize the region (`inputs.aws-region` already exists — but only `us-east-1` is ever passed)
- For prod, a parallel deploy job replicates the image to `us-west-2` ECR after the primary deploy
- Terraform workspaces or separate `environments/prod-dr/` with auto-apply on main

**Risk:** A single `us-east-1` AZ or regional outage takes down your entire production system
with no automated failover path.

---

### 6. 🟡 Security Gaps: SAST only for JS, No Secret Scanning, HIGH CVEs Allowed

**What you do:**  
- CodeQL: `javascript-typescript` only
- Trivy: blocks CRITICAL, allows HIGH in the deploy path (`severity: "CRITICAL"`)
- `npm audit --audit-level=critical || true` in `security.yml` (line 141) — audit doesn't block
- No secret scanning (e.g., `gitleaks`, `trufflehog`)

**What a senior architect does:**

| Gap | Fix |
|---|---|
| CodeQL only covers JS/TS | Add `python`, `go`, or `java` if other services are added |
| HIGH CVEs pass through | Degrade HIGH to a warning + open a JIRA/GitHub Issue automatically |
| No secret scanning | Add `gitleaks` or GitHub's `secret-scanning` as a mandatory PR check |
| No SBOM (Software Bill of Materials) | Add `syft` to generate SBOM and attach to each ECR image |
| `npm audit --audit-level=critical \|\| true` | The `\|\| true` masks real failures — use `|| echo "::warning::..."` |

```yaml
# Generate and attach SBOM to ECR image
- name: Generate SBOM
  uses: anchore/sbom-action@v0
  with:
    image: ${{ steps.meta.outputs.image-uri }}
    artifact-name: sbom-${{ github.sha }}.spdx.json
```

---

### 7. 🟡 Terraform: No Plan Saved as PR Comment, No Drift Detection

**What you do:**  
- `terraform plan` runs in PR via `_terraform-plan.yml` — output goes to GitHub Actions console
- No scheduled drift detection

**What a senior architect does:**
1. **PR plan comment**: Use `terraform-plan-to-pr-comment` (e.g., `dflook/terraform-plan@v1`)
   to post the human-readable plan diff directly as a PR comment, so reviewers can see infra
   changes without leaving GitHub
2. **Plan output to Job Summary**: `terraform show -no-color tfplan.binary >> $GITHUB_STEP_SUMMARY`
   *(You do this for prod — but not for dev/qa apply jobs or PR plans)*
3. **Scheduled drift detection**: A nightly `workflow_dispatch` or cron that runs
   `terraform plan -detailed-exitcode` and alerts if exitcode=2 (drift detected)

```yaml
# Drift detection cron
on:
  schedule:
    - cron: "0 2 * * *"   # 2 AM UTC nightly
```

---

### 8. 🟡 No Cache Optimization Between CI Jobs

**What you do:**  
- `actions/setup-node@v4` with `cache: "npm"` — good start
- But `lint-format`, `test`, and `audit` are **three separate jobs** that each run `npm ci` 
  independently, downloading dependencies three times

**What a senior architect does:**  
Use a `setup` job that runs `npm ci` once and uploads `node_modules` as an artifact,
then all parallel jobs restore it. Or use GitHub's `actions/cache` with a hash key:

```yaml
- name: Cache node_modules
  uses: actions/cache@v4
  with:
    path: ~/.npm
    key: ${{ runner.os }}-node-${{ hashFiles('**/package-lock.json') }}
    restore-keys: ${{ runner.os }}-node-
```

More importantly, your **Docker layer cache** via `cache-from: type=gha` is correct — but
the cache is **not shared between environments** (dev build cache is separate from prod build cache
for the same SHA). Use a common cache key based on the Dockerfile hash.

---

### 9. 🟡 No Rollback Workflow / Emergency Break-Glass

**What you do:**  
Rollback is described in comments: *"Manual via: `aws deploy stop-deployment`"*.
There is no GitHub Actions workflow to trigger a rollback.

**What a senior architect does:**  
A `workflow_dispatch` rollback workflow that:
1. Takes `environment` and `image-tag` (or `git-sha`) as inputs
2. Calls `_deploy-backend.yml` with the previous image URI
3. Requires the same approval gate as forward deployments
4. Posts a rollback annotation to the observability platform

```yaml
# .github/workflows/rollback.yml
on:
  workflow_dispatch:
    inputs:
      environment:
        type: choice
        options: [dev, qa, prod]
      image-tag:
        description: "ECR tag to roll back to (e.g., git-abc1234)"
        required: true
```

This is especially critical because your current design has **no `latest` rollback** — a correct
choice for safety — but it means there's no UI-driven way to roll back without CLI access.

---

## Gap Summary Table

| # | Gap | Severity | Effort to Fix |
|---|---|---|---|
| 1 | No artifact promotion (rebuild per env) | 🔴 Critical | Medium |
| 2 | No integration / E2E tests | 🔴 Critical | High |
| 3 | No coverage enforcement / quality gate | 🟡 Moderate | Low |
| 4 | No observability / deployment telemetry | 🔴 Critical | Medium |
| 5 | Single region, no DR pipeline | 🟡 Moderate | High |
| 6 | Security: HIGH CVEs allowed, no SBOM, no secret scan | 🟡 Moderate | Low-Medium |
| 7 | Terraform: no PR plan comment, no drift detection | 🟡 Moderate | Low |
| 8 | No cache sharing between CI jobs | 🟡 Low | Low |
| 9 | No rollback workflow (break-glass) | 🔴 Critical | Low |

---

## Prioritized Action Plan

### Phase 1 — Quick Wins (< 1 day each)
- [ ] Add `rollback.yml` workflow_dispatch (#9)
- [ ] Post `terraform plan` to PR comments (#7)
- [ ] Add nightly drift detection cron (#7)
- [ ] Enforce coverage thresholds in Vitest config (#3)
- [ ] Fix `|| true` masking in `security.yml` npm audit (#6)
- [ ] Add `gitleaks` secret scanning to PR workflow (#6)

### Phase 2 — Significant Improvements (1–3 days each)
- [ ] Add Slack/Teams notification job to deploy workflows (#4)
- [ ] Update GitHub Deployment API on every deploy (#4)
- [ ] Add SBOM generation with `syft` to build workflow (#6)
- [ ] Implement image promotion workflow (retag instead of rebuild for prod) (#1)

### Phase 3 — Architectural Changes (sprint-level)
- [ ] Add integration test job with MySQL service container (#2)
- [ ] Add Playwright smoke tests running against deployed dev/QA URL (#2)
- [ ] Parametrize region and add prod → DR region replication (#5)

---

## Architecture Diagram: Target State

```
PR opened
  ├── Frontend CI (lint → test[cov≥80%] → build)
  ├── Backend CI (lint → test[cov≥80%] → audit → integration[mysql svc])
  ├── Terraform Plan → PR comment (all envs)
  ├── CodeQL
  └── Gitleaks secret scan

Push to develop
  ├── CI gate (reuse PR jobs)
  ├── Build ONCE → ECR:git-<sha> + SBOM                     [NEW: build once]
  ├── Deploy dev
  ├── Playwright smoke → dev URL                             [NEW: E2E gate]
  └── Notify Slack ✅/❌ + GitHub Deployment API            [NEW: telemetry]

QA gate
  ├── Promote image: git-<sha> → qa-latest (no rebuild)     [NEW: promotion]
  ├── Deploy QA
  ├── Playwright E2E → QA URL                               [NEW: E2E gate]
  └── Notify + DORA metrics event                           [NEW: telemetry]

Push to main
  ├── CI gate (same)
  ├── [APPROVAL] Promote image: git-<sha> → prod-latest     [NEW: promotion]
  ├── Deploy prod (Blue/Green)
  ├── Smoke test → prod URL                                 [NEW: post-deploy]
  ├── Replicate image to us-west-2 ECR                     [NEW: DR]
  └── Notify + Datadog deploy marker + DORA event          [NEW: telemetry]

Nightly
  ├── Terraform drift detection (all envs)                  [NEW]
  ├── Trivy full image scan (prod-latest)                   ✅ exists
  └── npm audit + SBOM diff                                 [NEW]

Rollback (manual trigger)
  └── workflow_dispatch: env + image-tag → deploy           [NEW]
```
