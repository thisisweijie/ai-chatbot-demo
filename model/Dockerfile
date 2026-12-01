# =====================================================================
#  Container image for the AI MODEL
#  = the model runtime (Ollama) + the model itself, packaged in ONE image.
#  This is the fix for "it works on my machine": nothing to install separately.
#
#  Build v1 (small, fast):  docker build -t demo-llm:v1 --build-arg MODEL=qwen2.5:0.5b model/
#  Build v2 (bigger model): docker build -t demo-llm:v2 --build-arg MODEL=qwen2.5:1.5b model/
# =====================================================================

# 1. Start from the official Ollama image: a ready-made runtime for language models
ARG OLLAMA_TAG=latest
FROM ollama/ollama:${OLLAMA_TAG}

# 2. Which model to bake in (one Dockerfile builds both v1 and v2)
ARG MODEL=qwen2.5:0.5b

# 3. Keep model files in /models inside the image; listen on port 11434
ENV OLLAMA_MODELS=/models \
    OLLAMA_HOST=0.0.0.0:11434

# 4. At BUILD time: start Ollama briefly, download the model INTO the image,
#    and give it a fixed name "demo-model" so the web app never needs to know which one it is.
RUN set -e; \
    (ollama serve >/tmp/ollama-build.log 2>&1 &); \
    for i in $(seq 1 60); do ollama list >/dev/null 2>&1 && break; sleep 1; done; \
    ollama pull "${MODEL}"; \
    ollama cp "${MODEL}" demo-model; \
    ollama list

# 5. Label + port. No CMD needed: the base image already starts the server ("ollama serve")
LABEL demo.model="${MODEL}"
EXPOSE 11434
