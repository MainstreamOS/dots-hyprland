.pragma library

let _rx9000 = null;
let _touchpad = null;
let _gesturesSelfHealed = false;
let _countryNames = null;
let _countryRegdb = null;

function hasRx9000() {
    return _rx9000 !== null;
}
function getRx9000() {
    return _rx9000 === true;
}
function setRx9000(val) {
    _rx9000 = !!val;
}

function hasTouchpad() {
    return _touchpad !== null;
}
function getTouchpad() {
    return _touchpad;
}
function setTouchpad(deviceName, internal) {
    _touchpad = {
        deviceName: deviceName || "",
        internal: !!internal
    };
}

function gesturesSelfHealed() {
    return _gesturesSelfHealed;
}
function markGesturesSelfHealed() {
    _gesturesSelfHealed = true;
}

function hasCountryNames() {
    return _countryNames !== null;
}
function getCountryNames() {
    return _countryNames || ({});
}
function setCountryNames(names) {
    _countryNames = names || ({});
}

function hasCountryRegdb() {
    return _countryRegdb !== null;
}
function getCountryRegdb() {
    return _countryRegdb || "";
}
function setCountryRegdb(regdb) {
    _countryRegdb = regdb || "";
}
