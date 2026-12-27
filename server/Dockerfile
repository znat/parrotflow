# ParrotFlow without the Mac: the released app's own code, its models, and a key in front.
# Build from the root of the repository: docker build -f server/Dockerfile -t parrotflow-server .
FROM python:3.12-slim-bookworm AS models
RUN pip install --no-cache-dir onnx==1.24.0 numpy gguf==0.19.0
COPY server/models.py server/parakeet.py server/qwen_gguf.py server/judge_gguf.py /
# app: the numbers the Mac app runs. int8: 2 GB less.
ARG PARAKEET=app
RUN python /models.py /models --parakeet ${PARAKEET}

FROM swift:6.4.4-noble AS build
RUN apt-get update && apt-get install -y --no-install-recommends python3 curl ca-certificates && rm -rf /var/lib/apt/lists/*
ARG APP=v0.21.0
RUN mkdir /app && curl -sSfL "https://github.com/znat/parrotflow/archive/${APP}.tar.gz" | tar xz -C /app --strip-components 1
COPY windows-core /repo/windows-core
COPY server/assemble.py server/Package.swift /repo/server/
COPY server/Modules /repo/server/Modules
COPY server/Shims /repo/server/Shims
RUN python3 /repo/server/assemble.py /app /src && cd /src \
 && swift build -c release --static-swift-stdlib && cp .build/release/ParrotFlow /ParrotFlow && strip /ParrotFlow

FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends python3 python3-pip curl ca-certificates libgomp1 espeak-ng && rm -rf /var/lib/apt/lists/* \
 && ln -s /usr/bin/python3 /usr/local/bin/python \
 && pip install --no-cache-dir --break-system-packages fastapi==0.128.0 uvicorn==0.40.0 && pip install --no-cache-dir --break-system-packages --no-deps onnxruntime==1.32.0 \
 && ln -s "$(ls /usr/local/lib/python3*/dist-packages/onnxruntime/capi/libonnxruntime.so* | head -1)" /usr/local/lib/libonnxruntime.so
ARG LLAMA=b13733
ARG TARGETARCH=amd64
RUN mkdir /llama && case "$TARGETARCH" in arm64) A=arm64 ;; *) A=x64 ;; esac \
 && curl -sSfL "https://github.com/ggml-org/llama.cpp/releases/download/${LLAMA}/llama-${LLAMA}-bin-ubuntu-${A}.tar.gz" | tar xz -C /llama --strip-components 1
COPY --from=models /models /models
# The app looks for its built-in transforms beside the source it was compiled from.
COPY --from=build /src/built-in /src/built-in
COPY --from=build /ParrotFlow /usr/local/bin/ParrotFlow
COPY server/web.py /web.py
ENV PARROTFLOW_MODELS=/models PARROTFLOW_LLAMA=/llama PARROTFLOW_ONNXRUNTIME=/usr/local/lib/libonnxruntime.so \
    PARROTFLOW_BUILT_IN=/src/built-in PARROTFLOW_CONFIG_DIR=/run/parrotflow PARROTFLOW_SETTINGS=/config LANG=C.UTF-8 PYTHONPATH=/
EXPOSE 8000
CMD ["uvicorn", "web:build", "--factory", "--host", "0.0.0.0", "--port", "8000"]
