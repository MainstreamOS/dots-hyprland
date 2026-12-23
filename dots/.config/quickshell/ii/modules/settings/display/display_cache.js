.pragma library

let _capabilities = null;

function hasCapabilities() {
    return _capabilities !== null;
}

function getCapabilities() {
    return _capabilities;
}

function setCapabilities(caps) {
    _capabilities = caps;
}

function clearCapabilities() {
    _capabilities = null;
}
