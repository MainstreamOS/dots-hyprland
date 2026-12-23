.pragma library

// Optimistic { path, stamp } cache for ThumbnailImage keyed by "<rawPath>|<sizeName>".
// Entries are used immediately on revisit to hit Qt's pixmap cache on frame 1 while
// ThumbnailImage still verifies mtime asynchronously so in-place overwrites never go stale.
const MAX_ENTRIES = 256;
let _entries = ({});
let _order = [];

function get(key) {
    if (!key) return null;
    return _entries[key] || null;
}

function set(key, value) {
    if (!key || !value || !value.path || !value.stamp) return;
    if (!(_entries[key])) {
        _order.push(key);
        if (_order.length > MAX_ENTRIES) {
            const oldest = _order.shift();
            delete _entries[oldest];
        }
    }
    _entries[key] = { path: value.path, stamp: value.stamp };
}

function invalidateKey(key) {
    if (!key || !(_entries[key])) return;
    delete _entries[key];
    const idx = _order.indexOf(key);
    if (idx >= 0) _order.splice(idx, 1);
}

function invalidatePath(rawPath) {
    if (!rawPath) return;
    const prefix = rawPath + "|";
    for (let i = _order.length - 1; i >= 0; i--) {
        if (_order[i].startsWith(prefix)) {
            delete _entries[_order[i]];
            _order.splice(i, 1);
        }
    }
}
