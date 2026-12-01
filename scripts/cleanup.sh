#!/usr/bin/env bash
# Reset everything the demo created (works in bash; for PowerShell run the same lines without "|| true").
# Keeps the built images, so you can run the demo again straight away.
docker rm -f web llm >/dev/null 2>&1 || true
docker network rm demo-net >/dev/null 2>&1 || true
kubectl delete -f "$(dirname "$0")/../k8s/" --ignore-not-found
echo "Clean. Images kept:"; docker images | grep -E "^demo-(llm|web) " || true
