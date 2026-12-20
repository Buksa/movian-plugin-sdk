var assert = require('assert');
var fs = require('fs');
var pagination = require('../lib/pagination/lib/pagination');

function FakeClock() {
    this.now = 0;
    this.nextId = 1;
    this.tasks = [];
}

FakeClock.prototype.setTimeout = function (fn, delay) {
    var task = {
        id: this.nextId++,
        at: this.now + delay,
        fn: fn,
        canceled: false
    };
    this.tasks.push(task);
    return task.id;
};

FakeClock.prototype.clearTimeout = function (id) {
    this.tasks.forEach(function (task) {
        if (task.id === id) task.canceled = true;
    });
};

FakeClock.prototype.runNext = function () {
    var task;
    var index = -1;

    this.tasks.sort(function (a, b) {
        return a.at - b.at || a.id - b.id;
    });

    for (var i = 0; i < this.tasks.length; i++) {
        if (!this.tasks[i].canceled) {
            index = i;
            break;
        }
    }

    if (index === -1) return false;

    task = this.tasks.splice(index, 1)[0];
    this.now = task.at;
    task.fn();
    return true;
};

FakeClock.prototype.runAll = function () {
    while (this.runNext()) {}
};

function harness(options) {
    options = options || {};
    var clock = new FakeClock();
    var loads = [];
    var events = {
        starts: [],
        ends: [],
        items: [],
        errors: [],
        more: []
    };

    var pager = pagination.create({
        scheduler: clock,
        active: function () { return !options.closed; },
        loadPage: function (pageNumber, callback) {
            loads.push({ page: pageNumber, callback: callback });
        },
        lifecycle: {
            start: function (pageNumber) {
                events.starts.push(pageNumber);
            },
            end: function (reason, pageNumber) {
                events.ends.push({ reason: reason, page: pageNumber });
            },
            items: function (items) {
                events.items.push(items);
                return items.length;
            },
            error: function (err) {
                events.errors.push(err.message);
            },
            more: function (hasMore) {
                events.more.push(hasMore);
            }
        }
    });

    return {
        clock: clock,
        loads: loads,
        events: events,
        pager: pager
    };
}

function test(name, fn) {
    try {
        fn();
        console.log('ok - ' + name);
    } catch (err) {
        console.error('not ok - ' + name);
        throw err;
    }
}

test('first layout alone does not request page two', function () {
    var h = harness();

    h.pager.load();
    h.pager.load();

    assert.deepStrictEqual(h.loads.map(function (load) { return load.page; }), [1]);
    assert.deepStrictEqual(h.events.starts, [1]);

    h.loads[0].callback(null, {
        items: ['one'],
        hasMore: true,
        cacheHit: false
    });

    assert.deepStrictEqual(h.events.items, [['one']]);
    assert.deepStrictEqual(h.events.ends, [{ reason: 'success', page: 1 }]);
    assert.deepStrictEqual(h.events.more, []);

    h.pager.ready();
    h.clock.runAll();
    assert.deepStrictEqual(h.events.more, []);
    h.pager.position(2);
    assert.deepStrictEqual(h.events.more, [true]);
});

test('completes a short page without pacing', function () {
    var h = harness();

    h.pager.load();
    h.loads[0].callback(null, {
        items: ['last'],
        hasMore: false,
        cacheHit: false
    });

    assert.deepStrictEqual(h.events.more, [false]);
    assert.deepStrictEqual(h.events.ends, [{ reason: 'success', page: 1 }]);
});

test('buffers only one page, then consumes it on demand without another request', function () {
    var h = harness();
    h.pager.load();
    h.loads[0].callback(null, {items: ['one'], hasMore: true});
    h.pager.position(1);
    h.loads[1].callback(null, {items: ['two'], hasMore: true});
    h.pager.position(1);
    h.pager.ready();
    h.clock.runAll();
    assert.deepStrictEqual(h.events.items, [['one']]);
    h.pager.position(2);
    h.pager.load();
    h.pager.load();
    assert.deepStrictEqual(h.events.items, [['one'], ['two']]);
    assert.strictEqual(h.loads.length, 2);
});

test('scroll joins a prefetch and a closed page ignores the reply', function () {
    var state = {};
    var h = harness(state);
    h.pager.load();
    h.loads[0].callback(null, {items: ['one'], hasMore: true});
    h.pager.position(1);
    h.pager.position(2);
    h.pager.load();
    h.pager.load();
    assert.strictEqual(h.loads.length, 2);
    state.closed = true;
    h.loads[1].callback(null, {items: ['late'], hasMore: true});
    h.clock.runAll();
    assert.deepStrictEqual(h.events.items, [['one']]);
});

test('a failed prefetch is retried only on demand', function () {
    var h = harness();
    h.pager.load();
    h.loads[0].callback(null, {items: ['one'], hasMore: true});
    h.pager.position(1);
    h.clock.runNext();
    h.pager.position(2);
    h.pager.load();
    h.loads[1].callback(null, {items: ['late'], hasMore: true});
    h.loads[2].callback(null, {items: ['two'], hasMore: false});
    assert.deepStrictEqual(h.loads.map(function (r) { return r.page; }), [1, 2, 2]);
    assert.deepStrictEqual(h.events.items, [['one'], ['two']]);
    assert.deepStrictEqual(h.events.errors, []);
});

