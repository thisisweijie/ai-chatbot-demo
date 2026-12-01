# AI Chatbot demo: Docker & Kubernetes 101

A live demo for the **"Your App, Anywhere: Docker & Kubernetes 101"** session.
A real (small) AI chatbot runs **fully offline on your laptop**, first with plain Docker and then on Kubernetes,
and walks through the four AI problems from slide 13.

- **Walking learners through the files?** → [`WALKTHROUGH.md`](WALKTHROUGH.md) (5-min code tour in VS Code, before the demo)
- **Want to run the demo?** → [`DEMO-SCRIPT.md`](DEMO-SCRIPT.md) (timed run of show: what to type and what to say)
- **Want to understand how it works?** → keep reading this file
- **Setting up the day before?** → [Setup](#7-setup-the-day-before)
- **Checking everything works?** → double-click `run-selftest.cmd` (Windows): runs the whole demo unattended, prints PASS/FAIL per step and saves `selftest-results.txt`

---

## Contents

1. [The big picture](#1-the-big-picture)
2. [What is containerized (and what isn't)](#2-what-is-containerized-and-what-isnt)
3. [Container 1: the AI model (`model/Dockerfile`)](#3-container-1-the-ai-model-modeldockerfile)
4. [Container 2: the web app (`web/`)](#4-container-2-the-web-app-web)
5. [How it runs on Kubernetes (`k8s/`)](#5-how-it-runs-on-kubernetes-k8s)
6. [What happens when you type a question](#6-what-happens-when-you-type-a-question)
7. [Setup (the day before)](#7-setup-the-day-before)
8. [Files in this folder](#8-files-in-this-folder)
9. [Glossary: demo ↔ slides](#9-glossary-demo--slides)
10. [Notes, options and limits](#10-notes-options-and-limits)

---

## 1. The big picture

The app is a chatbot with two parts:

| Part | What it does | Runs in |
|---|---|---|
| **The AI** | A small language model (LLM) that writes the answers | container image `demo-llm` |
| **The web app** | The chat page in the browser + a small "gateway" that passes questions to the AI | container image `demo-web` |

The demo runs these **same two images** in two different ways:

```
PART 1: plain Docker (one copy, by hand)

   Browser ──► localhost:8080 ──► [ web container ] ──► [ llm container ]
                                         └──── demo-net (Docker network) ────┘


PARTS 2–6: Kubernetes (many copies, managed for you)

   Browser ──► localhost:8081 ──► Service "chatbot" (load balancer)
                                       │ picks a ready pod for each request
                     ┌─────────────────┼─────────────────┐
                     ▼                 ▼                 ▼
               ┌───── Pod ─────┐ ┌───── Pod ─────┐ ┌───── Pod ─────┐
               │ web ─► model  │ │ web ─► model  │ │ web ─► model  │
               └───────────────┘ └───────────────┘ └───────────────┘
                 ▲ managed by Deployment "chatbot": "always keep N copies of this pod"
```

The key message for learners: **we never change the app between laptop and Kubernetes.** We build the images once and only
change *how many* copies run and *who* looks after them.

### What it looks like

The chat page — every answer carries a badge showing which version, pod and model answered:

![Chat page](screenshots/web-02-chat.png)

"Send 20 requests" splits traffic across the pods (load balancing, Part 3 of the demo):

![Load balancing](screenshots/web-03-loadbalancing.png)

---

## 2. What is containerized (and what isn't)

"Containerize" = package an app **together with everything it needs to run** (runtime, libraries, files, settings) into
an **image**. Run that image anywhere and you get the same result.

### ✅ Inside the containers

| Image | What's packaged inside | Why it matters |
|---|---|---|
| `demo-llm:v1` | Ubuntu base · **Ollama** (the program that runs LLMs) and the libraries it needs · the **qwen2.5:0.5b** model weights (~400 MB) | The AI *and* everything it needs is one file. No "download the model, install the right version" steps. |
| `demo-llm:v2` | Same as v1, but with the **qwen2.5:1.5b** model (~1 GB, smarter and slower) | A "new version" of the AI, used for the rolling update |
| `demo-web:v1` | Debian slim base · **Python 3.12** · `server.py` (gateway) · `index.html` (chat page) | The web app plus the exact Python version it was written for |

### ❌ NOT inside the containers (stays on the host)

| Thing | Where it lives | Why |
|---|---|---|
| The **operating system kernel** | Your laptop (Docker Desktop's Linux VM) | Containers share the host's kernel. That's why they're light compared with VMs (the "What is a container?" slides). |
| **Docker / Kubernetes** themselves | Docker Desktop | They *run* containers; they aren't packaged *in* them |
| **GPU drivers** (on GPU machines) | The host | The driver must match the hardware, so it stays on the host. Containers reach the GPU through the NVIDIA Container Toolkit. (This laptop demo is CPU-only.) |
| **Settings that change per environment**: which version label to show, the model server's address | Passed in at run time with `-e` (Docker) or `env:` (Kubernetes) | Same image, different settings. Don't rebuild an image just to change a setting. |

### Images vs containers vs pods (quick reminder)

- **Image** = the packaged recipe result (read-only). Like a *class*.
- **Container** = a running copy of an image. Like an *object*. One image → many containers.
- **Pod** = Kubernetes' wrapper around one or more containers that live together. Here: `web` + `model`.

---

## 3. Container 1: the AI model (`model/Dockerfile`)

```dockerfile
ARG OLLAMA_TAG=latest
FROM ollama/ollama:${OLLAMA_TAG}          # ① start from an image that already contains the LLM runtime

ARG MODEL=qwen2.5:0.5b                    # ② which model to bake in (v1: 0.5b, v2: 1.5b)

ENV OLLAMA_MODELS=/models \               # ③ where model files are stored inside the image
    OLLAMA_HOST=0.0.0.0:11434             #    listen on all interfaces, port 11434

RUN set -e; \                             # ④ at BUILD time:
    (ollama serve >/tmp/ollama-build.log 2>&1 &); \     #   start the model server temporarily
    for i in $(seq 1 60); do ollama list >/dev/null 2>&1 && break; sleep 1; done; \
    ollama pull "${MODEL}"; \             #   download the model INTO the image
    ollama cp "${MODEL}" demo-model; \    #   give it a fixed name: "demo-model"
    ollama list

LABEL demo.model="${MODEL}"
EXPOSE 11434                              # ⑤ document the port (the base image already runs "ollama serve")
```

What to notice (and say):

- **① `FROM`:** we don't install an AI runtime ourselves; we reuse one its makers already containerized.
  That's the "base image" idea from the Dockerfile slides.
- **② `ARG` + `--build-arg`:** one Dockerfile builds both versions:
  `docker build -t demo-llm:v1 --build-arg MODEL=qwen2.5:0.5b model/` and `… -t demo-llm:v2 --build-arg MODEL=qwen2.5:1.5b …`
- **④ the model is downloaded during `docker build`, not when the container starts.** So the model weights are part
  of the image layers, the container starts with no internet, and every copy has *exactly* the same model.
- **The `demo-model` alias** means the web app always asks for "demo-model" and never needs to know whether it's
  talking to v1 or v2. Swapping the AI is just swapping the image.
- No `CMD` is needed: the Ollama base image already starts the server (`ENTRYPOINT ["/bin/ollama"]`, `CMD ["serve"]`).

---

## 4. Container 2: the web app (`web/`)

### `web/Dockerfile`

```dockerfile
FROM python:3.12-slim                 # small official Python image
WORKDIR /app                          # all following commands run in /app
COPY server.py index.html ./          # copy our code into the image
ENV PYTHONUNBUFFERED=1 \              # print logs immediately (so `kubectl logs` shows them)
    PORT=8080 \
    OLLAMA_URL=http://localhost:11434 # default: the model is "next door" (same pod)
USER nobody                           # don't run as root (good habit)
EXPOSE 8080
CMD ["python", "server.py"]           # what runs when the container starts
```

This is the same pattern as the Node.js example in the deck (`FROM` → `COPY` → `WORKDIR` → `CMD`), just in Python.
There's no `pip install`: `server.py` uses only Python's standard library, so the build is tiny and fast.

### `web/server.py`: the gateway

| Endpoint | What it does | Used for |
|---|---|---|
| `GET /` | Serves the chat page | The browser |
| `POST /api/chat` | Sends the conversation to the model and **streams** the answer back word by word. The first line says which pod/model/version answered. | The chat |
| `GET /api/whoami` | Instantly returns `{pod, model, version}` without calling the AI | "Send 20 requests" and "Live traffic" |
| `GET /healthz` | `200` only once the model is loaded into memory, else `503` | Kubernetes **readiness probe** |

Settings it reads from environment variables (set in the YAML, not baked into the image):

| Variable | Example | Purpose |
|---|---|---|
| `OLLAMA_URL` | `http://localhost:11434` (K8s) or `http://llm:11434` (Docker) | Where the model server is |
| `APP_VERSION` | `v1` / `v2` | Shown as the coloured version badge |
| `MODEL_LABEL` | `qwen2.5:0.5b` | Shown on screen |
| `POD_NAME` | filled in by Kubernetes | Shows which pod answered |
| `MAX_TOKENS` | `200` | Caps answer length so CPU answers stay quick |

When it starts, the gateway **pre-loads the model** (a "warm-up" call) and only reports healthy after that, so no user
ever waits for a cold model.

### `web/index.html`: the page

- **Chat** (left): every answer carries a badge, e.g. `v1 · pod chatbot-6d9f…-x7k2p · qwen2.5:0.5b`.
- **Who's answering?** (right):
  - **Send 20 requests:** bar chart of how many requests each pod answered (load balancing, scaling).
  - **Live traffic:** a request every 250 ms. Each square is coloured by version (blue v1, purple v2, red failed).
    Used for self-healing and the rolling update.

---

## 5. How it runs on Kubernetes (`k8s/`)

### `chatbot-v1.yaml` = a Deployment + a Service

**Deployment `chatbot`:** "keep this many copies of this pod running".

| Setting | Value | What it means in the demo |
|---|---|---|
| `replicas` | `2` | Desired state: always 2 pods. Kill one, and Kubernetes makes a new one (**self-healing**). |
| `strategy.rollingUpdate` | `maxSurge: 1`, `maxUnavailable: 0` | On upgrade, add 1 new pod at a time and never go below 2 ready pods: **zero downtime** |
| Pod with **2 containers** | `model` (`demo-llm:v1`) + `web` (`demo-web:v1`) | They share the pod's network, so `web` reaches the model at `localhost:11434`. They're scheduled, scaled and replaced **together**. |
| `imagePullPolicy: IfNotPresent` | | Use the image already built on this laptop; don't try to download it |
| `resources.requests` | model: 0.5 CPU, 1 GiB RAM | What the scheduler reserves for each pod. That's how it decides *where* a pod fits (and why a GPU request can stay Pending). |
| `resources.limits` | model: 3 GiB RAM | Upper bound, so one pod can't eat the whole laptop |
| `readinessProbe` | `GET /healthz` every 2 s | Pod gets **no traffic until its model is loaded**. You'll see `1/2` → `2/2` in `kubectl get pods`. |
| `preStop: sleep 5` | | When a pod is being removed, it stops receiving new requests but gets 5 s to finish current answers |
| `env` (`POD_NAME`, `APP_VERSION`…) | | Same image, different settings per deployment |

**Service `chatbot`:** one stable front door for a changing set of pods.

| Setting | Value | Meaning |
|---|---|---|
| `type: LoadBalancer` | | Docker Desktop exposes it on **http://localhost:8081** |
| `selector: app: chatbot` | | Sends traffic to any **ready** pod with this label: new pods join automatically, dead ones drop out |
| `port: 8081 → targetPort: 8080` | | Outside port → the web container's port |

### `chatbot-v2.yaml` = the "new model" release

The same file with four changes: the model image `demo-llm:v2`, `APP_VERSION: v2`, `MODEL_LABEL: qwen2.5:1.5b` and a
larger memory request (plus the change-cause note). `kubectl apply` it, and Kubernetes rolls pods over one by one.
`kubectl rollout undo` goes back.

> This is **declarative** config: you edit the desired state in a file, apply it, and Kubernetes works out the steps.

---

## 6. What happens when you type a question

```
 1. Browser ── POST /api/chat ──► localhost:8081
 2. Service "chatbot" picks one READY pod (e.g. chatbot-…-x7k2p)
 3. That pod's web container (server.py) adds a short system prompt
    and forwards the conversation to localhost:11434   (the model container, same pod)
 4. Ollama runs qwen2.5 on the CPU and streams tokens back
 5. server.py streams them to the browser:
      first line : {"meta": {"pod": "...", "model": "qwen2.5:0.5b", "version": "v1"}}
      then       : {"t": "A "} {"t": "container "} ...        ← words appear live
      last line  : {"done": true, "tokens": 42, "seconds": 3.1}
 6. The page shows the answer with the pod/version badge
```

Each browser request opens a **new connection** (the server replies with `Connection: close`), so the Service can pick
a different pod every time. That's what makes load balancing visible in "Send 20 requests".

---

## 7. Setup (the day before)

1. **Docker Desktop** installed and running.
2. **Enable Kubernetes:** Docker Desktop → Settings → Kubernetes → Enable, cluster type **kubeadm**
   (the classic single-node option). It uses images you build locally with no extra steps.
3. **Memory:** give Docker at least **8 GB**, ideally **12 GB** (up to 3 model pods run at once).
   - Windows (WSL 2 backend): put this in `%UserProfile%\.wslconfig`, then `wsl --shutdown` and restart Docker Desktop:
     ```
     [wsl2]
     memory=12GB
     ```
   - macOS / Windows Hyper-V: Docker Desktop → Settings → Resources → Memory.
4. **Build** (pulls a few GB **once**: the Ollama base image + both models):
   ```bash
   .\scripts\prep.ps1           # Windows PowerShell
   ./scripts/prep.sh            # macOS / Linux / Git Bash
   ```
   It builds `demo-web:v1`, `demo-llm:v1` and `demo-llm:v2`, then asks the model to say hello as a smoke test.
   After this, **no internet is needed**.
5. **Dry run** the whole `DEMO-SCRIPT.md` once, then `bash scripts/cleanup.sh` (PowerShell: `kubectl delete -f k8s/`).

**On the day:** Docker Desktop running and Kubernetes green · `kubectl config use-context docker-desktop` ·
ports 8080 and 8081 free · big terminal font · laptop plugged in · optional second terminal with `kubectl get pods -w`.

### Quick notes for this laptop (verified workflow)

Tested and passing on this machine — use these shortcuts instead of re-reading the whole setup:

```
First time (build images):  .\scripts\prep.ps1                 needs internet, one-time
Sanity check (quick):       powershell -ExecutionPolicy Bypass -File scripts\selftest.ps1 -SkipBuild
Full self-test (terminal):  run-selftest.cmd -SkipBuild        -SkipBuild passes through to selftest.ps1
Full self-test (GUI):       double-click run-selftest.cmd      double-click can't pass args → runs build steps
                            (harmless: Docker layer cache makes build steps near-instant)
Cleanup after demo:         bash scripts/cleanup.sh            or: kubectl delete -f k8s/
```

Key facts to remember:

- **Ports:** plain Docker mode → **8080** · Kubernetes mode → **8081**
- Self-test passes when the summary ends with `RESULT: READY FOR THE SESSION` (full log: `selftest-results.txt`)
- Cleanup removes containers, `demo-net` network and the chatbot Deployment/Service, but **keeps the 3 images** — re-running the demo needs no rebuild
- Docker network `demo-net` is required for Part 1: container name resolution (`http://llm:11434`) only works on a user-defined network
- Rolling update: old and new replicas coexist (`maxSurge: 1`, `maxUnavailable: 0` = zero downtime). `kubectl rollout undo` reuses the old **ReplicaSet**, but pods are always **brand new** (new names, fresh model warm-up) — nothing is cached at pod level

---

## 8. Files in this folder

```
ai-chatbot-demo/
├── README.md              ← you are here: how it all works
├── DEMO-SCRIPT.md         ← run of show: commands + talking points, ~13 min
├── run-selftest.cmd       ← double-click: full unattended self-test (Windows)
├── WALKTHROUGH.md         ← 5-min code tour of the files (do this before the demo)
├── .tours/walkthrough.tour  same tour, click-through in VS Code (CodeTour extension)
├── model/
│   └── Dockerfile         the AI image: Ollama + LLM baked in
├── web/
│   ├── Dockerfile         the web image
│   ├── server.py          gateway: chat streaming, whoami, healthz
│   └── index.html         chat page + "Who's answering?" panel
├── screenshots/           what the app looks like (used by this README)
└── k8s/
    ├── chatbot-v1.yaml    Deployment (2 replicas) + Service, small model
    └── chatbot-v2.yaml    same, bigger model, for the rolling update
└── scripts/
    ├── prep.ps1 / prep.sh build images + smoke test
    ├── selftest.ps1       unattended end-to-end test of every demo step (PASS/FAIL)
    └── cleanup.sh         remove demo resources (keeps images)
```

---

## 9. Glossary: demo ↔ slides

| Term | In this demo | Deck slide(s) |
|---|---|---|
| Container | `llm` and `web` in Part 1 | What is a Container? |
| Image | `demo-llm:v1`, `demo-llm:v2`, `demo-web:v1` | Containerising our app into an Image |
| Dockerfile | `model/Dockerfile`, `web/Dockerfile` | Dockerfile, General format, base image, COPY, WORKDIR, CMD |
| Base image | `ollama/ollama`, `python:3.12-slim` | All images start with a base image |
| Registry | Docker Hub (where the base images come from) | Image Registries, Docker Hub |
| Pod | `chatbot-…` with containers `web` + `model` | Pods |
| ReplicaSet | created by the Deployment, keeps N pods | ReplicaSet, Self-healing |
| Scaling | `kubectl scale … --replicas=3` | Autoscaling |
| Deployment / rolling update / rollback | `chatbot-v2.yaml`, `kubectl rollout undo` | Deployment, Rolling Update |
| Service / load balancing | `chatbot` Service on :8081 | Container Orchestration (service discovery & load balancing) |
| Scheduling / resources | `requests` | Abstracting away the Infrastructure |
| Inference | the model answering your question | Why learn Docker & Kubernetes now? (66% stat) |

---

## 10. Notes, options and limits

- **"kind" cluster type in Docker Desktop:** may not see images built locally (`ErrImageNeverPull` / `ImagePullBackOff`).
  Switch to kubeadm, or push the images to Docker Hub (`docker tag demo-llm:v1 <you>/demo-llm:v1` + `docker push`) and
  update the `image:` lines in `k8s/*.yaml`. That's also a nice live example of the registry step.
- **Different models:** any Ollama model works, e.g. `docker build -t demo-llm:v2 --build-arg MODEL=llama3.2:1b model/`
  (then update `MODEL_LABEL` in `chatbot-v2.yaml`). Bigger = smarter but slower on CPU and needs more memory.
- **Repeatable builds:** pin Ollama with `--build-arg OLLAMA_TAG=<version>` (default is `latest`).
- **CPU only:** answers take a few seconds; v2 is slower than v1. That's a natural lead-in to *why GPUs matter*.
- **Autoscaling:** the demo scales by hand (`kubectl scale`). Automatic scaling (HorizontalPodAutoscaler) needs
  metrics-server, which Docker Desktop doesn't install by default, so it's mentioned rather than shown.
- **Not production-grade on purpose:** no authentication, no persistent chat history, one model per pod. Keep it simple
  for teaching.

### What was tested

The web gateway and page were tested against a mock model server: streaming chat, pod/version badges, "Send 20
requests", live traffic, the readiness endpoint, and the error message when the model is down. All Kubernetes YAML passes
schema validation (Kubernetes 1.30). The image builds, the real model and the cluster steps still need your dry run on
Docker Desktop.
