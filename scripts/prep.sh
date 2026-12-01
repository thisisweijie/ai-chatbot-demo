#!/usr/bin/env bash
# Run this the day BEFORE the session, on good internet (downloads ~ a few GB once).
# Builds the 3 images and does a quick smoke test. macOS / Linux / Git Bash / WSL.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Checking Docker and Kubernetes"
docker version --format 'Docker {{.Server.Version}}'
kubectl config use-context docker-desktop
kubectl get nodes

echo "==> Building demo-web:v1 (chat page + gateway)"
docker build -t demo-web:v1 web/

echo "==> Building demo-llm:v1 (Ollama + qwen2.5:0.5b, ~400 MB model)"
docker build -t demo-llm:v1 --build-arg MODEL=qwen2.5:0.5b model/

echo "==> Building demo-llm:v2 (Ollama + qwen2.5:1.5b, ~1 GB model)"
docker build -t demo-llm:v2 --build-arg MODEL=qwen2.5:1.5b model/

echo "==> Smoke test: run v1 with plain Docker"
docker rm -f smoke-llm >/dev/null 2>&1 || true
docker run -d --name smoke-llm -p 11499:11434 demo-llm:v1 >/dev/null
for i in $(seq 1 30); do curl -sf localhost:11499/api/tags >/dev/null && break; sleep 1; done
echo "Model says (raw JSON, look for \"response\"):"
curl -s localhost:11499/api/generate -d '{"model":"demo-model","prompt":"Say hello in 5 words","stream":false}' | cut -c1-300 \
  || echo "!! smoke test failed, check: docker logs smoke-llm"
echo
docker rm -f smoke-llm >/dev/null

echo
docker images | grep -E "^demo-(llm|web) " || true
echo
echo "All set. Images are cached locally, so the demo itself works offline."
