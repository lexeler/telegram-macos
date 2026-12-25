import importlib.util
import re
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "packages/TelegramHost"))
spec = importlib.util.spec_from_file_location("host_build", ROOT / "packages/TelegramHost/build.py")
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


class HostHelpersTests(unittest.TestCase):
    def test_the_grammars_are_named_before_anything_is_built(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "Package.swift").touch()
            with mock.patch.object(build, "GRAMMARS", Path(folder, "grammars.dat")), mock.patch.object(build, "run") as run, \
                    mock.patch.object(build.platform, "system", return_value="Linux"), mock.patch.object(build.sys, "argv", ["build.py", "--engine", folder]):
                with self.assertRaises(SystemExit) as stop:
                    build.main()
        self.assertIn("grammars.dat", str(stop.exception))
        self.assertIn("submodules/libprisma", str(stop.exception))
        run.assert_not_called()

    def test_the_code_helper_and_its_file_have_the_names_the_app_asks_for(self):
        source = (ROOT / "packages/TelegramXPC/Sources/CodeHighlightCore/CodeHighlightRequest.swift").read_text()
        name, file = re.search(r'IsolatedHelper\(name: "(\w+)".*files: \["([\w.]+)"\]\)', source).groups()
        self.assertIn(name, build.HELPERS["TelegramXPC"])
        self.assertEqual(build.GRAMMARS.name, file)


if __name__ == "__main__":
    unittest.main()
