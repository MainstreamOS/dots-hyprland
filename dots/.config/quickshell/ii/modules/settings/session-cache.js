.pragma library

// Process-wide session caches shared across Settings page visits.
// Lives for the lifetime of the Settings QQmlEngine so revisiting pages
// skips repeated static system probes and catalog scans.
// Exposed via getter/setter functions because QML treats imported JS module
// bindings as read-only.

let _updateStatic = null;
let _updatePredict = null;

let _recoverStatic = null;

let _servicesZones = null;
let _servicesBacklights = null;

let _lastDesktopValues = null;
let _lastDesktopCount = -1;
let _allDesktopEntries = null;
let _roleCandidates = ({});

let _accountsState = null;
let _avatarVersions = ({});

function getUpdateStatic() { return _updateStatic; }
function setUpdateStatic(val) { _updateStatic = val; }

function getUpdatePredict() { return _updatePredict; }
function setUpdatePredict(val) { _updatePredict = val; }

function getRecoverStatic() { return _recoverStatic; }
function setRecoverStatic(val) { _recoverStatic = val; }

function getServicesZones() { return _servicesZones; }
function setServicesZones(val) { _servicesZones = val; }

function getServicesBacklights() { return _servicesBacklights; }
function setServicesBacklights(val) { _servicesBacklights = val; }

function _syncDesktopCache(values) {
    const count = values ? values.length : 0;
    if (_lastDesktopValues !== values || _lastDesktopCount !== count) {
        _lastDesktopValues = values;
        _lastDesktopCount = count;
        _allDesktopEntries = null;
        _roleCandidates = ({});
    }
}

function allDesktopEntries(values) {
    _syncDesktopCache(values);
    if (_allDesktopEntries === null)
        _allDesktopEntries = (values ?? []).map(entry => ({ id: entry.id, rank: 1 }));
    return _allDesktopEntries;
}

function getRoleCandidates(roleKey, values) {
    _syncDesktopCache(values);
    return Object.prototype.hasOwnProperty.call(_roleCandidates, roleKey)
        ? _roleCandidates[roleKey]
        : null;
}

function setRoleCandidates(roleKey, rows, values) {
    _syncDesktopCache(values);
    _roleCandidates[roleKey] = rows;
}

function getAccountsState() { return _accountsState; }
function setAccountsState(val) { _accountsState = val; }

function getAvatarVersion(name) { return _avatarVersions[name] ?? 0; }
function bumpAvatarVersion(name) {
    _avatarVersions[name] = (_avatarVersions[name] ?? 0) + 1;
    return _avatarVersions[name];
}
