"""Asks a load balancer from inside its VPC, and returns what it answered.

The event has url, the address of a listener, and host, the name that the request is for. path is / unless
given. A redirect is returned and not followed. The certificate that the listener shows has to be the one
in CERTIFICATE, and has to be for that host.
"""

import http.client
import ipaddress
import os
import socket
import ssl
from urllib.parse import urlsplit


def handler(event, context):
    url = urlsplit(event["url"])
    host = event["host"]
    port = url.port or {"http": 80, "https": 443}[url.scheme]

    connection = http.client.HTTPConnection(host, port)
    connection.sock = socket.create_connection((url.hostname, port), timeout=5)
    address = connection.sock.getpeername()[0]
    tls = None
    if url.scheme == "https":
        trust = ssl.create_default_context(cadata=os.environ["CERTIFICATE"])
        connection.sock = trust.wrap_socket(connection.sock, server_hostname=host)
        tls = connection.sock.version()

    connection.request("GET", event.get("path", "/"), headers={"Host": host})
    answer = connection.getresponse()
    body = answer.read().decode()
    connection.close()
    return {
        "status": answer.status,
        "body": body,
        "headers": {name.lower(): value for name, value in answer.getheaders()},
        "private": ipaddress.ip_address(address).is_private,
        "tls": tls,
    }
