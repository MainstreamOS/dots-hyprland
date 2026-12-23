.pragma library

let _snapshot = null;
// Cache TTL: 5 minutes; bypassed on explicit Refresh, cleanup, trash, or EFI resize.
const DEFAULT_TTL_MS = 300000;

function _ensure() {
    if (!_snapshot) {
        _snapshot = {
            disks: [],
            efi: null,
            usage: {},
            cleanups: {},
            cleanedIds: [],
            browseByPath: {},
            largeFiles: [],
            games: [],
            hasLarge: false,
            hasGames: false,
            scanCompletedAt: 0
        };
    }
    return _snapshot;
}

function hasData() {
    return _snapshot !== null && (_snapshot.disks.length > 0 || Object.keys(_snapshot.usage).length > 0);
}

function isFresh(ttlMs) {
    if (!_snapshot || _snapshot.scanCompletedAt <= 0)
        return false;
    const limit = ttlMs !== undefined ? ttlMs : DEFAULT_TTL_MS;
    return (Date.now() - _snapshot.scanCompletedAt) < limit;
}

function snapshot() {
    return _ensure();
}

function setDisks(disks) {
    _ensure().disks = disks || [];
}

function setEfi(efi) {
    _ensure().efi = efi;
}

function setUsage(usage) {
    _ensure().usage = usage || {};
}

function setCleanups(cleanups) {
    _ensure().cleanups = cleanups || {};
}

function setCleanedIds(ids) {
    _ensure().cleanedIds = ids || [];
}

function setBrowse(path, result) {
    if (!path || !result) return;
    const key = String(path).replace(/\/+$/, "");
    _ensure().browseByPath[key] = result;
}

function getBrowse(path) {
    if (!_snapshot || !path) return null;
    const key = String(path).replace(/\/+$/, "");
    return _snapshot.browseByPath[key] || null;
}

function setLargeFiles(entries) {
    const s = _ensure();
    s.largeFiles = entries || [];
    s.hasLarge = true;
}

function setGames(entries) {
    const s = _ensure();
    s.games = entries || [];
    s.hasGames = true;
}

function markScanCompleted() {
    _ensure().scanCompletedAt = Date.now();
}

function invalidate() {
    if (_snapshot)
        _snapshot.scanCompletedAt = 0;
}
