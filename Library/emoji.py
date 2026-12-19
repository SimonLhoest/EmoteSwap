# /// script
# requires-python = ">=3.10"
# dependencies = ["pillow>=12"]
# ///
"""Maintain the public pack. All paths are relative to this script."""
import argparse
import hashlib
import html
import io
import json
from pathlib import Path
import re
import sys
from urllib.parse import urlparse
from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parent
MANIFEST = ROOT / "manifest.json"
SLOTS = json.loads((ROOT.parent / "SharedUI/assets/slots.json").read_text(encoding="utf-8"))
CATEGORY = "Travel and places"
ORDER = sorted((k for k, s in SLOTS.items() if CATEGORY in s["positions"]),
               key=lambda k: SLOTS[k]["positions"][CATEGORY])
NAME = r"[a-z0-9][a-z0-9_-]{0,63}"
FILE = r"emojis/[a-zA-Z0-9_-]{1,70}\.webp"


def require(condition, why):
    if not condition:
        raise ValueError(why)


def safe_text(value):
    return isinstance(value, str) and 0 < len(value) <= 180 and value.isprintable() and not set(value).intersection("<>|[]")


def validate(doc, extra=None):
    require(doc["version"] == 1 and doc["category"] == CATEGORY, "Unexpected manifest format")
    require(type(doc["generation"]) is int and 1 <= doc["generation"] <= 999999999, "Invalid generation")
    require(isinstance(doc["emotes"], list), "Expected emotes list")
    slots, aliases, files = set(), set(), set()
    total = 0
    for x in doc["emotes"]:
        slot, alias, file = x["slot"], x["alias"], x["file"]
        require(slot in ORDER and slot not in slots, f"Unknown or duplicate slot {slot}")
        require(x["position"] == ORDER.index(slot)+1 and x["emoji"] == SLOTS[slot]["character"], f"Wrong position or glyph for {slot}")
        require(re.fullmatch(NAME, alias) and alias not in aliases, f"Invalid or duplicate alias {alias}")
        require(re.fullmatch(FILE, file) and file.lower() not in files, f"Invalid or duplicate path {file}")
        slots.add(slot)
        aliases.add(alias)
        files.add(file.lower())
        require(safe_text(x["name"]) and safe_text(x["uploader"]), "Invalid name or credit")
        source = x["source"]
        require(source == "original" or (source.startswith("https://") and urlparse(source).hostname and
                not re.search(r'[\s<>()"\[\]|]', source)), "Use original or a public HTTPS source")
        if "permission" in x:
            require(safe_text(x["permission"]), "Invalid permission note")
        path = ROOT / file
        require(not path.is_symlink() and path.resolve().parent == ROOT / "emojis", "Unexpected path")
        if extra and file == extra[0]:
            data = extra[1]
        else:
            require(path.stat().st_size <= 16_000_000, "File too large")
            data = path.read_bytes()
        total += len(data)
        require(len(data) <= 16_000_000 and total <= 128_000_000, "Desktop size limit exceeded")
        require(hashlib.sha256(data).hexdigest() == x["sha256"], f"SHA-256 mismatch for {file}")
        with Image.open(io.BytesIO(data), formats=["WEBP"]) as img:
            require(1 <= img.n_frames == x["frames"] <= 300 and max(img.size) <= 512 and
                    img.width*img.height*img.n_frames <= 36_000_000, f"Invalid size or frame count for {file}")
            require(not any(img.info.get(k) for k in ("exif", "xmp", "icc_profile")), "Remove metadata")
            for n in range(img.n_frames):
                img.seek(n)
                img.load()


def render(doc):
    head = (ROOT / "README.md").read_text(encoding="utf-8").split("<!-- gallery -->")[0].rstrip()
    lines = [head, "", "<!-- gallery -->", "", "| Slot | Preview | Emote and source | Credit |",
             "| --- | --- | --- | --- |"]
    for x in sorted(doc["emotes"], key=lambda item:item["position"]):
        name = html.escape(x["name"])
        source = name if x["source"] == "original" else f'[{name}]({x["source"]})'
        lines.append(f'| {x["position"]} · {x["emoji"]} | <img src="{x["file"]}" height="32" alt="{name}"> | {source} | {html.escape(x["uploader"])} |')
    return "\n".join(lines)+"\n"


