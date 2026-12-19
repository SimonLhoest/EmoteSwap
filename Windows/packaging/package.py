"""Create two self-contained standard-user packages. No linked library is embedded."""
import base64
import hashlib
from html.parser import HTMLParser
from pathlib import Path
import re
import struct
import subprocess
import sys
import zipfile

root=Path(__file__).resolve().parent.parent
out=Path(sys.argv[1]).resolve()
def goenv(k):
    return Path(subprocess.check_output(["go","env",k],text=True).strip())
mods=goenv("GOMODCACHE")
goroot=goenv("GOROOT")
notices=[
    ("Go standard library",goroot/"LICENSE"),
    ("Brotli",mods/"github.com/andybalholm/brotli@v1.3.0/LICENSE"),
    ("WebView2 bindings",mods/"github.com/wailsapp/go-webview2@v1.0.23/LICENSE"),
    ("WebView2 loader",mods/"github.com/wailsapp/go-webview2@v1.0.23/webviewloader/LICENSE"),
    ("Go image",mods/"golang.org/x/image@v0.49.0/LICENSE"),
    ("Go system",mods/"golang.org/x/sys@v0.51.0/LICENSE"),
]
third="\n\n".join(name+"\n\n"+path.read_text().strip() for name,path in notices)
icon=base64.b64encode((root.parent/"SharedUI/assets/brand.png").read_bytes()).decode("ascii")
guide=(root/"packaging/Start.html").read_text()
def digest(data):
    return hashlib.sha256(data).hexdigest()
def validate_pe(data,cpu):
    assert data[:2]==b"MZ"
    offset=struct.unpack_from("<I",data,60)[0]
    assert data[offset:offset+4]==b"PE\0\0"
    assert struct.unpack_from("<H",data,offset+4)[0]==cpu
    assert struct.unpack_from("<H",data,offset+24)[0]==0x20b
    assert struct.unpack_from("<H",data,offset+24+68)[0]==2
    assert b'asInvoker' in data and b'requireAdministrator' not in data
    assert b'EmoteSwap.Desktop' in data
    assert b'EmoteSwap  \xc2\xb7  Windows beta' in data
def main():
    for directory,arch,cpu,device in [('amd64','x64',0x8664,'a Windows 11 PC with an Intel or AMD x64 processor'),('arm64','ARM64',0xaa64,'a Windows 11 PC with an ARM64 processor')]:
        path=out/directory
        exe=(path/"EmoteSwap.exe").read_bytes()
        validate_pe(exe,cpu)
        text=guide.replace("@@ICON@@",icon).replace("@@ARCH@@",arch).replace("@@DEVICE@@",device)
        assert "@@" not in text
        HTMLParser().feed(text)
        (path/"Start Here.html").write_text(text,encoding="utf-8")
        (path/"Third Party Notices.txt").write_text(third+"\n",encoding="utf-8")
        (path/"SHA256.txt").write_text(digest(exe)+"  EmoteSwap.exe\n",encoding="ascii")
        dest=out/("EmoteSwap-2.8.1-Windows-"+arch+"-beta.zip")
        members=["EmoteSwap.exe","Start Here.html","Third Party Notices.txt","SHA256.txt"]
        with zipfile.ZipFile(dest,"w",compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
            for f in members:
                z.write(path/f,f)
        with zipfile.ZipFile(dest) as z:
            assert not z.testzip() and z.namelist()==members
            assert digest(z.read("EmoteSwap.exe"))==z.read("SHA256.txt").decode().split()[0]
            assert z.read("EmoteSwap.exe")==exe
        print(dest.name,arch,len(exe),digest(dest.read_bytes()))
if __name__=="__main__":
    main()
