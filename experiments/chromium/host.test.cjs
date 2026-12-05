const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const { mkdtempSync, rmSync, writeFileSync } = require("node:fs");
const { join } = require("node:path");
const { tmpdir } = require("node:os");
const { test } = require("node:test");
const { mount } = require("./host.cjs");

test("host pins the owner and only replays for its bundled main frame", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "rat-panel-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const owner = join(dir, "owner");
  const acp = join(dir, "acp");
  const location = {
    endpoint: "unix:///synthetic/rex.sock", host_id: "fixture",
    session_id: "session:fixture", block_id: "block:owner",
  };
  writeFileSync(acp, "fixture-chat");
  writeFileSync(owner, `#!/bin/sh
[ "$1" = '${dir}' ] && [ "$2" = request ] || exit 81
case "$(cat)" in
  '{"op":"discover"}')
    printf '{"version":1,"rex":%s,"acp_session_id":"%s"}\\n' '${JSON.stringify(location)}' "$(cat '${acp}')" ;;
  '{"op":"replay","cursor":0}') printf '%s\\n' '{"cursor":1,"turns":[{"prompt":"synthetic prompt","reply":"synthetic reply"}]}' ;;
  '{"op":"replay","cursor":1}') printf '%s\\n' '{"cursor":1,"turns":[]}' ;;
  *) exit 82 ;;
esac
`, { mode: 0o700 });
  const contents = new EventEmitter();
  const frame = {};
  contents.mainFrame = frame;
  contents.setWindowOpenHandler = () => {};
  contents.ipc = { handle: (channel, handler) => {
    assert.equal(channel, "rat:replay");
    contents.invoke = handler;
  } };
  contents.loadURL = async (url) => { frame.url = url; };

  const rexLocation = join(dir, "location");
  writeFileSync(join(dir, "rex"), `#!/bin/sh
[ "$#" = 7 ] && [ "$*" = '--autostart=false --timeout 3s -S ${location.endpoint} whoami --json' ] || exit 83
cat '${rexLocation}'
`, { mode: 0o700 });
  const originalEnvironment = { ...process.env };
  for (const [key, value] of Object.entries({
    PATH: dir + ":/bin", REX_SERVER: location.endpoint, REX_BLOCK: "block:presenter",
  })) {
    process.env[key] = value;
    t.after(() => {
      if (key in originalEnvironment) process.env[key] = originalEnvironment[key];
      else delete process.env[key];
    });
  }

  const options = { owner, directory: dir };
  const presenter = { ...location, block_id: process.env.REX_BLOCK };
  writeFileSync(rexLocation, JSON.stringify({ ...presenter, session_id: "session:other" }));
  await assert.rejects(mount(contents, options), /same Rex session/);
  writeFileSync(rexLocation, JSON.stringify(location));
  await assert.rejects(mount(contents, options), /did not confirm/);
  process.env.REX_BLOCK = location.block_id;
  await assert.rejects(mount(contents, options), /separate Rex block/);
  process.env.REX_BLOCK = presenter.block_id;
  writeFileSync(rexLocation, JSON.stringify(presenter));
  await mount(contents, options);
  await assert.rejects(contents.invoke({ senderFrame: { url: frame.url } }, 0), /Untrusted/);
  await assert.rejects(contents.invoke({ senderFrame: frame }, { op: "submit" }), /Invalid Rat replay cursor/);
  assert.deepEqual(await contents.invoke({ senderFrame: frame }, 0), {
    session: "session:fixture", cursor: 1, turns: [{ prompt: "synthetic prompt", reply: "synthetic reply" }],
  });
  assert.deepEqual(await contents.invoke({ senderFrame: frame }, 1), { session: "session:fixture", cursor: 1, turns: [] });
  writeFileSync(acp, "different-chat");
  await assert.rejects(contents.invoke({ senderFrame: frame }, 1), /binding changed/);
});
