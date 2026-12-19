# EmoteSwap

Use [custom emoji](Library/README.md) in Microsoft Teams desktop chats and reactions. EmoteSwap replaces images on your device. People without the pack see the original Teams emoji.

## Install in four steps

No GitHub account or OneDrive folder needed. Use EmoteSwap only where local Teams cache changes are permitted.

- [ ] **Install.** Quit any older EmoteSwap, then pick one installer below.
- [ ] **Connect.** Open EmoteSwap → **Use GitHub** and confirm. Already connected to a folder? Choose **Sources → Use GitHub**. Wait for **Library verified**.
- [ ] **Apply.** Quit Teams completely (⌘Q on Mac or right-click the Windows tray icon → **Quit**). Open **Teams setup**. If an automatic install starts, let it finish. Otherwise choose **Scan Teams → Apply approved emoji**. On Mac, use **Choose cache** first if prompted.
- [ ] **Test.** Enable **Install approved updates when Teams closes**. Wait for **Setup complete**, then reopen Teams → **Emoji → Travel and places**. The first globe should show GIGACHAD. Try it in an unsent draft.

| Device | [Download the installer](https://github.com/SimonLhoest/EmoteSwap/releases/latest) | Open |
| --- | --- | --- |
| Mac · macOS 14+ | [Mac Setup](https://github.com/SimonLhoest/EmoteSwap/releases/download/v2.8/EmoteSwap-2.8-Mac-Setup.zip) | Unzip and open **EmoteSwap Setup**. |
| Windows · Intel or AMD | [Windows x64 Setup](https://github.com/SimonLhoest/EmoteSwap/releases/download/v2.8/EmoteSwap-2.8-Windows-x64-Setup.exe) | Run the installer. |
| Windows · Arm | [Windows ARM64 Setup](https://github.com/SimonLhoest/EmoteSwap/releases/download/v2.8/EmoteSwap-2.8-Windows-ARM64-Setup.exe) | Run the installer. |

These links install **2.8**. The Mac build is signed and notarized. Windows builds are unsigned betas. Follow your organization’s installation policy.

## Prefer an agent?

Copy this into an agent that can operate your computer.

```text
Install or update EmoteSwap from https://github.com/SimonLhoest/EmoteSwap/releases/latest.
Follow https://github.com/SimonLhoest/EmoteSwap/blob/main/INSTALL.md for my device.
Use GitHub sync, keep my backups and enable automatic emoji installs.
Ask before quitting Teams. Verify the setup without reading chats or sending anything.
```

<details>
<summary>Mac cache picker, missing emoji and undo</summary>

- **Mac folder picker** — In Teams setup select **Copy cache path → Choose cache**. Press ⇧⌘G, paste with ⌘V and press Return. Select the **Cache** folder.
- **Empty scan** — Open Teams, insert a standard smiley in an empty draft, then clear it. Quit Teams and scan again.
- **Missing artwork** — Click **Refresh** in EmoteSwap. Check **Teams setup** for errors. On Windows, open **Travel and places** in Teams once to load the images, then quit Teams and scan again.
- **Undo** — Quit Teams and select **Restore originals** before uninstalling. This also pauses automatic installs.

</details>

## Get new emoji

Leave EmoteSwap running. It checks GitHub every five minutes and installs changes when Teams closes. **Refresh** checks immediately, though GitHub may cache results. [Add an emoji with your agent](Library/CONTRIBUTING.md) to propose a change.

## Trust and privacy

GitHub mode trusts the maintainers of this repository. It downloads the manifest and artwork over HTTPS and verifies file hashes and frame counts. The manifest itself is trusted from main. Anyone who can change main can change the images. A failed download keeps the last collection and pauses installs. The app makes ordinary download requests to GitHub without sending chats, account details or usage reports. No GitHub login is needed.

GitHub Releases distributes app updates separately. Clients check signed release metadata and the installer hash before offering a newer version. You choose when to run it. Signed folder libraries remain an optional alternative with their own update channel.

<details>
<summary>Build and test from source</summary>


Keep Mac, Windows, SharedUI and Setup together in the checkout.

* SharedUI/assets contains the one HTML template, stylesheet, JavaScript controller, brand image and emoji catalog. Both apps package the assets locally. No web server or external script is used.
* Windows introduces the shared UI through the local Go module and WebView2. Use the Windows README for build requirements. Run `cd Windows && bash build.sh`. The preview test accepts EMOTESWAP_TEST_HTML to export a test page without user data.
* Mac copies the same resources into its bundle. Desktop.swift adapts the Mac model to the UI messages. Run `cd Mac && bash build.sh`. The Mac tools sheet, file dialogs, menu-bar picker and signing remain native.
* For tests run `bash test.sh`, `bash test-ui.sh` and `bash test-sync.sh`, plus `bash test-github.sh` from Mac. Use a Mac with a logged-in desktop session for the window tests. The tests use temporary library data. From Windows run `go test ./...` and `bash integration/check.sh` for cross-platform approval checks.

The bridge uses a per-load token and structured messages. Keep untrusted labels in textContent. Never interpolate user data into scripts. Authorize edits in the native model, including ownership checks and matching library revision. The Windows backend does not publish.

The 2.3 checks are retained as historical context. These are experimental builds. The Windows beta still needs a live Teams test on a PC.

The 2.5 prefill uses bundled asset versions for unseen assignments. Refresh slots.json with the Teams catalogue when asset versions change. Both hosts need a public emoji response in the profile. The Windows block layout still requires existing entries. A file check alone does not confirm that Teams will use a generated file.

</details>

## License and media

The original EmoteSwap source code is available under the [MIT License](LICENSE). Third-party dependencies, Teams catalogue data and third-party emotes retain their respective rights and terms. The code license grants no rights to those materials.

EmoteSwap is an independent project. Microsoft and 7TV do not sponsor or endorse it. It changes local Teams cache files. Use it only where permitted and restore the originals before uninstalling.
