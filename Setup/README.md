# EmoteSwap 2.7.1 for Mac and 2.7 for Windows

Run the Mac setup app after extracting the zip, or run the Windows installer for your processor. Close the old helper first. Choose Install or Update. First-time users should sync the approved OneDrive folder, check the publisher code with the owner, and follow Teams setup. Connecting the suggestions inbox is optional.

Mac installs in ~/Applications/EmoteSwap.app. Windows uses %LOCALAPPDATA%\Programs\EmoteSwap and creates a Start menu shortcut if available. The first switch from a portable app leaves the portable copy where it is. Use the installed app from then on. Replace old Dock or taskbar pins manually if needed. Installation leaves settings, the publishing key and backups in place. The OS may ask for folder access again. Neither installer downloads new releases. Use Restore originals before uninstalling if you want to undo the emoji changes.

## Publisher configuration

Only the release publisher needs this step. Create an untracked `publisher.local.json` in the repository root. Replace the examples with the Developer ID Application identity and absolute destination for signed downloads. The publish command removes superseded installers from that destination.

```json
{
  "identity": "Developer ID Application: Example Developer (AB12345678)",
  "installers": "/absolute/path/to/EmoteSwap/Installers"
}
```

## Building

From the source root, on macOS with the app build tools available, run

    mkdir -p ../release
    bash Mac/build.sh "$PWD/../release/EmoteSwap.app"
    bash Setup/notarize.sh "$PWD/../release" App
    bash Setup/mac.sh "$PWD/../release"
    bash Setup/notarize.sh "$PWD/../release" Setup
    node Setup/guide-test.cjs

Use a fresh release directory per build. Keep the bundle ID and Windows product name stable. Increment the Mac build number and Windows file version each release. Update setup labels, package names, guides and tests to match.

The Mac test uses a disposable target and signed 2.7 and 2.7.1 application bundles. Build it with swiftc -D SETUP_TEST Setup/Mac.swift -o ../release/setup-test and pass the target path, old bundle and new bundle as absolute paths. Never use your installed app as the test target.

The Mac build scripts initially sign locally. Run both notarization steps using the publisher’s Developer ID and EmoteSwap Keychain profile before creating a release. Windows builds are unsigned. The version and product checks protect against accidental replacement and downgrades. They do not authenticate the publisher. Distribute through a trusted channel and follow company software policies. The Windows installers still need an on-device test.

## Update prompts

From 2.7 onward the desktop clients check Installers/latest.json in the connected approved folder. Each verifies the release signature against a dedicated bundled public key and checks the installer hash before offering a local copy. Later hides a prompt until Refresh, relaunch or a newer release. A changed or partially synced file cannot be offered. This feature does not execute programs or change emoji library permissions.

For each release update versions only for the platforms being released in AppRelease.swift or release.go, Setup/release.py, guides, build scripts, resource versions, installer labels and tests. For this Mac patch, build the two Mac downloads above. Windows stays at 2.7. In the source root, run the following on the publisher Mac after checking both Mac builds.

    python3 Setup/release.py ../release

This creates Installers with the two Mac downloads, a short guide and signed latest.json. After testing, publish with the following command.

    python3 Setup/publish.py ../release

The publisher verifies the signed files and publishes latest.json last. Once OneDrive confirms upload it removes older downloads of each replaced type only. A Mac release keeps current Windows downloads. Manual file copies do not trigger cleanup. If sync times out, rerun the same command after OneDrive finishes. Keep the original releases in local outputs.

 The signing key in Application Support belongs only on the publisher Mac. Keep a secure private backup. A new key requires a manually distributed client that trusts it.

Test the actual release from the Windows source folder with ES_MAC_ONLY_TEST set to the absolute path of the release directory and go test -run TestMacOnlyRelease. The Mac check in Mac/Tests/ReleaseCheck.swift accepts that same path. Test both a previous version and the current version. Never publish test feeds.
