"""Exercise the installed pagination command without a core, DevKit or network."""

import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class Pagination(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.home = Path(temp.name)
        cls.env = {'HOME': str(cls.home), 'PATH': os.environ['PATH'],
                   'MOVIAN_SDK_LIBDIR': str(cls.home / 'sdk-lib')}
        subprocess.run(['bash', str(ROOT / 'install.sh'), '--no-devkit'], cwd=cls.home,
                       env=cls.env, check=True, stdout=subprocess.PIPE)

    def generate(self, *args, success=True, exit_code=None):
        result = subprocess.run([str(self.home / '.local/bin/mdev'), 'pagination', *args],
                                cwd=self.home, env=self.env, capture_output=True, text=True)
        expected = 0 if success else (1 if exit_code is None else exit_code)
        self.assertEqual(result.returncode, expected, result.stderr)
        return result

    def test_reinstall_replaces_installed_templates(self):
        installed = self.home / 'sdk-lib/pagination'
        stray = installed / 'stale-template.view'
        stray.write_text('stale')
        subprocess.run(['bash', str(ROOT / 'install.sh'), '--no-devkit'], cwd=self.home,
                       env=self.env, check=True, stdout=subprocess.PIPE)
        self.assertFalse(stray.exists())
        self.assertEqual((installed.stat().st_mode & 0o777), 0o755)
        expected = {
            str(path.relative_to(ROOT / 'lib/pagination'))
            for pattern in ('lib/*.js', 'views/*.view', 'demo/*.js', 'demo/*.json')
            for path in (ROOT / 'lib/pagination').glob(pattern)
        }
        actual = {str(path.relative_to(installed)) for path in installed.rglob('*') if path.is_file()}
        self.assertEqual(actual, expected)

    def test_installed_demo_is_self_contained(self):
        self.generate('--demo', 'demo grid')
        demo = self.home / 'demo grid'
        manifest = json.loads((demo / 'plugin.json').read_text())
        self.assertTrue((demo / manifest['file']).is_file())
        self.assertEqual(len(list((demo / 'views').glob('grid_video_content_*.view'))), 4)
        for view in (demo / 'views').glob('*.view'):
            for include in re.findall(r'^\s*#include "([^"]+)"', view.read_text(), re.M):
                self.assertTrue((view.parent / include).is_file(), f'{view.name}: missing {include}')
        # Only substitute M7's page and property bindings, not the generated pager.
        subprocess.run(['node', '-e', """
const assert = require('assert');
const routes = {};
let move;
const page = {model: {}, metadata: {}, urls: [],
    appendItem(url) { this.urls.push(url); },
    onEvent(name, fn) { this[name] = fn; },
    haveMore(value) { this.more = value; }
};
global.Plugin = {path: './'};
const Module = require('module');
const original = Module.prototype.require;
Module.prototype.require = function(id) {
    if (id === 'movian/page') return {Route: function(pattern, handler) { routes[pattern] = handler; }};
    if (id === 'movian/prop') return {
        subscribeValue(_, fn) { move = fn; }, isZombie() { return false; }
    };
    return original.call(this, id);
};
require('./' + require('./plugin.json').file);
routes['pagerdemo:start$'](page);
assert(require('fs').existsSync(page.metadata.glwview));
page.GridReady();
assert.equal(page.entries, 25);
for (const total of [50, 63]) {
    move(1);
    move(2);
    assert(page.more);
    page.asyncPaginator();
    assert.equal(page.entries, total);
}
assert.equal(page.more, false);
assert.equal(page.urls[62], 'pagerdemo:detail:63');
"""], cwd=demo, env=self.env, check=True)

    def test_custom_grid_preserves_existing_plugin(self):
        plugin = self.home / 'custom'
        plugin.mkdir()
        (plugin / 'main.js').write_text('original')
        self.generate('--custom-view', plugin)
        self.assertEqual((plugin / 'main.js').read_text(), 'original')
        self.assertTrue((plugin / 'lib/pagination.js').is_file())
        self.assertEqual([p.name for p in (plugin / 'views').iterdir()], ['catalog_demand.view'])
        result = self.generate('--demo', plugin, success=False)
        self.assertRefusal(result)

    def test_last_file_conflict_leaves_no_partial_grid(self):
        plugin = self.home / 'conflict'
        (plugin / 'views').mkdir(parents=True)
        existing = plugin / 'views/grid_video_content_netflix.view'
        existing.write_text('keep')
        result = self.generate(plugin, success=False)
        self.assertRefusal(result)
        self.assertFalse((plugin / 'lib').exists())
        self.assertEqual(existing.read_text(), 'keep')

    def test_symlinked_destination_root_is_accepted_for_both_modes(self):
        for mode in ('--custom-view', '--demo'):
            real = self.home / f'{mode[2:]}-real'
            real.mkdir()
            link = self.home / f'{mode[2:]}-link'
            link.symlink_to(real, target_is_directory=True)
            self.generate(mode, link)
            if mode == '--custom-view':
                self.assertTrue((real / 'views/catalog_demand.view').is_file())
            else:
                self.assertTrue((real / 'plugin.json').is_file())
                self.assertTrue((real / 'main.js').is_file())

    def test_does_not_write_through_symlink(self):
        plugin = self.home / 'linked'
        plugin.mkdir()
        (plugin / 'views').symlink_to(self.home)
        result = self.generate(plugin, success=False)
        self.assertRefusal(result)
        self.assertFalse((self.home / 'catalog_demand.view').exists())
        self.assertFalse((plugin / 'lib').exists())

    def test_usage_errors_keep_argparse_exit_code_and_usage(self):
        result = self.generate(success=False, exit_code=2)
        self.assertIn('usage:', result.stderr)
        result = self.generate('--demo', '--custom-view', self.home / 'bad', success=False, exit_code=2)
        self.assertIn('usage:', result.stderr)
        result = self.generate('--bad-flag', self.home / 'bad', success=False, exit_code=2)
        self.assertIn('usage:', result.stderr)

    def test_destination_os_error_is_clean_refusal(self):
        destination = self.home / 'not-a-directory'
        destination.write_text('file')
        result = self.generate('--custom-view', destination, success=False)
        self.assertRefusal(result)

    def assertRefusal(self, result):
        self.assertIn('mdev pagination: ', result.stderr)
        self.assertNotIn('usage:', result.stderr)


if __name__ == '__main__':
    unittest.main()
