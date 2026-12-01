<#
  AI chatbot demo: unattended SELF-TEST for Docker Desktop + Kubernetes (Windows PowerShell 5.1+ / PowerShell 7).

  Runs every step of DEMO-SCRIPT.md automatically and prints PASS / WARN / FAIL per step.
  Full log + summary are saved to selftest-results.txt in the demo folder.

  Usage (from the ai-chatbot-demo folder):
      powershell -ExecutionPolicy Bypass -File scripts\selftest.ps1            # build images, then test
      powershell -ExecutionPolicy Bypass -File scripts\selftest.ps1 -SkipBuild # images already built
  or just double-click  run-selftest.cmd

  Takes ~10-25 min the first time (downloads a few GB), ~5-8 min with -SkipBuild.
  Leaves nothing running at the end (images are kept).
#>
param([switch]$SkipBuild)

$ErrorActionPreference = "Continue"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
$LogFile = Join-Path $Root "selftest-results.txt"
try { Stop-Transcript | Out-Null } catch {}
Start-Transcript -Path $LogFile -Force | Out-Null

$Results = New-Object System.Collections.ArrayList
$Started = Get-Date
function Step($name)          { Write-Host ""; Write-Host "=== $name ===" -ForegroundColor Cyan; $script:stepStart = Get-Date }
function Record($status, $name, $detail) {
  $secs = [int]((Get-Date) - $script:stepStart).TotalSeconds
  [void]$Results.Add([pscustomobject]@{Status=$status; Step=$name; Seconds=$secs; Detail=$detail})
  $color = @{PASS="Green"; WARN="Yellow"; FAIL="Red"; SKIP="Gray"}[$status]
  Write-Host ("[{0}] {1} ({2}s) {3}" -f $status, $name, $secs, $detail) -ForegroundColor $color
}
function Http($url, $method = "GET", $body = $null, $timeout = 30) {
  try {
    $p = @{Uri=$url; Method=$method; UseBasicParsing=$true; TimeoutSec=$timeout}
    if ($body) { $p.Body = $body; $p.ContentType = "application/json" }
    $r = Invoke-WebRequest @p
    $content = $r.Content
    if ($content -is [byte[]]) { $content = [Text.Encoding]::UTF8.GetString($content) }
    return @{ok=$true; code=[int]$r.StatusCode; content=$content}
  } catch {
    $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch {}
    return @{ok=$false; code=$code; content="$($_.Exception.Message)"}
  }
}
function WaitHttp200($url, $seconds) {
  $deadline = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $deadline) { if ((Http $url "GET" $null 5).code -eq 200) { return $true }; Start-Sleep 2 }
  return $false
}
function WhoAmI($base) { $r = Http "$base/api/whoami" "GET" $null 5; if ($r.ok) { return ($r.content | ConvertFrom-Json) } else { return $null } }
function Sample($base, $n) {
  $pods = @{}; $vers = @{}; $fail = 0
  for ($i = 0; $i -lt $n; $i++) {
    $w = WhoAmI $base
    if ($w) { $pods[$w.pod] = 1 + [int]$pods[$w.pod]; $vers[$w.version] = 1 + [int]$vers[$w.version] } else { $fail++ }
  }
  return @{pods=$pods; versions=$vers; fail=$fail}
}
function Fmt($h) { ($h.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ", " }
function Chat($base, $question) {
  $body = @{messages=@(@{role="user"; content=$question})} | ConvertTo-Json -Depth 5 -Compress
  $r = Http "$base/api/chat" "POST" $body 300
  if (-not $r.ok) { return @{ok=$false; detail="HTTP $($r.code): $($r.content)"} }
  $text = ""; $meta = $null; $done = $null
  foreach ($line in ($r.content -split "`n")) {
    if (-not $line.Trim()) { continue }
    $m = $line | ConvertFrom-Json
    if ($m.meta) { $meta = $m.meta }
    if ($m.t)    { $text += $m.t }
    if ($m.done) { $done = $m }
    if ($m.error){ return @{ok=$false; detail="model error: $($m.error)"} }
  }
  if (-not $done -or -not $text) { return @{ok=$false; detail="no answer received"} }
  $snippet = ($text -replace "\s+", " ").Trim(); if ($snippet.Length -gt 90) { $snippet = $snippet.Substring(0, 90) + "..." }
  return @{ok=$true; detail="$($meta.version) $($meta.model) on $($meta.pod): $($done.tokens) tokens in $($done.seconds)s | `"$snippet`""}
}
function Kc { $out = & kubectl.exe @args 2>&1; return ($out | Out-String).Trim() }

$K8S = "http://localhost:8081"
$DOCKER = "http://localhost:8080"

Write-Host "AI chatbot demo self-test, $(Get-Date)" -ForegroundColor Cyan
Write-Host "Folder: $Root"

# ---------------------------------------------------------------- 0. prerequisites
Step "0. Prerequisites"
$dv = (& docker version --format "{{.Server.Version}}" 2>&1 | Out-String).Trim()
if ($LASTEXITCODE -ne 0) { Record FAIL "Docker running" "docker not reachable: $dv"; Stop-Transcript | Out-Null; exit 1 }
Record PASS "Docker running" "server $dv"
$ctx = Kc config use-context docker-desktop
$nodes = Kc get nodes --no-headers
if ($nodes -match "\sReady\s") { Record PASS "Kubernetes ready" ($nodes -replace "\s+", " ") }
else { Record FAIL "Kubernetes ready" "$ctx | $nodes"; Stop-Transcript | Out-Null; exit 1 }
$memGB = [math]::Round(([int64](& docker info --format "{{.MemTotal}}" 2>$null)) / 1GB, 1)
if ($memGB -ge 7.5) { Record PASS "Docker memory" "$memGB GB" } else { Record WARN "Docker memory" "$memGB GB (8+ GB recommended, see README)" }
& docker rm -f web llm 2>$null | Out-Null; & docker network rm demo-net 2>$null | Out-Null
& kubectl.exe delete -f k8s/ --ignore-not-found 2>$null | Out-Null
$busy = @(8080, 8081 | Where-Object { Get-NetTCPConnection -LocalPort $_ -State Listen -ErrorAction SilentlyContinue })
if ($busy.Count -eq 0) { Record PASS "Ports 8080/8081 free" "" } else { Record WARN "Ports 8080/8081 free" "in use: $($busy -join ', ')" }

# ---------------------------------------------------------------- 1. build
Step "1. Build images"
if ($SkipBuild) { Record SKIP "Build images" "-SkipBuild" }
else {
  $builds = @(
    @{tag="demo-web:v1"; args=@("build","-t","demo-web:v1","web/")},
    @{tag="demo-llm:v1"; args=@("build","-t","demo-llm:v1","--build-arg","MODEL=qwen2.5:0.5b","model/")},
    @{tag="demo-llm:v2"; args=@("build","-t","demo-llm:v2","--build-arg","MODEL=qwen2.5:1.5b","model/")}
  )
  foreach ($b in $builds) {
    $script:stepStart = Get-Date
    & docker @($b.args)
    if ($LASTEXITCODE -eq 0) { Record PASS "Build $($b.tag)" "" } else { Record FAIL "Build $($b.tag)" "docker build failed (see log above)" }
  }
}
foreach ($t in "demo-web:v1","demo-llm:v1","demo-llm:v2") {
  $sz = (& docker image inspect $t --format "{{.Size}}" 2>$null)
  if (-not $sz) { $script:stepStart = Get-Date; Record FAIL "Image $t present" "missing, build it first"; Stop-Transcript | Out-Null; exit 1 }
  Write-Host ("  {0}: {1:N2} GB" -f $t, ([int64]$sz / 1GB))
}

# ---------------------------------------------------------------- 2. plain Docker
Step "2. Part 1: plain Docker"
& docker network create demo-net | Out-Null
& docker run -d --name llm --network demo-net demo-llm:v1 | Out-Null
& docker run -d --name web --network demo-net -p 8080:8080 -e OLLAMA_URL=http://llm:11434 -e MODEL_LABEL=qwen2.5:0.5b demo-web:v1 | Out-Null
if (WaitHttp200 "$DOCKER/healthz" 240) {
  Record PASS "Docker: containers up, model loaded" ""
  $script:stepStart = Get-Date
  $page = Http "$DOCKER/"
  if ($page.code -eq 200 -and $page.content -match "Ask the AI") { Record PASS "Docker: chat page served" "" } else { Record FAIL "Docker: chat page served" "HTTP $($page.code)" }
  $script:stepStart = Get-Date
  $c = Chat $DOCKER "In one sentence, what is a container?"
  if ($c.ok) { Record PASS "Docker: chat answer" $c.detail } else { Record FAIL "Docker: chat answer" $c.detail }
} else {
  Record FAIL "Docker: containers up, model loaded" "healthz never returned 200. Logs:`n$(& docker logs --tail 20 web 2>&1 | Out-String)`n$(& docker logs --tail 20 llm 2>&1 | Out-String)"
}
& docker rm -f web llm | Out-Null; & docker network rm demo-net | Out-Null

# ---------------------------------------------------------------- 3. deploy
Step "3. Part 2: deploy to Kubernetes"
Kc apply -f k8s/chatbot-v1.yaml | Write-Host
$rs = Kc rollout status deployment/chatbot --timeout=300s
if ($rs -match "successfully rolled out") { Record PASS "K8s: v1 rolled out (2 pods ready)" "" }
else { Record FAIL "K8s: v1 rolled out (2 pods ready)" "$rs`n$(Kc get pods -o wide)`n$(Kc describe pods -l app=chatbot | Select-String -Pattern 'Warning|Error|Insufficient' | Out-String)" }
$script:stepStart = Get-Date
$svc = Kc get svc chatbot --no-headers
if (WaitHttp200 "$K8S/healthz" 90) { Record PASS "K8s: Service reachable on localhost:8081" ($svc -replace "\s+", " ") }
else { Record FAIL "K8s: Service reachable on localhost:8081" "$svc (EXTERNAL-IP should be localhost)" }
$script:stepStart = Get-Date
$c = Chat $K8S "In one sentence, what is Kubernetes?"
if ($c.ok) { Record PASS "K8s: chat answer" $c.detail } else { Record FAIL "K8s: chat answer" $c.detail }

# ---------------------------------------------------------------- 4. load balancing + scale
Step "4. Part 3: load balancing + scaling"
$s = Sample $K8S 20
if ($s.pods.Count -ge 2) { Record PASS "K8s: 20 requests spread over 2 pods" (Fmt $s.pods) }
else { Record WARN "K8s: 20 requests spread over 2 pods" "only saw: $(Fmt $s.pods) (failed $($s.fail))" }
$script:stepStart = Get-Date
Kc scale deployment chatbot --replicas=3 | Write-Host
$rs = Kc rollout status deployment/chatbot --timeout=300s
$s = Sample $K8S 40
if ($rs -match "successfully" -and $s.pods.Count -ge 3) { Record PASS "K8s: scaled to 3, traffic on 3 pods" (Fmt $s.pods) }
elseif ($rs -match "successfully") { Record WARN "K8s: scaled to 3, traffic on 3 pods" "3 ready, but saw $(Fmt $s.pods)" }
else { Record FAIL "K8s: scaled to 3, traffic on 3 pods" "$rs`n$(Kc get pods)" }

# ---------------------------------------------------------------- 5. self-healing
Step "5. Part 4: self-healing"
$before = @((Kc get pods -l app=chatbot -o "jsonpath={.items[*].metadata.name}") -split " " | Where-Object { $_ })
$victim = $before[0]
Write-Host "Deleting pod $victim"
& kubectl.exe delete pod $victim --wait=false | Write-Host
$s = Sample $K8S 40
$new = @(); $ready = 0; $deadline = (Get-Date).AddSeconds(240)
while ((Get-Date) -lt $deadline) {
  $names = @((Kc get pods -l app=chatbot -o "jsonpath={.items[*].metadata.name}") -split " " | Where-Object { $_ })
  $new = @($names | Where-Object { $before -notcontains $_ })
  $ready = [int](Kc get deployment chatbot -o "jsonpath={.status.readyReplicas}")
  if ($new.Count -ge 1 -and $ready -ge 3) { break }
  Start-Sleep 3
}
if ($new.Count -ge 1 -and $ready -ge 3) {
  $st = if ($s.fail -le 2) { "PASS" } else { "WARN" }
  Record $st "K8s: deleted pod replaced automatically" "replacement $($new -join ','), traffic during kill: ok=$(40 - $s.fail) failed=$($s.fail)"
} else { Record FAIL "K8s: deleted pod replaced automatically" "ready=$ready new=$($new -join ',')`n$(Kc get pods)" }

# ---------------------------------------------------------------- 6. rolling update
Step "6. Part 5: rolling update to v2 (bigger model)"
$job = Start-Job -ScriptBlock {
  param($base)
  $ok = @{}; $fail = 0; $end = (Get-Date).AddSeconds(900)
  while ((Get-Date) -lt $end) {
    if (Test-Path "$env:TEMP\chatbot-selftest-stop") { break }
    try { $w = Invoke-RestMethod "$base/api/whoami" -TimeoutSec 5; $ok[$w.version] = 1 + [int]$ok[$w.version] } catch { $fail++ }
    Start-Sleep -Milliseconds 250
  }
  [pscustomobject]@{ok=$ok; fail=$fail}
} -ArgumentList $K8S
Remove-Item "$env:TEMP\chatbot-selftest-stop" -ErrorAction SilentlyContinue
Start-Sleep 2
Kc apply -f k8s/chatbot-v2.yaml | Write-Host
$rs = Kc rollout status deployment/chatbot --timeout=600s
Start-Sleep 3
New-Item "$env:TEMP\chatbot-selftest-stop" -ItemType File -Force | Out-Null
$traffic = Receive-Job $job -Wait; Remove-Job $job -Force
Remove-Item "$env:TEMP\chatbot-selftest-stop" -ErrorAction SilentlyContinue
$s = Sample $K8S 20
$trafficTxt = "traffic during rollout: $(Fmt $traffic.ok), failed=$($traffic.fail)"
if ($rs -match "successfully" -and $s.versions.Keys.Count -eq 1 -and $s.versions.ContainsKey("v2")) {
  $st = if ($traffic.fail -le 2) { "PASS" } else { "WARN" }
  Record $st "K8s: rolling update v1 -> v2" "now $(Fmt $s.versions) | $trafficTxt"
} else { Record FAIL "K8s: rolling update v1 -> v2" "$rs | now $(Fmt $s.versions) | $trafficTxt`n$(Kc get pods)" }
$script:stepStart = Get-Date
$c = Chat $K8S "In one sentence, what is a rolling update?"
if ($c.ok -and $c.detail -match "^v2") { Record PASS "K8s: chat answer from v2" $c.detail } else { Record FAIL "K8s: chat answer from v2" $c.detail }

# ---------------------------------------------------------------- 7. rollback
Step "7. Part 5b: rollback"
Kc rollout history deployment/chatbot | Write-Host
Kc rollout undo deployment/chatbot | Write-Host
$rs = Kc rollout status deployment/chatbot --timeout=300s
# Old v2 pods keep serving for a few seconds while they terminate
# (preStop sleep 5 + grace period), so poll until only v1 answers.
$deadline = (Get-Date).AddSeconds(90)
do {
  Start-Sleep 5
  $s = Sample $K8S 20
  $left = [int]($deadline - (Get-Date)).TotalSeconds
} while (-not ($s.versions.Keys.Count -eq 1 -and $s.versions.ContainsKey("v1")) -and $left -gt 0)
if ($rs -match "successfully" -and $s.versions.Keys.Count -eq 1 -and $s.versions.ContainsKey("v1")) { Record PASS "K8s: rollback to v1" (Fmt $s.versions) }
else { Record FAIL "K8s: rollback to v1" "$rs | now $(Fmt $s.versions)" }

# ---------------------------------------------------------------- 8. cleanup + summary
Step "8. Cleanup"
& kubectl.exe delete -f k8s/ --ignore-not-found 2>&1 | Out-Null
Record PASS "Cleanup" "demo resources removed, images kept"

$total = [int]((Get-Date) - $Started).TotalMinutes
Write-Host ""
Write-Host "==================== SUMMARY ($total min) ====================" -ForegroundColor Cyan
$Results | Format-Table Status, Step, Seconds, Detail -AutoSize -Wrap | Out-String -Width 220 | Write-Host
$fails = @($Results | Where-Object Status -eq "FAIL").Count
$warns = @($Results | Where-Object Status -eq "WARN").Count
if ($fails -eq 0) { Write-Host "RESULT: READY FOR THE SESSION ($warns warning(s))" -ForegroundColor Green }
else { Write-Host "RESULT: $fails FAILED step(s). Send selftest-results.txt to Claude." -ForegroundColor Red }
Write-Host "Full log: $LogFile"
Stop-Transcript | Out-Null
