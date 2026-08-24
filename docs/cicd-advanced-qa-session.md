# Advanced CI/CD Pipeline — Demo Q&A Session

> **Format:** Presenter asks the question → pause → reveal the answer  
> **Difficulty:** ⭐ Intermediate · ⭐⭐ Hard · ⭐⭐⭐ Expert  
> **Focus:** GitHub Actions internals, grounded in THIS codebase  
> **Total Questions:** 40

---

## Category 1 — Reusable Workflows & `workflow_call`
*The backbone of how this pipeline avoids code duplication*

---

### Q1 ⭐
**Look at `cd-dev.yml`, `cd-qa.yml`, and `cd-prod.yml`. All three call `frontend-ci.yml` and `backend-ci.yml`. If you find a bug in the ESLint step, how many files do you need to change and why?**

**Answer:**
Only **one file** — `reusable/frontend-ci.yml` or `reusable/backend-ci.yml`. This is the entire point of `workflow_call` (reusable workflows). The three CD workflows are **callers** — they contain no CI logic themselves, only a `uses:` pointer. Change the reusable workflow once → all callers inherit the fix immediately on the next run. Without this pattern, you'd have to update 4 files (pr.yml + cd-dev + cd-qa + cd-prod) and risk them drifting out of sync over time.

---

### Q2 ⭐⭐
**In `build-push-backend.yml`, there is this block:**
```yaml
outputs:
  image-uri:
    description: "Full ECR image URI including tag"
    value: ${{ jobs.build-push.outputs.image-uri }}
  image-tag:
    description: "Image tag (git-<sha>)"
    value: ${{ jobs.build-push.outputs.image-tag }}
```
**Then in `cd-dev.yml`:**
```yaml
image-uri: ${{ needs.build-backend.outputs.image-uri }}
```
**Explain the full chain of how a value produced inside `build-push-backend.yml` reaches `deploy-backend.yml`. Name every layer it passes through.**

**Answer:**
There are 4 layers:

1. **Step level** — Inside `build-push-backend.yml`, the step `generate image metadata` does:
   `echo "image-uri=${IMAGE_URI}" >> "$GITHUB_OUTPUT"` — this writes to the step's output.

2. **Job level** — The job `build-push` declares:
   `outputs: image-uri: ${{ steps.meta.outputs.image-uri }}` — promotes step output to job output.

3. **Workflow level** — The `workflow_call` block in `build-push-backend.yml` declares:
   `value: ${{ jobs.build-push.outputs.image-uri }}` — promotes job output to workflow output.

4. **Caller level** — In `cd-dev.yml`, the `deploy-backend` job references:
   `image-uri: ${{ needs.build-backend.outputs.image-uri }}` — consumes the workflow output via `needs`.

Miss any layer and the value is `""`. This is one of the most common bugs in multi-workflow pipelines.

---

### Q3 ⭐⭐
**`frontend-ci.yml` is called by `pr.yml` with no inputs at all:**
```yaml
frontend-ci:
  uses: ./.github/workflows/reusable/frontend-ci.yml
```
**But `frontend-ci.yml` declares two optional inputs: `node-version` and `working-directory`. What values does the job actually use, and where are those default values defined?**

**Answer:**
It uses the **default values declared in the reusable workflow itself:**
- `node-version: "24"` (default defined on the `inputs.node-version` field)
- `working-directory: "services/react/client-react"` (default defined on the `inputs.working-directory` field)

GitHub Actions applies the `default:` from the reusable workflow when the caller doesn't pass a value. This is intentional design — the reusable workflow is self-documenting. A caller that passes no inputs is choosing to accept the workflow's own sensible defaults.

---

### Q4 ⭐⭐⭐
**There is a `permissions` block at the top level of `build-push-backend.yml`:**
```yaml
permissions:
  contents: read
```
**But then inside the `build-push` job there is ANOTHER `permissions` block:**
```yaml
permissions:
  contents: read
  id-token: write
```
**Why are there two permission blocks? What happens if you REMOVE the job-level block and only keep the top-level one? Will the workflow still work?**

**Answer:**
**No, removing the job-level block would break OIDC authentication.**

Here's why:
- The **top-level `permissions`** in a reusable workflow sets the maximum scope the workflow is *allowed* to request. It acts as a ceiling.
- The **job-level `permissions`** is what the GITHUB_TOKEN is **actually granted** for that specific job.
- `id-token: write` is required for the OIDC token exchange with AWS (`configure-aws-credentials@v4`). Without it, the step fails with a 403.
- The top-level block omits `id-token: write` deliberately — it's restricted to only the job that needs it (principle of least privilege). If you put `id-token: write` at the top level, EVERY job in the workflow gets that permission, which is unnecessary and violates security best practices.

---

### Q5 ⭐⭐
**In `cd-prod.yml`, the `deploy-backend` job has this `needs` array:**
```yaml
needs: [build-backend, frontend-ci]
```
**`frontend-ci` produces no output and does not build the Docker image. Why is it listed in `needs` here? What would happen if you removed it?**

**Answer:**
`frontend-ci` is listed as a dependency **purely as a logical gate**, not for data passing. If you removed it, the following scenario becomes possible:

- `build-backend` finishes (fast)
- `frontend-ci` fails (test suite catches a bug)
- But `deploy-backend` **already started** (because its only declared dependency `build-backend` passed)
- You now have a failing frontend CI and a backend deploying to production simultaneously

By including `frontend-ci` in `needs`, the job enforces: **both CI gates must pass before the approval gate is even offered to reviewers**. This is documented in the comment: `# Both CI gates AND the image build must pass`. The approval dialog would be misleading if it appeared while CI was still failing.

---

## Category 2 — Concurrency & Race Conditions

---

### Q6 ⭐⭐
**`cd-dev.yml` has:**
```yaml
concurrency:
  group: deploy-dev
  cancel-in-progress: true
```
**`cd-prod.yml` has:**
```yaml
concurrency:
  group: deploy-prod
  cancel-in-progress: false
```
**A developer pushes 3 commits to `develop` within 30 seconds. Walk through exactly what GitHub Actions does with those 3 pipeline runs.**

**Answer:**
1. **Push 1:** Run #1 starts. Acquires the `deploy-dev` concurrency group lock.
2. **Push 2:** Run #2 tries to start. It sees Run #1 holds the lock. Since `cancel-in-progress: true`, **Run #1 is immediately cancelled**. Run #2 now acquires the lock and starts.
3. **Push 3:** Run #3 tries to start. It sees Run #2 holds the lock. **Run #2 is immediately cancelled**. Run #3 acquires the lock and runs to completion.

**Net result:** Only the latest commit (push 3) ever deploys. This is the correct behaviour for dev — you want fast feedback on the latest code, not wasted runner minutes on stale commits. This would be dangerous in production where Run #2 might have been mid-CodeDeploy when cancelled.

