"""Synthetic payloads and owner checks for real-harness provider fixtures."""
import base64
import json
import struct
import zlib

PROMPT = "inspect matrix attachments"
CONTEXT = "matrix embedded text marker"
REFERENCE = "matrix-reference.txt"


def png():
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    data = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"\x00\x12\x34\x56")) + chunk(b"IEND", b""))
    return base64.b64encode(data).decode()


IMAGE = png()


def observe(provider, payload):
    text = json.dumps(payload)
    if PROMPT in text:
        provider.attachments_seen.update(
            key for key, marker in [("image", IMAGE), ("embeddedContext", CONTEXT), ("resourceLink", REFERENCE)]
            if marker in text
        )


def check(root, work, provider, owner_call, request):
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
    reference.write_text("synthetic linked file")
    blocks = {
        "image": {"type": "image", "mimeType": "image/png", "data": IMAGE},
        "embeddedContext": {"type": "resource", "uri": (work / "embedded.txt").as_uri(),
                            "text": CONTEXT},
        "resourceLink": {"type": "resource_link", "uri": reference.as_uri(), "name": REFERENCE},
    }
    for key, block in blocks.items():
        if not caps[key]:
            with request(root, "submit", text="unsupported attachment fixture", attachments=[block]) as response:
                assert "does not support" in json.load(response)["error"]
            assert owner_call(root, "replay", cursor=0)["cursor"] == before
    accepted = [value for key, value in blocks.items() if caps[key]]
    provider.attachments_seen = set()
    assert owner_call(root, "submit", text=PROMPT, attachments=accepted) == {"cursor": before + 1}
    replay = owner_call(root, "replay", cursor=before, rich=True)["turns"][0]["content"]["prompt"]
    assert [block["type"] for block in replay] == ["text"] + [block["type"] for block in accepted], replay
    print(f"ATTACHMENTS advertised={caps}, provider={sorted(provider.attachments_seen)}", flush=True)
