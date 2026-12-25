# Ember & Tide: one image, one port. Web app is built and served by the core.
# The web app is plain files, the same on every CPU, so it's built once on the build machine's own platform: building it
# under arm64 emulation made `npm ci` crawl or hang (an hour, then cancelled, on the v0.1.30 release).
# Base images are pinned by digest (Dependabot's docker updates move them); the tag stays for readability.
FROM --platform=$BUILDPLATFORM node:22-alpine@sha256:4e5e4d771c83a7427bf92fa7706b43a3bb0e0374ff2583319a4af2e46e05e694 AS web
WORKDIR /web
COPY web/package.json web/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY web/ ./
RUN npm run build

FROM python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016
LABEL org.opencontainers.image.title="Ember & Tide" \
      org.opencontainers.image.description="Local-first controller for a dual-zone mattress topper" \
      org.opencontainers.image.source="https://github.com/Ncbudd/ember-tide" \
      org.opencontainers.image.licenses="PolyForm-Noncommercial-1.0.0"
WORKDIR /app
# Debian security fixes published after the base image was built (the release scan fails on fixed HIGH/CRITICAL ones)
RUN apt-get update && apt-get upgrade -y --no-install-recommends && rm -rf /var/lib/apt/lists/*
# Run as an unprivileged user (uid/gid 1000). /data is created owned by it, so a fresh named volume just works;
# an existing bind-mounted data folder written by the old root image needs a one-time `chown -R 1000:1000` (docs/troubleshooting.md).
RUN groupadd --system --gid 1000 embertide && useradd --system --uid 1000 --gid 1000 --no-create-home embertide     && mkdir -p /data && chown embertide:embertide /data

# Dependencies first, from the hashed lock file (exact versions; any changed download fails the build), then the app
# itself without fetching anything else.
COPY core/requirements-lock.txt /tmp/requirements-lock.txt
RUN pip install --no-cache-dir --require-hashes -r /tmp/requirements-lock.txt && rm /tmp/requirements-lock.txt
COPY core/embertide /app/embertide
COPY --from=web /web/dist /app/web
ENV PYTHONPATH=/app \
    ET_WEB_DIR=/app/web \
    ET_DATA_DIR=/data \
    ET_PORT=8790
# The container runs with a read-only filesystem, so Python can't save compiled modules as it goes and would compile
# every one again at each start: do it now. (A package may ship a file meant for another Python: not a reason to fail.)
RUN python -m compileall -q /app/embertide \
    && { python -m compileall -q "$(python -c 'import sysconfig; print(sysconfig.get_path("purelib"))')" > /dev/null || true; }
USER 1000:1000
VOLUME /data
EXPOSE 8790
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 CMD python -c "import urllib.request;urllib.request.urlopen('http://localhost:${ET_PORT:-8790}/healthz')" || exit 1
CMD ["python", "-m", "embertide"]
