#!/bin/sh
set -eu

# Grant the non-root jenkins user access to the mounted host Docker socket,
# whether its GID is 0 (Docker Desktop on Windows/macOS) or a host docker group (Linux).
if [ -S /var/run/docker.sock ]; then
    sock_gid=$(stat -c '%g' /var/run/docker.sock)
    if ! id -G jenkins | tr ' ' '\n' | grep -qx "$sock_gid"; then
        existing_group=$(getent group "$sock_gid" | cut -d: -f1 || true)
        if [ -n "$existing_group" ]; then
            usermod -aG "$existing_group" jenkins
        else
            groupadd -g "$sock_gid" dockerhost
            usermod -aG dockerhost jenkins
        fi
    fi
fi

# Ensure Jenkins home is owned by jenkins if freshly mounted
chown jenkins:jenkins /var/jenkins_home 2>/dev/null || true

exec gosu jenkins /usr/bin/tini -- /usr/local/bin/jenkins.sh "$@"
