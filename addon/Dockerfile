# The published multi-arch server image (amd64 and arm64); Home Assistant builds this on the device for its own CPU.
# The tag must equal `version` in config.yaml, and must be a release whose image has finished publishing
# (docs/PUBLISHING.md, step 5). Named here rather than in build.yaml, which Supervisor deprecated in 2026.12.
FROM ghcr.io/ncbudd/ember-tide:0.1.46

LABEL io.hass.type="addon" \
      io.hass.arch="aarch64|amd64"

# Start as root only so run.py can hand /data to uid/gid 1000 (Supervisor creates it owned by root); run.py then starts
# the server through setpriv as 1000:1000 with no groups, so nothing runs as root after startup.
# trivy:ignore:DS-0002
# nosemgrep: dockerfile.security.last-user-is-root.last-user-is-root -- root only for the chown above, then dropped
USER root
COPY run.py /run.py
CMD ["python", "/run.py"]
