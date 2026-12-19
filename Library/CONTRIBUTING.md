# Add an emoji

Attach your image to your coding agent and paste this request. Replace the alias and credit. Only use the permission statement if it is true.

> Add this image as `happycat` to SimonLhoest/EmoteSwap. I created it and allow public redistribution and resizing. Credit me as @yourhandle. Follow Library/CONTRIBUTING.md, run the checks and open a pull request against main. Send me the PR link. Do not merge it.

For someone else's art, provide the source URL, credit and permission or license instead. If permission is unclear, [request the emoji by link](https://github.com/SimonLhoest/EmoteSwap/issues/new) without uploading it. Public forks and PRs expose files immediately.

## For the agent

1. Start from the latest upstream `main` in a clean checkout. Use a fork if you cannot push a branch. Keep the original file outside the repo. Do not commit credentials, private paths or screenshots of chats.
2. Run the following from the repository root with Git, [uv](https://docs.astral.sh/uv/) and an authenticated GitHub CLI. Substitute the actual values. Use a unique branch name. These examples assume a POSIX shell and a fork whose upstream remote is called `upstream`. Use `origin` as the base remote when working in the original repository.

```sh
git fetch upstream main
git switch -c emoji/happycat upstream/main
uv run Library/emoji.py add "/path/to/image.gif" \
  --alias happycat --credit '@yourhandle' \
  --source original --permission 'Creator permits redistribution and resizing'
git show upstream/main:Library/manifest.json > .git/emoteswap-base.json
uv run Library/emoji.py check --base .git/emoteswap-base.json
git add Library/emojis/happycat.webp Library/manifest.json Library/README.md
git diff --cached --stat
git diff --cached --check
```

3. Review the converted file, alias, slot, credit and frame count. Confirm only the intended artwork, manifest and gallery changed. For third-party work use a public HTTPS source and the actual permission details. Never invent them.
4. Push to your branch and open a PR. Replace OWNER with your GitHub login or the owner of your branch.

```sh
git commit -m "Add happycat to Travel and places"
git push -u origin emoji/happycat
gh pr create --repo SimonLhoest/EmoteSwap --base main --head OWNER:emoji/happycat \
  --title "Add happycat" --body "Include slot, credit, permission and checks here."
```

If GitHub access is unavailable, provide the patch and explain what remains. Do not push directly to main. If another PR takes your slot or generation, regenerate from the latest main using the original input on a fresh branch. Preserve the other contributor's changes.

## How slots and updates work

- PNG, JPEG, GIF, APNG or WebP up to 16 MB and 300 frames. The helper strips metadata, scales to fit 160 px and writes WebP. Use lowercase letters, digits, hyphens or underscores for aliases. Start with a letter or digit.
- The helper takes the first free Travel and places slot, calculates SHA-256, records the source, increases the generation and updates the gallery. Never replace an occupied slot for a new emoji.
- For a requested removal, remove the entry and its unused file. For an alias change, edit the alias in the manifest. Run `uv run Library/emoji.py refresh` once and check against the base as above. Do not renumber other slots.
- Maintainers should review the image and rights and run the base check against the current main before merging. Clients reject changed manifests with stale generations. To undo a merge, restore the desired entries and files with a generation higher than every published generation.
- After merge, GitHub clients check main about every five minutes. GitHub caching can add delay. Auto-apply waits for Teams to close. No app release is needed for library changes.