---

### Q7 ⭐⭐⭐
**`pr.yml` uses a dynamic concurrency group:**
```yaml
concurrency:
  group: pr-${{ github.event.pull_request.number }}
  cancel-in-progress: true
```
**While `cd-dev.yml` uses a static group: `group: deploy-dev`.**

**Explain: if PR #42 is open against `develop` and someone pushes a commit to that PR while `cd-dev.yml` is also running (because the base branch had its own push), could these two pipelines block each other?**

**Answer:**
**No, they cannot block each other.** They use completely different concurrency groups:
- PR #42 pipeline holds the lock on group `pr-42`
- The dev CD pipeline holds the lock on group `deploy-dev`

These are independent keys. GitHub treats them as separate queues. The two runs execute in parallel without awareness of each other.

**However**, there is a real-world problem this exposes: both runs are deploying to the **same dev environment**. There is no concurrency protection between the PR's Terraform plan (which is read-only) and the CD deployment (which modifies the environment). This is an acceptable trade-off for dev speed — in production, `cd-prod.yml` and `terraform.yml` each have their own concurrency group (`deploy-prod` and `terraform-apply-prod`) which also don't block each other. Enterprise setups sometimes add a shared lock, but it adds complexity.

---

### Q8 ⭐⭐
**In `terraform.yml`, all three apply jobs have:**
```yaml
concurrency:
  cancel-in-progress: false
```
**But the PR plan jobs do NOT have a concurrency block at all. What is the behaviour difference? Could two Terraform plans run simultaneously for the same environment?**

**Answer:**
**Yes, two plans can run simultaneously**, and that is intentional and safe. `terraform plan` is a read-only operation — it reads state from S3, queries AWS APIs, and outputs a diff. Running two plans simultaneously does not modify any infrastructure and does not corrupt Terraform state.

The `cancel-in-progress: false` on apply jobs is critical because `terraform apply` **modifies state**. If two applies ran simultaneously, one could write partial state while the other is reading, causing state corruption. The S3 state backend also has native locking (Terraform 1.10 `if-none-match: *`) which would cause one apply to fail if another holds the state lock — but the concurrency block prevents even attempting to start a second apply.

---

## Category 3 — OIDC, Secrets, and the `permissions` Model

---

### Q9 ⭐⭐
**Every workflow that touches AWS uses this pattern:**
```yaml
- uses: aws-actions/configure-aws-credentials@v4
  with:
    role-to-assume: ${{ secrets.aws-role-arn }}
    aws-region: us-east-1
    role-session-name: github-actions-build-${{ github.run_id }}
```
**Three questions: (1) Why `secrets.aws-role-arn` and not `vars.AWS_ROLE_ARN`? (2) What does `role-session-name` do and why is it set to include `github.run_id`? (3) What is the exact sequence of HTTP calls that happen when this step runs?**

**Answer:**

**(1)** The Role ARN is stored as a **secret** (not a variable) because it embeds the AWS Account ID (e.g., `arn:aws:iam::123456789012:role/...`). Exposing the account ID is a minor but real security concern — it can help attackers enumerate your account. Variables (`vars.`) are visible in plain text in the GitHub UI; secrets are masked.

**(2)** `role-session-name` is the **name of the temporary session** created when the role is assumed. It appears in AWS CloudTrail logs under `userIdentity.sessionContext.sessionIssuer.userName`. Setting it to include `github.run_id` makes audit logs human-readable: you can look at a CloudTrail event and immediately know which specific GitHub Actions run made that AWS API call.

