.pragma library

let _xkbLayouts = null;

function hasXkbLayouts() {
    return _xkbLayouts !== null;
}

function getXkbLayouts() {
    return _xkbLayouts || [];
}

function setXkbLayouts(layouts) {
    _xkbLayouts = layouts || [];
}
