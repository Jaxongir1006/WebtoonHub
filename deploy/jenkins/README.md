# Local Jenkins CI/CD for WebtoonHub (Render + Vercel)

This setup runs a containerized Jenkins controller on your local machine (Docker Desktop on Windows/macOS or Docker Engine on Linux) and executes the root [Jenkinsfile](../../Jenkinsfile):

1. **CI Checks (parallel):**
   - **Reader Frontend** (`frontend/`): `npm ci`, 121 unit/regression tests, TypeScript + Vite production build
   - **Admin Studio** (`admin/`): `npm ci`, 5 regression suites, Vite production build
   - **Backend (Contracts & SQLite)** (`backend/`): Pydantic↔Studio contract check (`export-staff-contracts.py --check`), `unittest` suite on SQLite, Alembic `upgrade head` + `check`
2. **Backend Integration (PostgreSQL 18 + Redis 8):**
   - Spins up disposable `postgres:18-alpine` and `redis:8-alpine` containers on the shared `webtoonhub-jenkins-net` Docker bridge network
   - Verifies `alembic upgrade head`, `alembic check`, full `alembic downgrade base && alembic upgrade head`, and runs the entire backend test suite against real PostgreSQL + Redis
   - Always removes the ephemeral containers afterward
3. **CD to Live Cloud (Render + Vercel):**
   - Triggers Render API, Vercel Admin, and Vercel Reader **Deploy Hooks** stored as masked Jenkins Secret Text credentials
   - Runs post-deploy health checks against `/api/v1/health` and both live Vercel apps

*(Playwright E2E is intentionally omitted from the local Jenkins pipeline to keep local builds fast and lightweight; it remains in GitHub Actions.)*

---

## 1. Start Jenkins Locally

From the repository root (PowerShell or Bash):

```bash
docker compose -f deploy/jenkins/compose.yml up -d --build
```

Jenkins listens on **`http://127.0.0.1:8088`**.

Get the initial unlock password:

```bash
docker exec webtoonhub_jenkins cat /var/jenkins_home/secrets/initialAdminPassword
```

In the browser setup wizard:
1. Paste the initial password.
2. All required plugins from `plugins.txt` are already pre-installed — you can click **Select plugins to install → None → Install** (or keep suggested defaults if you want extras).
3. Create your local admin user and save the Jenkins URL (`http://127.0.0.1:8088/`).

---

## 2. Add Cloud Deploy Hook Credentials

Create the 3 deploy hooks in your cloud dashboards first:

1. **Render API (`webtoonhub-api`):**
   - Render Dashboard → `webtoonhub-api` → **Settings** → **Build & Deploy** → copy the **Deploy Hook** URL.
   - *(Recommended)* Set **Auto-Deploy** to **Off** so Render only deploys after Jenkins CI passes.
2. **Vercel Admin (`admin`):**
   - Vercel Dashboard → Admin project → **Settings** → **Git** → **Deploy Hooks** → Create Hook (`Name: jenkins-cd`, `Branch: main`) → copy the URL.
3. **Vercel Reader (`frontend`):**
   - Vercel Dashboard → Reader project → **Settings** → **Git** → **Deploy Hooks** → Create Hook (`Name: jenkins-cd`, `Branch: main`) → copy the URL.

*(Optional on Vercel: if you want only Jenkins to trigger production deploys instead of Vercel auto-deploying immediately on push, you can either disconnect Git auto-deploys or gate them with Vercel's Ignored Build Step.)*

Then add all 3 URLs in Jenkins (**Manage Jenkins → Credentials → System → Global credentials → Add Credentials**), choosing **Kind: Secret text** for each:

| Jenkins Credential ID | Secret Value |
|---|---|
| `RENDER_DEPLOY_HOOK_URL` | Render API Deploy Hook URL |
| `VERCEL_ADMIN_DEPLOY_HOOK_URL` | Vercel Admin Deploy Hook URL |
| `VERCEL_READER_DEPLOY_HOOK_URL` | Vercel Reader Deploy Hook URL |

Jenkins automatically masks all three URLs in build logs.

---

## 3. Create the Pipeline Job in Jenkins

1. Click **New Item** → name it `WebtoonHub-CI-CD` → select **Pipeline** → **OK**.
2. Under **Pipeline**:
   - **Definition:** `Pipeline script from SCM`
   - **SCM:** `Git`
   - **Repository URL:** your GitHub repository URL (add a GitHub Personal Access Token credential if the repo is private)
   - **Branch Specifier:** `*/main`
   - **Script Path:** `Jenkinsfile`
3. Click **Save**, then click **Build Now**.

### How Builds Trigger Automatically on Your Local PC
Because the `Jenkinsfile` includes `pollSCM('H/5 * * * *')`, Jenkins checks GitHub every 5 minutes after the first run and automatically starts a pipeline whenever new commits are pushed to `main` — no public IP or ngrok tunnel needed.

You can also run manually with **Build with Parameters**:
- `DEPLOY_MODE=skip` — run CI checks only without deploying to Render/Vercel
- `DEPLOY_MODE=auto` — run CI checks and deploy automatically on `main`
- `DEPLOY_MODE=force` — run CI checks and trigger cloud deploy hooks explicitly
- `RUN_POSTGRES_TESTS` — toggle PostgreSQL 18 + Redis 8 integration stage

---

## 4. Stopping or Cleaning Up

```bash
# Stop Jenkins (keeps jobs, credentials, and build history in jenkins_home volume)
docker compose -f deploy/jenkins/compose.yml down

# Full wipe including jenkins_home volume (destructive)
docker compose -f deploy/jenkins/compose.yml down -v
```
