// Catalog pagination: one outstanding request or one buffered page, never both.
function create(options) {
    var clock = options.scheduler || { setTimeout: setTimeout, clearTimeout: clearTimeout };
    var lifecycle = options.lifecycle;
    var nextPage = 1;
    var available = true;
    var pending = null;
    var buffered = null;
    var demand = 0;
    var repeats = 0;
    var addedTotal = 0;

    function active() {
        return !options.active || options.active();
    }

    function arm() {
        // M7 can consider the last tile active during the first layout. Only
        // allow the cloner to advance when focus or hover reaches the last rows.
        if (active() && available && (!pending || !pending.wanted) && demand === 2) {
            lifecycle.more(true);
        }
    }

    function publish(result) {
        // The grid will recalculate proximity against the new entry count.
        var added = lifecycle.items(result.items);
        addedTotal += added;
        repeats = added ? 0 : repeats + 1;
        if (added) demand = 0;
        available = result.hasMore && repeats < 3;
        lifecycle.end('success', nextPage);
        nextPage++;
        if (!available) lifecycle.more(false);
        else if (!addedTotal) {
            lifecycle.start(nextPage);
            request(false);
        } else arm();
    }

    function request(speculative) {
        var job = pending = { wanted: !speculative };
        var timer = clock.setTimeout(function () {
            finish(new Error('превышено время ожидания'), null, 'timeout');
        }, 15000);

        function finish(err, result, reason) {
            if (pending !== job) return;
            pending = null;
            clock.clearTimeout(timer);
            if (!active()) return;
            if (!job.wanted) {
                if (!err) buffered = result;
                arm();
                return;
            }
            if (!err) return publish(result);
            lifecycle.error(err);
            lifecycle.end(reason || 'error', nextPage);
            available = reason === 'timeout';
            if (available && nextPage > 1) arm();
            else lifecycle.more(available);
        }
        try {
            options.loadPage(nextPage, finish);
        } catch (err) {
            if (pending !== job) throw err;
            finish(err);
        }
    }

    function load() {
        if (!active() || !available || (pending && pending.wanted)) return;
        if (nextPage > 1 && demand !== 2) return;
        lifecycle.start(nextPage);
        if (pending) {
            pending.wanted = true;
        } else if (buffered) {
            var result = buffered;
            buffered = null;
            publish(result);
        } else {
            request(false);
        }
    }

    function position(level) {
        demand = level;
        if (!available || !active()) return;
        if (level === 1 && nextPage > 1 && !pending && !buffered) request(true);
        else arm();
    }

    return { load: load, position: position, ready: arm };
}

// Attach once per Movian raw page. The provider owns transport and converts
// its results to {items: [{url, type, metadata}], hasMore: Boolean}.
function attach(page, options) {
    var prop = options.prop || require('movian/prop');
    var seen = Object.create(null);
    var render = options.render || function (target, items) {
        items.forEach(function (item) {
            target.appendItem(item.url, item.type, item.metadata);
        });
        return items.length;
    };

    page.entries = 0;
    page.metadata.error = '';
    page.metadata.notice = '';
    var pager = create({
        active: function () { return !prop.isZombie(page.root); },
        loadPage: options.loadPage,
        lifecycle: {
            start: function () { if (!page.entries) page.loading = true; },
            end: function () { page.loading = false; },
            items: function (items) {
                page.metadata.error = '';
                page.metadata.notice = '';
                var unique = items.filter(function (item) {
                    if (seen[item.url]) return false;
                    seen[item.url] = true;
                    return true;
                });
                if (!unique.length && page.entries) return 0;
                var added = render(page, unique);
                page.entries += added;
                if (!page.entries && !options.render) page.metadata.error = 'Нет данных';
                return added;
            },
            error: function (err) {
                var message = 'Ошибка загрузки каталога: ' + (err.message || 'повторите попытку');
                if (page.entries) page.metadata.notice = message;
                else page.metadata.error = message;
            },
            more: function (available) { page.haveMore(available); }
        }
    });
    page.asyncPaginator = pager.load;
    page.onEvent('GridReady', pager.ready);
    prop.subscribeValue(page.model.catalogDemand, function (level) {
        pager.position(Math.min(2, Number(level)));
    }, { autoDestroy: true });
    pager.load();
}

module.exports = { create: create, attach: attach };
