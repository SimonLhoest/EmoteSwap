# EmoteSwap 2.3 verification notes

## Approval workflow

- A real read-only directory was used for the contributor’s approved library. Six requests reached a different directory without changing the library. A missing, altered or wrong-library marker blocked suggestions. Nested folder selections were rejected. A disconnected inbox preserved approved updates.
- The Mac window tests checked creating the sibling folder, reconnecting as a contributor, using viewer mode and continuing to read the approved emoji after the inbox marker disappeared.

- Two simulated folder copies produced six overlapping suggestions. Submissions remained independent, including two identical requests. A contributor could submit without changing the approved selection and could not approve or decline.
- An unrelated rename stayed valid. An edit, a deletion and a swap involving changed slots were blocked. A competing image could be reassigned to a different free slot with an available alias.
- The receiver kept the previous complete selection when an image arrived before the new signature and when the second half of a swap was delayed.
- Tests rejected changed payloads, stale releases, a replaced signing key, downgrade attempts, invalid images, symlinks and other libraries. Deleting the final slot left no removal entry in the shared list. A personal replacement survived unrelated shared cleanup.
- A separate-process test ran the real refresh timer and publisher inbox against a temporary synced-folder simulation. It exercised an addition while Teams was simulated as open, automatic installation after closure, a rename, deletion with original restoration, and download-only behavior. No manual refresh was used.
- A contributor with a writable copy added a loose GIF and well-formed extra image revisions. Both a new client and a connected client ignored the unapproved records. After an approved file was overwritten, the connected client kept its verified copy and the new client refused the incomplete set.
- Temporary contributor and publisher windows showed distinct controls. The inbox blocked approval of a competing image while leaving an unrelated idea ready to approve. The slot picker followed Teams order and the full catalogue included both categories for its two repeated emoji.

## Images and installation

- The six-size suite checks 20, 30, 40, 50, 60 and 100 px output, animation delays, plain PNG, gzip, Brotli, original Office checksums, malformed streams, repeated apply, file integrity and restore.
- A separate local browser exercise migrated a copy of the full 20-image test set. For each of three storage formats it started with 21 existing 60 px images, including a sprite sheet, prepared 105 missing sizes and verified 126 browser decodes, image hashes and frame counts. Every second apply was unchanged. First display after the update requested no additional image downloads. Original files and pixels matched after restore.
- The six-column reference preview uses the original 7TV files. All 20 source hashes matched. The set has 13 animations and 1,270 frames including seven stills.

## Boundaries

The contributor and conflict simulations use separate processes and directories on a single Mac. They do not measure actual OneDrive latency or replace testing a second OneDrive account. Browser decoding and local file verification do not guarantee that each release of Teams will choose the same image. Managed devices may require IT distribution approval. This prototype does not modify Teams labels, reactions or messages on Microsoft’s servers.
