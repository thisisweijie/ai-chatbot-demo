# Run of show: "Your AI app, anywhere" live demo (~11.5 min)

The demo replays the **four AI problems from slide 13**, live, on a real LLM chatbot:

| Part | Problem from slide 13 | What learners see | Time |
|---|---|---|---|
| 1 | "It works on my machine" | An LLM packaged in one image, running offline with plain Docker | 3 min |
| 2 | (deploy) | Same images deployed to Kubernetes from one YAML file | 2 min |
| 3 | Demand is unpredictable | Load balancing across pods, then scaling 2 → 3 | 2 min |
| 4 | Demand is unpredictable (crashes) | Kill a pod: traffic keeps flowing, Kubernetes replaces it | 1.5 min |
| 5 | Many parts, changing fast | Rolling update to a bigger model with no downtime, then rollback | 3 min |

> **Before you start:** images built with `scripts/prep.sh` (or `prep.ps1`) the day before, Docker Desktop running with
> Kubernetes enabled, terminal font size 18+, a browser window ready. Optional: a **second terminal** running
> `kubectl get pods -w` side by side with the browser, which makes parts 3–5 much more visual.
>
> Run every command from the `ai-chatbot-demo` folder. Commands work the same in PowerShell and bash.

---

## Part 1: Docker: "It works on my machine" (3 min)

**Say:** "Remember problem 1? An AI app needs exact versions of Python, PyTorch, CUDA… Let's see how Docker fixes that."

**Show** `model/Dockerfile` (just scroll through it):

- "We start `FROM` the Ollama image. That's a model *runtime*, already packaged by its makers."
- "During the build we download the model *into the image*. So the AI and everything it needs to run are **one file** I can ship."

```bash
docker images | grep demo          # PowerShell: docker images --filter "reference=demo-*"
```

**Say:** "I built these yesterday. Two images: `demo-llm` is the AI, `demo-web` is the chat page. Now run them."

```bash
docker network create demo-net
docker run -d --name llm --network demo-net demo-llm:v1
docker run -d --name web --network demo-net -p 8080:8080 -e OLLAMA_URL=http://llm:11434 -e MODEL_LABEL=qwen2.5:0.5b demo-web:v1
```

Open **http://localhost:8080** and ask something, e.g. *"Explain a container to a 10-year-old"*.

**Point out:**
- The answer streams from a real language model running **on this laptop**. *(Optional mic-drop: turn Wi-Fi off and ask again.)*
- The badge shows `pod <random id>`: that's the container's ID (its hostname).
- "Any of you could `docker run` this same image and get exactly this. No install guide, no version mismatch."

**Clean up before Kubernetes:**

```bash
docker rm -f web llm
docker network rm demo-net
```

**Say:** "That's one copy on one laptop. But what if it crashes at 3 am? What if 1,000 people show up? What if we want a better model? Let's hand it to Kubernetes."

---

## Part 2: Deploy to Kubernetes (2 min)

**Show** `k8s/chatbot-v1.yaml`, highlighting just four things:

- `replicas: 2`: "My **desired state**: always keep 2 copies."
- The Pod has **two containers**, `model` and `web`: "Remember the Pod slide: an app and its helper packaged together, sharing a lifecycle."
- `readinessProbe`: "Don't send users to a pod until its model is loaded."
- `Service type: LoadBalancer` on port 8081: "One front door that spreads requests over the pods."

```bash
kubectl apply -f k8s/chatbot-v1.yaml
kubectl get pods -w          # wait until both show READY 2/2, then Ctrl+C
```

Open **http://localhost:8081** (note: **8081** now) and ask a question. The badge now shows a real pod name like `chatbot-6d9f…-x7k2p`.

---

## Part 3: Load balancing + scaling: "Demand is unpredictable" (2 min)

Click **Send 20 requests** in the right panel.

**Say:** "Twenty requests, split across **two pods**. Users don't know or care which one answers."

**Say:** "Now a product launch: traffic triples. Watch."

