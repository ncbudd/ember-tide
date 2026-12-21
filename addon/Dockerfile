ARG BUILD_FROM
FROM $BUILD_FROM

LABEL io.hass.type="addon" \
      io.hass.arch="aarch64|amd64"

# Start as root so run.py can fix /data ownership, then drop to uid/gid 1000.
USER root
COPY run.py /run.py
CMD ["python", "/run.py"]
