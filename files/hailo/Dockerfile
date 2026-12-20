# hailo-ollama: runs chat models on the AI HAT+ 2 (Hailo-10H). Ollama-style API on port 8000.
FROM ubuntu:26.04
COPY debs /tmp/debs
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libssl3t64 curl \
    && apt-get install -y --no-install-recommends /tmp/debs/hailort_5.1.1_arm64.deb /tmp/debs/hailo_gen_ai_model_zoo_5.1.1_arm64.deb \
    && rm -rf /var/lib/apt/lists/* /tmp/debs
ENV XDG_DATA_HOME=/data XDG_CONFIG_HOME=/config
VOLUME ["/data"]
EXPOSE 8000
HEALTHCHECK --interval=60s --timeout=10s CMD curl -fs http://localhost:8000/api/version || exit 1
CMD ["hailo-ollama"]
