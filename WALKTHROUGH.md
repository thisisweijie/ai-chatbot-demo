# Code walkthrough: a GenAI chatbot, from code to container to Kubernetes (~5 min)

Do this **in VS Code, right before the live demo** (`DEMO-SCRIPT.md`).
The story for learners: *"Here's a typical AI app. Here are the only files we needed to containerize it and run it on
Kubernetes. Then let's watch it run."*

**Setup:** open the `ai-chatbot-demo` folder in VS Code, zoom in (`Ctrl` + `=`, or `Cmd` + `=` on Mac) until code is readable
at the back of the room, and close other tabs. Jump to a line with `Ctrl+G` (Mac: `Ctrl+G` too).

> **Tip: click-through mode.** Install the free **CodeTour** extension (by Microsoft). It picks up
> `.tours/walkthrough.tour` automatically. Click **"Start tour"** and it opens each file with the right lines highlighted
> and these notes beside them. Next step = `→`.

---

## The whole thing on one slide (say this first)

```
A typical GenAI chatbot = 2 parts

  ┌────────────────────────────┐        ┌───────────────────────────────┐
  │  WEB APP                   │  asks  │  AI MODEL                     │
  │  chat page + gateway       │ ─────► │  Ollama runtime + LLM weights │
  │  (Python)                  │ ◄───── │  (qwen2.5)                    │
  └────────────────────────────┘ answer └───────────────────────────────┘
     web/server.py, index.html              (downloaded, not written by us)
     ▼ containerized by                     ▼ containerized by
     web/Dockerfile                         model/Dockerfile
                    └────────── run & managed by ──────────┘
                              k8s/chatbot-v1.yaml
```

| File | What it is | Which problem from slide 13 it solves |
|---|---|---|
| `web/server.py`, `web/index.html` | The app itself (our code) | none yet: this is the thing we need to run |
| `web/Dockerfile` | Recipe to package the web app | "It works on my machine" |
| `model/Dockerfile` | Recipe to package the AI runtime **and** the model | "It works on my machine" |
| `k8s/chatbot-v1.yaml` | Desired state: how many copies, health checks, front door | Unpredictable demand · Many parts, changing fast |
| `k8s/chatbot-v2.yaml` | Same, with a bigger model | Many parts, changing fast (safe upgrades) |

---

## Stop 1: The app (`web/server.py`): ~45 s

**Open** `web/server.py`, show **lines 1–14** (the description at the top).

**Say:**
- "This is a completely normal web app: about 180 lines of Python. It serves a chat page and, when you ask something,
  it **passes your question to the AI model** and streams the answer back."
- Jump to **line 24** (`OLLAMA_URL = … "http://localhost:11434"`): "Notice it doesn't contain the AI. It *calls* it, at
  an address. The AI is a separate program."
- Jump to **lines 131–143**: "This is the whole AI call: the model name, a system prompt and your message, sent over HTTP."

**The problem to land:** "To run this on *your* laptop you'd need the right Python version, then install Ollama, then
download the right model, then hope the versions match mine. That's problem 1: *it works on my machine*."

---

## Stop 2: Containerize the web app (`web/Dockerfile`): ~1 min

**Open** `web/Dockerfile`, highlight **lines 7–25**. Read the numbered comments; each is one step.

**Say (walk down the file):**
1. `FROM python:3.12-slim`: "Start from an image that **already has Python 3.12**. No 'please install Python' step."
2. `WORKDIR /app`: "Work in this folder inside the image."
3. `COPY server.py index.html ./`: "Put our code in."
4. `ENV …`: "Default settings. Note `OLLAMA_URL`: where to find the AI. We can change it when we run, without rebuilding."
5. `USER nobody`: "Don't run as root. Good habit."
6. `CMD ["python", "server.py"]`: "What to run when the container starts."

**Link to the deck:** "Same pattern as the Node.js Dockerfile we saw: `FROM` → `WORKDIR` → `COPY` → `CMD`. Six instructions,
and the web app now runs the same everywhere."

---

