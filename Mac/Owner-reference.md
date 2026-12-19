# EmoteSwap 2.5 for Mac

EmoteSwap changes the pictures your copy of Microsoft Teams uses for selected standard emoji. You still type, chat and react in Teams. People without the same library see the standard emoji. Earlier messages and reactions show whatever picture is currently assigned to each slot on your Mac.

## Which folder do I choose?

| Folder | Coworker permission | What goes there |
| --- | --- | --- |
| EmoteSwap | Can view | The approved list and artwork. Only the publisher writes to this folder. |
| EmoteSwap Suggestions | Can edit, for contributors only | A signed folder identifier and individual requests. Editors can see and delete each other’s pending suggestions. |

Keep these folders side by side or in separate locations. Do not put one inside the other. The suggestions folder is optional. Losing access to it does not stop approved updates.

## Join a library

1. **Get the app, the shared folder and the publisher code from the owner.** Use macOS 14 or newer on Apple silicon or Intel. This is an ad hoc signed prototype. Follow your organization’s software and Teams policies. If macOS or your workplace blocks it, use an approved distribution route through IT.
2. **Sync the approved library to Finder.** Select the actual folder containing `EmoteSwap.library.json`. If OneDrive does not offer a shortcut for a read-only share, keep Can view. Use a synced SharePoint library with read access where available. A browser link or a downloaded snapshot will not auto-update. If the read-only folder cannot sync on your device, ask the owner or IT about a synced SharePoint location. [OneDrive folder shortcuts](https://support.microsoft.com/en-us/onedrive/add-shortcuts-to-shared-folders-in-onedrive) · [SharePoint sync](https://support.microsoft.com/en-gb/sharepoint/sync/sync-sharepoint-and-teams-files-with-your-computer)
3. **Open EmoteSwap 2.5 and click Choose approved folder.** Select the synced folder. Check the publisher code against the one you received separately. Cancel if the codes differ. A folder marked Legacy has no approval protection. Ask the owner to prepare it.
4. **Choose Connect and auto-apply** to install approved changes after you quit Teams. **Download only** updates the EmoteSwap picker and leaves installation to **Apply approved emoji**. Shared assignments take priority over personal mappings.
5. **Teams setup → Choose cache.** Select the Cache folder inside WV2Profile_tfw. Use **Copy cache path**, then press ⇧⌘G in the chooser, paste with ⌘V and press Return. EmoteSwap remembers this permission for auto-apply. It never needs a Teams password, screen recording or Accessibility access.
6. **Use Full color and prepare sizes** for automatic prefill. On a new profile, insert a single standard smiley in a Teams draft, then clear it.
7. **Quit Teams with ⌘Q** and leave EmoteSwap running. In download-only mode, use **Teams setup → Scan Teams → Apply approved emoji**. Wait for the update to finish before reopening Teams. Use **Copy report** to check sizes and skipped images.

## Chat and react

- Select the original emoji in Teams. Teams keeps the standard name, shortcut and meaning for anyone without the pack.
- Search the smile menu in the menu bar by alias. Return copies the matching standard character. Paste into Teams with ⌘V. For keyboard access, enable **Mac tools → Pack → Open picker in Teams with ⌃⇧E**.
- A Unicode character can point to more than one Teams entry. If a pasted emoji looks different, choose the original by name in Teams. For the shared test set, select **Beach with umbrella** in **Travel and places** for modCheck.
- Leave **Full color** and **Mac tools → Pack → Prepare all supported sizes** enabled. Compatible image families use 20, 30, 40, 50, 60 and 100 px. Teams can also use other versions or clear the cache. Compact uses existing image files and may reduce animation or color.

## Suggest a change

Sync the separate **EmoteSwap Suggestions** folder to Finder. In OneDrive, **Shared → With you → Add shortcut to My files** can work for this editable folder. In EmoteSwap select **Folders → Connect suggestions** or **Folders → Manage → Connect suggestions** and choose the folder containing `EmoteSwap.suggestions.json`. The app checks that the publisher signed the folder for this library. Look for **Contributor**. A viewer can follow updates and use personal emoji without connecting this second folder.

1. Choose **Suggest**. Use the **Change** menu to suggest a replacement, a new name, a move or swap, or deletion.
2. For a new emoji, choose a free slot, select an image or GIF and check the nickname. For a move, choosing an occupied slot proposes a swap.
3. Choose **Submit for review**. You can leave Teams open. EmoteSwap saves a separate request in the synced folder. No email, chat message or manual file transfer is needed.

Everyone with access to the suggestions folder can see submitted artwork and aliases. EmoteSwap sends no chat text or user profile with a suggestion. The sync service may show the account that uploaded the file. Only share artwork you are allowed to share. Personal edits stay on your Mac until you explicitly submit one.

Each suggestion has its own file. Separate ideas can arrive together or after a period offline. Pending suggestions never change the approved library.

## Publish and resolve conflicts

Only the Mac holding the private publishing key can publish. Select **Inbox** in the sidebar. The number beside it counts pending requests. Review the proposed result and the affected slots before choosing **Approve**, **Decline** or **Choose free slot**. A direct edit by the publisher still requires confirmation.

| Situation | What happens |
| --- | --- |
| Different slots change | Each suggestion remains eligible unless its own slots or alias conflict. |
| Two people want the same slot | Both suggestions are saved. Approving one blocks the stale proposal. You can redirect artwork to a free slot if its alias is free. |
| Someone edits a slot while deletion or a swap is pending | Approval is blocked if either affected slot changed. Decline the stale suggestion and request a new one. |
| Another slot already has that name | Pick a different alias before submitting. If the name was taken later, decline and resubmit. |
| Only half a swap has synced | The previous approved set stays in place until the complete signed selection is available. |
| A published emoji is deleted | Its shared records are removed. A Mac that missed the change follows the next complete signed list and restores the original images it can verify. |

The app checks the local folder approximately every 15 seconds while running. OneDrive delivery adds time and can pause offline. Auto-apply waits until Teams is closed. No pack import is needed. The Mac app itself is updated separately.

## Owner setup and recovery

When upgrading from 2.3 or 2.4, quit the older EmoteSwap from its menu bar before opening 2.5. This keeps the same local settings, publishing key and library. Use **Publish** for direct edits and **Inbox** to review suggestions. Personal packs, quality and keyboard shortcuts are under **Mac tools**.

An upgrade from 2.2 keeps the approved folder, publisher and existing assignments. Close the older helper first. Pending requests from 2.2 stay in the old folder. Review those before the switch or ask people to resubmit. Version 2.5 reads requests only in the new folder.

1. For a new group, create a dedicated empty library. Convert a legacy library only on the publisher’s Mac using **Folders → Manage → Enable approvals on this Mac**. Keep the approved folder writable for the owner.
2. On the publisher’s Mac, choose **Folders → Manage → Create suggestions folder** to place a sibling folder alongside the library. **Choose another folder** lets you select a different empty synced folder. The app creates a signed public marker and remembers both locations. It never grants access.
3. Share **EmoteSwap** as **Can view** with followers. Share **EmoteSwap Suggestions** as **Can edit** with contributors. Avoid granting edit rights on a parent. Check **Manage access** for older edit links and group access. A read-only link cannot cancel another edit grant. [OneDrive sharing permissions](https://support.microsoft.com/en-us/onedrive/share-files-and-folders-in-microsoft-onedrive)
4. Distribute this release separately from both folders. Send the **Folders → Manage → Copy code** verification code separately from the share link. Only this public code is for teammates. Verify read-only sync with one teammate before rollout.
5. If the inbox is missing, the approved library still updates. Use **Folders → Manage → Reconnect suggestions**. If the marker was deleted, the publisher can restore it from OneDrive history or re-create it in the same folder if only requests remain. Disconnecting suggestions leaves the library and prior submissions alone.

Keep a private, protected backup of the publishing key in `~/Library/Application Support/EmoteSwap/Publisher keys`. Never distribute this folder, put it in the shared library, or copy it to a second active publisher. If replacing your Mac, stop the old publisher first. Losing the key without a backup means starting a new library and verifying a new publisher code.

Use **Restore originals** with Teams closed to undo verified changes and pause automatic installs. **Disconnect** only stops library sync. Restore first if you want to undo the pictures. Keep local **Originals** backups until restoration is complete. If an update is incomplete, check OneDrive and use **Folders → Manage → Check now**. Avoid manually editing the library files.
