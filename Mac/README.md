# EmoteSwap 2.8.1

For GitHub sync, use the [quick start](../Setup/README-Install.txt). Folder instructions below apply only to optional OneDrive libraries.

An experimental native Mac helper for standard Microsoft Teams emoji. Use [the setup guide](Quickstart.md) for installation and [the owner reference](Owner-reference.md) for publishing and recovery. No Teams app replacement is required. This is independent software and its compatibility depends on the local Teams image cache.

## Build and verify

Use macOS 14 or newer and Xcode with a current macOS SDK, Swift, CryptoKit, ImageIO, Compression and zlib. There are no package downloads. Run these from the project directory.

```sh
./test.sh
./test-ui.sh
./test-sync.sh
./test-github.sh
./build.sh "$PWD/EmoteSwap-2.8.1.app"
codesign --verify --strict --all-architectures EmoteSwap-2.8.1.app
```

The build produces an ad hoc signed Universal app for Apple silicon and Intel. Corporate deployment, distribution signing and notarization are separate. The scheduled test sets up an isolated app and two processes and takes about two minutes. Both suites compile with EMOTESWAP_TEST and use disposable fixtures. See [the previous test notes](Checks-2.3.md).

## GitHub sync

**Set up with GitHub** downloads the public collection and enables automatic emoji installs on first use. macOS asks for the Teams cache folder once. The helper checks GitHub every five minutes while running. **Refresh** checks now. The app offers a normal Teams restart with confirmation. It never quits Teams on a timer. The separate hourly app update check verifies the signed version and installer hash before showing an offer.

## Optional folder approval model

- **One publishing Mac per library.** A new library creates a local Curve25519.Signing private key using CryptoKit. An existing format 1 library can be converted by its owner after inspecting its current contents. The marker becomes a format 2 envelope. Older apps cannot read it. Never convert on an untrusted machine.
- **Trust on first connection.** Verify the publisher fingerprint separately. A device remembers the key and last accepted release in its local subscription. It rejects a different signing key, lower release, different signed payload at the same release, or unsigned downgrade. Disconnecting intentionally removes the saved connection. A new device cannot tell how recent an otherwise valid signed release is without an independent reference.
- **One signed selection.** The signature covers the format, library ID, release number and the exact slot-to-revision and SHA-256 mapping. Each JSON image record contains a normalized alias and PNG data. A longer animation can include a second full-motion track. A single release references both sides of a swap. Receivers stage every changed record and only then replace their saved index. Installation into Teams is a separate per-image operation with verified backups and a retry path for interruption.
- **Two independent folders.** The app stores a second optional local bookmark for suggestions. Its signed identifier names the library and uses a separate message format. Library sync and installation remain available if the inbox is disconnected, malformed or offline. Submissions never fall back to writing inside the approved folder. Legacy 2.2 requests must be handled before migration or sent again.
- **Separate suggestions.** Each suggestion file has a random ID and content digest. An add expects an empty slot. Other changes carry the prior image record digest. Moves and swaps check both slots. Independent changes can be reviewed against the current release. Conflicts are blocked or deliberately redirected to a free slot after confirmation. The app does not authenticate the submitter. No username is stored in the proposal. The file provider can record uploaders.
- **Deletion.** The signature covers the complete current set, so deletion needs no shared removal marker. A successful deletion removes older files for that slot after the new selection is committed. Followers restore only exact copies previously managed by this library. Shared application never opts in personal mappings. The one-time legacy cleanup checks for explicitly removed bundled samples and matches the installed pixels against the old renderer before restoring a personal sample. Backup receipts stay local.
- **Limits.** Approval protects the selection accepted by connected apps. Use Can view for the approved folder. OneDrive editors on the separate suggestions folder can change pending files or disrupt the inbox. Back up the publishing key privately. Do not have two publishing Macs active. The app does not read or change tenant permissions.

## Application layout

| Component | Purpose |
| --- | --- |
| App, Model, Shortcut | Main window, local picker, keyboard shortcut, diagnostics |
| SyncModel, Subscription, LibraryViews | Connection, background checks, installation while Teams is closed |
| ApprovalModel, ReviewViews | Confirmation, proposals, review and conflict redirection |
| Publishing, Suggestions, SharedLibrary | Verified directory reads, signing, proposal validation, immutable image records |
| Cache, Storage, Sizes | Scoped image discovery, PNG storage formats, compatible size preparation |
| Library, PNG | Personal mappings, artwork conversion, local receipts and restore |

## Scope and recovery

The approved folder contains public verification material and normalized artwork. A separate writable folder contains the signed inbox marker and suggestions. It must never contain a private key, local folder bookmark or cache backup. Settings, original images, the private publisher key and the last report live under the current user’s Application Support folder. GitHub mode fetches the public library and release files over HTTPS. Folder mode uses the existing OneDrive sync client. It has no chat APIs, network proxy, accessibility overlay or Teams sign-in.

The app only considers verified public Teams standard emoji PNGs for selected slots. It validates the saved folder and the source images, stops writes when Teams opens and refuses to replace unrelated files. Full color uses variable-length images and keeps supported timing. Compact works within the original budget where possible. New images are prepared only from compatible public images in the same family. Existing cache content may be evicted, refreshed or changed by Teams. Use **Copy report** after an update and keep local originals until **Restore originals** has finished.
