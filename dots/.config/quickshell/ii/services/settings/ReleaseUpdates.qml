pragma Singleton

import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services.core

/*
 * Mainstream OS releases, as opposed to services/Updates.qml which counts
 * pending pacman packages. Reads the release manifest published alongside the
 * website, compares it against the tag updatems last applied, and works out
 * how urgently the user should be told.
 */
Singleton {
    id: root

    // A release picks up urgency as it ages, so someone who ignores a small
    // patch for a month still ends up being told clearly.
    readonly property int staleYellowDays: 7
    readonly property int staleRedDays: 21

    property string installedVersion: ""
    property var pending: []
    property bool checking: false
    // The manifest was fetched since this shell started, so "nothing pending" is an answer.
    property bool checked: false

    readonly property bool updateAvailable: root.pending.length > 0
    readonly property var latest: root.pending.length > 0 ? root.pending[0] : null

    // What a machine several releases behind is actually being offered. The
    // newest release alone is a poor description of that: a patch landing days
    // after a feature release would otherwise be the whole story anyone still
    // on the older version ever sees of it, and the release it fixes would
    // reach them as a line saying how many they had missed.
    //
    // Security first because it is the reason to act now, then the feature
    // release that carries the span, then a patch when that is genuinely all
    // there is. Ties keep the newest, which is where pending already starts.
    readonly property var headline: {
        if (root.pending.length === 0) return null;
        const rank = kind => ({ security: 0, feature: 1, patch: 2 })[String(kind)] ?? 3;
        let best = root.pending[0];
        for (let i = 1; i < root.pending.length; i++) {
            if (rank(root.pending[i].kind) < rank(best.kind)) best = root.pending[i];
        }
        return best;
    }
    readonly property string severity: root.severityOf(root.pending)

    // Anything unrecognised reads as "both" — including the "off" that older
    // settings files carry. Off would hide the widget, and the widget is the
    // only way back to this choice, so there'd be no way to undo it.
    readonly property string notifyMode: {
        const mode = Config.options.updates.release.notify;
        return (mode === "tray" || mode === "notification") ? mode : "both";
    }
    readonly property bool wantTray: root.notifyMode === "both" || root.notifyMode === "tray"
    readonly property bool wantNotification: root.notifyMode === "both" || root.notifyMode === "notification"
    // An update takes an administrator, so nothing calls a standard account to one. The Update page
    // still lists what an administrator hasn't installed yet.
    property bool standardAccount: false
    property string systemVersion: ""
    readonly property bool showIndicator: root.updateAvailable && root.wantTray && !root.standardAccount
    // The Island's title says so until the Update page has been opened for this
    // release, so a newer one raises it again. Not while updates install
    // themselves: there is nothing to go and do.
    readonly property bool islandBanner: root.latest !== null && root.wantTray && !root.standardAccount
        && notifyState.acknowledged !== String(root.latest.version) && AutoUpdate.probedOnce && !AutoUpdate.enabled

    // Red and yellow stay fixed so urgency never fades into a washed-out theme pink (the red matches
    // Discord's tray badge); blue and white are the ordinary text colors and follow the theme.
    function dotColor(tones) {
        return ({
            "red": "#ed4646",
            "yellow": "#fdd835",
            "blue": tones.m3primary
        })[root.severity] ?? tones.colOnLayer1;
    }

    // Said in the notification and again in the hover popup; one wording, so
    // translators see it once.
    function availableLine(version) {
        return Translation.tr("Mainstream OS %1 is available").arg(version);
    }

    // Settings reads installedVersion and latest to show which release it is
    // on, which instantiates this singleton in that process too. Only the main
    // shell announces, or opening Settings could raise a second notification
    // for a release the user has already been told about.
    property bool _announceEnabled: false

    function load() {}

    function refresh() {
        if (root.checking) return;
        root.checking = true;
        installedFetcher.running = true;
    }

    // ---- version handling ------------------------------------------------

    // The same 1-2 digit major cap updatems uses, so the retired date tags
    // (2026.05.11) can't sort above a real release.
    readonly property var semver: /^(\d{1,2})\.(\d+)\.(\d+)$/

    function parseVersion(text) {
        const match = root.semver.exec(String(text ?? "").trim());
        return match ? [parseInt(match[1]), parseInt(match[2]), parseInt(match[3])] : null;
    }

    function newer(a, b) {
        for (let i = 0; i < 3; i++) {
            if (a[i] !== b[i]) return a[i] > b[i];
        }
        return false;
    }

    // ---- severity --------------------------------------------------------

    function daysBehind(releases) {
        // Measured from the oldest pending release, not the newest: being
        // three releases behind is judged on when you fell behind.
        let oldest = null;
        for (const entry of releases) {
            const when = Date.parse(entry.date + "T00:00:00Z");
            if (!isNaN(when) && (oldest === null || when < oldest)) oldest = when;
        }
        if (oldest === null) return 0;
        return Math.max(0, Math.floor((Date.now() - oldest) / 86400000));
    }

    function severityOf(releases) {
        if (releases.length === 0) return "";
        const kinds = releases.map(entry => String(entry.kind ?? "patch").toLowerCase());
        const age = root.daysBehind(releases);
        if (kinds.includes("security") || age >= root.staleRedDays) return "red";
        if (age >= root.staleYellowDays) return "yellow";
        if (kinds.includes("feature")) return "blue";
        return "white";
    }

    // ---- the check -------------------------------------------------------

    function settle(manifest, fetched) {
        let current = root.parseVersion(root.installedVersion);
        // An administrator's update only moves the system and their own desktop on, so what a
        // standard account could still ask for is judged by the system.
        const system = root.standardAccount ? root.parseVersion(root.systemVersion) : null;
        if (system && (!current || root.newer(system, current))) current = system;
        let found = [];
        // With no readable version to compare against we say nothing rather
        // than guess — claiming someone is six releases behind because a
        // marker file was unreadable would be alarming and possibly wrong.
        if (current && manifest && Array.isArray(manifest.releases)) {
            for (const entry of manifest.releases) {
                // The manifest can carry a version that is written up but not
                // cut yet, so the website can show what is coming. It has no
                // tag behind it, so offering it would send updatems after a
                // release that cannot be fetched.
                if (entry?.unreleased) continue;
                const version = root.parseVersion(entry?.version);
                if (version && root.newer(version, current)) found.push({ version: version, entry: entry });
            }
            // The manifest keeps only the newest few, so someone long out of
            // date can be behind a release no longer listed; "latest" names it.
            const latestVersion = root.parseVersion(manifest.latest);
            if (latestVersion && root.newer(latestVersion, current)
                && !found.some(f => String(f.entry.version) === String(manifest.latest))) {
                found.push({ version: latestVersion, entry: { version: manifest.latest, kind: "patch" } });
            }
            found.sort((a, b) => root.newer(a.version, b.version) ? -1 : 1);
        }

        const releases = found.map(f => f.entry);
        root.pending = releases;
        if (fetched)
            root.checked = true;
        if (root._announceEnabled && root.updateAvailable && root.wantNotification) root.maybeNotify();
    }

    // ---- notification ----------------------------------------------------

    // Announcing a release the machine cannot install yet is worse than saying
    // nothing: the [mainstream] repo is still being put in place through the
    // first boot, and an update started against it fails on packages that are
    // not there. Updates watches for the repo to answer, so hold the news until
    // it does and take it up again on the next check. Nothing is lost by
    // waiting, since lastNotified is only written once the notice goes out.
    Timer {
        id: repoWait
        interval: 5000
        repeat: false
        onTriggered: if (root._announceEnabled && root.updateAvailable && root.wantNotification) root.maybeNotify()
    }

    function maybeNotify() {
        if (root.standardAccount) return;
        // Also until automatic updates are known to be on or off, since the notice says which.
        if (!Updates.repoReady || !AutoUpdate.probedOnce) {
            repoWait.restart();
            return;
        }
        const version = String(root.latest.version);
        if (notifyState.lastNotified === version) return;
        notifyState.lastNotified = version;
        notifyStateFile.writeAdapter();

        // Only summary and changes are read here. The manifest also carries the
        // release's raw commit range for the website's technical view; merging
        // any of that into changes would put commit subjects in a desktop
        // notification on every installed machine.
        const shown = root.headline ?? root.latest;
        const summary = String(shown.summary ?? "");
        const changes = (shown.changes ?? []).slice(0, 3);
        let body = summary;
        if (changes.length > 0) body += (body.length > 0 ? "\n" : "") + changes.map(c => "• " + c).join("\n");
        // Name the newest version as well when the release being described is
        // not it, so a later fix does not look like something left out.
        if (root.pending.length > 1) {
            body += `\n\n` + Translation.tr("%1 releases since yours, up to %2.")
                .arg(root.pending.length).arg(String(root.latest.version));
        }
        if (AutoUpdate.enabled)
            body += (body.length > 0 ? "\n\n" : "") + Translation.tr("Mainstream will install it at the next automatic update.");

        notifier.command = ["notify-send", "-a", "Mainstream updates",
            "-i", "mainstream-update",
            "-u", root.severity === "red" ? "critical" : "normal",
            "-A", `open=${Translation.tr("Open updates")}`,
            "-A", `changelog=${Translation.tr("Full changelog")}`,
            root.availableLine(version), body];
        notifier.running = true;
    }

    function openUpdatesPage() {
        root.acknowledge();
        // One window, so a second update cannot start beside the first.
        Session.openSettings("UpdateConfig.qml");
    }

    // The page lists what the release brings, so having opened it once is
    // having seen it. Only the main shell writes the state file.
    function acknowledge() {
        if (!root._announceEnabled || !root.latest) return;
        const version = String(root.latest.version);
        if (notifyState.acknowledged === version) return;
        notifyState.acknowledged = version;
        notifyStateFile.writeAdapter();
    }

    function openChangelog() {
        Quickshell.execDetached(["xdg-open", "https://mainstreamos.org/docs#changelog"]);
    }

    // notify-send prints the chosen action's name and only exits once the
    // notification is answered or dismissed, so this is also the callback.
    Process {
        id: notifier
        stdout: StdioCollector {
            onStreamFinished: {
                const action = text.trim();
                if (action === "open") root.openUpdatesPage();
                else if (action === "changelog") root.openChangelog();
            }
        }
    }

    // ---- inputs ----------------------------------------------------------

    // The clone's tag, or the release this account was made from, or the image's.
    // No answer about the groups counts as an administrator.
    Process {
        id: installedFetcher
        command: ["sh", "-c", 'echo "tag=$(cat "$1" 2>/dev/null || cat "$2" 2>/dev/null || cat /etc/mainstream-dotfiles-tag 2>/dev/null)"; '
            + 'g=$(id -nG 2>/dev/null); if [ -n "$g" ] && ! printf "%s\\n" $g | grep -qx wheel; then echo standard=1; fi; '
            + 'echo "system=$(cat /var/lib/mainstream/system-applied-tag 2>/dev/null)"',
            "sh", Directories.appliedTagPath, Directories.accountTagPath]
        stdout: StdioCollector {
            onStreamFinished: {
                const line = key => (text.split("\n").find(l => l.startsWith(key + "=")) ?? "").slice(key.length + 1).trim();
                root.installedVersion = line("tag");
                root.standardAccount = line("standard") === "1";
                root.systemVersion = line("system");
                manifestFetcher.running = true;
            }
        }
    }

    Process {
        id: manifestFetcher
        command: ["curl", "-sfL", "--compressed", "--max-time", "15", Config.options.updates.release.manifestUrl]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.trim().length > 0) {
                    try {
                        const manifest = JSON.parse(text);
                        if (text !== manifestCache.text()) manifestCache.setText(text);
                        root.settle(manifest, true);
                        root.checking = false;
                        return;
                    } catch (e) {
                        console.log(`[ReleaseUpdates] manifest did not parse: ${e.message}`);
                    }
                }
                // Offline, or the server returned nothing usable. The last
                // good copy still says which release was waiting.
                root.settle(manifestCache.parsed(), false);
                root.checking = false;
            }
        }
    }

    // Re-check when updatems installs something, so the indicator clears
    // rather than advertising a release the user already has.
    FileView {
        path: Directories.appliedTagPath
        watchChanges: true
        onFileChanged: root.refresh()
    }

    FileView {
        id: manifestCache
        path: Directories.releaseManifestPath
        function parsed() {
            try {
                return JSON.parse(manifestCache.text());
            } catch (e) {
                return null;
            }
        }
    }

    // Remembers which release was announced, so a shell reload doesn't
    // re-announce one the user has already been told about.
    FileView {
        id: notifyStateFile
        path: Directories.releaseNotifyStatePath
        watchChanges: false
        onLoadFailed: error => {
            if (error == FileViewError.FileNotFound) writeAdapter();
        }
        JsonAdapter {
            id: notifyState
            property string lastNotified: ""
            property string acknowledged: ""
        }
    }

    Timer {
        interval: Math.max(1, Config.options.updates.release.checkIntervalHours) * 3600 * 1000
        repeat: true
        running: Config.ready
        triggeredOnStart: true
        onTriggered: root.refresh()
    }
}
