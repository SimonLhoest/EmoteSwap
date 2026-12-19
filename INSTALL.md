# Install EmoteSwap with a desktop agent

For a manual install, use the [four-step checklist](README.md#install-in-four-steps). Agents need permission to install software and operate desktop apps. If you cannot control the UI, tell the user which step is left.

## 1. Select the official installer

- Check the OS, processor and existing EmoteSwap version. Skip the installer if already current. Never downgrade.
- Use only the [latest stable release of SimonLhoest/EmoteSwap](https://github.com/SimonLhoest/EmoteSwap/releases/latest). No account or source build is needed.
- Match the asset name below, where `*` stands for the release version. Download one installer and compare its SHA-256 with the asset digest in the [release metadata](https://api.github.com/repos/SimonLhoest/EmoteSwap/releases/latest). Stop on a mismatch.

| Platform | Asset |
| --- | --- |
| macOS 14+ on Apple silicon or Intel | `EmoteSwap-*-Mac-Setup.zip` |
| Windows on Intel or AMD | `EmoteSwap-*-Windows-x64-Setup.exe` |
| Windows on Arm | `EmoteSwap-*-Windows-ARM64-Setup.exe` |

## 2. Install and connect

1. Wait for any active EmoteSwap job to finish, then quit EmoteSwap. Keep settings, backups and any existing shared folders intact.
2. On Mac, unzip and open **EmoteSwap Setup**. On Windows, run the matching setup executable. Windows 2.8 is an unsigned beta. Respect OS warnings and workplace policy. Do not remove quarantine or disable security controls.
3. Choose **Install** or **Update**, then open the installed copy. On Mac it lives in `~/Applications/EmoteSwap.app`. On Windows use the Start menu.
4. Choose **Use GitHub**, or **Sources → Use GitHub** for a previous folder connection. Confirm **SimonLhoest/EmoteSwap**. If GitHub is already active, click **Refresh**. Check **Library verified** and the emoji count. Switching sources leaves the old folder untouched.

## 3. Apply and verify

- If Teams is running, ask before quitting. Leave it open during a call or if the user declines. Report any pending install.
- In **Teams setup** on Mac, reuse an existing cache connection. If needed, use **Copy cache path → Choose cache**, then ⇧⌘G, ⌘V and Return. Let the user approve the Cache folder or any required system prompt.
- If an automatic install starts, wait for it to finish. Otherwise choose **Scan Teams** and **Apply approved emoji**. Enable **Install approved updates when Teams closes**. Leave EmoteSwap running.
- Verify the installed version, GitHub source, library count and installation status. Report skipped or missing images. A verified library alone confirms download only.
- Leave chat windows and drafts untouched. Ask the user to test **Emoji → Travel and places** after reopening Teams. Do not claim a visual Teams test unless confirmed.
