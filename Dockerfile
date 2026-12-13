FROM ubuntu:24.04

ARG WHISPER_VERSION=20250625
# Set to "cpu" to install CPU-only PyTorch wheels (~3.5 GB image instead of ~13 GB)
ARG TORCH_VARIANT=cuda

LABEL org.opencontainers.image.title="openai-whisper-docker" \
      org.opencontainers.image.description="Unofficial Docker image for OpenAI Whisper ASR. Not affiliated with or endorsed by OpenAI." \
      org.opencontainers.image.source="https://github.com/manzolo/openai-whisper-docker" \
      org.opencontainers.image.licenses="MIT"

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y \
    python3 \
    python3-pip \
    python3-venv \
    ffmpeg \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

RUN if [ "$TORCH_VARIANT" = "cpu" ]; then \
      pip install --break-system-packages torch --index-url https://download.pytorch.org/whl/cpu; \
    fi

RUN pip install --break-system-packages openai-whisper==${WHISPER_VERSION}

# Any user can run the image (docker run --user "$(id -u):$(id -g)"), so that the
# transcripts belong to whoever launched it. A user without a passwd entry gets HOME=/
# from Docker: HOME is fixed here so that the model cache stays at /root/.cache/whisper,
# the path documented since the first release.
ENV HOME=/root
RUN mkdir -p /root/.cache/whisper \
    && chmod 755 /root \
    && chmod 1777 /root/.cache /root/.cache/whisper

WORKDIR /app

CMD ["whisper"]
