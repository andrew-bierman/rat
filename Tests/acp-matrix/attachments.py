"""Synthetic payloads and owner checks for real-harness provider fixtures."""
import base64
import json
import struct
import zlib

PROMPT = "inspect matrix attachments"
CONTEXT = "matrix embedded text marker"
REFERENCE = "matrix-reference.txt"
LINK_CONTENTS = "synthetic linked file"


def png():
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    data = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"\x00\x12\x34\x56")) + chunk(b"IEND", b""))
    return base64.b64encode(data).decode()


IMAGE = png()


def observe(provider, payload):
    latest = next((item for item in reversed(payload) if item.get("role") == "user"), {})
    text = json.dumps(latest)
    if PROMPT in text:
        provider.link_bytes_seen |= LINK_CONTENTS in text
        provider.attachments_seen.update(
            key for key, marker in [("image", IMAGE), ("embeddedContext", CONTEXT), ("resourceLink", REFERENCE)]
            if marker in text and (key != "image" or "image/png" in text)
        )


def check(root, work, provider, owner_call, request, *, missing=(), linked_contents=False):
    binding = owner_call(root, "discover")
    caps = binding["prompt_capabilities"]
    assert caps["audio"] is False, caps
    assert caps["resourceLink"] is True, caps
    before = owner_call(root, "replay", cursor=0)["cursor"]
    with request(root, "submit", text="unsupported audio fixture",
                 attachments=[{"type": "audio", "data": "AA==", "mimeType": "audio/wav"}]) as response:
        assert "unknown variant" in json.load(response)["error"]
    assert owner_call(root, "replay", cursor=0)["cursor"] == before

    reference = work / REFERENCE
    reference.write_text(LINK_CONTENTS)
    blocks = {
        "image": {"type": "image", "mimeType": "image/png", "data": IMAGE},
        "embeddedContext": {"type": "resource", "uri": (work / "embedded.txt").as_uri(),
                            "text": CONTEXT},
        "resourceLink": {"type": "resource_link", "uri": reference.as_uri(), "name": REFERENCE, "size": reference.stat().st_size},
    }
    for key, block in blocks.items():
        if not caps[key]:
            with request(root, "submit", text="unsupported attachment fixture", attachments=[block]) as response:
                assert "does not support" in json.load(response)["error"]
            assert owner_call(root, "replay", cursor=0)["cursor"] == before
    accepted = [value for key, value in blocks.items() if caps[key]]
    provider.attachments_seen = set()
    provider.link_bytes_seen = False
    assert owner_call(root, "submit", text=PROMPT, attachments=accepted) == {"cursor": before + 1}
    turn = owner_call(root, "replay", cursor=before, rich=True)["turns"][0]
    assert turn["prompt"] == PROMPT
    replay = turn["content"]["prompt"]
    assert [block["type"] for block in replay] == [block["type"] for block in accepted], replay
    for block in replay:
        if block["type"] == "image":
            assert block["data"] == IMAGE and block["mimeType"] == "image/png"
        elif block["type"] == "resource":
            assert block["resource"]["text"] == CONTEXT and block["resource"]["mimeType"] == "text/plain"
        elif block["type"] == "resource_link":
            assert block["uri"] == reference.as_uri() and block["size"] == reference.stat().st_size
    expected = {key for key in blocks if caps[key]} - set(missing)
    assert provider.attachments_seen == expected, (caps, provider.attachments_seen, expected)
    if linked_contents:
        assert provider.link_bytes_seen, "provider fixture did not see the linked file contents"
    print(f"PASS attachment replay and provider payload checks: {', '.join(sorted(expected))}", flush=True)
    for key in missing:
        print(f"LIMIT: {key} advertised and replayed, but the provider fixture saw no matching payload", flush=True)
