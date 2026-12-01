# Run this the day BEFORE the session, on good internet (downloads ~ a few GB once).
# Builds the 3 images and does a quick smoke test. Windows PowerShell.
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

Write-Host "==> Checking Docker and Kubernetes"
docker version --format "Docker {{.Server.Version}}"
kubectl config use-context docker-desktop
kubectl get nodes

Write-Host "==> Building demo-web:v1 (chat page + gateway)"
docker build -t demo-web:v1 web/

Write-Host "==> Building demo-llm:v1 (Ollama + qwen2.5:0.5b, ~400 MB model)"
docker build -t demo-llm:v1 --build-arg MODEL=qwen2.5:0.5b model/

Write-Host "==> Building demo-llm:v2 (Ollama + qwen2.5:1.5b, ~1 GB model)"
docker build -t demo-llm:v2 --build-arg MODEL=qwen2.5:1.5b model/

Write-Host "==> Smoke test: run v1 with plain Docker"
docker rm -f smoke-llm 2>$null | Out-Null
docker run -d --name smoke-llm -p 11499:11434 demo-llm:v1 | Out-Null
for ($i = 0; $i -lt 30; $i++) {
  try { Invoke-RestMethod http://localhost:11499/api/tags | Out-Null; break } catch { Start-Sleep 1 }
}
try {
  $r = Invoke-RestMethod -Method Post http://localhost:11499/api/generate `
       -Body '{"model":"demo-model","prompt":"Say hello in 5 words","stream":false}' -ContentType "application/json"
  Write-Host "Model says: $($r.response.Trim())"
} catch { Write-Host "!! smoke test failed, check: docker logs smoke-llm" }
docker rm -f smoke-llm | Out-Null

docker images --filter "reference=demo-*"
Write-Host "All set. Images are cached locally, so the demo itself works offline."