test('ignores a callback after timeout cancellation', function () {
    var h = harness();

    h.pager.load();
    h.clock.runNext();

    assert.deepStrictEqual(h.events.ends, [{ reason: 'timeout', page: 1 }]);
    assert.deepStrictEqual(h.events.items, []);
    assert.strictEqual(h.events.errors.length, 1);
    // Re-armed, so Movian asks again and the same page is retried.
    assert.deepStrictEqual(h.events.more, [true]);

    h.loads[0].callback(null, {
        items: ['late'],
        hasMore: false,
        cacheHit: false
    });

    assert.deepStrictEqual(h.events.items, []);
    assert.deepStrictEqual(h.events.more, [true]);

    h.pager.load();
    assert.strictEqual(h.loads[1].page, 1);
});

test('a synchronous provider exception completes the load and clears the timer', function () {
    var events = [];
    var clock = new FakeClock();
    var pager = pagination.create({
        scheduler: clock,
        loadPage: function () { throw new Error('unavailable'); },
        lifecycle: {
            start: function () {},
            error: function (e) { events.push(e.message); },
            end: function (reason) { events.push(reason); },
            more: function (value) { events.push(value); }
        }
    });
    pager.load();
    clock.runAll();
    assert.deepStrictEqual(events, ['unavailable', 'error', false]);
});

test('the default M7 renderer counts unique destinations and stops repeated pages', function () {
    var move, ready, calls = 0, titles = [];
    var page = {
        model: {}, metadata: {},
        onEvent: function (name, fn) { if (name === 'GridReady') ready = fn; },
        appendItem: function (url, type, meta) { titles.push(meta.title); },
        haveMore: function (value) { page.more = value; }
    };
    pagination.attach(page, {
        prop: {
            isZombie: function () { return false; },
            subscribeValue: function (_, cb) { move = cb; }
        },
        loadPage: function (number, done) {
            calls++;
            done(null, { items: [{url: 'demo:1', type: 'video', metadata: {title: 'One'}}], hasMore: true });
        }
    });
    ready();
    assert.strictEqual(calls, 1);
    move(2);
    for (var i = 0; i < 5; i++) page.asyncPaginator();
    assert.strictEqual(calls, 4);
    assert.strictEqual(page.more, false);
    assert.strictEqual(page.entries, 1);
    assert.deepStrictEqual(titles, ['One']);
});

test('an empty first page immediately loads cards and clears the empty-state error', function () {
    var calls = [];
    var page = {
        model: {}, metadata: {},
        onEvent: function () {},
        appendItem: function (url) { page.rendered.push(url); },
        rendered: [],
        haveMore: function (value) { page.more = value; }
    };
    pagination.attach(page, {
        prop: {
            isZombie: function () { return false; },
            subscribeValue: function () {}
        },
        loadPage: function (number, done) {
            calls.push(number);
            if (number === 1) done(null, {items: [], hasMore: true});
            else done(null, {items: [{url: 'card:one'}], hasMore: false});
        }
    });

    assert.deepStrictEqual(calls, [1, 2]);
    assert.deepStrictEqual(page.rendered, ['card:one']);
    assert.strictEqual(page.entries, 1);
    assert.strictEqual(page.metadata.error, '');
    assert.strictEqual(page.more, false);
});

test('three empty pages stop without requesting a fourth', function () {
    var calls = [];
    var page = {
        model: {}, metadata: {},
        onEvent: function () {},
        appendItem: function () {},
        haveMore: function (value) { page.more = value; }
    };
    pagination.attach(page, {
        prop: {
            isZombie: function () { return false; },
            subscribeValue: function () {}
        },
        loadPage: function (number, done) {
            calls.push(number);
            done(null, {items: [], hasMore: true});
        }
    });

    assert.deepStrictEqual(calls, [1, 2, 3]);
    assert.strictEqual(page.more, false);
});

test('one new URL near the end re-arms pagination without another focus change', function () {
    var move, more, page = {
        model: {}, metadata: {},
        onEvent: function () {},
        appendItem: function () {},
        haveMore: function (value) { more = value; }
    };
    pagination.attach(page, {
        prop: {
            isZombie: function () { return false; },
            subscribeValue: function (_, cb) { move = cb; }
        },
        loadPage: function (number, done) {
            var items = [];
            for (var id = 1; id <= 24 + number; id++) items.push({url: 'card:' + id});
            done(null, {items: items, hasMore: number < 3});
        }
    });
    move(2 + page.entries);
    assert.strictEqual(more, true);
    more = false;
    page.asyncPaginator();
    assert.strictEqual(page.entries, 26);
    move(2 + page.entries);
    assert.strictEqual(more, true);
    page.asyncPaginator();
    assert.strictEqual(page.entries, 27);
    assert.strictEqual(more, false);
});

test('catalog demand view includes entry count in near-end demand', function () {
    var view = fs.readFileSync(require('path').join(__dirname, '../lib/pagination/views/catalog_demand.view'), 'utf8');
    assert.match(view, /catalogPosition\s*>\s*\$self\.entries\s*-\s*8\s*,\s*2\s*\+\s*\$self\.entries/);
});

test('renders an error and stops after a failed page load', function () {
    var h = harness();
    var failure = new Error('network down');

    h.pager.load();
    h.loads[0].callback(failure);

    assert.deepStrictEqual(h.events.errors, ['network down']);
    assert.deepStrictEqual(h.events.more, [false]);
    assert.deepStrictEqual(h.events.ends, [{ reason: 'error', page: 1 }]);
});
