# EmoteSwap 2.8.1 for Windows

For GitHub sync, use the [quick start](../Setup/README-Install.txt). Folder instructions below apply only to optional OneDrive libraries.

GitHub mode checks the public library every five minutes and checks for signed app updates hourly. Choose **Refresh** to check both now. Keep the app running for automatic emoji installs when Teams closes.

For a legacy folder, Windows can view approved emoji and submit suggestions. The publishing key stays on the publishing Mac. The Windows application has no publish, approve or signing operation. The executable is a pilot build. Real Windows Teams, corporate OneDrive synchronization and Windows device policy still require a test on a target PC.

## Using a legacy folder library

Install the matching Windows Setup from [GitHub Releases](https://github.com/SimonLhoest/EmoteSwap/releases/latest). Use x64 for Windows 11 on Intel or AMD and ARM64 for Windows 11 on Arm. The program runs as a standard user and requires the [Microsoft Edge WebView2 Runtime](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/distribution). The installer is unsigned. Follow your IT review process.

- Before joining a library, use **Teams setup → Scan Teams** for a read-only count of the first twenty Travel and places emoji. Quit Teams from the system tray before scanning. **Copy report** contains only aggregate counts and layout.
- Connect the signed **EmoteSwap** folder with the public code received independently from the publisher. Give subscribers **Can view**. Approved records are read from a synced local folder. They must be available on disk.
- Give contributors **Can edit** on a separate **EmoteSwap Suggestions** folder. The Mac signs a folder binding. Any inbox editor can see and remove pending submissions. Never place the approved folder inside an editable folder. The client rejects nested folders and mismatched bindings.
- A [OneDrive shortcut](https://support.microsoft.com/en-us/onedrive/add-shortcuts-to-shared-folders-in-onedrive) may require edit rights. Keep approved permissions restricted and use a [read-only synced SharePoint library](https://support.microsoft.com/en-gb/sharepoint/sync/sync-sharepoint-and-teams-files-with-your-computer) where available.
- The app checks local changes about every 15 seconds while running. No background service or startup task is installed. The first install is manual. With subsequent automatic installs enabled, refreshes apply only after Teams is closed. A removed assignment restores that PC’s original asset when its receipt matches. Restore originals also disables automatic installs. Disconnecting stops sync and keeps local recovery data.
- EmoteSwap copies standard Unicode on request. The native Teams name and underlying emoji stay the same. Aliases belong to this app. Other clients see the original unless they applied the same mapping. Teams or WebView2 updates can clear the cache or make the layout incompatible.

## Files and boundaries

- Windows settings, the verified library snapshot, the UI runtime profile and original public PNG bodies live under `%LOCALAPPDATA%\EmoteSwap`. The approved folder is never a write destination. A suggestion contains its requested edit, relevant asset hashes, public library identifiers and normalized pixels if needed. The source filename, local paths, user identity and image metadata are excluded. Only share artwork suitable for the entire suggestions group.
- The app reads local files and checks Teams process names. GitHub mode downloads public artwork and release files over HTTPS. Folder mode uses local OneDrive sync. The app has no Microsoft sign-in, server, proxy, browser extension, background service or message sender. The bundled UI uses its own WebView2 profile and local content. Its policy disallows remote resources. The UI does not open Teams or log chat content. Normal Microsoft runtime and OneDrive behavior is outside this app.
- The cache scanner is limited to the [packaged Microsoft Teams cache](https://learn.microsoft.com/en-us/microsoftteams/troubleshoot/teams-administration/clear-teams-cache). It inspects entry keys locally to identify only the built-in Teams emoji catalogue on two Microsoft hosts. It does not read unrelated response bodies or retain URLs. Unknown formats are skipped. Store and restore operations check source identity, dimensions, encoding, checksums and receipts. A third-party change or a Teams launch can interrupt installation. Confirm closure and rescan before continuing.
- **Simple files** use an individually verified file for a public emoji. Each host needs one verified public emoji template to prepare all six widths for assigned catalogue entries, including unseen emoji. Matching generated variants are removed on restore.
- **Block files** keep all shared allocation and response metadata intact. Only the exact-length public image region can change. The app requires a clean index, an active matching descriptor and a uniquely owned allocated span. See the [Chromium cache layout](https://chromium.googlesource.com/chromium/src/+/main/net/disk_cache/README.md). Fixed-size images usually need a still or a reduced palette. The app does not create missing block entries or grow allocations. The last verified signed release stays available if OneDrive is offline.
- This changes an unsupported local cache format. A scan or restore report cannot guarantee that Teams will display the same cache version. Only use it where your IT policy permits this pilot. The installed application is unsigned and the local files are private to the logged-in user. A person who can write to that user’s local state is outside the trust model.

## Build and test

Use a checkout with the adjacent SharedUI, Tests and Library directories. Normal tests read the repository artwork and synthetic fixtures locally. Run `EMOTESWAP_FULL_PACK=1 go test -count=1 -run TestFullPackFromEmptySlots` to test both image sources and all sizes against the complete pack in a temporary cache.

On a Mac or Linux system with Bash, Python 3 and Go 1.27.5, use the following.

```sh
go mod download all
go install github.com/tc-hib/go-winres@v0.3.3
bash build.sh ./dist
```

The build verifies Go dependencies, generates Windows resources, tests the portable code, checks both Windows targets and packages the EXEs, guide, notices and hashes. The default Go WebView2 loader uses the local runtime. No extra runtime DLL is in the ZIP. Optional integration tests use disposable copies.

- `go test -race ./...` checks the portable core.
- `bash integration/check.sh` uses the adjacent Mac source at `../Mac` or the path set in `EMOTESWAP_MAC_SOURCE`. It runs the Mac protocol in test mode with a new, isolated publisher and a read-only approved folder. The host-built Windows core sends four suggestions. The Swift publisher reviews all four, approves an animated picture and the receiving core verifies its timing.
- Optional variables `ES_TEST_APPROVED` and `ES_TEST_INBOX` point to synced, signed library inputs for a read-only fixture import. The test copies approved records and the public inbox marker into temporary directories. It never submits to the supplied locations. Optional travel-specific tests use `ES_TEST_TRAVEL` with a private set of source artwork, an assignment plan and PNG fixtures. These files are excluded from distribution.

## First PC test

1. Test a read-only scan without connecting the library. Confirm **Copy report** contains counts only. Test a wrong code, a correct code and a separate inbox. Confirm the scan is unavailable while Teams is running.
2. Review the detected layout. If permitted, apply once, reopen Teams and check the first travel rows, a normal inline emoji, a large emoji, an existing reaction and motion. A different cache layout may need new support.
3. Submit a test suggestion to a designated test inbox if permitted. Verify it appears in the Mac review queue. Keep it unapproved unless the owner explicitly wants the change.
4. Quit Teams, restore originals and check the picker again before wider distribution. Collect the count-only report if a case fails. Do not distribute cache files, publisher keys or private logs.
