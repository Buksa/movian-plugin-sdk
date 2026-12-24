/*
MIT License

Copyright (c) 2026 Buksa

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/
// Vendorable ES5 helper for stable native Movian playback history (MIT).
// A content identity is not a navigation route or a transport URL.
'use strict';

function nonempty(value, label) {
    if (typeof value !== 'string' || !value.trim() || value !== value.trim()) {
        throw new TypeError(label + ' must be a nonempty string without surrounding whitespace');
    }
    return value;
}

function key(namespace, parts) {
    if (typeof namespace !== 'string' || !/^[a-z][a-z0-9+.-]*$/.test(namespace) ||
        /^(https?|file|videoparams)$/.test(namespace)) {
        throw new TypeError('use a plugin-owned lowercase namespace');
    }
    if (!Array.isArray(parts) || !parts.length) {
        throw new TypeError('at least one stable identity part is required');
    }
    var encoded = [];
    for (var i = 0; i < parts.length; i++) {
        encoded.push(encodeURIComponent(nonempty(parts[i], 'identity part')));
    }
    return namespace + ':' + encoded.join(':');
}

function canonical(value) {
    nonempty(value, 'canonical key');
    if (value.indexOf('videoparams:') === 0) {
        throw new TypeError('canonical key must not be a videoparams URL');
    }
    return value;
}

// A normal video row already binds its route. If its identity differs,
// suppress that automatic binding and make exactly one explicit binding.
function appendVideo(page, route, identity, metadata) {
    nonempty(route, 'navigation route');
    canonical(identity);
    if (route === identity) {
        return page.appendItem(route, 'video', metadata);
    }
    var bind = require('native/metadata').bindPlayInfo;
    if (typeof bind !== 'function') {
        throw new Error('native/metadata.bindPlayInfo is unavailable');
    }
    var item = page.appendItem(route, 'directory', metadata);
    item.root.type = 'video';
    bind(item.root, identity);
    return item;
}

// Use the same key in the player. Preserve all other videoparams fields;
// never modify the caller's object or silently accept a different key.
function videoUrl(identity, params) {
    canonical(identity);
    if (!params || typeof params !== 'object' || Array.isArray(params)) {
        throw new TypeError('videoparams must be an object');
    }
    if (params.canonicalUrl !== undefined && params.canonicalUrl !== identity) {
        throw new Error('videoparams canonicalUrl conflicts with the content identity');
    }
    if (typeof params.toJSON === 'function') {
        throw new TypeError('videoparams must not override JSON serialization');
    }
    var result = Object.create(null);
    Object.keys(params).forEach(function (field) {
        result[field] = params[field];
    });
    result.canonicalUrl = identity;
    return 'videoparams:' + JSON.stringify(result);
}

exports.key = key;
exports.appendVideo = appendVideo;
exports.videoUrl = videoUrl;
