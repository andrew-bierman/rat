#!/bin/bash
# Verify the patched Launch Services helper with two instances of one windowless app.
set -euo pipefail
umask 077
[[ $# == 1 ]] || { echo "Pass a checkout of the pinned terminal-app revision." >&2; exit 2; }
source_repo=$(cd -P "$1" && pwd)
pin=93125b1fa8da104157c079d5d51211862f9ed689
[[ $(git -C "$source_repo" rev-parse HEAD) == "$pin" ]]
experiment=$(cd -P "$(dirname "$0")" && pwd)
fixture=$(mktemp -d /private/tmp/rat-ta-instances.XXXXXX)
trap 'rm -rf -- "$fixture"' EXIT
mkdir -p "$fixture/upstream" "$fixture/Windowless Rat Fixture.app/Contents/MacOS"
git -C "$source_repo" archive "$pin" | tar -xf - -C "$fixture/upstream"
(cd "$fixture/upstream" && git apply --unidiff-zero "$experiment/new-instance.patch")
app="$fixture/Windowless Rat Fixture.app"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Fixture</string>
<key>CFBundleIdentifier</key><string>com.andrewbierman.rat.windowless.$(uuidgen)</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
cat > "$fixture/Child.swift" <<'SWIFT'
import AppKit
import Foundation

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 2 else { exit(2) }
let receipt = ["pid": String(ProcessInfo.processInfo.processIdentifier), "payload": args[0]]
try JSONEncoder().encode(receipt).write(to: URL(fileURLWithPath: args[1]), options: .atomic)
Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { _ in exit(0) }
app.run()
SWIFT
cat > "$fixture/Check.swift" <<'SWIFT'
import AppKit
import Foundation

enum Failure: Error { case noReceipt, wrongRouting, unsafeWindowMatch }

@main
enum Verify {
    @MainActor
    static func main() async {
        do {
            try await check()
        } catch {
            FileHandle.standardError.write(Data("Windowless fixture failed: \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor
    static func check() async throws {
        try checkTargetSelection()
        let path = CommandLine.arguments[1]
        let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let one = directory.appendingPathComponent("one.json")
        let two = directory.appendingPathComponent("two.json")
        let first = try await DedicatedApplication.launch(path: path, arguments: ["owner one", one.path], hidden: true)
        defer { first.terminate() }
        let second = try await DedicatedApplication.launch(path: path, arguments: ["owner two", two.path], hidden: true)
        defer { second.terminate() }
        guard first.processIdentifier != second.processIdentifier, !first.isTerminated else { throw Failure.wrongRouting }
        try await verify(one, pid: first.processIdentifier, payload: "owner one")
        try await verify(two, pid: second.processIdentifier, payload: "owner two")
        print("PASS: same bundle, two independent background PIDs, exact per-process payloads")
    }

    static func checkTargetSelection() throws {
        typealias Window = DedicatedApplication.CandidateWindow
        let title = "Rat Panel fixture"
        let wrongPID = Window(id: 1, pid: 8, layer: 0, title: title)
        let substring = Window(id: 2, pid: 7, layer: 0, title: title + " suffix")
        let overlay = Window(id: 3, pid: 7, layer: 3, title: title)
        let exact = Window(id: 4, pid: 7, layer: 0, title: title)
        let duplicate = Window(id: 5, pid: 7, layer: 0, title: title)
        let rejected = [wrongPID, substring, overlay]
        guard try DedicatedApplication.exactWindowID(for: 7, title: title, candidates: rejected) == nil,
              try DedicatedApplication.exactWindowID(for: 7, title: title, candidates: rejected + [exact]) == exact.id else {
            throw Failure.unsafeWindowMatch
        }
        do {
            _ = try DedicatedApplication.exactWindowID(for: 7, title: title, candidates: [exact, duplicate])
            throw Failure.unsafeWindowMatch
        } catch DedicatedApplication.LaunchError.ambiguousWindow {
            print("PASS: exact target selector rejects wrong PID, overlay, substring and duplicate titles")
        }
    }

    static func verify(_ url: URL, pid: pid_t, payload: String) async throws {
        for _ in 0..<60 {
            if let data = try? Data(contentsOf: url) {
                let receipt = try JSONDecoder().decode([String: String].self, from: data)
                guard receipt == ["pid": String(pid), "payload": payload] else { throw Failure.wrongRouting }
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure.noReceipt
    }
}
SWIFT
swiftc -target "$(uname -m)-apple-macos15.0" "$fixture/Child.swift" -o "$app/Contents/MacOS/Fixture"
swiftc -target "$(uname -m)-apple-macos15.0" "$fixture/Check.swift" "$fixture/upstream/Sources/terminal-app/DedicatedApplication.swift" -o "$fixture/check"
"$fixture/check" "$app" "$fixture"
