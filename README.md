# EmoteSwap

Use [custom emoji](Library/README.md) in Microsoft Teams desktop chats and reactions. EmoteSwap replaces images on your device. People without the pack see the original Teams emoji.

## Install in three steps

- [ ] **Install** one [release](https://github.com/SimonLhoest/EmoteSwap/releases/latest) below. Quit any older EmoteSwap first. The green Code button only downloads source.
- [ ] **Open EmoteSwap → Set up with GitHub.** On Mac, approve **Connect Cache** once. No account or OneDrive folder needed.
- [ ] **Follow Teams setup.** On Mac, choose **Restart Teams**. On Windows, quit Teams from the system tray and reopen it after **Setup complete**. If Teams is already closed, wait for setup to finish.

| Device | Download 2.8.1 | Open |
| --- | --- | --- |
| Mac · macOS 14+ | [Mac Setup](https://github.com/SimonLhoest/EmoteSwap/releases/download/v2.8.1/EmoteSwap-2.8.1-Mac-Setup.zip) | Unzip and open **EmoteSwap Setup**. |
| Windows · Intel or AMD | [Windows x64 Setup](https://github.com/SimonLhoest/EmoteSwap/releases/download/v2.8.1/EmoteSwap-2.8.1-Windows-x64-Setup.exe) | Run the installer. |
| Windows · Arm | [Windows ARM64 Setup](https://github.com/SimonLhoest/EmoteSwap/releases/download/v2.8.1/EmoteSwap-2.8.1-Windows-ARM64-Setup.exe) | Run the installer. |

In Teams, open **Emoji → Travel and places**. Pick an image to try it in a draft. Leave EmoteSwap running for updates.

The Mac build is signed and notarized. Windows builds are unsigned betas. Use only where local Teams cache changes are permitted.

## Prefer an agent?

Copy this into an agent that can operate your computer.

```text
Install or update EmoteSwap from https://github.com/SimonLhoest/EmoteSwap/releases/latest.
Follow https://github.com/SimonLhoest/EmoteSwap/blob/main/INSTALL.md for my device.
Use GitHub sync, keep my backups and enable automatic emoji installs.
Ask before restarting Teams. Verify setup in EmoteSwap without opening chats or sending anything.
```

<details>
<summary>Mac cache picker, missing emoji and undo</summary>

- **Mac folder picker** — The picker opens at **Cache**. If it opens elsewhere, use **Copy path**, then ⇧⌘G, ⌘V and Return. Confirm **Connect Cache**.
- **Empty scan** — Open Teams, insert a standard smiley in an empty draft, then clear it. Quit Teams and wait for setup to finish.
- **Missing artwork** — Try the Teams emoji picker. A pasted text glyph may keep its original appearance in a draft. If Teams refreshes its images, open **Teams setup** and restart when prompted. On an older Windows cache, open **Travel and places** once to load missing images before quitting.
- **Animation** — Teams can pause an emoji after it plays in chat. Reopening the chat can replay it.
- **Undo** — Quit Teams and select **Teams setup → Undo local changes → Restore originals** before uninstalling. This also pauses automatic installs.

</details>

## Get new emoji

Leave EmoteSwap running. It checks GitHub every five minutes and installs changes when Teams closes. **Refresh** checks immediately, though GitHub may cache results. [Add an emoji with your agent](Library/CONTRIBUTING.md) to propose a change.

## Trust and privacy

GitHub mode trusts the maintainers of this repository. It downloads the manifest and artwork over HTTPS and verifies file hashes and frame counts. The manifest itself is trusted from main. Anyone who can change main can change the images. A failed download keeps the last collection and pauses installs. The app makes ordinary download requests to GitHub without sending chats, account details or usage reports. No GitHub login is needed.

EmoteSwap checks GitHub Releases for app updates about once an hour. The app verifies signed release details before offering an update. Choose **Show installer** to find the verified installer on your device, then quit EmoteSwap and run Setup. Your settings and backups stay in place. Signed folder libraries remain an optional alternative with their own update channel.

<details>
<summary>Build and test from source</summary>


Keep Mac, Windows, SharedUI and Setup together in the checkout.

* SharedUI/assets contains the one HTML template, stylesheet, JavaScript controller, brand image and emoji catalog. Both apps package the assets locally. No web server or external script is used.
* Windows introduces the shared UI through the local Go module and WebView2. Use the Windows README for build requirements. Run `cd Windows && bash build.sh`. The preview test accepts EMOTESWAP_TEST_HTML to export a test page without user data.
* Mac copies the same resources into its bundle. Desktop.swift adapts the Mac model to the UI messages. Run `cd Mac && bash build.sh`. The Mac tools sheet, file dialogs, menu-bar picker and signing remain native.
* For tests run `bash test.sh`, `bash test-ui.sh` and `bash test-sync.sh`, plus `bash test-github.sh` from Mac. Use a Mac with a logged-in desktop session for the window tests. The tests use temporary library data. From Windows run `go test ./...` and `bash integration/check.sh` for cross-platform approval checks.

The bridge uses a per-load token and structured messages. Keep untrusted labels in textContent. Never interpolate user data into scripts. Authorize edits in the native model, including ownership checks and matching library revision. The Windows backend does not publish.

The Windows beta still needs a live Teams test on a PC.

Prefill uses bundled asset versions for unseen assignments. Refresh slots.json with the Teams catalogue when asset versions change. Both hosts need a public emoji response in the profile. The Windows block layout still requires existing entries. A file check alone does not confirm that Teams will use a generated file.

</details>

## License and media

The original EmoteSwap source code is available under the [MIT License](LICENSE). Third-party dependencies, Teams catalogue data and third-party emotes retain their respective rights and terms. The code license grants no rights to those materials.

EmoteSwap is an independent project. Microsoft and 7TV do not sponsor or endorse it. It changes local Teams cache files. Use it only where permitted and restore the originals before uninstalling.
