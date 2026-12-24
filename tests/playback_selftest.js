// Offline: use the installed module, a faithful fake appendItem, and optionally
// the actual C/Go page wrappers with fake native properties and history.
var assert = require('assert');
var fs = require('fs');
var os = require('os');
var path = require('path');
var vm = require('vm');
var child = require('child_process');

var sdk = path.resolve(__dirname, '..');
var home = fs.mkdtempSync(path.join(os.tmpdir(), 'playback-selftest-'));

function host(source, wrapper) {
    var calls = [];
    var rows = [];
    var native = {
        bindPlayInfo: function (root, identity) {
            calls.push({root: root, key: identity});
        }
    };
    function loadJS(js, extra) {
        var context = {
            exports: {},
            require: function (name) {
                if (name === 'native/metadata') return native;
                if (name === 'movian/prop') return {
                    createRoot: function () { return {}; },
                    setParent: function (root) { rows.push(root); }
                };
                if (name === 'movian/settings') return {};
                throw new Error('unexpected native require: ' + name);
            }
        };
        vm.runInNewContext(js + (extra || ''), context);
        return context.exports;
    }
    var page;
    if (wrapper) {
        var actual = loadJS(fs.readFileSync(wrapper, 'utf8'), '\nexports.TestPage = Page;');
        page = Object.create(actual.TestPage.prototype);
        page.items = [];
        page.model = {nodes: {}};
    } else {
        page = {
            appendItem: function (url, type, metadata) {
                var root = {url: url, type: type, metadata: metadata};
                if (type === 'video') native.bindPlayInfo(root, url);
                rows.push(root);
                return {root: root};
            }
        };
    }
    return {module: loadJS(source), page: page, rows: rows, calls: calls, native: native};
}

function tests(source, wrapper) {
    var h = host(source, wrapper);
    var p = h.module;
    var first = p.key('catalog', ['server-a', 'user-a', 'episode-1']);
    assert.strictEqual(first, 'catalog:server-a:user-a:episode-1');
    assert.notStrictEqual(first, p.key('catalog', ['server-b', 'user-a', 'episode-1']));
    assert.notStrictEqual(first, p.key('catalog', ['server-a', 'user-b', 'episode-1']));
    assert.notStrictEqual(first, p.key('catalog', ['server-a', 'user-a', 'episode-2']));
    assert.notStrictEqual(p.key('catalog', ['a:b', 'c']), p.key('catalog', ['a', 'b:c']));
    assert.notStrictEqual(p.key('catalog', ['a%3Ab']), p.key('catalog', ['a:b']));
    assert.strictEqual(p.key('catalog', ['日本語']), 'catalog:%E6%97%A5%E6%9C%AC%E8%AA%9E');
    assert.throws(function () { p.key('catalog', [' episode']); }, /whitespace/);
    ['http', 'https', 'file', 'Bad', 'videoparams', ''].forEach(function (ns) {
        assert.throws(function () { p.key(ns, ['1']); }, /namespace/);
    });
    assert.throws(function () { p.key('catalog', 'episode'); }, /identity part/);
    [[], [''], [' '], [null], [42], new Array(1)].forEach(function (parts) {
        assert.throws(function () { p.key('catalog', parts); }, /part/);
    });
    var meta = {title: 'Episode 1', duration: 120};
    var route = 'catalog:play:episode-1';
    var item = p.appendVideo(h.page, route, first, meta);
    assert.strictEqual(h.calls.length, 1);
    assert.strictEqual(h.calls[0].key, first);
    assert.strictEqual(h.calls[0].root, item.root);
    assert.strictEqual(item.root.url, route);
    assert.strictEqual(item.root.type, 'video');
    assert.deepStrictEqual(item.root.metadata, meta);
    assert.strictEqual(h.rows.length, 1);
    assert.throws(function () {
        p.appendVideo(h.page, 'videoparams:{"sources":[{"url":"file:///clip.mp4"}]}', first, meta);
    }, /conflicts/);
    assert.throws(function () {
        p.appendVideo(h.page, 'videoparams:{"canonicalUrl":"catalog:other"}', first, meta);
    }, /conflicts/);
    assert.strictEqual(h.rows.length, 1);
    assert.strictEqual(h.calls.length, 1);

    // Standard native path: exactly one automatic binding when route == key.
    var second = p.key('catalog', ['server-a', 'user-a', 'episode-2']);
    var b = p.appendVideo(h.page, second, second, meta);
    assert.strictEqual(h.calls.length, 2);
    assert.strictEqual(h.calls[1].key, second);
    assert.strictEqual(h.calls[1].root, b.root);
    assert.strictEqual(b.root.type, 'video');
    assert.strictEqual(h.rows.length, 2);

    // No partial row for invalid input or unavailable explicit native API.
    assert.throws(function () { p.appendVideo(h.page, route, '', meta); }, /canonical/);
    assert.throws(function () { p.appendVideo(h.page, '', first, meta); }, /navigation/);
    h.native.bindPlayInfo = null;
    assert.throws(function () { p.appendVideo(h.page, route, first, meta); }, /unavailable/);
    assert.strictEqual(h.rows.length, 2);
    assert.strictEqual(h.calls.length, 2);

    var direct = {sources: [{url: 'https://example.invalid/direct?session=ephemeral-a'}],
        title: 'Episode 1', subtitles: [{url: 'file://example.srt'}]};
    var hls = {sources: [{url: 'https://example.invalid/hls?session=ephemeral-b'}], title: 'Episode 1'};
    function decode(params) {
        var url = p.videoUrl(first, params);
        assert.strictEqual(url.substring(0, 12), 'videoparams:');
        return JSON.parse(url.substring(12));
    }
    var original = JSON.stringify(direct);
    var a = decode(direct);
    assert.strictEqual(a.canonicalUrl, h.calls[0].key);
    assert.strictEqual(decode(hls).canonicalUrl, a.canonicalUrl);
    assert.deepStrictEqual(a.sources, direct.sources);
    assert.deepStrictEqual(a.subtitles, direct.subtitles);
    assert.strictEqual(JSON.stringify(direct), original);
    assert.strictEqual(decode({canonicalUrl: first}).canonicalUrl, first);
    assert.throws(function () { p.videoUrl(second, {canonicalUrl: first}); }, /conflicts/);
    assert.throws(function () { p.videoUrl('videoparams:{}', direct); }, /must not/);
    assert.throws(function () { p.videoUrl(first, null); }, /object/);
}

try {
    var libdir = path.join(home, 'sdk lib');
    child.execFileSync('bash', [path.join(sdk, 'install.sh'), '--no-devkit'], {
        cwd: home,
        env: {HOME: home, PATH: process.env.PATH, MOVIAN_SDK_LIBDIR: libdir}
    });
    var installed = fs.readFileSync(path.join(libdir, 'playback.js'), 'utf8');
    assert.strictEqual(installed, fs.readFileSync(path.join(sdk, 'lib/playback.js'), 'utf8'));
    tests(installed);
    console.log('PASS: installed ES5 helper, one binding, identity, immutable videoparams and rejection');
    if (process.env.MOVIAN_TEST_C_PAGE) {
        tests(installed, process.env.MOVIAN_TEST_C_PAGE);
        console.log('PASS: actual C page.js wrapper (fake native host)');
    }
    if (process.env.MOVIAN_TEST_GO_PAGE) {
        tests(installed, process.env.MOVIAN_TEST_GO_PAGE);
        console.log('PASS: actual Go page.js wrapper (fake native host)');
    }
} finally {
    fs.rmSync(home, {recursive: true, force: true});
}
