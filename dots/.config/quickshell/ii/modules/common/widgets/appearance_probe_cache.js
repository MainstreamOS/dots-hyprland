.pragma library

// Session-static probes shared across Settings page visits.
// Access via functions because QML .pragma library bindings reject direct
// external assignment to module-level variables.
let _blurVariants = null;
let _decoDefaults = null;
let _scrollOverviewEnabled = null;

function getBlurVariants() { return _blurVariants; }
function setBlurVariants(v) { _blurVariants = v; }

function getDecoDefaults() { return _decoDefaults; }
function setDecoDefaults(v) { _decoDefaults = v; }

function getScrollOverviewEnabled() { return _scrollOverviewEnabled; }
function setScrollOverviewEnabled(v) { _scrollOverviewEnabled = v; }
