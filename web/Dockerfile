# =====================================================================
#  Container image for the WEB APP (chat page + gateway)
#  Build:  docker build -t demo-web:v1 web/
# =====================================================================

# 1. Start from an official image that already has Python 3.12 installed
FROM python:3.12-slim

# 2. Work inside the /app folder in the image
WORKDIR /app

# 3. Copy our code into the image (no pip install needed: standard library only)
COPY server.py index.html ./

# 4. Default settings (can be overridden at run time with -e or in Kubernetes YAML)
ENV PYTHONUNBUFFERED=1 \
    PORT=8080 \
    OLLAMA_URL=http://localhost:11434

# 5. Don't run as root (good security habit)
USER nobody

# 6. Document the port, and say what runs when the container starts
EXPOSE 8080
CMD ["python", "server.py"]
