# The published multi-arch server image (amd64 and arm64); Home Assistant builds this on the device for its own CPU.
# The tag must equal `version` in config.yaml, and must be a release whose image has finished publishing
# (docs/PUBLISHING.md, step 5). Named here rather than in build.yaml, which Supervisor deprecated in 2026.12.
FROM ghcr.io/ncbudd/ember-tide:0.1.46

LABEL io.hass.type="addon" \
      io.hass.arch="aarch64|amd64"

# Start as root so run.py can fix /data ownership, then drop to uid/gid 1000.
USER root
COPY run.py /run.py
CMD ["python", "/run.py"]