def convert(path):
    require(path.stat().st_size <= 16_000_000, "Resize to at most 16 MB")
    frames, delays = [], []
    with Image.open(path, formats=["PNG","GIF","JPEG","WEBP"]) as img:
        count = getattr(img, "n_frames", 1)
        require(count <= 300 and img.width*img.height*count <= 90_000_000, "Reduce dimensions or duration")
        for i in range(count):
            img.seek(i)
            img.load()
            frame = ImageOps.exif_transpose(img.convert("RGBA"))
            frame.thumbnail((160,160), Image.Resampling.LANCZOS)
            frame.info.clear()
            frames.append(frame)
            delays.append(max(10, min(10000, int(img.info.get("duration") or 100))))
    out = io.BytesIO()
    frames[0].save(out, "WEBP", save_all=True, append_images=frames[1:], loop=0,
                   duration=delays, lossless=True, method=4)
    return out.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action",required=True)
    check = sub.add_parser("check")
    check.add_argument("--base",type=Path,help="Previous manifest for a PR check")
    sub.add_parser("refresh",help="Rebuild previews and increment generation after manual edits")
    add = sub.add_parser("add")
    add.add_argument("image",type=Path)
    for field in ("alias","credit","source","permission"):
        add.add_argument("--"+field,required=True)
    args = parser.parse_args()
    doc = json.loads(MANIFEST.read_text(encoding="utf-8"))
    extra = None
    if args.action == "add":
        validate(doc)
        require(re.fullmatch(NAME,args.alias), "Choose a short lowercase alias (letters, digits, _ or -)")
        used = {x["slot"] for x in doc["emotes"]}
        slot = next((k for k in ORDER if k not in used),None)
        require(slot, "Travel and places is full")
        file = f"emojis/{args.alias}.webp"
        require(not (ROOT/file).exists(), "Image already exists")
        data = convert(args.image)
        extra = (file,data)
        with Image.open(io.BytesIO(data)) as converted:
            doc["emotes"].append(dict(position=ORDER.index(slot)+1,slot=slot,emoji=SLOTS[slot]["character"],
                name=args.alias,alias=args.alias,file=file,source=args.source,uploader=args.credit,
                permission=args.permission,frames=converted.n_frames,sha256=hashlib.sha256(data).hexdigest()))
        print(f"Selected {slot} ({SLOTS[slot]['character']})")
    if args.action != "check":
        doc["generation"] += 1
        doc["emotes"].sort(key=lambda item:item["position"])
    validate(doc,extra)
    text = render(doc)
    if args.action == "check":
        require(text == (ROOT/"README.md").read_text(encoding="utf-8"), "Gallery out of date. Run refresh")
        if args.base:
            old = json.loads(args.base.read_text(encoding="utf-8"))
            require(doc["generation"] > old["generation"], "Increment generation or rebase on main")
            existing = {x["sha256"] for x in old["emotes"]}
            require(all(x.get("permission") for x in doc["emotes"] if x["sha256"] not in existing), "Missing permission note")
    else:
        if extra:
            with (ROOT/extra[0]).open("xb") as f:
                f.write(extra[1])
        (ROOT/"README.md").write_text(text,encoding="utf-8",newline="\n")
        MANIFEST.write_text(json.dumps(doc,ensure_ascii=False,indent=2)+"\n",encoding="utf-8",newline="\n")
    print(f"Verified {len(doc['emotes'])} emotes at generation {doc['generation']}")


if __name__ == "__main__":
    try:
        main()
    except (OSError,ValueError,KeyError,TypeError) as err:
        sys.exit(f"Library check failed: {err}")
