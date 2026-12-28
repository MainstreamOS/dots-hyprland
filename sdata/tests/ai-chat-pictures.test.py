#!/usr/bin/env python3
"""The AI chat never loads an address from a reply before somebody clicks it.

Draws the real message items in Quickshell, offscreen and without a session bus, with every form
of picture and HTML in FORMS as a finished reply, one that streams in and a thought. The addresses
belong to a server on this PC, which notes what is asked for. Skipped when qs is not installed.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import re
import tempfile
import threading
import unittest

import qs_harness
from qs_harness import QS, REAL

# URL becomes an address of its own for each form and place.
FORMS = [
    'a ![x](URL) b', r'a \![x](URL) b', r'a \\![x](URL) b', '!![x](URL)', 'a ![x](<URL> "t") b',
    'a ![x][r] b\n\n[r]: URL', '![x]\n\n[x]: URL', '![x][]\n\n[x]: URL', '[![x](URL)](http://a.b)',
    '| a |\n|---|\n| ![x](URL) |', '- ![x](URL)\n', '> ![x](URL)', '# ![x](URL)', r'\` ![x](URL) `',
    'a !&#91;x](URL) b', '![$x$](URL)', '$x$ ![a](URL) $y$', '!\\[x\\](URL)', '![a\nb](URL)', '\u200b![x](URL)',
    'a <img src="URL"> b', 'a <img src="URL"/> b', '<img src="URL"/>', r'a \<img src="URL"/> b', 'a <IMG\nsrc="URL"/> b',
    'a <b><img src="URL"></b> b', r'a <b>\<img src="URL"/></b> b', 'a <b>&lt;img src="URL"/&gt;</b> b',
    'a <b>&#60;img src="URL"/></b> b', 'a <br/><img src="URL"/> b', '<p><img src="URL"></p>', '<div>\n<img src="URL">\n</div>\n\nx',
    'a <span style="background-image:url(URL)">x</span> b', 'a <table background="URL"><tr><td>x</td></tr></table> b',
    '<body background="URL">x</body>', '<style>p{background-image:url(URL)}</style><p>x</p>',
    '<link rel="stylesheet" href="URL"/><p>x</p>', '<style>@import url(URL);</style><p>x</p>',
    '<!-- --><img src="URL"/>', '<?x?><img src="URL"/>', '<https://a.b><img src="URL"/>', '<https:img src="URL"/>',
    '<mailto:a@b.c><img src="URL"/>', '<details>\n\n![x](URL)\n\n</details>', '    ![x](URL)\n\n![x](URL)',
    '``` a\n<img src="URL"/>\n```\n<img src="URL"/>', '<IMAGE src="URL"/>', '<ul style="list-style-image:url(URL)"><li>x</li></ul>',
    # Text that would read as a picture if it were written out as Markdown and drawn again.
    '&#33;[x](URL)', '&excl;[x](URL)', '&lt;img src="URL"/&gt;', '&lt;b&gt;&lt;img src="URL"/&gt;&lt;/b&gt;', '`<img src="URL"/>`', '` ![x](URL) `',
]
DRIVER = '''import QtQuick
import Quickshell
import qs.services
import qs.services.ai
import qs.modules.common
import qs.modules.ii.sidebarLeft.aiChat
import "modules/ii/sidebarLeft/aiChat/safemarkdown.js" as SafeMarkdown

ShellRoot {
    id: t
    readonly property var forms: JSON.parse(Quickshell.env("CHAT_FORMS"))
    readonly property string base: Quickshell.env("CHAT_URL")
    readonly property bool fade: Quickshell.env("CHAT_FADE") === "1"
    property var made: []
    property var messages: []
    property var streaming: []
    property int step: 0

    function form(index, place) {
        return t.forms[index].replace(/URL/g, `${t.base}/${place}-${index}`);
    }
    function add(fields) {
        const message = data.createObject(t, Object.assign({ role: "assistant", done: true, thinking: false }, fields));
        t.made.push(message);
        return message;
    }
    function areas(item, out) {
        if (typeof item.getFormattedText === "function")
            out.push(item);
        for (let i = 0; i < item.children.length; i++)
            t.areas(item.children[i], out);
        return out;
    }
    function shown(message) {
        const item = repeater.itemAt(t.messages.indexOf(message));
        return t.areas(item, []).map(area => ({ text: area.getText(0, area.length), markdown: area.getFormattedText(0, area.length) }));
    }

    // What Ctrl+C takes from a reply with everything in it selected.
    function copied(message) {
        const area = t.areas(repeater.itemAt(t.messages.indexOf(message)), [])[0];
        area.selectAll();
        return SafeMarkdown.withoutGaps(area.selectedText);
    }

    property var links
    property var latex
    property var code
    property var advice
    function build() {
        Config.options.sidebar.ai.textFadeIn = t.fade;
        LatexRenderer.microtexBinaryDir = Quickshell.env("CHAT_CTL");
        for (let i = 0; i < t.forms.length; i++) {
            t.add({ content: t.form(i, "done") });
            t.add({ content: t.form(i, "user"), role: "user" });
            t.add({ content: t.form(i, "note"), role: "interface" });
            t.add({ content: `<think>\\n\\n${t.form(i, "think")}\\n\\n</think>\\n\\nx`, thinkBlocks: [{ start: 0, duration: 1, collapsed: false }] });
            t.streaming.push({ message: t.add({ done: false }), text: t.form(i, "stream") });
            t.streaming.push({ message: t.add({ done: false, thinkBlocks: [{ start: 0, duration: 0, collapsed: false }] }),
                text: `<think>\\n\\n${t.form(i, "streamthink")}` });
        }
        const tag = `<img src="${t.base}/plain-0"/>`;
        t.add({ content: "\\n\\n<think>\\n\\n\\u001Factivity:0\\u001F\\n\\n</think>\\n\\nx", thinkBlocks: [{ start: 0, duration: 1, collapsed: false }],
            activities: [{ kind: "edit", verb: tag, target: tag, path: "/" + tag, lineRange: tag, added: 1, removed: 1, copyText: "" }],
            annotationSources: [{ text: tag, url: "http://a.b" }], searchQueries: [tag] });
        t.add({ role: "user", functionName: "run_shell_command", content: "x", activities: [{ kind: "command", target: tag }] });
        t.links = t.add({ content: "see [one](https://a.b/c) and <https://d.e/f>, 1 < 2, a<br>b" });
        t.latex = t.add({ content: "sum $x+1$ is ![x](" + t.base + "/latex-0) $y$" });
        t.code = t.add({ content: "use `vec![1]` or\\n\\n`Vec<String>`\\n\\n```html\\n<img src=\\"" + t.base + "/code-0\\"/>\\n```\\n" });
        t.advice = t.add({ role: "interface", content: "with the command<br/>\\n\\n### For x" });
        t.messages = t.made;
        stream.start();
    }

    Component {
        id: data
        AiMessageData {}
    }
    // What the forms do where nothing stands in their way.
    FloatingWindow {
        implicitWidth: 500
        implicitHeight: 500
        Column {
            Repeater {
                model: t.forms.length
                TextEdit {
                    required property int index
                    width: 400
                    textFormat: TextEdit.MarkdownText
                    text: t.form(index, "raw")
                }
            }
        }
    }
    FloatingWindow {
        implicitWidth: 500
        implicitHeight: 900
        Column {
            width: 450
            Repeater {
                id: repeater
                model: t.messages.length
                AiMessage {
                    required property int index
                    width: 450
                    messageData: t.messages[index]
                    renderMarkdown: t.step !== 1
                }
            }
        }
    }
    Timer {
        id: stream
        interval: 20
        repeat: true
        onTriggered: {
            for (const s of t.streaming.splice(0, t.streaming.length)) {
                s.message.content += s.text.slice(0, 3);
                s.text = s.text.slice(3);
                if (s.text.length > 0) t.streaming.push(s);
                else if (s.message.content.indexOf("<think>") === -1) s.message.done = true;
            }
            if (t.streaming.length === 0) stream.stop();
        }
    }
    Timer {
        interval: 500
        running: Config.ready
        onTriggered: t.build()
    }
    // To the Markdown source and back, then what is on show.
    Timer {
        property int ticks: 0
        interval: 1000
        running: Config.ready
        repeat: true
        onTriggered: {
            ticks += 1;
            if (ticks === 6) t.step = 1;
            if (ticks === 7) t.step = 2;
            if (ticks !== 9) return;
            console.log("TEST DONE " + JSON.stringify({ links: t.shown(t.links), latex: t.shown(t.latex), code: t.shown(t.code), advice: t.shown(t.advice),
                copied: t.copied(t.code), streamed: t.streaming.length === 0 }));
            Qt.quit();
        }
    }
}
'''
MICROTEX = '''#!/bin/bash
for arg; do
    [[ $arg == -output=* ]] || continue
    mkdir -p "$(dirname "${arg#-output=}")"
    echo '<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"/>' > "${arg#-output=}"
done
'''


@unittest.skipUnless(QS, 'Quickshell (qs) is not installed')
class ChatPicturesTests(unittest.TestCase):
    def draw(self, fade):
        """What the chat showed, and the addresses that were asked for."""
        asked = []

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                asked.append(self.path.lstrip('/'))
                self.send_error(404)

            def log_message(self, *args):
                pass

        server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        tmp = tempfile.TemporaryDirectory(prefix='ai-chat-pictures-')
        self.addCleanup(tmp.cleanup)
        base = Path(tmp.name)
        tree = qs_harness.copy_shell(base)
        (tree / 'chattest.qml').write_text(DRIVER)
        binaries = qs_harness.build_bin(base, REAL, dict.fromkeys(
            ['sudo', 'pkexec', 'run0', 'systemctl', 'hyprctl', 'curl', 'secret-tool', 'busctl', 'gsettings', 'python3', 'ollama',
             'notify-send', 'xdg-open', 'loginctl', 'wget'], '#!/bin/bash\nexit 1\n'), guarded=('curl', 'secret-tool', 'xdg-open'))
        ctl, run = base / 'ctl', base / 'run'
        ctl.mkdir()
        run.mkdir(mode=0o700)
        (base / 'home').mkdir()
        qs_harness.executable(ctl / 'LaTeX', MICROTEX)
        out = qs_harness.run_qs(tree / 'chattest.qml', qs_harness.sealed_env(
            binaries, base / 'home', run, CHAT_FORMS=json.dumps(FORMS), CHAT_CTL=str(ctl), CHAT_FADE=str(int(fade)),
            CHAT_URL=f'http://127.0.0.1:{server.server_port}'), 50)
        self.maxDiff = None
        self.assertEqual(qs_harness.read_run(out, 'TEST DONE', re.compile('aiChat|chattest'), expected=re.compile('/raw-'))[1], [])
        return json.loads(re.search(r'TEST DONE (\{.*\})', out).group(1)), asked

    def check(self, fade):
        shown, asked = self.draw(fade)
        # Without this the server hearing nothing would prove nothing.
        self.assertGreater(len({path for path in asked if path.startswith('raw-')}), 20)
        self.assertEqual([path for path in asked if not path.startswith('raw-')], [])

        self.assertTrue(shown['streamed'])
        links = ' '.join(part['markdown'] for part in shown['links'])
        self.assertIn('(https://a.b/c)', links)
        self.assertIn('https://d.e/f', links)
        self.assertIn('1 < 2, a<\u200bbr>b', ' '.join(part['text'] for part in shown['links']))
        self.assertEqual(sum(part['text'].count('\ufffc') for part in shown['latex']), 2)
        self.assertIn('<img src="', ' '.join(part['text'] for part in shown['code']))
        # Fading in, each paragraph is an item of its own.
        self.assertEqual(shown['copied'], 'use vec![1] or' + ('' if fade else '\nVec<String>'))
        self.assertNotIn('<', shown['advice'][0]['text'])

    def test_blocks(self):
        self.check(False)

    def test_fading_in(self):
        self.check(True)


if __name__ == '__main__':
    unittest.main()
