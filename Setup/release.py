"""Run locally on the publisher Mac with the completed build directory as argument."""
from pathlib import Path
import base64, hashlib, json, os, shutil, subprocess, sys, tempfile, zipfile

from publisher import signing_identity

version = "2.8.1"
pin = "9nPxKkhXUUMd7/WUO/np8ilTuarzwteKR/+IQRYQTH4="
openssl = "/opt/homebrew/bin/openssl"
key = Path.home() / "Library/Application Support/EmoteSwap/Release signing/release.pem"

def create(root):
    _, team_id = signing_identity()
    public = subprocess.check_output([openssl,"pkey","-in",key,"-pubout","-outform","DER"])
    if public[-32:] != base64.b64decode(pin) or key.stat().st_mode & 0o077:
        raise ValueError("Check signing key identity and permissions.")
    names = [f"EmoteSwap-{version}-{s}" for s in ("Mac-Setup.zip","Mac-App.zip","Windows-x64-Setup.exe","Windows-ARM64-Setup.exe")]
    with tempfile.TemporaryDirectory(dir=root) as temp:
        t = Path(temp)
        pack = t / "Installers"
        pack.mkdir()
        hashes = {}
        for name in names:
            src = root / name
            if src.is_symlink() or not src.is_file() or not 100000 < src.stat().st_size <= 64<<20:
                raise ValueError(name)
            shutil.copyfile(src,pack/name)
            if name.endswith(".exe"):
                data = (pack/name).read_bytes()
                pe = int.from_bytes(data[60:64], "little")
                machine = 0xAA64 if "ARM64" in name else 0x8664
                if data[:2] != b"MZ" or data[pe:pe+4] != b"PE\0\0" or int.from_bytes(data[pe+4:pe+6],"little") != machine:
                    raise ValueError("Check Windows installer architecture")
                hashes[name] = hashlib.sha256(data).hexdigest()
                continue
            # Only sign the feed if the distributed Mac bundles carry valid Apple tickets.
            with tempfile.TemporaryDirectory(dir=t) as tmp:
                subprocess.run(["ditto","-x","-k",pack/name,tmp],check=True)
                app = Path(tmp)/("EmoteSwap Setup.app" if name.endswith("-Setup.zip") else "EmoteSwap.app")
                subprocess.run(["codesign","--verify","--strict","--deep","--all-architectures",f"-R=anchor apple generic and certificate leaf[subject.OU] = \"{team_id}\"",app],check=True)
                subprocess.run(["xcrun","stapler","validate",app],check=True)
            hashes[name] = hashlib.sha256((pack/name).read_bytes()).hexdigest()
        with zipfile.ZipFile(pack/names[0]) as z:
            if z.testzip() or "EmoteSwap Setup.app/Contents/MacOS/Setup" not in z.namelist():
                raise ValueError("Check Mac setup ZIP.")
        payload = json.dumps(dict(format="EmoteSwap/app/1",version=version,files=hashes),sort_keys=True,separators=(",",":")).encode()
        (t/"body").write_bytes(payload)
        (t/"pub").write_bytes(public)
        subprocess.run([openssl,"pkeyutl","-sign","-rawin","-inkey",key,"-in",t/"body","-out",t/"sig"],check=True)
        subprocess.run([openssl,"pkeyutl","-verify","-rawin","-pubin","-inkey",t/"pub","-keyform","DER","-in",t/"body","-sigfile",t/"sig"],check=True)
        def enc(data): return base64.b64encode(data).decode()
        (pack/"latest.json").write_text(json.dumps(dict(body=enc(payload),signature=enc((t/"sig").read_bytes())))+"\n")
        shutil.copyfile(Path(__file__).with_name("README-Install.txt"),pack/"README-Install.txt")
        pack.rename(root/"Installers")
    print("Release ready. After testing, attach the Installers contents to the GitHub release.")
if __name__=="__main__":
    create(Path(sys.argv[1]).resolve())
