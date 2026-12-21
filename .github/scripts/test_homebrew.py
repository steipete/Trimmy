from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).parent))
import homebrew

class HomebrewTests(unittest.TestCase):
    def test_cask_keeps_url_and_platform_contract(self):
        source = 'cask "app" do\n  version "1.0.0"\n  sha256 "' + 'a' * 64 + '"\n  url "https://example.com/#{version}.zip"\n  depends_on arch: :arm64\nend\n'
        changed = homebrew.rewrite_cask(source, '1.2.3', 'b' * 64)
        self.assertIn('version "1.2.3"', changed)
        self.assertIn('sha256 "' + 'b' * 64 + '"', changed)
        self.assertIn('depends_on arch: :arm64', changed)
        self.assertIn('https://example.com/#{version}.zip', changed)

    def test_unrecognized_cask_layout_fails_closed(self):
        with self.assertRaises(AssertionError):
            homebrew.rewrite_cask('version = "1.0.0"', '1.2.3', 'b' * 64)

    @patch.dict('os.environ', DRY_RUN='true')
    @patch.object(homebrew, 'api')
    def test_dry_run_cannot_update_the_tap(self, api):
        with self.assertRaisesRegex(AssertionError, 'No tap writes in dry runs'):
            homebrew.main()
        api.assert_not_called()
