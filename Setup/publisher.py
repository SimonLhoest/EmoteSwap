"""Local release settings, never included in the installers."""
import json
from pathlib import Path
import re

CONFIG = Path(__file__).resolve().parent.parent / "publisher.local.json"


def setting(name):
    if not CONFIG.is_file():
        raise ValueError("Configure publisher.local.json as described in Setup/README.md")
    return json.loads(CONFIG.read_text())[name]


def signing_identity():
    identity = setting("identity")
    match = re.fullmatch(r"Developer ID Application: .+ \(([A-Z0-9]{10})\)", identity)
    if not match:
        raise ValueError("Expected a Developer ID Application identity with a team ID")
    return identity, match[1]


def installers():
    path = Path(setting("installers"))
    if not path.is_absolute() or path.name != "Installers" or ".." in path.parts:
        raise ValueError("Expected an absolute path ending in Installers")
    return path


if __name__ == "__main__":
    print(signing_identity()[0])
