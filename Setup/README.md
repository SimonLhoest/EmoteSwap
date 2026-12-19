# EmoteSwap 2.8

See [the quick start](README-Install.txt). For GitHub mode no OneDrive shortcut or publisher code is required. Existing settings and backups survive installation. Windows installers are unsigned executables. Follow your organization’s software policy.

## Publisher configuration

Only the release publisher needs this step. Create an untracked `publisher.local.json` in the repository root. Set the Developer ID Application identity. The installers path is only used by the optional legacy folder publisher.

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

The Mac test uses a disposable target and signed previous and current application bundles. Build it with swiftc -D SETUP_TEST Setup/Mac.swift -o ../release/setup-test and pass the target path, old bundle and new bundle as absolute paths. Never use your installed app as the test target.

The Mac build scripts initially sign locally. Run both notarization steps using the publisher’s Developer ID and EmoteSwap Keychain profile before creating a release. Windows builds are unsigned. The version and product checks protect against accidental replacement and downgrades. They do not authenticate the publisher. Distribute through a trusted channel and follow company software policies. The Windows installers still need an on-device test.

## GitHub Releases

Build Windows with Go and go-winres on PATH from the project root. Use the same release directory as the Mac build.

    bash Windows/build.sh "$PWD/../release/win"
    bash Setup/windows.sh "$PWD/../release"
    python3 Setup/release.py ../release

The last command verifies the Mac tickets and Windows architectures and signs latest.json with the local release key. Keep the key outside the repository. Test the signed feed and upload the contents of Installers to a stable GitHub Release tagged for the build. Do not upload intermediate build or signing files. GitHub clients check releases/latest/download/latest.json, verify the signature, version and installer hash, then offer the installer. Never replace an already published version.

The legacy Setup/publish.py targets OneDrive only and is unrelated to GitHub publication.
