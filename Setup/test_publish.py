import tempfile
from pathlib import Path
import unittest
from publish import publish, obsolete

class PublishTests(unittest.TestCase):
    def test_matching_downloads(self):
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp)
            for s in ('2.9-Mac-Setup.zip','2.10-Mac-Setup.zip','2.11-Mac-Setup.zip','2.7-Mac-App.zip','2.7-Windows-ARM64-Setup.exe','2.6-Windows-x64-Setup.exe','2.7-Windows-x64-Setup.exe','2.4-Mac-Setup.zip.bak'):
                (d/('EmoteSwap-'+s)).touch()
            self.assertEqual({f.name for f in obsolete(d,['EmoteSwap-2.10-Mac-Setup.zip','EmoteSwap-2.7-Windows-x64-Setup.exe'])},{'EmoteSwap-2.9-Mac-Setup.zip','EmoteSwap-2.6-Windows-x64-Setup.exe'})
