.pragma library

// Whether a shortcut is being recorded. Settings asks as it closes, since quitting ends
// the capture item before it can turn the other shortcuts back on.
let _capturing = false;

function isCapturing() { return _capturing; }
function setCapturing(val) { _capturing = val; }
