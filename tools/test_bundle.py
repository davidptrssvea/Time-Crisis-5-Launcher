"""Run against the output of Build.ps1 -ReviewBundle."""
import io
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
import warnings
import zipfile

from verify_bundle import members, verify

FOLDER = Path(sys.argv.pop(1))


class ReleaseChecks(unittest.TestCase):
    def test_build(self):
        self.assertEqual(len(verify(FOLDER)["entries"]), 23)

    def test_changed_checksum(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "dist"
            shutil.copytree(FOLDER, target)
            (target / "SHA256SUMS.txt").write_text("")
            with self.assertRaisesRegex(ValueError, "checksums"):
                verify(target)

    def test_unexpected_content(self):
        for names in [[], ["one", "one"], ["one", "two"], ["../one"], ["ONE"]]:
            with self.subTest(names=names):
                buf = io.BytesIO()
                with warnings.catch_warnings(), zipfile.ZipFile(buf, "w") as archive:
                    warnings.simplefilter("ignore", UserWarning)
                    for name in names:
                        archive.writestr(name, "data")
                with self.assertRaisesRegex(ValueError, "ZIP entry"):
                    members(buf.getvalue(), {"one"})


if __name__ == "__main__":
    unittest.main()
