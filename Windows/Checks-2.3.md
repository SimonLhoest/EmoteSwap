# EmoteSwap 2.3 Windows beta verification

## What passed

- Both builds were cross-compiled on macOS and checked as 64-bit Windows graphical executables. The x64 and ARM64 headers match their labels. Both manifests request ordinary user privileges. The Windows target test programs compile on both architectures. The PC executables are unsigned.
- The portable client verified a copy of the 20-assignment release and separate inbox binding. All 20 alias and slot pairs and all 1,270 frames, including 13 moving images, matched the original source set. Timing was preserved on the flexible image path.
- During an isolated two-process test, the publishing Mac’s code made a temporary approval key. The Windows client code submitted four types of requests with a read-only approved folder and a separate writable inbox. The Mac reviewer read all four, approved the animated image and published a new signed revision. The receiving client verified 84 frames and their original delays.
- Wrong publisher codes, unrelated inboxes, overlapping paths, a stale revision, conflicting versions and an incomplete release were rejected. A missing inbox left approved sync working. Offline startup recovered the verified set.
- The read-only preflight selected the first twenty Travel and places emoji without a connection. It created no install state, changed no cache entries and denied applying without a signed release.
- Approval, removal, changing an assignment, changing an alias, interrupted installation, a repeat installation, rollback, hard links, symbolic links, altered originals and a busy cache were exercised with isolated fixtures. Restoration left unrelated entries unchanged.
- A simulated local application with the Windows window content was tested offscreen on macOS in wide and narrow layouts. The onboarding flow, read-only scan, six-column library, image decoding, search, copy selection, scan confirmation, suggestions form and disconnected inbox state passed. This exercise used test messages in place of the Windows native window bridge.

## Rendering results on fixtures

| Test | Result |
| --- | --- |
| Simple cache starting with one width per template | 21 matched, 105 missing variants added, 126 verified |
| Six target widths | 20, 30, 40, 50, 60 and 100 px |
| Full-color animations on the flexible layout | 78 of 78 kept every frame and its delay |
| Fixed allocations using the original 126 compressed image sizes | All 126 fit. All 78 moving variants required stills. 106 images used a reduced palette. |
| Fixed allocation restore | Original body and neighboring bytes matched |
| Simple cache restore | All 21 originals matched and the 105 generated files were removed |

The fixed-size result is a measured limitation of this pack. A different build of Teams can request different sizes and encodings. No Windows cache from a coworker was collected or included.

## Still to verify on a PC

Measure the real Teams layout with **Teams setup → Scan Teams → Copy report**. Confirm native app startup, WebView2, OneDrive permissions, original emoji coverage, picker, chat, reactions, playback and restoration. This pilot does not establish production readiness or organizational approval. Each release should be reviewed on the intended Windows build before broad distribution.
