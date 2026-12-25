"""The access log leaves out the container's own health check, and nothing else."""

import logging

import pytest

from embertide.__main__ import QuietHealthcheck


def line(client, path, status=200):
    return logging.LogRecord("uvicorn.access", logging.INFO, __file__, 1, '%s - "%s %s HTTP/%s" %d',
                             (client, "GET", path, "1.1", status), None)


@pytest.mark.parametrize("client, path, status, kept", [
    ("127.0.0.1:5123", "/healthz", 200, False),
    ("::1:5123", "/healthz", 200, False),
    ("127.0.0.1:5123", "/healthz", 500, True),
    ("192.168.1.9:5123", "/healthz", 200, True),
    ("127.0.0.1:5123", "/api/state", 200, True),
])
def test_only_the_local_health_check_is_left_out(client, path, status, kept):
    assert QuietHealthcheck().filter(line(client, path, status)) is kept
