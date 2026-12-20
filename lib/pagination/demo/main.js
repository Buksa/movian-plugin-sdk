var pages = require('movian/page');
var pagination = require('./lib/pagination');

var icons = ['ic_movie_48px', 'ic_tv_48px', 'ic_local_movies_48px', 'ic_apps_48px'];

function loadPage(number, done) {
    var items = [];
    var first = (number - 1) * 25 + 1;
    var last = Math.min(first + 24, 63);
    for (var id = first; id <= last; id++) {
        items.push({
            url: 'pagerdemo:detail:' + id,
            type: 'directory',
            metadata: {
                title: 'Карточка ' + id,
                icon: 'skin://icons/' + icons[(id - 1) % icons.length] + '.svg'
            }
        });
    }
    done(null, {items: items, hasMore: last < 63});
}

new pages.Route('pagerdemo:start$', function (page) {
    page.loading = true;
    page.type = 'raw';
    page.model.contents = 'grid';
    page.metadata.title = 'Каталог';
    page.metadata.glwview = Plugin.path + 'views/grid_video_switcher.view';
    pagination.attach(page, {loadPage: loadPage});
});

new pages.Route('pagerdemo:detail:([0-9]+)$', function (page, id) {
    page.type = 'directory';
    page.metadata.title = 'Карточка ' + id;
    page.appendItem('pagerdemo:start', 'directory', {title: 'Открыть каталог заново'});
    page.loading = false;
});