```bash
kubectl scale deployment chatbot --replicas=3
kubectl get pods -w          # new pod appears: 0/2 → 1/2 (loading model) → 2/2 READY. Ctrl+C
```

Click **Reset**, then **Send 20 requests** again: three bars now.

**Point out:** while the new pod was loading its model it was *not* getting traffic. That's the readiness probe.

> **Autoscaling link:** "Here I typed the number. In production, a HorizontalPodAutoscaler changes it automatically based on load."

---

## Part 4: Self-healing (1.5 min)

Click **▶ Live traffic**: a request every 250 ms, each square coloured by the version that answered.

**Say:** "Let's simulate a crash. I'm going to kill a pod."

```bash
kubectl get pods
kubectl delete pod <one-of-the-chatbot-pod-names>
kubectl get pods -w          # one Terminating, a brand-new one ContainerCreating → Running. Ctrl+C
```

**Point out:**
- The live traffic keeps going: the other pods carry it. *(You may see one or two red squares for requests that were mid-flight on the killed pod. Be honest about it: "Real systems add retries for that.")*
- "Pods seen" shows the dead pod drop out and a **new name** appear.
- "Nobody told Kubernetes to start a new one. Desired state was 3, actual was 2, so it fixed it."

---

## Part 5: Rolling update to a better model: "Many parts, changing fast" (3 min)

Keep **Live traffic** running (click **Reset** to clear the strip).

**Say:** "A better model just came out. Let's upgrade, **with users on the system**."

Show the difference between the two files (or just say it): only the model image (`demo-llm:v2` = qwen2.5:1.5b, about 3× bigger), the version label and the memory request changed.

```bash
kubectl apply -f k8s/chatbot-v2.yaml
kubectl rollout status deployment/chatbot
```

**Point out on screen:**
- The strip turns from **blue (v1)** to **purple (v2)** gradually: new pods come up and get traffic only once ready, old pods are removed one at a time. The ✅ counter keeps climbing.
- The file says `replicas: 2`, so we're back to 2 pods. "The YAML is the source of truth."

Ask the **same question again** in the chat: the badge now says **v2 · qwen2.5:1.5b**. Compare the answer quality (and speed: a bigger model is slower on CPU; that's the trade-off GPUs fix).

**"Oops, the new model misbehaves." Roll back:**

```bash
kubectl rollout history deployment/chatbot
kubectl rollout undo deployment/chatbot
kubectl rollout status deployment/chatbot
```

The strip turns back to blue, again without an outage.

---

## Wrap (30 s)

**Say:** "Three problems, three fixes, all live:
1. **It works on my machine:** Docker put an AI model and everything it needs into one image that runs anywhere.
2. **Unpredictable demand:** Kubernetes spread the traffic, scaled up, and healed itself when a pod died.
3. **Many parts, changing fast:** we upgraded the model with zero downtime, and rolled it back.

Everything you'll practise in the online modules is what made this work."

**Clean up afterwards:** `bash scripts/cleanup.sh` (PowerShell: `kubectl delete -f k8s/`).

---

## If something goes wrong live

| Symptom | Quick fix |
|---|---|
| Pods stuck `Pending`, describe says *Insufficient memory* | Docker Desktop needs more RAM (see README). In the moment: `kubectl scale deployment chatbot --replicas=2` |
| `ErrImageNeverPull` / `ImagePullBackOff` | Kubernetes can't see your local images. See README → "kind mode" |
| http://localhost:8081 doesn't load | `kubectl get svc chatbot` (EXTERNAL-IP should be `localhost`). Fallback: `kubectl port-forward svc/chatbot 8081:8081` (works, but everything then goes to one pod, so skip the "20 requests" bit) |
| Port 8080 already in use (Part 1) | Use `-p 8090:8080` and open http://localhost:8090 |
| Answers very slow | It's CPU-only. Use short questions. v2 is slower than v1, which is itself a talking point |
| New pod stays `1/2` for a while | Model is loading into memory (normal, ~5–30 s on CPU). It turns `2/2` when ready |