**(3)** The sequence:
1. The job runner calls the GitHub OIDC token endpoint (`https://token.actions.githubusercontent.com`) — this is enabled by the `id-token: write` permission.
2. GitHub returns a signed JWT containing claims about the workflow (`repo`, `ref`, `workflow`, `job_workflow_ref`, etc.).
3. The action calls `aws sts assume-role-with-web-identity` passing the JWT and the role ARN.
4. AWS IAM evaluates the role's trust policy to verify the JWT claims match (correct repo, correct branch, etc.).
5. AWS returns temporary credentials (Access Key ID + Secret + Session Token) valid for 1 hour.
6. The action injects these as environment variables (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`) for subsequent steps.

---

### Q10 ⭐⭐⭐
**The `dependabot.yml` comment says:**
```
Dependabot PRs run with read-only GITHUB_TOKEN — they do NOT trigger
workflows that have write permissions or AWS access.
```
**Why can't Dependabot PRs access `secrets.AWS_ROLE_ARN`? This is not just policy — there is a hard technical reason. Explain it.**

**Answer:**
GitHub **intentionally does not expose secrets to workflows triggered by Dependabot pull_request events** (from forks or Dependabot). This is a security boundary, not just a policy choice.

The technical reason: Dependabot creates PRs as if they came from a fork. GitHub's trust model says: "A fork PR could be submitted by anyone; if we gave fork PRs access to repository secrets, any GitHub user could extract your AWS credentials by submitting a malicious PR." So GitHub restricts fork-triggered `pull_request` events to only receive the `GITHUB_TOKEN` with read-only permissions.

The OIDC trust policy compounds this — the IAM role's trust policy typically restricts to `"token.actions.githubusercontent.com:sub": "repo:Org/Repo:ref:refs/heads/develop"`, which means `pull_request` events from branches like `dependabot/npm_and_yarn/...` would fail the `sub` claim check even if they somehow obtained a token.

The practical implication: Dependabot PRs run CI (lint, test) using the code itself, which doesn't need AWS access. They cannot trigger deployments.

---

### Q11 ⭐⭐
**In `pr.yml`:**
```yaml
permissions:
  contents: read
```
**But the CodeQL job overrides this:**
```yaml
codeql:
  permissions:
    contents: read
    security-events: write
```
**What happens to the other jobs in `pr.yml` (frontend-ci, backend-ci, terraform-plan-dev) when the CodeQL job declares `security-events: write`? Do they inherit it?**

**Answer:**
**No, they do not inherit it.** Job-level `permissions` are **scoped to that job only**. Each job in a workflow gets its own `GITHUB_TOKEN` with its own set of permissions. Granting `security-events: write` to the `codeql` job has zero effect on the `frontend-ci` or `backend-ci` jobs — they still only have `contents: read`.

This is deliberate: `security-events: write` is needed to upload SARIF results to the GitHub Security tab. Giving it to every job would mean a compromised step in `backend-ci` could theoretically also write security alerts (noise, confusion). Least privilege: only the job that actually uploads SARIF gets the permission.

---

### Q12 ⭐⭐⭐
**`security.yml` runs on a schedule:**
```yaml
on:
  schedule:
    - cron: "0 7 * * 1"
```
**The Trivy image scan job needs `id-token: write` to pull from ECR. However, there are NO secrets passed in. How does the job authenticate to AWS?**

**Answer:**
The `security.yml` is a **top-level workflow** (not a reusable `workflow_call`). When it runs in the context of the repository (not a fork PR), it has full access to **repository secrets and variables** via `${{ secrets.AWS_ROLE_ARN }}` and `${{ vars.AWS_ACCOUNT_ID }}` directly.

Notice the Trivy step uses:
```yaml
image-ref: ${{ vars.AWS_ACCOUNT_ID }}.dkr.ecr.us-east-1.amazonaws.com/anu-app-api-node:prod-latest
```

This is a `vars.` (not `secrets.`) — account IDs are not secret. The AWS authentication itself goes through the same OIDC path via `aws-actions/configure-aws-credentials@v4` using `secrets.AWS_ROLE_ARN`. The scheduled workflow has full access because it runs in the repository context (not a fork), and `workflow_dispatch` + `schedule` events always have secret access.

---

## Category 4 — Environment Protection Rules & Approval Gates

---

### Q13 ⭐⭐
**In `cd-prod.yml`, the approval gate works because `deploy-backend` declares:**
```yaml
environment: production
```
**But `build-backend` does NOT declare an environment:**
```yaml
build-backend:
  uses: ./.github/workflows/reusable/build-push-backend.yml
  with:
    environment: prod   # <-- this is an INPUT, not a GitHub Environment
```
**What is the difference between `environment: production` (the YAML key) and `with: environment: prod` (the input)?**

**Answer:**
They are completely different things that unfortunately share the word "environment":

- **`environment: production`** (job-level YAML key) — This hooks the job into a **GitHub Environment** (configured in Settings → Environments). It triggers protection rules (required reviewers, wait timer), injects environment-scoped variables and secrets, and creates a deployment record in GitHub's Deployments UI. This is what causes the approval gate.

- **`with: environment: prod`** (input to reusable workflow) — This is just a **string parameter** passed between workflows. The reusable workflow uses it to construct names like the ECR tag `prod-latest` or the S3 path. It has no connection to GitHub Environments whatsoever.

The confusion arises because the reusable workflow then passes this same string to inner jobs which DO use it as a GitHub Environment name — but that happens inside `deploy-backend.yml` where the job declares `environment: ${{ inputs.environment }}`.

---

### Q14 ⭐⭐⭐
**An approver in the production GitHub Environment clicks "Approve and deploy" at 14:00. A second push to `main` arrives at 14:01 (before the deployment finishes). What happens to the second push given:**
```yaml
concurrency:
  group: deploy-prod
  cancel-in-progress: false
```

**Answer:**
The second push triggers a new `cd-prod.yml` run. This run progresses through CI and `build-backend` immediately (those jobs do not use the `deploy-prod` concurrency group — only the final deploy jobs would). But when the second run reaches `deploy-backend` (which has `environment: production` and thus enters the `deploy-prod` concurrency group), GitHub queues it behind the first run.

The second run waits at the approval gate **even if the first run's approval was already given**. The approval is per-run, not reusable. A reviewer must approve the second run separately. This is intentional — the second run is a different commit SHA with potentially different code and a new Trivy scan result. Automatically inheriting an approval from a previous run would undermine the audit trail.

---

### Q15 ⭐⭐
**If the production approval is granted but then `ValidateService` fails (the `/ping` endpoint returns 500), does the approval need to be re-granted for the next deployment attempt?**

**Answer:**
**Yes.** The deployment failure does not "reset" the approval — but the next git push to `main` creates an **entirely new workflow run** which requires its own approval. Each run has its own deployment record, its own SHA, and its own approval gate.

However, the actual **CodeDeploy rollback** is automatic and immediate — it doesn't wait for GitHub approval. CodeDeploy keeps the Blue fleet serving traffic without any human intervention. The next GitHub Actions deployment needs approval because it's a fresh code push, not because of the rollback.

---

## Category 5 — Artifact Lifecycle, Caching & Docker

---

### Q16 ⭐⭐
**In `build-push-backend.yml`, the Docker build step uses:**
```yaml
cache-from: type=gha
cache-to: type=gha,mode=max
```
**And the image is built with `push: false` and `load: true` initially. Then later pushed manually:**
```yaml
- run: docker push "${{ steps.meta.outputs.image-uri }}"
```
**Why is it built with `push: false` first instead of directly pushing? What would be lost if you combined the build and push into a single step with `push: true`?**

**Answer:**
The build is separated from the push deliberately, **to allow Trivy to scan the image before it reaches ECR**. The flow is:

1. Build locally (`push: false, load: true`) — image exists only on the runner
2. Trivy scans the local image (`image-ref: ${{ steps.meta.outputs.image-uri }}`)
3. If Trivy exits with code 1 (CRITICAL CVE found), the workflow fails here
4. If Trivy passes, the image is pushed to ECR

If you used `push: true` in a single step, the image would be pushed to ECR **before Trivy scans it**. You'd then need a separate step to delete the image from ECR if Trivy found a critical CVE — which is harder, not always reliable, and leaves a window where a vulnerable image is in ECR. The current design ensures a critically vulnerable image **never touches ECR**.

---

### Q17 ⭐⭐
**The Docker image is tagged with TWO tags:**
```
123.dkr.ecr.../anu-app-api-node:git-abc1234    (primary)
123.dkr.ecr.../anu-app-api-node:dev-latest      (secondary)
```
**The comments say `latest is never the only tag — latest alone is unsafe`. Explain the specific failure scenario that SHA tags solve but `latest` alone cannot.**

**Answer:**
Scenario without SHA tags:

1. Deploy v1 → image tagged `latest` → running in production
2. Bug found → need to rollback
3. To rollback with `latest` only: you must **rebuild the previous version** and push it as `latest`
4. Rebuilding from an old commit re-runs the full CI pipeline, takes 10+ minutes, and introduces risk (build environment may differ, dependencies may have updated)
5. What if the previous build also had a CRITICAL Trivy CVE that would now block the rollback?

With SHA tags:
1. Deploy `git-abc1234` → running in production
2. Bug found → rollback = re-deploy `git-def9876` (the previous known-good SHA)
3. No rebuild. No CI. Just `aws deploy create-deployment` with the old image URI.
4. Rollback takes ~2 minutes, not 15.

The `dev-latest` / `prod-latest` tags are kept as **human-readable shortcuts** for debugging ("what's running in prod right now?") but they're never used for deployments.

---

### Q18 ⭐⭐⭐
**`frontend-ci.yml` uploads a build artifact:**
```yaml
- uses: actions/upload-artifact@v4
  with:
    name: frontend-dist-${{ github.sha }}
    path: services/react/client-react/dist/
    retention-days: 7
    if-no-files-found: error
```
**But `deploy-frontend.yml` does NOT download this artifact. It runs `npm run build` again from scratch. Why? Identify the specific technical reason the CI artifact can't be used for deployment.**

**Answer:**
Because Vite bakes environment-specific values into the JavaScript bundle **at compile time**. The CI build in `frontend-ci.yml` uses:
```yaml
VITE_API_BASE_URL: ""
```
(empty — because CI just needs to verify the build compiles without errors, it doesn't need a real API URL)

But `deploy-frontend.yml` runs with:
```yaml
VITE_API_BASE_URL: "http://${{ inputs.alb-dns-name }}"
```

The ALB DNS name is different for each environment:
- dev: `anu-app-dev-alb.us-east-1.elb.amazonaws.com`
- qa: `anu-app-qa-alb.us-east-1.elb.amazonaws.com`
- prod: `anu-app-prod-alb.us-east-1.elb.amazonaws.com`

Because `VITE_API_BASE_URL` is compiled into the JS bundle (it becomes a literal string inside the minified JS), a bundle built with the wrong URL would call the wrong backend in every browser. You cannot patch a compiled Vite bundle after the fact — you must rebuild with the correct env var.

---

## Category 6 — `GITHUB_OUTPUT`, `GITHUB_ENV`, `GITHUB_STEP_SUMMARY`

---

### Q19 ⭐⭐
**In `build-push-backend.yml`:**
```yaml
echo "image-uri=${IMAGE_URI}" >> "$GITHUB_OUTPUT"
```
**In `deploy-backend.yml`:**
```yaml
echo "BUNDLE_NAME=${BUNDLE_NAME}" >> "$GITHUB_ENV"
```
**What is the difference between writing to `GITHUB_OUTPUT` and `GITHUB_ENV`? When would you choose one over the other?**

**Answer:**

| | `GITHUB_OUTPUT` | `GITHUB_ENV` |
|---|---|---|
| **Scope** | Visible to OTHER jobs via `steps.<id>.outputs.<name>` | Visible to subsequent STEPS in the SAME job |
| **Lifetime** | Available after the job ends (other jobs can read it) | Only exists within the current job |
| **Syntax to read** | `${{ steps.meta.outputs.image-uri }}` | `$BUNDLE_NAME` (as a plain shell variable) |
| **Cross-job** | Yes — the core use case | No — gone when the job ends |

**Use `GITHUB_OUTPUT`** when a downstream job (or a caller workflow) needs the value.
**Use `GITHUB_ENV`** when a later step in the same job needs the value as an environment variable (e.g., `${BUNDLE_NAME}` is used in 3 subsequent steps of the same job).

In `deploy-backend.yml`, `BUNDLE_NAME` is set via `GITHUB_ENV` because it's used by the "Upload to S3" and "Create CodeDeploy deployment" steps in the **same job** — no cross-job sharing needed.

---

### Q20 ⭐⭐
**In `terraform-plan.yml`:**
```yaml
echo "### Terraform Plan — ${{ inputs.environment }}" >> "$GITHUB_STEP_SUMMARY"
echo '```' >> "$GITHUB_STEP_SUMMARY"
cat tfplan.txt >> "$GITHUB_STEP_SUMMARY"
echo '```' >> "$GITHUB_STEP_SUMMARY"
```
**What is `GITHUB_STEP_SUMMARY` and where does this output appear? Why is this particularly valuable in a production approval workflow?**

**Answer:**
`GITHUB_STEP_SUMMARY` is a file whose contents are rendered as **Markdown on the GitHub Actions run summary page** (the page you see when you click on a workflow run in the GitHub UI). It supports full Markdown including headers, code blocks, and tables.

In the production approval context this is extremely valuable because:
- The `build-backend` job runs before the approval gate
- The plan output is written to `$GITHUB_STEP_SUMMARY` in `terraform.yml` similarly
- When a reviewer receives the "Waiting for approval" notification, they click through to the run summary and can see the full `terraform plan` output and Trivy scan results **inline in the GitHub UI** without having to download artifacts or open AWS console
- They can make an informed approval decision with all context in one place

Without this, reviewers would have to download the `tfplan.txt` artifact separately.

---

### Q21 ⭐⭐⭐
**`deploy-backend.yml` uses `id: create-deployment` on the CodeDeploy step:**
```yaml
- name: Create CodeDeploy deployment
  id: create-deployment
  run: |
    DEPLOYMENT_ID=$(aws deploy create-deployment ...)
    echo "deployment-id=${DEPLOYMENT_ID}" >> "$GITHUB_OUTPUT"
```
**Then later:**
```yaml
- name: Wait for deployment to complete
  run: |
    aws deploy wait deployment-successful \
      --deployment-id "${{ steps.create-deployment.outputs.deployment-id }}"
```
**And then:**
```yaml
- name: Report deployment status
  if: always()
```
**Why does the Report step use `if: always()`? What specific scenario does this guard against?**

**Answer:**
The "Wait for deployment" step will **fail** if the CodeDeploy deployment fails (the `aws deploy wait` command exits non-zero when the deployment doesn't reach `Succeeded` status). When any step fails, subsequent steps are skipped by default.

Without `if: always()`, if the wait step fails:
- The deployment has failed or rolled back
- But the "Report deployment status" step is skipped
- The operator sees a generic failure in the CI log with no detail about what CodeDeploy did (Succeeded / Failed / Stopped / Rolled Back)
- They have to go to the AWS Console to find out

With `if: always()`, the report step runs **even when the wait step failed**, prints the exact CodeDeploy deployment status, and logs either "✅ Deployment SUCCEEDED" or "❌ Deployment FAILED or ROLLED BACK: ${STATUS}". This is essential for fast incident response — the operator sees the status directly in GitHub Actions without leaving the browser tab.

---

## Category 7 — Dependabot & Scheduled Security Scans

---

### Q22 ⭐⭐
**`dependabot.yml` groups backend npm dependencies into two groups:**
```yaml
groups:
  production-deps:
    dependency-type: "production"
  dev-deps:
    dependency-type: "development"
```
**Why are production and dev dependencies grouped separately? What is the practical benefit in the PR review process?**

**Answer:**
Production dependencies (`dependencies` in `package.json`) run in the deployed container. A vulnerability in them could compromise live infrastructure. Dev dependencies (`devDependencies`) run only in CI — they never reach the Docker image sent to ECR.

Separating them into different Dependabot PRs means:
- A senior engineer reviews the `production-deps` PR carefully (potential attack surface)
- A dev dependency update (e.g., a new version of Vitest, ESLint) can be merged with less scrutiny
- If both were bundled into one PR and it broke CI, you wouldn't know if it was a dev tool or a production library
- When `npm audit` is run with `--production` flag (as in `backend-ci.yml`), it only checks production deps — this grouping aligns with that boundary

---

### Q23 ⭐⭐
**`security.yml` runs Trivy twice — once as an image scan and once as a filesystem scan:**
```yaml
trivy-image:   # scans anu-app-api-node:prod-latest
trivy-fs:      # scans the entire repository filesystem
```
**What different types of vulnerabilities would each scan catch that the other would NOT?**

**Answer:**

**`trivy-image` catches:**
- OS package CVEs (Ubuntu base image, apt packages like `openssl`, `zlib`)
- Node.js runtime CVEs baked into the container layers
- npm dependencies as installed (final state in the image)

**`trivy-fs` catches:**
- Hardcoded secrets and credentials in source files (Trivy's `--secret` detection)
- Infrastructure misconfigurations in Terraform files (`.tf` files)
- npm vulnerabilities in `package-lock.json` (before the Docker build, including dev deps)
- Files that are in the repo but excluded from the Docker image via `.dockerignore` — these might still contain secrets

The key insight: `trivy-image` catches what's actually **deployed and running**. `trivy-fs` catches what's in the **codebase itself**, including things that never reach the container but could leak information (API keys accidentally committed, Terraform configs with overly permissive IAM policies, etc.).

---

### Q24 ⭐⭐
**`security.yml` has this for npm audit:**
```yaml
- run: npm audit --audit-level=critical || true
- run: npm audit --json > npm-audit-report.json || true
```
**Note the `|| true`. Compare this to `backend-ci.yml` which has:**
```yaml
- run: npm audit --audit-level=high --production
```
**with NO `|| true`. What is the different intent, and what trade-off is being made in `security.yml`?**

**Answer:**
- **`backend-ci.yml`** (blocks the pipeline): `--audit-level=high` with no `|| true` means HIGH or CRITICAL vulnerabilities cause the step to exit non-zero → CI fails → no deployment happens. This is the **hard gate**.

- **`security.yml`** (never blocks, always reports): `|| true` means even if `npm audit` finds CRITICAL vulnerabilities, the step exits 0. The security.yml workflow always completes and always uploads the report. The intent is **observation and tracking**, not blocking.

The trade-off: scheduled security scans run against the current state of the npm registry — a new CVE might be published for a package that passed `backend-ci.yml` yesterday. If security.yml used `exit 1` on failure, a newly-published CVE would cause a scheduled workflow failure at 07:00 Monday morning with no one watching, and Slack/email alerts would fire with no deployable fix ready. Instead, the report is uploaded to GitHub Security tab as a SARIF file, and Dependabot will open a PR to update the vulnerable package during normal working hours.

---

## Category 8 — Hard Scenario Questions (Traps & Edge Cases)

---

### Q25 ⭐⭐⭐
**A new developer adds this to `cd-dev.yml`:**
```yaml
jobs:
  build-backend:
    needs: [backend-ci, frontend-ci]  # changed from: needs: [backend-ci]
```
**They want to make sure frontend CI also passes before building the Docker image. Sounds reasonable. What unintended side effect does this create?**

**Answer:**
It creates a **critical ordering problem** for the production workflow.

In `cd-prod.yml`, `deploy-backend` already has:
```yaml
needs: [build-backend, frontend-ci]
```
This was carefully designed so `build-backend` and `frontend-ci` run in parallel — both start immediately after CI gates pass, saving time.

If `build-backend` now depends on `frontend-ci`, the execution graph becomes **sequential instead of parallel**:
```
Before change:  frontend-ci ──────────────────────▶ (both feed into deploy-backend)
                backend-ci ──▶ build-backend ──────▶
                (parallel, ~10 min total)

After change:   backend-ci ──▶ build-backend       
                             (waits for frontend-ci too)
                frontend-ci ──▶ build-backend ──▶ ...
                (sequential, ~15-18 min total)
```

More critically, in the production flow `build-backend` was designed to run concurrently with `frontend-ci` so reviewers can see the Trivy scan results while CI is still running. Now they have to wait for both to complete before even seeing the build output.

The change is semantically redundant (the approval gate already requires both) and makes the pipeline slower.

---

### Q26 ⭐⭐⭐
**The `after_install.sh` script acquires the S3 migration lock using:**
```bash
if aws s3api put-object \
  --if-none-match "*" \
  --body <(echo "${LOCK_BODY}") ...
```
**A developer suggests: "Let's simplify this — just run `knex migrate:latest` on all instances, since it's idempotent anyway. The `knex_migrations` table will prevent double-execution." Is this safe in production? Explain the exact failure scenario.**

**Answer:**
**No, this is NOT safe**, despite `knex migrate:latest` being idempotent in normal conditions.

The failure scenario is a **race condition at the SQL level**:

1. Instance A and Instance B both call `knex migrate:latest` simultaneously
2. Both query `SELECT * FROM knex_migrations WHERE name = '20240101...'` — both find the migration has not run yet
3. Both proceed to execute the migration SQL
4. The migration is `CREATE TABLE IF NOT EXISTS request (...)` — in MySQL, `IF NOT EXISTS` makes this safe at the DDL level
5. **But**: what if the migration also inserts seed data? Or does an `ALTER TABLE`? Two concurrent `ALTER TABLE ADD COLUMN email` statements on MySQL would cause one to succeed and one to fail with "Duplicate column name", leaving the migration in a half-applied state in `knex_migrations` (one instance records success, one records failure)

More critically: what if you later add a migration that does `INSERT INTO config (key, value) VALUES ('feature_flag', 'off')`? Two simultaneous inserts would create two rows, violating a UNIQUE constraint and causing one instance's migration to fail. That instance's `knex_migrations` table would not record the migration as complete — on the next deployment it would try again, inserting a third duplicate row.

The S3 lock **serialises** migration execution regardless of what SQL the migration contains, making it safe for any migration pattern.

---

### Q27 ⭐⭐⭐
**`pr.yml` triggers on:**
```yaml
on:
  pull_request:
    branches: [develop, qa, main]
```
**A developer opens a PR from `feature/login` to `develop`. The PR modifies only files in `services/react/client-react/`. The `terraform-plan-dev` job runs and tries to authenticate to AWS. Should it? Is there a way to make the pipeline smarter here?**

**Answer:**
The pipeline is correct to run the Terraform plan, but it's **potentially wasteful** — the React change cannot affect Terraform. The Terraform plan will show "No changes" and waste ~2 minutes of runner time.

To make it smarter, you'd add a **path filter** to the `terraform-plan-*` jobs in `pr.yml`:
```yaml
terraform-plan-dev:
  if: |
    contains(github.event.pull_request.changed_files, 'terraform/') 
    # Note: this expression doesn't work directly; you'd need dorny/paths-filter
```

In practice, this requires the `dorny/paths-filter` action or similar:
```yaml
- uses: dorny/paths-filter@v3
  id: changes
  with:
    filters: |
      terraform:
        - 'terraform/**'

terraform-plan-dev:
  needs: changes
  if: needs.changes.outputs.terraform == 'true'
```

Note: `terraform.yml` already has this intelligence (`paths: ["terraform/**"]`), but `pr.yml` does not for the Terraform plan jobs. This is a known trade-off in the current implementation — simplicity vs efficiency.

---

### Q28 ⭐⭐⭐
**The `terraform_wrapper: false` flag appears in every Terraform setup step:**
```yaml
- uses: hashicorp/setup-terraform@v3
  with:
    terraform_version: "1.10.5"
    terraform_wrapper: false   # Disable wrapper for clean exit codes
```
**What does the Terraform wrapper do? Why is it disabled here? What specific problem does it cause when enabled?**

**Answer:**
The `terraform_wrapper` (when `true`, the default) wraps the `terraform` binary with a script that captures Terraform's stdout/stderr and makes them available as step outputs (`steps.terraform.outputs.stdout`, `steps.terraform.outputs.stderr`).

**Why it's disabled:**

1. **Exit code masking**: The wrapper intercepts the exit code. Some versions of the wrapper incorrectly return exit 0 even when `terraform plan` detects drift or `terraform validate` fails, causing downstream steps to proceed incorrectly.

2. **`terraform show`**: When you pipe Terraform output for processing (as in `terraform show -no-color tfplan.binary > tfplan.txt`), the wrapper adds extra formatting and metadata that corrupts the plain-text output.

3. **Script compatibility**: The `after_install.sh` and CI steps parse Terraform output with shell tools. Wrapper-injected metadata breaks those parsers.

4. **Performance**: The wrapper adds a subprocess overhead for every Terraform command. In CI where you might run `fmt`, `init`, `validate`, `plan` — that's 4 wrapper invocations.

With `terraform_wrapper: false`, Terraform runs as a plain binary with standard exit codes (0=success, 1=error, 2=changes detected for plan), which is what the pipeline checks directly.

---

### Q29 ⭐⭐
**In `build-push-backend.yml`, the Trivy scan step has:**
```yaml
severity: "CRITICAL"
exit-code: "1"
ignore-unfixed: true
```
**Note it only blocks on CRITICAL, not HIGH. But `backend-ci.yml` uses:**
```yaml
npm audit --audit-level=high --production
```
**which blocks on HIGH and above. Why the inconsistency? Is this a mistake or intentional design?**

**Answer:**
**Intentional design**, reflecting different risk tolerances for different vulnerability sources:

**npm audit (blocks HIGH+):**
- npm vulnerabilities are in your **application code** — your Express routes, your database driver, your auth library
- You have direct control: Dependabot opens a PR, you merge it, CI re-runs
- HIGH npm CVEs are frequently exploitable in web applications (e.g., ReDoS, prototype pollution, path traversal)
- Fix time: hours to days

**Trivy image (blocks CRITICAL only):**
- OS-level CVEs are in the Ubuntu base image you're using
- You often cannot immediately fix them — the upstream maintainer must release a patched version
- Many HIGH OS CVEs require local access to exploit (not applicable to a container with no shell exposed)
- `ignore-unfixed: true` means Trivy only complains about CVEs where a patched version exists — if Alpine/Ubuntu hasn't released a fix yet, blocking the pipeline achieves nothing
- Fix time: days to weeks (waiting for upstream)

Blocking the entire production pipeline on HIGH OS CVEs with no available fix would make the system undeployable whenever a new CVE is published on a Friday, with no ability to ship fixes until the OS vendor releases a patch.

---

### Q30 ⭐⭐⭐
**Consider this sequence of events:**
1. Developer A has an approved PR open against `main`, waiting for final review
2. Developer B force-pushes to `main` directly (bypassing the PR)
3. The `cd-prod.yml` workflow triggers on the force-push
4. It reaches the approval gate

**Does Developer B's force-push deployment require approval from a reviewer? Could this bypass the security model?**

**Answer:**
**Yes, it still requires approval**, because the approval gate is enforced by the **GitHub Environment protection rule** on the `production` environment, not by the branch protection rule.

The Environment protection rule fires whenever a job declares `environment: production` — regardless of how the commit landed on `main` (PR merge, force push, API push, etc.). GitHub sends notifications to required reviewers and pauses execution until they approve.

However, **the force-push itself is a separate security gap**: if branch protection rules on `main` are not configured, Developer B can push unreviewed code directly. The CD pipeline's approval gate only protects the deployment, not the code review. 

Best practice: the `main` branch should have branch protection enabled with:
- `Require a pull request before merging`
- `Require status checks to pass` (the pr.yml CI jobs)
- `Restrict who can push to matching branches` (no one, or only CI bots)
- `Do not allow force pushes`

The GitHub Environment approval gate is the LAST line of defense, not the only one.

---

### Q31 ⭐⭐⭐
**What happens to the `frontend-dist-${{ github.sha }}` artifact uploaded by `frontend-ci.yml` when a PR is closed without merging?**

**Answer:**
The artifact is retained for **7 days** (as configured by `retention-days: 7`) and then **automatically deleted by GitHub**. It is not associated with the PR itself — GitHub artifacts are attached to the **workflow run**, not the PR. When the PR is closed, the workflow runs associated with it remain in history but their artifacts follow the retention policy.

This has a practical implication: if you want to investigate why a PR's build failed, you have a 7-day window to download the coverage report or build artifact. After 7 days, those artifacts are gone and cannot be recovered. The `retention-days: 14` for coverage reports in `backend-ci.yml` gives a slightly longer window for security/compliance reasons (test coverage evidence).

---

### Q32 ⭐⭐
**`cd-prod.yml` has `cancel-in-progress: false`, meaning production deployments queue. But what about the `frontend-ci` and `backend-ci` jobs within `cd-prod.yml`? Do THOSE jobs also queue?**

**Answer:**
**No.** The concurrency group `deploy-prod` is defined at the **workflow level** in `cd-prod.yml`, which means the entire workflow run is queued as one unit. GitHub does not queue individual jobs — if the workflow run is waiting in the queue, none of its jobs execute (including CI).

This means:
- Run #1 of `cd-prod.yml` is executing (all 4 phases)
- Run #2 of `cd-prod.yml` is queued at the workflow level — its CI jobs (`frontend-ci`, `backend-ci`) do NOT run while waiting
- When Run #1 completes, Run #2 starts from the beginning including CI

**Implication**: In production, a second push to `main` while a deployment is running will wait for the entire current deployment to complete (including CodeDeploy health checks, which can take 5-10 minutes) before it even starts CI. This is why `cancel-in-progress: false` is deliberate — you never kill a production deployment mid-flight.

---

### Q33 ⭐⭐⭐
**The `validate_service.sh` script (referenced in `appspec.yml`) does a `/ping` health check. If this health check succeeds but the application is silently corrupted (e.g., the DB migration ran but migrated to the wrong schema version), what does this CI/CD pipeline offer as a safety net?**

**Answer:**
The pipeline offers **three safety nets** at different layers, none of which require `ValidateService` to fail:

1. **Database-level idempotency**: `knex migrate:latest` with the `knex_migrations` tracking table means schema versions are recorded. If a migration ran incorrectly, you can query `SELECT * FROM knex_migrations` to see what ran and what batch it was in. The state is inspectable.

2. **RDS Automated Backups**: The database is backed up daily (7-day retention in prod). A point-in-time restore can recover the database to any second within the retention window. If the corrupted migration was detected within 7 days, you can restore to the pre-migration state.

3. **CodeDeploy Rollback (application layer)**: If the application starts throwing errors at the application level (not just `/ping`), an operator can manually trigger a CodeDeploy rollback which re-deploys the previous Blue fleet's image (the old SHA tag). The Blue instances were not terminated until after the Green fleet was validated — CodeDeploy has a configurable termination delay.

**What the pipeline does NOT offer**: automated detection of silent data corruption. If migrations run successfully but the migration SQL had a logic bug, this requires application-level monitoring (error rates, data integrity checks) which is outside the CI/CD scope.

---

### Q34 ⭐⭐
**The `role-session-name` in `deploy-backend.yml` is:**
```yaml
role-session-name: github-actions-be-deploy-${{ github.run_id }}
```
**While in `build-push-backend.yml` it is:**
```yaml
role-session-name: github-actions-build-${{ github.run_id }}
```
**Both workflows could be called in the same overall `cd-prod.yml` run. If both used `${{ github.run_id }}`, would the session names conflict? What is `github.run_id` vs `github.run_attempt` vs `github.run_number`?**

**Answer:**
**No conflict**, because the names include the workflow's own prefix (`be-deploy-` vs `build-`). But understanding the context variables:

| Variable | What it is | Example |
|---|---|---|
| `github.run_id` | Unique ID for this workflow run (globally unique per repo) | `12345678` |
| `github.run_number` | Sequential counter, increments per workflow | `42` |
| `github.run_attempt` | Attempt number for the current run (1 for first, 2 if re-run) | `1` |

`run_id` is used in session names because it is globally unique. If `build-backend` and `deploy-backend` ran simultaneously (which they don't in this pipeline due to `needs`, but theoretically), their session names would be `github-actions-build-12345678` and `github-actions-be-deploy-12345678` — the prefix differentiates them.

`run_attempt` matters when a developer clicks "Re-run failed jobs" in the GitHub UI — the `run_id` stays the same but `run_attempt` increments to `2`. If an operator re-runs a failed deployment, the AWS session name becomes `github-actions-be-deploy-12345678` again (same run_id), which is fine — AWS IAM allows re-use of session names.

---

### Q35 ⭐⭐⭐
**The `dependabot.yml` does NOT configure Dependabot for Docker images (the `docker` ecosystem). The Dockerfile for the backend almost certainly has a `FROM` statement with a base image tag. What risk does this create and how should it be addressed?**

**Answer:**
**Risk:** The base Docker image (e.g., `FROM node:24-alpine` or `FROM node:24-slim`) will never receive automated update PRs. If a critical CVE is published in the Alpine Linux or Debian base layer, the Dockerfile will continue to reference the old tag indefinitely. New builds would pull the same vulnerable base image (unless `docker pull` retrieves a newer digest, but pinned tags like `node:24` can shift).

**How to address it:**

Option 1 — Add Dependabot Docker support:
```yaml
- package-ecosystem: "docker"
  directory: "/services/node/api-node"
  schedule:
    interval: "weekly"
    day: "monday"
  labels:
    - "dependencies"
    - "docker"
```
Dependabot would open PRs like "Bump node from 24.0.0 to 24.1.0 in Dockerfile".

Option 2 — Use digest pinning + Dependabot:
Pin the base image to a specific SHA digest (`FROM node:24-alpine@sha256:abc123...`). Dependabot then tracks digest changes weekly. This is more secure because image tags are mutable (`:24` today may point to a different image tomorrow), but digests are immutable.

Option 3 — Rely on the weekly Trivy `trivy-image` scan: The scheduled security scan in `security.yml` would catch OS-level CVEs in the base image even without Dependabot. However, it only reports — it doesn't automatically update the base image.

The current setup uses Option 3 as the only mitigation — a gap worth noting.

---

### Q36 ⭐⭐
**Inside `cd-dev.yml`, `deploy-frontend` and `deploy-backend` run at the same time (they don't depend on each other):**
```yaml
deploy-frontend:
  needs: [frontend-ci]     # independent of build-backend

deploy-backend:
  needs: [build-backend]   # independent of deploy-frontend
```
**In `cd-prod.yml`, this is REVERSED — `deploy-frontend` depends on `deploy-backend`:**
```yaml
deploy-frontend:
  needs: [deploy-backend]  # runs AFTER backend
```
**Why the difference? What specific production breakage does this ordering prevent?**

**Answer:**
In **dev**, parallel deployment is acceptable because:
- Dev is a development sandbox, not production traffic
- A brief period where the new frontend calls an old backend (or vice versa) is tolerable — developers will just refresh
- Speed of iteration matters more than consistency

In **production**, ordering is critical because:

**Scenario without ordering (both deploy simultaneously):**
1. Frontend v2 deploys to CloudFront (user gets new JS immediately)
2. Backend v1 is still running (CodeDeploy Blue/Green takes 5-10 minutes)
3. User's browser loads new frontend v2, calls `/api/v2/users` — a new endpoint added in v2
4. Backend v1 doesn't know about `/api/v2/users` — returns 404
5. User sees an error on the production website for up to 10 minutes

**With backend-first ordering:**
1. Backend v2 deploys, `/api/v2/users` is live
2. Frontend v2 deploys — users now get the new UI that calls `/api/v2/users`
3. No window where the new frontend calls a non-existent endpoint

The frontend must also be **backwards compatible** with the old backend (in case a rollback is needed), which is another reason this ordering principle matters.

---

### Q37 ⭐⭐⭐
**A developer runs `terraform destroy` manually in the AWS Console against the production RDS instance (not through the pipeline). Terraform state in S3 now reflects the destroyed resource. The next `git push` to `main` triggers `terraform.yml` which tries to apply. What happens?**

**Answer:**
This is a **state divergence scenario** and the outcome depends on what's in the Terraform config:

1. The S3 state file reflects the RDS is destroyed (Terraform is told about the `destroy` if it was done via `terraform destroy`, but if it was done directly in the AWS Console without Terraform, the state still thinks the resource exists — this is the real danger).

**If destroyed through Terraform (`terraform destroy`):**
- State correctly shows resource absent
- `terraform apply` recreates the RDS instance from scratch (new instance, new random password, new SSM parameter)
- BUT the application is configured with the OLD SSM parameter path — the new random password matches the new parameter, so the app will connect once it redeploys
- Downside: all production data is gone (unless there's an RDS automated snapshot to restore from)

**If destroyed directly in AWS Console (without Terraform):**
- State still thinks the RDS exists
- `terraform plan` would show "0 changes" because Terraform's state says it's there
- The actual app would fail to connect (the resource is gone but Terraform doesn't know)
- `terraform refresh` would be needed to reconcile state, then `terraform plan` would show "1 to add"

**Protection in this project:**
`deletion_protection = true` in production Terraform means even `terraform destroy` would fail with "Error: DB Instance FinalSnapshotRequired" unless someone first sets `deletion_protection = false` and re-applies. This is a deliberate guard against accidental destruction.

---

### Q38 ⭐⭐
**There is no `workflow_dispatch` trigger in `cd-dev.yml`, `cd-qa.yml`, or `cd-prod.yml`. Only `terraform.yml` has it:**
```yaml
on:
  workflow_dispatch:
    inputs:
      environment: ...
      action: ...
```
**Why does Terraform have manual dispatch but the application CD workflows do not?**

**Answer:**
Application CD workflows are **event-driven**: a deployment should only happen because someone pushed code. Adding `workflow_dispatch` to CD workflows would allow a developer to manually trigger a deployment of the current tip of `develop` at any time — which could:
- Deploy a half-finished feature that was pushed 3 days ago
- Bypass the intent of "new push = new deploy"
- Create confusion about which deployment corresponds to which git commit

Terraform, however, has legitimate reasons for manual dispatch:
- **Emergency infrastructure fix**: A security group rule needs to change immediately without waiting for a code push
- **First-time setup**: Running `apply` before any branch push exists
- **Selective environment apply**: The `workflow_dispatch` input lets you target `dev` or `prod` specifically, rather than waiting for the branch trigger
- **Rollback infrastructure without rolling back code**: Re-applying old terraform config without touching the application

The `action: plan | apply` input is particularly useful — an operator can run `plan` to preview changes before committing to `apply`, even outside the PR review process.

---

### Q39 ⭐⭐⭐
**`cd-dev.yml` passes the `aws-role-arn` secret to reusable workflows like this:**
```yaml
secrets:
  aws-role-arn: ${{ secrets.AWS_ROLE_ARN }}
```
**Why can't the reusable workflow access `secrets.AWS_ROLE_ARN` directly? What would happen if the reusable workflow tried to use `${{ secrets.AWS_ROLE_ARN }}` without it being explicitly passed?**

**Answer:**
Reusable workflows (`workflow_call`) run in an **isolated secret context**. They cannot directly access the caller's repository secrets. This is a GitHub Actions security boundary: if reusable workflows could freely access any caller's secrets, a malicious reusable workflow published in a public repo could steal your AWS credentials just by being called.

The explicit `secrets:` passing mechanism means:
1. The caller **explicitly consents** to sharing specific secrets
2. The reusable workflow **declares** which secrets it expects (in its `on.workflow_call.secrets:` block)
3. GitHub validates that both sides agree before the secret is shared

If the reusable workflow tried to use `${{ secrets.AWS_ROLE_ARN }}` directly (without being passed), the expression would evaluate to an **empty string `""`** — not an error, not a warning. This is the most dangerous failure mode because:
- `configure-aws-credentials` would receive an empty `role-to-assume`
- It would fail with a cryptic error like "role ARN is required"
- Not "secret not found" or "permission denied" — just "empty string passed"
- This can be very confusing to debug

The declaration in the reusable workflow (`on.workflow_call.secrets: aws-role-arn: required: true`) causes GitHub to validate that the caller passed it, failing fast with a clear error instead of passing an empty value.

---

### Q40 ⭐⭐⭐
**Final Boss Question: A new team member suggests consolidating the whole pipeline into a single monolithic workflow file instead of multiple reusable workflows. They argue: "It's simpler — one file, one place to look." List every specific technical limitation or operational problem this would introduce, based on what you see in this codebase.**

**Answer:**
At least 7 distinct problems:

1. **No reuse across callers**: CI logic would be duplicated across `pr.yml`, `cd-dev.yml`, `cd-qa.yml`, `cd-prod.yml`. A bug fix in ESLint config requires updating 4 files instead of 1. They will drift. This is the DRY principle violation.

2. **Permission scope explosion**: A monolithic workflow would need the union of all permissions: `contents: read`, `id-token: write`, `security-events: write`. Every job gets these permissions even if it only needs `contents: read`. A compromised step in `frontend-ci` would have `id-token: write` — enough to assume the AWS IAM role. Currently, only specific jobs have elevated permissions.

3. **Concurrency conflicts**: `pr.yml` uses `group: pr-${{ github.event.pull_request.number }}`. `cd-dev.yml` uses `group: deploy-dev`. These can't coexist correctly in one file — the concurrency group would either block PR CI when a deployment is running, or fail to queue deployments properly.

4. **Secrets access on fork PRs**: `pr.yml` deliberately does not pass `aws-role-arn` to its Terraform jobs for fork PRs (security boundary). A monolithic file would either always include AWS credentials (insecure) or always exclude them (breaking the Terraform plan feature for non-fork PRs).

5. **`workflow_call` output chain breaks**: The `image-uri` output flows from `build-push-backend.yml` through the `workflow_call` output chain to `deploy-backend.yml`. In a monolith, this becomes a `job.needs` output reference — workable, but the 4-layer chain (`step → job → workflow → caller`) becomes unnavigable in a 400-line YAML file.

6. **Independent Terraform triggering**: `terraform.yml` has `paths: ["terraform/**"]` — it only runs when Terraform files change. A monolith can't conditionally skip its entire Terraform section without complex `if:` conditions on every single job, which is error-prone and unreadable.

7. **Scheduled vs event-driven triggers**: `security.yml` runs on a cron schedule, completely independent of code pushes. You cannot mix `schedule:` and `push:` triggers meaningfully in one file — the entire monolith would run on both the push trigger AND the schedule, doubling unnecessary work and making the event model confusing.

---

## Scoring Guide for Q&A Session

| Score | Interpretation |
|-------|----------------|
| 0–10 correct | Needs foundational review of GitHub Actions docs |
| 11–20 correct | Good conceptual understanding, gaps in edge cases |
| 21–30 correct | Solid practitioner-level knowledge |
| 31–37 correct | Senior DevOps engineer level |
| 38–40 correct | You wrote this pipeline or you've been doing this for years |

---

*Q&A Session Guide — `cicd-enterprice` Demo*
*Prepared: 2026-08-23*
*Questions grounded in actual codebase — no hypotheticals*
