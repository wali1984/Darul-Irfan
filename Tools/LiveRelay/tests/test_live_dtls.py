"""The relay's WebRTC handshake stays DTLS 1.2 and its first flight fits the
one 1,500-byte read aiortc sends, whatever OpenSSL the install brought; and
two peers in this process (host candidates only - no SFU, no listeners)
connect. With OpenSSL 4.1 and no cap the first flight is 1,656 bytes and
the two peers sit "connecting".

    python tests/test_live_dtls.py            (prints "0 failure(s)")"""

from __future__ import annotations

import asyncio
import importlib
import struct
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parents[1] / "relay"
sys.path.insert(0, str(HERE))
import live_client  # noqa: E402
from aiortc import RTCConfiguration, RTCPeerConnection, rtcdtlstransport  # noqa: E402
from aiortc.mediastreams import AudioStreamTrack  # noqa: E402
from OpenSSL import SSL  # noqa: E402

failures = 0


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS  " if ok else "FAIL  ") + what)
    failures += 0 if ok else 1


def first_flight() -> bytes:
    certificate = rtcdtlstransport.RTCCertificate.generateCertificate()
    connection = SSL.Connection(certificate._create_ssl_context(srtp_profiles=rtcdtlstransport.SRTP_PROFILES), None)
    connection.set_connect_state()
    try:
        connection.do_handshake()
    except SSL.WantReadError:
        pass
    return connection.bio_read(65536)


def offers_dtls13(flight: bytes) -> bool:
    """The ClientHello's supported_versions extension names DTLS 1.3 (fefc)."""
    body, i = b"", 0
    while i + 13 <= len(flight):
        length = struct.unpack(">H", flight[i + 11:i + 13])[0]
        body += flight[i + 13 + 12:i + 13 + length]
        i += 13 + length
    p = 34
    p += 1 + body[p]
    p += 1 + body[p]
    p += 2 + struct.unpack(">H", body[p:p + 2])[0]
    p += 1 + body[p]
    end = p + 2 + struct.unpack(">H", body[p:p + 2])[0]
    p += 2
    while p + 4 <= end:
        kind, length = struct.unpack(">HH", body[p:p + 4])
        if kind == 43:
            versions = body[p + 5:p + 4 + length]
            return any(versions[k:k + 2] == b"\xfe\xfc" for k in range(0, len(versions), 2))
        p += 4 + length
    return False


async def two_peers() -> tuple[str, str, float]:
    a = RTCPeerConnection(RTCConfiguration(iceServers=[]))
    b = RTCPeerConnection(RTCConfiguration(iceServers=[]))
    a.addTrack(AudioStreamTrack())
    await a.setLocalDescription(await a.createOffer())
    await b.setRemoteDescription(a.localDescription)
    await b.setLocalDescription(await b.createAnswer())
    await a.setRemoteDescription(b.localDescription)
    start = time.time()
    while time.time() - start < 15 and not (a.connectionState == b.connectionState == "connected"):
        if "failed" in (a.connectionState, b.connectionState):
            break
        await asyncio.sleep(0.1)
    states = (a.connectionState, b.connectionState, time.time() - start)
    await a.close()
    await b.close()
    return states


print("OpenSSL:", SSL.OpenSSL_version(SSL.OPENSSL_VERSION).decode())
flight = first_flight()
check(len(flight) <= 1500, f"the first flight fits aiortc's one 1,500-byte read ({len(flight)} B)")
check(not offers_dtls13(flight), "the hello offers no DTLS 1.3")

importlib.reload(live_client)
wrapped = rtcdtlstransport.RTCCertificate._create_ssl_context
check(getattr(wrapped, "dtls_capped", False) and len(first_flight()) == len(flight),
      "loading live_client again leaves one cap (same first flight)")

offerer, answerer, took = asyncio.run(two_peers())
check(offerer == answerer == "connected", f"two peers connect ({offerer}/{answerer} after {took:.1f} s)")

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
