.pragma library

const NON_FOCUS_RE = /^(dismiss|close|cancel|clear|delete|trash|remove|discard|archive|mark\s*(as\s*)?(read|done|seen)|read|seen|done|complete|copy|mute|silence|unmute|reply|respond|quick\s*reply|approve|accept|deny|reject|decline|snooze)\b/i;
const FOCUS_VERB_RE = /^(show|open|view|focus|activate|go\s*to|jump\s*to|switch\s*to|bring\s*to\s*front)\b/i;

function isFocusAction(identifier, label) {
    const id = String(identifier || "").trim();
    const text = String(label || "").trim();
    if (text && NON_FOCUS_RE.test(text)) return false;
    if (id && id.toLowerCase() !== "default" && NON_FOCUS_RE.test(id)) return false;
    if (id.toLowerCase() === "default") return true;
    return FOCUS_VERB_RE.test(text) || FOCUS_VERB_RE.test(id);
}

function norm(s) {
    return String(s || "").trim().toLowerCase();
}

function slug(s) {
    return norm(s).replace(/\.desktop$/, "").replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
}

function stripDesktop(s) {
    return norm(s).replace(/\.desktop$/, "");
}

function splitSegments(s) {
    return norm(s).split(/[^a-z0-9]+/).filter(p => p.length > 0);
}

function tokenMatchesBoundary(haystack, needle) {
    if (!haystack || !needle || needle.length < 3) return false;
    const h = norm(haystack);
    const n = norm(needle);
    if (h === n) return true;
    // Match exact segment or suffix/prefix on non-alphanumeric boundaries
    // (e.g. "antigravity" <-> "antigravity-app", "firefox" <-> "org.mozilla.firefox").
    if (h.startsWith(n + "-") || h.startsWith(n + ".") || h.startsWith(n + "_") || h.startsWith(n + " ")) return true;
    if (h.endsWith("-" + n) || h.endsWith("." + n) || h.endsWith("_" + n) || h.endsWith(" " + n)) return true;
    return splitSegments(h).includes(n);
}

function execBase(execString) {
    const raw = String(execString || "").trim();
    if (!raw) return "";
    const parts = raw.split(/\s+/);
    for (const part of parts) {
        if (!part || part.includes("=")) continue;
        if (part === "env" || part === "/usr/bin/env") continue;
        const cleaned = part.replace(/^["']|["']$/g, "");
        const slash = cleaned.lastIndexOf("/");
        return norm(slash >= 0 ? cleaned.slice(slash + 1) : cleaned);
    }
    return "";
}

function desktopCandidates(notif, desktopEntries) {
    const exact = new Set();
    const loose = new Set();
    const addExact = v => {
        const s = stripDesktop(v);
        if (s) exact.add(s);
        const k = slug(v);
        if (k) exact.add(k);
    };
    const addLoose = v => {
        const s = stripDesktop(v);
        if (s.length >= 3) loose.add(s);
        const k = slug(v);
        if (k.length >= 3) loose.add(k);
    };

    const rawDesktop = notif.desktopEntry || notif.notification?.desktopEntry || notif.notification?.hints?.["desktop-entry"] || "";
    const rawIcon = String(notif.appIcon || "");
    const iconName = (rawIcon && !rawIcon.includes("/") && !rawIcon.includes(":")) ? rawIcon : "";
    const appNames = [notif.sourceApp, notif.appName].filter(Boolean);

    if (rawDesktop) {
        addExact(rawDesktop);
        addLoose(rawDesktop);
    }
    if (iconName) {
        addExact(iconName);
        addLoose(iconName);
    }
    for (const name of appNames) {
        addExact(name);
        addLoose(name);
    }

    const entries = Array.isArray(desktopEntries) ? desktopEntries : [];
    for (const entry of entries) {
        if (!entry) continue;
        const id = stripDesktop(entry.id || "");
        const startup = norm(entry.startupClass || "");
        const name = norm(entry.name || "");
        const icon = norm(entry.icon || "");
        const matched =
            (rawDesktop && (id === stripDesktop(rawDesktop) || startup === norm(rawDesktop))) ||
            (iconName && (icon === norm(iconName) || id === norm(iconName) || startup === norm(iconName))) ||
            appNames.some(a => name === norm(a) || id === slug(a) || startup === norm(a));
        if (!matched) continue;
        if (id) addExact(id);
        if (startup) addExact(startup);
        const bin = execBase(entry.execString);
        if (bin && bin.length >= 3 && bin !== "flatpak" && bin !== "sh" && bin !== "bash") {
            addLoose(bin);
        }
    }

    return { exact: Array.from(exact), loose: Array.from(loose), appNames };
}

function titleHints(notif, appNames) {
    const skip = new Set((appNames || []).map(norm).filter(Boolean));
    const out = [];
    const pushParts = text => {
        const raw = String(text || "").trim();
        if (!raw) return;
        for (const chunk of raw.split(/[\n:|—–-]+/)) {
            const c = chunk.trim().toLowerCase();
            if (c.length >= 4 && !skip.has(c)) out.push(c);
        }
    };
    pushParts(notif.body);
    pushParts(notif.summary);
    return out;
}

function findMatchingWindow(notif, windowList, desktopEntries) {
    if (!notif || notif.phoneOrigin) return null;
    const windows = Array.isArray(windowList) ? windowList : [];
    if (windows.length === 0) return null;

    const { exact, loose, appNames } = desktopCandidates(notif, desktopEntries);
    if (exact.length === 0 && loose.length === 0) return null;
    const hints = titleHints(notif, appNames);

    let best = null;
    let bestTier = 0;
    let bestHintBonus = 0;
    let bestHistory = Number.MAX_SAFE_INTEGER;

    for (const win of windows) {
        if (!win || !win.address) continue;
        if (win.mapped === false) continue;

        const cls = norm(win.class);
        const initCls = norm(win.initialClass);
        const clsSlug = slug(win.class);
        const initSlug = slug(win.initialClass);
        const title = norm(win.title);

        let tier = 0;
        for (const cand of exact) {
            if (cls === cand || initCls === cand || clsSlug === cand || initSlug === cand) {
                tier = 4;
                break;
            }
        }
        if (tier === 0) {
            for (const cand of loose) {
                if (tokenMatchesBoundary(cls, cand) || tokenMatchesBoundary(initCls, cand)) {
                    tier = 2;
                    break;
                }
            }
        }
        if (tier === 0 && title) {
            for (const name of appNames) {
                if (tokenMatchesBoundary(title, name)) {
                    tier = 1;
                    break;
                }
            }
        }
        if (tier === 0) continue;

        let hintBonus = 0;
        if (title) {
            for (const h of hints) {
                if (title.includes(h)) {
                    hintBonus = 1;
                    break;
                }
            }
        }
        const history = typeof win.focusHistoryID === "number" ? win.focusHistoryID : Number.MAX_SAFE_INTEGER;

        const better =
            tier > bestTier ||
            (tier === bestTier && hintBonus > bestHintBonus) ||
            (tier === bestTier && hintBonus === bestHintBonus && history < bestHistory);

        if (better) {
            best = win;
            bestTier = tier;
            bestHintBonus = hintBonus;
            bestHistory = history;
        }
    }

    return best;
}
