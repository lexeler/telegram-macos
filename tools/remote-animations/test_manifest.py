import os
import tempfile
import types
import unittest

import manifest


class ManifestTests(unittest.TestCase):
    def test_check_compares_declared_sizes_with_resource_bytes(self):
        catalog = manifest.load(manifest.MANIFEST)
        self.assertEqual(manifest.problems(catalog), [])

        expected = []
        for extension in ('tgs',):
            entry = next(item for item in catalog['entries'] if item.get('ext', 'tgs') == extension)
            actual = entry['size']
            entry['size'] += 1
            expected.append('%s.%s: manifest size %d, file size %d; rerun manifest.py generate' %
                            (entry['name'], extension, actual + 1, actual))
        self.assertCountEqual(manifest.problems(catalog), expected)

    def test_link_puts_every_animation_of_the_app_into_one_folder(self):
        with tempfile.TemporaryDirectory() as folder:
            os.symlink(os.path.join(folder, 'moved.tgs'), os.path.join(folder, 'menu_smile.tgs'))
            for _ in range(2):
                manifest.link(types.SimpleNamespace(folder=folder))
            expected = {name: os.path.join(path, name) for path, _, names in os.walk(os.path.join(manifest.ROOT, 'Resources')) for name in names
                        if name.endswith('.tgs') or os.path.basename(path) == 'lottie'}
            self.assertEqual({name: os.path.realpath(os.path.join(folder, name)) for name in os.listdir(folder)}, expected)
            self.assertLessEqual({'login_airplane.tgs', 'menu_smile.tgs', 'dice_roll.tgs', 'archiveAvatar.json'}, set(expected))


if __name__ == '__main__':
    unittest.main()
