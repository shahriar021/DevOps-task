#!/usr/bin/env bash
# Runs on the EC2 instance: deploy.sh IMAGE. Rolls back if /health fails.
set -euo pipefail

image=${1:?usage: deploy.sh IMAGE}
# shellcheck disable=SC1091
source /etc/devops-task.env # AWS_REGION, LOG_GROUP, APP_ENV

run() {
  docker rm -f app >/dev/null 2>&1 || true
  docker run -d --name app --restart unless-stopped -p 8080:8080 \
    --read-only --memory 256m -e APP_ENV="$APP_ENV" \
    --log-driver awslogs --log-opt awslogs-region="$AWS_REGION" \
    --log-opt awslogs-group="$LOG_GROUP" "$1" >/dev/null
}

healthy() {
  for _ in {1..15}; do
    curl -fsS http://127.0.0.1:8080/health >/dev/null && return 0
    sleep 2
  done
  return 1
}

previous=$(docker inspect -f '{{.Config.Image}}' app 2>/dev/null || true)
docker pull "$image"
if run "$image" && healthy; then
  echo "deployed $image"
  exit 0
fi
echo "deploy failed" >&2
if [[ -n $previous ]]; then
  echo "rolling back to $previous" >&2
  run "$previous"
  healthy
fi
exit 1
