.pragma library

let _families = null;

function families() {
    if (_families === null)
        _families = Array.from(Qt.fontFamilies());
    return _families;
}
