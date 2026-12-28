.pragma library

// Qt loads pictures and HTML styles as it draws Markdown, so a reply could send the chat out without a click.
// An invisible space after "!" or "<" stops that; a backslash wouldn't, since a reply can undo it with its own.
const GAP = "\u200B";

function harmless(text) {
    return text.replace(/!(?=\[)/g, "!" + GAP)
        .replace(/<(?!https?:|mailto:)(?=[A-Za-z\/!?])/gi, "<" + GAP);
}

// The text to copy for a selection that holds those spaces, or "" for one that can be copied as it is.
function withoutGaps(selected) {
    if (!/[!<]\u200B/.test(selected)) return "";
    return selected.replace(/([!<])\u200B/g, "$1").replace(/[\u2028\u2029\uFDD0\uFDD1]/g, "\n").replace(/\u00A0/g, " ");
}
