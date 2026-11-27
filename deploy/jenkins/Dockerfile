FROM docker:28-cli AS docker-cli
FROM ghcr.io/astral-sh/uv:0.6.14 AS uv-bin

FROM jenkins/jenkins:lts-jdk21

USER root

# Core utilities, util-linux (flock for backup tests), gosu (privilege drop), and Node.js 24
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        gnupg \
        gosu \
        util-linux \
    && curl -fsSL https://deb.nodesource.com/setup_24.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

# Docker CLI (communicates with host Docker Desktop via mounted /var/run/docker.sock)
COPY --from=docker-cli /usr/local/bin/docker /usr/local/bin/docker

# Standalone Python 3.12 matching CI and Render runtime
COPY --from=uv-bin /uv /usr/local/bin/uv
ENV UV_PYTHON_INSTALL_DIR=/opt/python \
    UV_LINK_MODE=copy
RUN uv python install 3.12 \
    && ln -sf "$(uv python find 3.12)" /usr/local/bin/python3.12 \
    && chmod -R a+rX /opt/python

# Pre-install Jenkins plugins required by WebtoonHub's Jenkinsfile
COPY plugins.txt /usr/share/jenkins/ref/plugins.txt
RUN jenkins-plugin-cli --plugin-file /usr/share/jenkins/ref/plugins.txt

# Entrypoint aligns jenkins user with /var/run/docker.sock GID, then drops to jenkins user
COPY entrypoint.sh /usr/local/bin/jenkins-entrypoint.sh
RUN sed -i 's/\r$//' /usr/local/bin/jenkins-entrypoint.sh \
    && chmod +x /usr/local/bin/jenkins-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/jenkins-entrypoint.sh"]
