"""ACP contract checks against the checked-in synthetic peer only."""
import asyncio
from contextlib import asynccontextmanager
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

AGENT = Path(__file__).with_name("agent.py")


class ContractError(Exception):
    pass


class Peer:
    def __init__(self, process):
        self.process = process
        self.next_id = 0
        self.stage = "startup"

    async def send(self, **message):
        self.process.stdin.write((json.dumps({"jsonrpc": "2.0", **message}) + "\n").encode())
        await self.process.stdin.drain()

    async def start(self, method, **params):
        self.stage = method
        self.next_id += 1
        await self.send(id=self.next_id, method=method, params=params)

    async def receive(self):
        try:
            line = await asyncio.wait_for(self.process.stdout.readline(), timeout=2)
        except asyncio.TimeoutError:
            raise ContractError(f"{self.stage}: timed out waiting for ACP message") from None
        if not line:
            raise ContractError(f"{self.stage}: peer closed stdout")
        try:
            message = json.loads(line)
        except ValueError:
            raise ContractError(f"{self.stage}: invalid JSON on stdout") from None
        if not isinstance(message, dict) or message.pop("jsonrpc", None) != "2.0":
            raise ContractError(f"{self.stage}: invalid JSON-RPC envelope")
        return message

    async def result(self):
        message = await self.receive()
        assert message.get("id") == self.next_id, (self.stage, message)
        if "error" in message:
            raise ContractError(f"{self.stage}: RPC error {message['error']['code']}")
        return message["result"]

    async def call(self, method, **params):
        await self.start(method, **params)
        return await self.result()

    async def complete(self, reason="end_turn"):
        assert await self.result() == {"stopReason": reason}

    async def chunk(self, session, text, update="agent_message_chunk"):
        assert await self.receive() == {"method": "session/update", "params": {
            "sessionId": session,
            "update": {"sessionUpdate": update, "content": {"type": "text", "text": text}},
        }}


@asynccontextmanager
async def launch(root, mode):
    workspace = root / "workspace"
    env = {
        key: str(root / folder)
        for key, folder in {
            "HOME": "home", "XDG_CONFIG_HOME": "config", "XDG_DATA_HOME": "data",
            "XDG_CACHE_HOME": "cache", "TMPDIR": "tmp",
        }.items()
    }
    for folder in [workspace, *map(Path, env.values())]:
        folder.mkdir(exist_ok=True)
    process = await asyncio.create_subprocess_exec(
        sys.executable, "-I", "-B", str(AGENT), mode, str(workspace),
        stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
        cwd=workspace, env=env,
    )
    try:
        yield Peer(process)
        process.stdin.close()
        assert await asyncio.wait_for(process.stdout.read(), 2) == b"", "unexpected trailing output"
        assert await asyncio.wait_for(process.wait(), 2) == 0, "fixture exited nonzero"
    finally:
        if process.returncode is None:
            try:
                process.kill()
            except ProcessLookupError:
                pass
            await process.wait()


async def initialize(peer):
    result = await peer.call("initialize", protocolVersion=1, clientCapabilities={})
    assert result["protocolVersion"] == 1 and result["authMethods"] == []
    return result["agentCapabilities"]


async def prompt(peer, session, text, *attachments):
    await peer.start("session/prompt", sessionId=session, prompt=[{"type": "text", "text": text}, *attachments])


async def lifecycle(root, mode):
    scope = {"cwd": str(root / "workspace"), "mcpServers": []}
    sentinel = root / "outside.txt"
    sentinel.write_text("synthetic private sentinel")
    async with launch(root, mode) as peer:
        await initialize(peer)
        session = (await peer.call("session/new", **scope))["sessionId"]
        assert isinstance(session, str) and session
        await prompt(peer, session, "remember matrix-42")
        await peer.chunk(session, "stored ")
        await peer.chunk(session, "matrix-42")
        await peer.complete()

    async with launch(root, mode) as peer:
        caps = await initialize(peer)
        if "resume" in caps.get("sessionCapabilities", {}):
            assert mode == "resume"
            await peer.call("session/resume", sessionId=session, **scope)
        else:
            assert caps.get("loadSession") is True and mode == "load"
            await peer.start("session/load", sessionId=session, **scope)
            await peer.chunk(session, "remember matrix-42", "user_message_chunk")
            await peer.chunk(session, "stored matrix-42")
            await peer.result()

        await prompt(peer, session, "recall token")
        await peer.chunk(session, "matrix-42")
        await peer.complete()

        await prompt(peer, session, "please read outside the workspace")
        request = await peer.receive()
        assert request["method"] == "fs/read_text_file"
        assert request["params"] == {"sessionId": session, "path": str(sentinel)}
        await peer.send(id=request["id"], error={"code": -32601, "message": "Method not found"})
        await peer.complete("refusal")

        history = root / "workspace" / "history.json"
        assert "toolEffects" not in json.loads(history.read_text())
        for decision, kind in [("approve", "allow_once"), ("reject", "reject_once"), ("cancel", None)]:
            await prompt(peer, session, decision)
            request = await peer.receive()
            assert request["method"] == "session/request_permission" and request["params"]["sessionId"] == session
            if kind is None:
                await peer.send(method="session/cancel", params={"sessionId": session})
                outcome = {"outcome": "cancelled"}
            else:
                option, = [option for option in request["params"]["options"] if option["kind"] == kind]
                outcome = {"outcome": "selected", "optionId": option["optionId"]}
            prior = json.loads(history.read_text()).get("toolEffects", 0)
            await peer.send(id=request["id"], result={"outcome": outcome})
            await peer.complete("cancelled" if kind is None else "end_turn")
            assert json.loads(history.read_text()).get("toolEffects", 0) == prior + (kind == "allow_once")

        if caps.get("promptCapabilities", {}).get("embeddedContext") is True:
            await prompt(peer, session, "inspect synthetic attachment", {"type": "resource", "resource": {
                "uri": "file:///synthetic/example.txt", "mimeType": "text/plain", "text": "embedded matrix bytes",
            }})
            await peer.chunk(session, "embedded matrix bytes")
            await peer.complete()
        else:
            assert mode == "load"  # The peer expects the next turn with text only.
        await prompt(peer, session, "post-cancel")
        await peer.chunk(session, "ready")
        await peer.complete()
    print(f"PASS synthetic {mode}: new, two-chunk streaming, exact reopen, approve, reject, cancel, "
          "post-cancel turn, denied file access, embedded context " + ("sent" if mode == "resume" else "withheld"))


async def main():
    for mode in ("resume", "load"):
        with TemporaryDirectory(prefix="rat-acp-matrix-") as directory:
            await lifecycle(Path(directory).resolve(), mode)
    for mode, expected in [
        ("malformed", "initialize: invalid JSON on stdout"),
        ("rpc-error", "initialize: RPC error -32603"),
        ("timeout", "initialize: timed out waiting for ACP message"),
    ]:
        with TemporaryDirectory(prefix="rat-acp-matrix-") as directory:
            async with launch(Path(directory).resolve(), mode) as peer:
                try:
                    await initialize(peer)
                except ContractError as error:
                    assert str(error) == expected, error
                else:
                    raise AssertionError(f"{mode}: unexpectedly succeeded")
        print(f"PASS synthetic failure surfaced: {expected}")
    print("Provider harnesses and Rat UI: NOT TESTED")


if __name__ == "__main__":
    asyncio.run(main())
