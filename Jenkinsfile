pipeline {
    agent any

    options {
        disableConcurrentBuilds()
        timestamps()
        ansiColor('xterm')
        timeout(time: 25, unit: 'MINUTES')
        buildDiscarder(logRotator(numToKeepStr: '20'))
    }

    triggers {
        // Polls GitHub every 5 minutes so local Jenkins auto-builds on new pushes without a public webhook URL.
        pollSCM('H/5 * * * *')
    }

    parameters {
        choice(
            name: 'DEPLOY_MODE',
            choices: ['auto', 'force', 'skip'],
            description: 'auto: deploy to Render + Vercel on main branch; force: deploy regardless of branch; skip: CI checks only'
        )
        booleanParam(
            name: 'RUN_POSTGRES_TESTS',
            defaultValue: true,
            description: 'Run PostgreSQL 18 + Redis 8 migration (upgrade/downgrade/re-upgrade) and backend integration tests'
        )
        booleanParam(
            name: 'VERIFY_CLOUD_HEALTH',
            defaultValue: true,
            description: 'Wait for Render /api/v1/health and Vercel frontends to respond HTTP 200 after triggering cloud deploy hooks'
        )
    }

    environment {
        API_URL             = 'https://webtoonhub-api.onrender.com'
        READER_URL          = 'https://webtoon-hub-xmfh.vercel.app'
        ADMIN_URL           = 'https://webtoon-hub-nine.vercel.app'
        VITE_API_TIMEOUT_MS = '90000'
        PG_CONTAINER        = "wh-jenkins-pg-${env.BUILD_NUMBER}"
        REDIS_CONTAINER     = "wh-jenkins-redis-${env.BUILD_NUMBER}"
        DOCKER_NET          = "${env.JENKINS_DOCKER_NETWORK ?: 'webtoonhub-jenkins-net'}"
        VENV_DIR            = "${env.WORKSPACE}/backend/.venv-jenkins"
    }

    stages {
        stage('Toolchain & Revision') {
            steps {
                sh '''
                    set -eu
                    echo "Commit:  $(git rev-parse --short HEAD) ($(git rev-parse HEAD))"
                    echo "Branch:  ${BRANCH_NAME:-${GIT_BRANCH:-unknown}}"
                    echo "Node:    $(node --version) | npm $(npm --version)"
                    echo "Python:  $(python3.12 --version)"
                    echo "Docker:  $(docker --version)"
                '''
            }
        }

        stage('CI Checks') {
            parallel {
                stage('Reader Frontend') {
                    steps {
                        dir('frontend') {
                            withEnv([
                                "VITE_API_URL=${env.API_URL}/api/v1",
                                "VITE_ADMIN_URL=${env.ADMIN_URL}/",
                                "VITE_API_TIMEOUT_MS=${env.VITE_API_TIMEOUT_MS}"
                            ]) {
                                sh '''
                                    set -eu
                                    npm ci --no-audit --no-fund
                                    npm test
                                    npm run build
                                '''
                            }
                        }
                    }
                }

                stage('Admin Studio') {
                    steps {
                        dir('admin') {
                            withEnv([
                                "VITE_API_URL=${env.API_URL}/api/v1/staff",
                                "VITE_BASE_PATH=/",
                                "VITE_API_TIMEOUT_MS=${env.VITE_API_TIMEOUT_MS}"
                            ]) {
                                sh '''
                                    set -eu
                                    npm ci --no-audit --no-fund
                                    npm test
                                    npm run build
                                '''
                            }
                        }
                    }
                }

                stage('Backend (Contracts & SQLite)') {
                    steps {
                        dir('backend') {
                            sh '''
                                set -eu
                                rm -f ci-jenkins.db ci-jenkins.db-shm ci-jenkins.db-wal

                                if command -v uv >/dev/null 2>&1; then
                                    if [ ! -x "$VENV_DIR/bin/python" ]; then
                                        uv venv --python 3.12 "$VENV_DIR"
                                    fi
                                    uv pip install --python "$VENV_DIR/bin/python" -r requirements.txt aiosqlite httpx
                                else
                                    if [ ! -x "$VENV_DIR/bin/python" ]; then
                                        python3.12 -m venv "$VENV_DIR"
                                    fi
                                    "$VENV_DIR/bin/python" -m pip install --upgrade pip >/dev/null
                                    "$VENV_DIR/bin/python" -m pip install -r requirements.txt aiosqlite httpx
                                fi

                                APP_ENV=test "$VENV_DIR/bin/python" ../admin/scripts/export-staff-contracts.py --check

                                APP_ENV=test DATABASE_URL=sqlite+aiosqlite:///./ci-jenkins.db \
                                    "$VENV_DIR/bin/python" -m unittest discover -s tests

                                APP_ENV=test DATABASE_URL=sqlite+aiosqlite:///./ci-jenkins.db \
                                    "$VENV_DIR/bin/python" -m alembic -x db_url=sqlite+pysqlite:///./ci-jenkins.db upgrade head

                                APP_ENV=test DATABASE_URL=sqlite+aiosqlite:///./ci-jenkins.db \
                                    "$VENV_DIR/bin/python" -m alembic -x db_url=sqlite+pysqlite:///./ci-jenkins.db check
                            '''
                        }
                    }
                }
            }
        }

        stage('Backend (PostgreSQL 18 + Redis 8)') {
            when {
                expression { params.RUN_POSTGRES_TESTS }
            }
            steps {
                dir('backend') {
                    sh '''
                        set -eu
                        docker rm -f "$PG_CONTAINER" "$REDIS_CONTAINER" >/dev/null 2>&1 || true

                        # Prefer the shared Docker network when Jenkins runs inside Docker Compose;
                        # fall back to published loopback ports on a standalone Jenkins host.
                        if [ -f /.dockerenv ] && docker network inspect "$DOCKER_NET" >/dev/null 2>&1; then
                            docker run -d --rm \
                                --name "$PG_CONTAINER" \
                                --network "$DOCKER_NET" \
                                -e POSTGRES_USER=audit \
                                -e POSTGRES_PASSWORD=disposable-ci-only \
                                -e POSTGRES_DB=audit_test \
                                postgres:18-alpine >/dev/null

                            docker run -d --rm \
                                --name "$REDIS_CONTAINER" \
                                --network "$DOCKER_NET" \
                                redis:8-alpine >/dev/null

                            PG_HOST="$PG_CONTAINER"
                            PG_PORT=5432
                            REDIS_HOST="$REDIS_CONTAINER"
                            REDIS_PORT=6379
                        else
                            docker run -d --rm \
                                --name "$PG_CONTAINER" \
                                -p 127.0.0.1::5432 \
                                -e POSTGRES_USER=audit \
                                -e POSTGRES_PASSWORD=disposable-ci-only \
                                -e POSTGRES_DB=audit_test \
                                postgres:18-alpine >/dev/null

                            docker run -d --rm \
                                --name "$REDIS_CONTAINER" \
                                -p 127.0.0.1::6379 \
                                redis:8-alpine >/dev/null

                            PG_HOST=127.0.0.1
                            PG_PORT=$(docker port "$PG_CONTAINER" 5432/tcp | head -n1 | awk -F: '{print $NF}')
                            REDIS_HOST=127.0.0.1
                            REDIS_PORT=$(docker port "$REDIS_CONTAINER" 6379/tcp | head -n1 | awk -F: '{print $NF}')
                        fi

                        echo "Waiting for PostgreSQL 18 (${PG_HOST}:${PG_PORT})..."
                        attempt=0
                        until docker exec "$PG_CONTAINER" pg_isready -U audit -d audit_test >/dev/null 2>&1; do
                            attempt=$((attempt + 1))
                            [ "$attempt" -lt 30 ] || { echo "PostgreSQL failed to become ready" >&2; exit 1; }
                            sleep 2
                        done

                        echo "Waiting for Redis 8 (${REDIS_HOST}:${REDIS_PORT})..."
                        attempt=0
                        until docker exec "$REDIS_CONTAINER" redis-cli ping >/dev/null 2>&1; do
                            attempt=$((attempt + 1))
                            [ "$attempt" -lt 30 ] || { echo "Redis failed to become ready" >&2; exit 1; }
                            sleep 1
                        done

                        export APP_ENV=test
                        export DATABASE_URL="postgresql+asyncpg://audit:disposable-ci-only@${PG_HOST}:${PG_PORT}/audit_test"
                        export AUDIT_TEST_DATABASE_URL="$DATABASE_URL"
                        export AUDIT_TEST_REDIS_URL="redis://${REDIS_HOST}:${REDIS_PORT}/15"

                        "$VENV_DIR/bin/python" -m alembic upgrade head
                        "$VENV_DIR/bin/python" -m alembic check
                        "$VENV_DIR/bin/python" -m alembic downgrade base
                        "$VENV_DIR/bin/python" -m alembic upgrade head
                        "$VENV_DIR/bin/python" -m unittest discover -s tests
                    '''
                }
            }
            post {
                always {
                    sh 'docker rm -f "$PG_CONTAINER" "$REDIS_CONTAINER" >/dev/null 2>&1 || true'
                }
            }
        }

        stage('Deploy to Cloud (Render + Vercel)') {
            when {
                expression {
                    if (params.DEPLOY_MODE == 'skip') {
                        return false
                    }
                    if (params.DEPLOY_MODE == 'force') {
                        return true
                    }
                    def branch = env.BRANCH_NAME ?: env.GIT_BRANCH ?: ''
                    return branch == 'main' || branch == 'origin/main' || branch == 'refs/heads/main'
                }
            }
            steps {
                withCredentials([
                    string(credentialsId: 'RENDER_DEPLOY_HOOK_URL', variable: 'RENDER_HOOK'),
                    string(credentialsId: 'VERCEL_ADMIN_DEPLOY_HOOK_URL', variable: 'VERCEL_ADMIN_HOOK'),
                    string(credentialsId: 'VERCEL_READER_DEPLOY_HOOK_URL', variable: 'VERCEL_READER_HOOK')
                ]) {
                    sh '''
                        set -eu

                        echo "Triggering Render API deploy hook..."
                        curl --max-time 30 -fsS -X POST "$RENDER_HOOK" -o /dev/null
                        echo "Render API deploy triggered."

                        echo "Triggering Vercel Admin deploy hook..."
                        curl --max-time 30 -fsS -X POST "$VERCEL_ADMIN_HOOK" -o /dev/null
                        echo "Vercel Admin deploy triggered."

                        echo "Triggering Vercel Reader deploy hook..."
                        curl --max-time 30 -fsS -X POST "$VERCEL_READER_HOOK" -o /dev/null
                        echo "Vercel Reader deploy triggered."
                    '''
                }
            }
        }

        stage('Verify Live Cloud Endpoints') {
            when {
                expression {
                    if (!params.VERIFY_CLOUD_HEALTH || params.DEPLOY_MODE == 'skip') {
                        return false
                    }
                    if (params.DEPLOY_MODE == 'force') {
                        return true
                    }
                    def branch = env.BRANCH_NAME ?: env.GIT_BRANCH ?: ''
                    return branch == 'main' || branch == 'origin/main' || branch == 'refs/heads/main'
                }
            }
            steps {
                sh '''
                    set -eu
                    echo "Waiting briefly for Render/Vercel deployments to start..."
                    sleep 15

                    check_url() {
                        label="$1"
                        url="$2"
                        max_attempts="$3"
                        sleep_sec="$4"
                        attempt=0
                        while [ "$attempt" -lt "$max_attempts" ]; do
                            if curl --max-time 20 -fsS -o /dev/null "$url" 2>/dev/null; then
                                echo "[OK] ${label} is reachable (${url})"
                                return 0
                            fi
                            attempt=$((attempt + 1))
                            echo "Waiting for ${label} (${attempt}/${max_attempts})..."
                            sleep "$sleep_sec"
                        done
                        echo "[FAIL] ${label} did not return HTTP 200: ${url}" >&2
                        return 1
                    }

                    # Render Free may cold-start or rebuild for a couple of minutes.
                    check_url "Render API Health" "${API_URL}/api/v1/health" 18 10
                    check_url "Vercel Admin Studio" "${ADMIN_URL}/" 12 5
                    check_url "Vercel Reader App" "${READER_URL}/" 12 5
                '''
            }
        }
    }

    post {
        always {
            sh '''
                docker rm -f "$PG_CONTAINER" "$REDIS_CONTAINER" >/dev/null 2>&1 || true
                rm -f backend/ci-jenkins.db backend/ci-jenkins.db-shm backend/ci-jenkins.db-wal
            '''
        }
        success {
            echo "WebtoonHub Jenkins pipeline succeeded for commit ${env.GIT_COMMIT ?: 'local'}."
        }
        failure {
            echo "WebtoonHub Jenkins pipeline failed. Inspect stage logs above."
        }
    }
}
