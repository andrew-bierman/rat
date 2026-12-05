#!/bin/bash
# Runs the real Rex Lua/split/launcher path with a terminal-app argv recorder.
# Usage: scripts/test-terminal-app-panel.sh /absolute/path/to/built/Rat
set -euo pipefail
umask 077
[[ $# == 1 && $1 == /* && -x $1 ]] || { echo "Pass the absolute path to the built Rat executable." >&2; exit 2; }
repo=$(cd -P "$(dirname "$0")/.." && pwd)
rex_bin=$(command -v rex)
python_bin=$(command -v python3)
root=$(mktemp -d /private/tmp/rat-ta.XXXXXX)
server_pid=
cleanup() {
  if [[ -n $server_pid ]]; then
    kill -TERM "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf -- "$root"
}
trap cleanup EXIT
mkdir -p "$root/Rat Fixture.app/Contents/MacOS" "$root/home" "$root/xdg"
bundle="$root/Rat Fixture.app"
rat="$bundle/Contents/MacOS/Rat"
cp "$1" "$rat"
cp "$repo/scripts/Info.plist" "$bundle/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.andrewbierman.rat.fixture.$(uuidgen)" "$bundle/Contents/Info.plist"
endpoint="unix://$root/rex.sock"
cp "$repo/rex/rat_terminal_app.lua" "$root/rat_terminal_app.lua"
cat > "$root/fixture host" <<HOST
#!/bin/bash
[[ "\$REX_SERVER" == "$endpoint" ]]
printf '%s\\0' "\$@" > "$root/host-argv"
printf 'fixture host reached\\n'
exec /bin/sleep 30
HOST
chmod 700 "$root/fixture host"
"$python_bin" - "$root" "$endpoint" "$rex_bin" "$rat" <<'PY'
import json
import pathlib
import sys

root, endpoint, rex, rat = sys.argv[1:]
root = pathlib.Path(root)
config = {
    "terminalApp": str(root / "fixture host"), "rex": rex, "endpoint": endpoint,
    "ownerRoot": str(root / "owners"), "ownerBinary": "/usr/bin/true",
    "agent": ["/usr/bin/true"], "workingDirectory": str(root),
}
config_path = root / "panel config.json"
config_path.write_text(json.dumps(config))
bad_config = dict(config, terminalApp=str(root / "missing"))
(root / "bad config.json").write_text(json.dumps(bad_config))
wrong_server = dict(config, endpoint=f"unix://{root}/missing.sock")
(root / "wrong server.json").write_text(json.dumps(wrong_server))
(root / "init.lua").write_text(
    'require("rat_terminal_app"){rat=' + json.dumps(rat) +
    ',panel_config=' + json.dumps(str(config_path)) + '}\n'
)
PY

isolated() {
  env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root" XDG_CONFIG_HOME="$root/xdg" "$@"
}
rx() {
  isolated "$rex_bin" --autostart=false -S "$endpoint" "$@"
}
(exec env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root" XDG_CONFIG_HOME="$root/xdg" \
  "$rex_bin" --autostart=false server run --listen "$endpoint" --socket-mode 0600 \
  --state-dir "$root/state" --restore=false --config "$root/init.lua" --no-fs) > "$root/server.log" 2>&1 &
server_pid=$!
for ((attempt=0; attempt<60; attempt++)); do
  [[ -S $root/rex.sock ]] && break
  kill -0 "$server_pid" 2>/dev/null || { cat "$root/server.log"; exit 1; }
  sleep .1
done
[[ -S $root/rex.sock ]]
identity=$(rx whoami --json)
if ! jq -e --arg endpoint "$endpoint" --argjson pid "$server_pid" \
  '.endpoint==$endpoint and .pid==$pid and .session_count==0' <<< "$identity" >/dev/null; then
  jq '{endpoint,pid,session_count}' <<< "$identity" >&2
  cat "$root/server.log" >&2
  exit 1
fi
created=$(rx new Rat-fixture --shell=none --json -- /bin/sleep 120)
sid=$(jq -er '.session_id' <<< "$created")
anchor=$(jq -er '.initial_windows[0].block_ids[0]' <<< "$created")

assert_pane() {
  local block=$1 expected=$2 output
  for ((attempt=0; attempt<60; attempt++)); do
    output=$(rx capture -s "$sid" -b "$block" --trim --unwrap)
    if [[ $output == *"$expected"* ]]; then return; fi
    sleep .1
  done
  printf 'Expected %s, got:\n%s\n' "$expected" "$output" >&2
  return 1
}
doctor=$(rx split -s "$sid" -b "$anchor" --keep-open --json -- "$rat" terminal-app-doctor "$root/bad config.json")
assert_pane "$(jq -er '.block_ids[0]' <<< "$doctor")" 'Configure the absolute path'
[[ ! -e $root/host-argv ]]
echo "PASS: doctor rejected the missing host before execution"
wrong_server=$(rx split -s "$sid" -b "$anchor" --keep-open --json -- "$rat" terminal-app-doctor "$root/wrong server.json")
assert_pane "$(jq -er '.block_ids[0]' <<< "$wrong_server")" 'configured local Rex server'
[[ ! -e $root/host-argv ]]
echo "PASS: doctor rejected a pane outside the configured socket"

verify_action() {
  local mode=$1 result pane
  shift
  result=$(rx do -s "$sid" -b "$anchor" "rat_terminal_app_$mode" "$@" --json)
  pane=$(jq -er '.block_ids[0]' <<< "$result")
  assert_pane "$pane" 'fixture host reached'
  "$python_bin" - "$root/host-argv" "$mode" "$bundle" "$root/panel config.json" <<'PY'
import base64
import hashlib
import json
import pathlib
import sys

receipt, mode, app, config = sys.argv[1:]
open_cmd, window, title, keep, bundle, separator, argument = (
    pathlib.Path(receipt).read_text().rstrip("\0").split("\0")
)
assert (open_cmd, window, keep, bundle, separator) == ("open", "--window", "--keep-running", app, "--")
flag, encoded = argument.split("=", 1)
launch = json.loads(base64.b64decode(encoded))
assert base64.b64decode(launch["configurationDigest"]) == hashlib.sha256(pathlib.Path(config).read_bytes()).digest()
request = launch["request"]
assert flag == "--rat-terminal-app" and title == "Rat Panel " + request["token"].upper()
assert request["configuration"] == config
if mode == "new":
    assert request["mode"] == {"new": {}}
else:
    assert request["mode"] == {"reopen": {
        "owner": "exact-owner", "session": "session:exact", "block": "block:exact", "acp": "acp id & literal"
    }}
PY
  rm -- "$root/host-argv"
  echo "PASS: Rex $mode action delivered its exact request and title to the host fixture"
}
verify_action new
verify_action reopen owner=exact-owner session=session:exact block=block:exact 'acp=acp id & literal'
rx client ls --json | jq -e '[.clients[]|select(.info.kind=="app")]|length==0' >/dev/null
echo "GUI receipt: private Rex socket was verified and had zero app clients; no native window or pixels exercised"