## Stop 3: Containerize the AI (`model/Dockerfile`): ~1 min

**Open** `model/Dockerfile`, highlight **lines 11–32**.

**Say:**
- **Line 12**, `FROM ollama/ollama`: "We didn't build an AI runtime ourselves. Its makers already containerized it. We just
  start from their image. That's the power of base images and registries."
- **Line 15**, `ARG MODEL=qwen2.5:0.5b`: "Which model to put in. Same recipe builds v1 (small) and v2 (bigger)."
- **Lines 23–28**, the `RUN` step, **the key point**:
  "During `docker build`, we start Ollama for a moment and **download the model *into the image***. So the AI, the
  runtime and the model weights are now **one file**. Anyone who runs this image gets exactly the same model. No
  separate downloads, no version drift, and it even works offline."
- **Line 27**, `ollama cp … demo-model`: "We give it a fixed nickname, so the web app never needs to know which model it is.
  Swapping the AI = swapping the image."

**Land it:** "Two Dockerfiles. Problem 1 solved: this runs the same on my laptop, yours, a lab server or the cloud."

**Bridge:** "But one copy on one laptop isn't a product. What if it crashes, 1,000 users arrive, or we want a better
model? That's where Kubernetes comes in, and all we give it is **one file**."

---

## Stop 4: Run it on Kubernetes (`k8s/chatbot-v1.yaml`): ~1.5 min

**Open** `k8s/chatbot-v1.yaml`. **Say first:** "This file isn't a list of steps. It describes **what we want**, and
Kubernetes keeps making it true. It has two parts: a **Deployment** and a **Service**."

Walk these lines (each one ties to a problem):

| Line(s) | Point at | Say | Problem |
|---|---|---|---|
| **19** | `replicas: 2` | "Always keep 2 copies. One crashes, Kubernetes starts another: self-healing. Need more? Change the number." | Unpredictable demand |
| **23–27** | `strategy: RollingUpdate`, `maxUnavailable: 0` | "When we upgrade, replace pods one at a time and never drop below 2. Zero downtime." | Many parts, changing fast |
| **38** and **52** | `- name: model` / `- name: web` | "Each copy is a **Pod with two containers**: our two images, side by side. Same pod = they talk over `localhost`, and they're started, scaled and replaced together." | (Pods slide) |
| **44–47** | `resources: requests` | "Each pod says what it needs. The scheduler uses this to pick a machine with room. That's how a cluster shares hardware, GPUs included." | Costly GPUs |
| **57** | `env:` | "Settings passed in, not baked into the image: same image, different config." | |
| **70–75** | `readinessProbe` | "Don't send users to a pod until its model is loaded." | Unpredictable demand |
| **87–98** | `kind: Service`, `type: LoadBalancer` | "One front door at localhost:8081. It spreads users across whichever pods are ready." | Unpredictable demand |

**Then 15 seconds each:**
- **`k8s/chatbot-v2.yaml`**: (right-click → *Compare with selected* against v1, or just say it) "Version 2 is the same
  file. Only the image (`demo-llm:v2`, the bigger model) and the version labels change. Apply it and Kubernetes upgrades with no downtime."

---

## Close: ~15 s

**Say:** "So that's a real GenAI app: **our code + 2 Dockerfiles + 1 YAML file.** Docker made it portable; Kubernetes
keeps it running, scaled and up to date. Now let's watch it actually do that."

→ Switch to the terminal and start **`DEMO-SCRIPT.md`, Part 1**.

---

### If a learner asks…

| Question | Short answer |
|---|---|
| "Why two containers instead of one?" | Separate jobs, separate images: you can update the web app without touching the AI image, and reuse the AI image elsewhere. They share a Pod because they always go together here. |
| "Why is the model *inside* the image? Isn't that huge?" | It makes the image big (GBs), but every copy is guaranteed identical and starts without internet. Many teams instead store models on shared storage and mount them; that's a trade-off you'll meet later. |
| "Is this how ChatGPT works?" | Same building blocks (containers, Kubernetes, inference servers), at enormously bigger scale and with many more services. |
