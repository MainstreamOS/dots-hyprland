import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import "thumbnail_cache.js" as ThumbnailCache

/**
 * Thumbnail image. It currently generates to the right place at the right size, but does not handle metadata/maintenance on modification.
 * See Freedesktop's spec: https://specifications.freedesktop.org/thumbnail-spec/thumbnail-spec-latest.html
 *
 * Two modes, split by generateThumbnail:
 *
 * Off, which is what the wallpaper picker uses, is the plain form: point at the
 * name the bulk generator wrote and show it if it is there.
 *
 * On makes this responsible for the file as well, and that brings the problem
 * the plain form doesn't have — the name is an md5 of the *path*, so a source
 * rewritten in place keeps the same thumbnail name and the same URL. Neither
 * the file on disk nor Qt's pixmap cache would notice. So the generator also
 * reports the mtime of whatever it settled on, and that goes in the URL as a
 * ?v= token: a replaced source arrives under a URL nothing has decoded, and an
 * unchanged one keeps hitting the cache.
 */
StyledImage {
    id: root

    property bool generateThumbnail: true
    required property string sourcePath
    property string thumbnailSizeName: Images.thumbnailSizeNameForDimensions(sourceSize.width, sourceSize.height)
    property string thumbnailPath: {
        if (sourcePath.length == 0) return "";
        // sourcePath is already a raw filesystem path (e.g. fileModelData.filePath
        // from FolderListModel — literal spaces, no percent-encoding). Wrapping it
        // in Qt.resolvedUrl() yields a URL with `%20` etc. already in place, after
        // which the per-segment encodeURIComponent below double-encodes (`%` → `%25`)
        // and the resulting md5 no longer matches what generate-thumbnails-magick.sh
        // wrote, so files in directories with whitespace render as transparent
        // tiles in the wallpaper picker. Encode straight from the raw path.
        const rawPath = FileUtils.trimFileProtocol(sourcePath);
        // The md5 must be of the URI byte-for-byte as the generator wrote it,
        // and the bulk generator gets its URI from GIO. GLib leaves @ & = , :
        // $ + raw in a path (they are legal there) while encodeURIComponent
        // escapes all seven, so a wallpaper named with any of them hashed to a
        // name thumbgen never wrote and drew as an empty tile. Encode, then
        // put GLib's raw set back. `;` stays escaped — GLib escapes it too.
        const encodedPath = rawPath.split("/").map(part => encodeURIComponent(part)
            .replace(/%40/g, "@").replace(/%26/g, "&").replace(/%3D/g, "=")
            .replace(/%2C/g, ",").replace(/%3A/g, ":").replace(/%24/g, "$")
            .replace(/%2B/g, "+")).join("/");
        const md5Hash = Qt.md5(`file://${encodedPath}`);
        return `${Directories.genericCache}/thumbnails/${thumbnailSizeName}/${md5Hash}.png`;
    }

    // The file the generator settled on and its mtime, as one object so the two
    // can never be read apart: assigned separately, a source that changed both
    // would publish the new file under the old token for a pass and decode a
    // URL describing neither. Empty until the generator has spoken, so nothing
    // decodes a placeholder and then the real thing.
    property var resolved: ({ path: "", stamp: "" })

    source: {
        if (!root.generateThumbnail) return root.thumbnailPath;
        if (root.resolved.path.length === 0) return "";
        return `file://${root.resolved.path}?v=${root.resolved.stamp}`;
    }

    asynchronous: true
    smooth: true
    mipmap: false

    opacity: status === Image.Ready ? 1 : 0
    Behavior on opacity {
        animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
    }

    function cacheKey() {
        const raw = FileUtils.trimFileProtocol(root.sourcePath || "");
        return raw.length > 0 ? `${raw}|${root.thumbnailSizeName}` : "";
    }

    function applyCached() {
        if (!root.generateThumbnail) return;
        const key = root.cacheKey();
        if (key.length === 0) {
            if (root.resolved.path.length > 0)
                root.resolved = { path: "", stamp: "" };
            return;
        }
        const hit = ThumbnailCache.get(key);
        if (hit) {
            if (root.resolved.path !== hit.path || root.resolved.stamp !== hit.stamp)
                root.resolved = { path: hit.path, stamp: hit.stamp };
        } else if (root.resolved.path.length > 0) {
            root.resolved = { path: "", stamp: "" };
        }
    }

    // One retry per picture: one that can't be decoded would fail again forever.
    property bool retried: false

    onStatusChanged: {
        if (status === Image.Error && !root.retried && root.generateThumbnail && root.resolved.path.length > 0) {
            root.retried = true;
            ThumbnailCache.invalidateKey(root.cacheKey());
            root.resolved = { path: "", stamp: "" };
            root.refresh();
        }
    }

    // The start waits a turn of the event loop. sourcePath and the thumbnail
    // path derived from it are separate properties, and a handler on the first
    // one runs before the second has caught up, so starting straight away hands
    // the generator a path that does not belong to the source it was given.
    function refresh() {
        if (!root.generateThumbnail) return;
        if (FileUtils.trimFileProtocol(root.sourcePath).length === 0) {
            thumbnailGeneration.running = false;
            if (root.resolved.path.length > 0)
                root.resolved = { path: "", stamp: "" };
            return;
        }
        Qt.callLater(root.generateNow);
    }

    function generateNow() {
        if (!root.generateThumbnail) return;
        if (FileUtils.trimFileProtocol(root.sourcePath).length === 0) return;
        root.applyCached();
        thumbnailGeneration.pendingKey = root.cacheKey();
        thumbnailGeneration.running = false;
        thumbnailGeneration.running = true;
    }

    onSourcePathChanged: {
        root.retried = false;
        root.refresh();
    }
    onThumbnailSizeNameChanged: root.refresh()
    Component.onCompleted: {
        root.applyCached();
        root.refresh();
    }

    Process {
        id: thumbnailGeneration
        property string buf: ""
        property string pendingKey: ""
        // Paths go in as arguments rather than interpolated, so spaces in them
        // survive. A source newer than its thumbnail means it was replaced under
        // a name the thumbnail is still keyed on, so the thumbnail is rebuilt;
        // `>` on the resize keeps a source smaller than the bucket from being
        // blown up to fill it. A source we can't thumbnail — no magick, cache
        // not writable — is reported as itself, so the worst case is reading the
        // full-size file rather than showing nothing at all.
        //
        // A video never reaches magick, which decodes every frame into memory
        // to make one picture: tens of gigabytes for a short 4K clip, enough to
        // freeze the whole system. ffmpeg reads the first frame alone, the same
        // one the wallpaper script uses. A video that fails reports nothing,
        // since the image decoder could not read it either.
        //
        // Stopping this Process signals only bash, and closing the window kills
        // bash outright. Neither reaches the generator, which would run on with
        // nothing to take its result, so it is tied to bash's death and given a
        // time limit besides. It writes beside the thumbnail and renames into
        // place, so a run stopped partway never leaves a broken file that the
        // next one would take as finished.
        environment: Images.magickEnvironment
        command: ["bash", "-c", `
            src="$0"; thumb="$1"; max="$2"
            [ -f "$src" ] || exit 0
            if [ -f "$thumb" ] && [ ! "$src" -nt "$thumb" ]; then
                use="$thumb"
            else
                case "\${src,,}" in
                    *.mp4|*.webm|*.mkv|*.avi|*.mov|*.m4v|*.ogv) video=1; use="" ;;
                    *) video=""; use="$src" ;;
                esac
                dir="\${thumb%/*}"
                part="$thumb.$$.part.png"
                if mkdir -p "$dir" 2>/dev/null; then
                    find "$dir" -maxdepth 1 -name "\${thumb##*/}.*.part.png" -mmin +2 -delete 2>/dev/null
                    if [ -n "$video" ]; then
                        setpriv --pdeathsig TERM timeout -k 5 60 ffmpeg -nostdin -v error -y -i "$src" -frames:v 1 \\
                            -vf "scale='min(iw,$max)':'min(ih,$max)':force_original_aspect_ratio=decrease" "$part"
                    else
                        setpriv --pdeathsig TERM timeout -k 5 60 magick -define "jpeg:size=$((max * 2))x$((max * 2))" \\
                            "$src" -delete 1--1 -resize "\${max}x\${max}>" "$part"
                    fi 2>/dev/null && mv -f "$part" "$thumb" && use="$thumb"
                    rm -f "$part"
                fi
            fi
            [ -n "$use" ] || exit 0
            printf '%s\\t%s\\n' "$(stat -c %.9Y "$use" 2>/dev/null || stat -c %Y "$use")" "$use"
        `,
            FileUtils.trimFileProtocol(root.sourcePath),
            FileUtils.trimFileProtocol(root.thumbnailPath),
            String(Images.thumbnailSizes[root.thumbnailSizeName])
        ]
        onRunningChanged: if (running) buf = ""
        stdout: SplitParser { onRead: data => thumbnailGeneration.buf += data }
        onExited: {
            const parts = (thumbnailGeneration.buf || "").trim().split("\t");
            if (parts.length !== 2 || parts[0].length === 0 || parts[1].length === 0) return;
            const next = { path: parts[1], stamp: parts[0] };
            const key = thumbnailGeneration.pendingKey;
            if (key.length > 0) ThumbnailCache.set(key, next);
            if (key !== root.cacheKey()) return;
            if (root.resolved.path !== next.path || root.resolved.stamp !== next.stamp)
                root.resolved = next;
        }
    }
}
