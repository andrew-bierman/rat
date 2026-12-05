# Rat release preflight

## Inspect an existing local build

Run from the checkout root after building with `./scripts/setup.sh` or `./scripts/setup.sh --with-acp`. These commands inspect the checkout and bundle. They require no signing credentials.

```sh
git rev-parse HEAD
git status --short
app="$PWD/dist/Rat.app"
test -x "$app/Contents/MacOS/Rat"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$app/Contents/Info.plist"
/usr/bin/lipo -archs "$app/Contents/MacOS/Rat"
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/codesign -dv "$app"
```

Compare the version fields with [the source plist](../scripts/Info.plist). Expect `Signature=adhoc` from the checkout build. Record the exact tested commit when you build. The commit printed above identifies the current checkout and cannot establish the provenance of an older bundle.

For the ACP build, check the nested executable as well. Both signature displays should report `Signature=adhoc`.

```sh
owner="$app/Contents/MacOS/rat-rex-owner"
test -x "$owner"
/usr/bin/lipo -archs "$owner"
/usr/bin/codesign --verify --strict "$owner"
/usr/bin/codesign -dv "$owner"
/usr/bin/shasum -a 256 "$app/Contents/MacOS/Rat" "$owner"
```

Record the architectures and hashes with the tested source revision. This preflight reads the local artifacts and does not submit them for notarization.

## Create a local archive

In a fresh checkout of the exact revision you want to test, use the existing toolchain to build and archive the ACP app.

```sh
./scripts/setup.sh --with-acp
./scripts/archive-local-app.sh dist/Rat.app
```

The archive command prints a new directory beside `Rat.app`. It contains the ad-hoc development ZIP, its SHA-256 checksum, and the signature report for the extracted copy. The app and nested owner must have matching architectures. Record the source revision at build time and keep the ZIP with its checksum and report.

## Verify the candidate

- Run `./scripts/test-setup.sh` for the setup control flow, `swift test -Xswiftc -warnings-as-errors` for Swift, and `./scripts/smoke-packaged-hook.sh` for the packaged hook. The latter two build local artifacts. The packaged hook smoke uses the Swift-only bundle. Run it before packaging the ACP bundle you intend to inspect.
- Verify the standalone Codex bridge in a disposable real Rex pane using the [optional legacy bridge steps](../README.md#optional-legacy-codex-bridge). Record transcript, send, and reopen behavior.
- Qualify the separate ACP path with the [disposable Rex owner fixture](../rust/rat-core/README.md). Track the SwiftUI, HTML, and native panel acceptance gates independently. Record which paths passed on the candidate. [Agent adapter and release gates](AGENT-ADAPTERS.md#release-gates)

## Inspect a future distribution candidate

The checkout packaging script uses ad-hoc signing. The repository’s [release gates](AGENT-ADAPTERS.md#release-gates) call for Developer ID signing with hardened runtime, notarization, stapling, and a checksummed archive for each announced architecture. For an already prepared distribution bundle, inspect the signature with `codesign -dv --verbose=4`, validate the existing ticket with `xcrun stapler validate`, and assess the bundle with `spctl --assess --type execute --verbose=4` on a clean Mac. Compare `shasum -a 256` of each archive against its announced checksum and match the architectures and version to the tested commit. Record any missing evidence before declaring a distribution candidate ready.


For an authorized production build, use a fresh checkout of the selected revision and build each announced architecture. Sign the nested `rat-rex-owner` first, then `Rat.app`, with Rat’s approved Developer ID Application identity, hardened runtime, and a secure timestamp. Verify both signatures before making the notarization ZIP. Submit that ZIP using the approved `notarytool` profile. After Apple accepts it, staple and validate the app, create a fresh distribution ZIP from the stapled bundle, and generate the checksum for that final ZIP. Extract it and repeat the signature, staple, and clean-Mac Gatekeeper checks before handing it off. Keep public source and licensing decisions separate from this build. [Apple’s notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
