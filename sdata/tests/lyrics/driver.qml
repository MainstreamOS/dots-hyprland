import QtQuick
import Quickshell
import qs.services
import qs.modules.common.widgets.shell

// Plays the songs of lyrics.test.py one after another for the real LyricsService and a Lyrics
// view, offscreen. The answers come from the stand-in curl.
ShellRoot {
    id: t

    property int checks: 0
    property int failures: 0
    property int at: -1

    // What each song has to end up showing: status, source, first line and message.
    readonly property var songs: [
        { title: "Plain Song", artist: "Some Band", url: "file:///tmp/a.mp3",
          want: ["ok", "lrclib", "line one", ""] },
        { title: "Plain Miss", artist: "Some Band", url: "",
          want: ["not_found", "lrclib", "", "No lyrics found"] },
        { title: "Talk", artist: "Some Channel", url: "https://www.youtube.com/watch?v=captions001",
          want: ["ok", "youtube", "caption one", ""] },
        { title: "Video Song", artist: "Some Band", url: "https://www.youtube.com/watch?v=nocaption01",
          want: ["ok", "lrclib", "line one", ""] },
        { title: "Music Song", artist: "Some Band", url: "https://music.youtube.com/watch?v=captions002&list=x",
          want: ["ok", "lrclib", "line one", ""] },
        { title: "Music Miss", artist: "Some Band", url: "https://music.youtube.com/watch?v=captions003",
          want: ["ok", "youtube", "caption one", ""] },
        { title: "Video Miss", artist: "Some Band", url: "https://www.youtube.com/watch?v=nocaption02",
          want: ["not_found", "youtube", "", "No lyrics or captions found"] },
        { title: "Video Miss 2", artist: "Some Band", url: "https://www.youtube.com/watch?v=unreachable",
          want: ["offline", "youtube", "", "Couldn't reach YouTube"] },
        { title: "Lyrics Down", artist: "Some Band", url: "https://www.youtube.com/watch?v=nocaption03",
          want: ["offline", "lrclib", "", "Couldn't reach LRCLIB"] },
        { title: "Busy Song", artist: "Some Band", url: "https://www.youtube.com/watch?v=nocaption04",
          want: ["rate_limited", "lrclib", "", "Couldn't reach LRCLIB"] },
        // LRCLIB asked for a pause: captions still come, and nothing else asks LRCLIB.
        { title: "Paused Talk", artist: "Some Channel", url: "https://www.youtube.com/watch?v=captions004",
          want: ["ok", "youtube", "caption one", ""] },
        { title: "Paused Song", artist: "Some Band", url: "https://music.youtube.com/watch?v=nocaption05",
          want: ["rate_limited", "lrclib", "", "Couldn't reach LRCLIB"] },
        { title: "Paused Plain", artist: "Some Band", url: "",
          want: ["rate_limited", "lrclib", "", "Couldn't reach LRCLIB"] },
        { title: "Video Song", artist: "Some Band", url: "https://www.youtube.com/watch?v=nocaption01",
          want: ["ok", "lrclib", "line one", ""] }
    ]

    QtObject {
        id: player
        property string trackTitle: ""
        property string trackArtist: ""
        property string trackArtUrl: ""
        property var metadata: ({})
        property bool lengthSupported: true
        property real length: 200
        property real position: 0.5
        property bool isPlaying: false
    }

    Lyrics {
        id: view
        width: 300
        height: 200
    }

    function message(item) {
        if (item.text !== undefined && item.maximumLineCount !== 2)
            return item.text;
        for (const child of item.children) {
            const found = t.message(child);
            if (found)
                return found;
        }
        return "";
    }

    function check(song) {
        const status = LyricsService.status;
        const got = [status, LyricsService.source, LyricsService.lyricsLines[0]?.text ?? "",
            status === "ok" ? "" : t.message(view)];
        t.checks += 1;
        if (JSON.stringify(got) !== JSON.stringify(song.want)) {
            t.failures += 1;
            console.log(`TEST FAIL ${song.title} (${song.url}): got ${JSON.stringify(got)}, expected ${JSON.stringify(song.want)}`);
        }
    }

    function next() {
        t.at += 1;
        const song = t.songs[t.at];
        if (!song) {
            console.log(`TEST DONE lyrics checks=${t.checks} failures=${t.failures}`);
            LyricsService.activePlayer = null;
            Qt.quit();
            return;
        }
        player.metadata = { "xesam:url": song.url };
        player.trackTitle = song.title;
        player.trackArtist = song.artist;
        settled.quiet = 0;
        settled.start();
    }

    // An answer counts once it has stood for a few ticks, before any retry comes round.
    Timer {
        id: settled
        property int quiet: 0
        interval: 100
        repeat: true
        onTriggered: {
            const status = LyricsService.status;
            settled.quiet = status === "loading" || status === "idle" ? 0 : settled.quiet + 1;
            if (settled.quiet < 3)
                return;
            settled.stop();
            t.check(t.songs[t.at]);
            t.next();
        }
    }

    Component.onCompleted: {
        LyricsService.activePlayer = player;
        LyricsService.addViewer();
        t.next();
    }
}
