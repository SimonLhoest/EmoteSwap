# EmoteSwap

Use a shared collection of emoji in Microsoft Teams desktop chats and reactions. EmoteSwap changes images in your local Teams cache. Other people see the original emoji unless they install the same pack.

**[Download the latest release](https://github.com/SimonLhoest/EmoteSwap/releases/latest)** · [Browse emoji](Library/README.md) · [Add an emoji with your agent](Library/CONTRIBUTING.md)

1. Install EmoteSwap and choose **Use GitHub**. Already connected to a folder? Go to **Sources → Use GitHub**.
2. Quit Teams completely. In **Teams setup**, choose the cache if prompted, scan and apply.
3. Enable **Install approved updates when Teams closes**. Leave EmoteSwap running and reopen Teams.

Find the images under **Travel and places**. The app checks the public main branch every five minutes. Refresh checks immediately, subject to GitHub caching. After a successful sync, new artwork appears in the picker. Automatic installation waits for Teams to quit. Use **Restore originals** with Teams closed to revert.

## Trust and privacy

GitHub mode trusts the maintainers of this repository. It downloads the manifest and artwork over HTTPS and verifies file hashes and frame counts. The manifest itself is trusted from main. Anyone who can change main can change the images. A failed download keeps the last collection and pauses installs. The app makes ordinary download requests to GitHub without sending chats, account details or usage reports. No GitHub login is needed.

GitHub Releases distributes app updates separately. Clients check signed release metadata and the installer hash before offering a newer version. You choose when to run it. Signed folder libraries remain an optional alternative with their own update channel.

## Build and test

Build both apps from this directory tree. Keep the three sibling directories together.

* SharedUI/assets contains the one HTML template, stylesheet, JavaScript controller, brand image and emoji catalog. Both apps package the assets locally. No web server or external script is used.
* Windows introduces the shared UI through the local Go module and WebView2. Use the Windows README for build requirements. Run `cd Windows && bash build.sh`. The preview test accepts EMOTESWAP_TEST_HTML to export a test page without user data.
* Mac copies the same resources into its bundle. Desktop.swift adapts the Mac model to the UI messages. Run `cd Mac && bash build.sh`. The Mac tools sheet, file dialogs, menu-bar picker and signing remain native.
* For tests run `bash test.sh`, `bash test-ui.sh` and `bash test-sync.sh`, plus `bash test-github.sh` from Mac. Use a Mac with a logged-in desktop session for the window tests. The tests use temporary library data. From Windows run `go test ./...` and `bash integration/check.sh` for cross-platform approval checks.

The bridge uses a per-load token and structured messages. Keep untrusted labels in textContent. Never interpolate user data into scripts. Authorize edits in the native model, including ownership checks and matching library revision. The Windows backend does not publish.

The 2.3 checks are retained as historical context. These are experimental builds. The Windows beta still needs a live Teams test on a PC.

The 2.5 prefill uses bundled asset versions for unseen assignments. Refresh slots.json with the Teams catalogue when asset versions change. Both hosts need a public emoji response in the profile. The Windows block layout still requires existing entries. A file check alone does not confirm that Teams will use a generated file.

## License and media

The original EmoteSwap source code is available under the [MIT License](LICENSE). Third-party dependencies, Teams catalogue data and third-party emotes retain their respective rights and terms. The code license grants no rights to those materials.

EmoteSwap is an independent project. Microsoft and 7TV do not sponsor or endorse it. It changes local Teams cache files. Use it only where permitted and restore the originals before uninstalling.

[Browse the 20 Travel and places emotes](Library/README.md) with previews, credits and slot assignments.

## Suggest an emoji

Follow the [contribution guide](Library/CONTRIBUTING.md) to submit artwork or open a link-only issue. Only merge artwork with appropriate permissions.
