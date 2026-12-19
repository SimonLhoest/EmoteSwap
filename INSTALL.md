# Install EmoteSwap with a desktop agent

For a manual install, use the [three-step checklist](README.md#install-in-three-steps). Agents need permission to install software and operate desktop apps. If you cannot control the UI, tell the user which step is left.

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
2. On Mac, unzip and open **EmoteSwap Setup**. On Windows, run the matching setup executable. The Windows builds are unsigned betas. Respect OS warnings and workplace policy. Do not remove quarantine or disable security controls.
3. Choose **Install** or **Update**, then open the installed copy. On Mac it lives in `~/Applications/EmoteSwap.app`. On Windows use the Start menu.
4. Choose **Set up with GitHub**, or **Sources → Use GitHub** for a previous folder connection. Confirm **SimonLhoest/EmoteSwap**. If GitHub is already active, click **Refresh**. Check **Library verified** and the emoji count. Switching sources leaves the old folder untouched.

## 3. Apply and verify

- On Mac, reuse the existing cache connection. If the folder picker appears, let the user approve **Connect Cache**. If it opens elsewhere, expand the path instructions and use **Copy path**, ⇧⌘G, ⌘V and Return. Never select a parent folder. **Teams setup → Connect Cache** reopens the picker.
- **Teams setup** shows the next step. If it requests a restart, get permission first. Leave Teams open during a call or if the user declines. Choose **Restart Teams** on Mac. On Windows, quit Teams from the tray. Never force-quit Teams.
- Leave EmoteSwap running and wait for **Setup complete**. Only reopen Teams if it was previously open and EmoteSwap hasn’t reopened it. First setup enables automatic emoji installs. For upgrades check **Install approved updates when Teams closes** and respect the user's preference.
- Confirm the installed version, GitHub source and library count. Check **Teams setup → Manual setup and image details** for missing images, skipped changes or errors. Report partial setup and the exact next action. **Library verified** alone confirms only the download.
- Leave chat windows and drafts untouched. Ask the user to test **Emoji → Travel and places**. Only report an in-chat test if the user confirms it.
