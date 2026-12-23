pragma ComponentBehavior: Bound
pragma Singleton
import qs.modules.common
import qs.modules.common.utils
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services.core
import QtQuick
import QtQuick.Controls
import Qt.labs.synchronizer
import Quickshell

Singleton {
    id: root

    enum Action {
        Copy,
        Edit,
        Search,
        CharRecognition,
        Record,
        RecordWithSound
    }

    property string imageSearchEngineBaseUrl: Config.options.search.imageSearch.imageSearchEngineBaseUrl
    property string fileUploadApiEndpoint: "https://uguu.se/upload" // offline; only non-Lens engines still use it

    function getCommand(x, y, width, height, screenshotPath, action, saveDir = "") {
        // Set command for action
        const rx = Math.round(x);
        const ry = Math.round(y);
        const rw = Math.round(width);
        const rh = Math.round(height);
        const shotPath = StringUtils.shellSingleQuoteEscape(screenshotPath)
        const cropBase = `magick '${shotPath}' `
            + `-crop ${rw}x${rh}+${rx}+${ry} +repage`
        const cropToStdout = `${cropBase} -`
        const cropInPlace = `${cropBase} '${shotPath}'`
        const cleanup = `rm '${shotPath}'`
        const slurpRegion = `${rx},${ry} ${rw}x${rh}`
        const uploadAndGetUrl = (filePath) => {
            return `curl -sF files[]=@'${StringUtils.shellSingleQuoteEscape(filePath)}' ${root.fileUploadApiEndpoint} | jq -r '.files[0].url'`
        }
        const annotationCommand = `${Config.options.regionSelector.annotation.useSatty ? "satty" : "swappy"} -f -`;
        switch (action) {
            case ScreenshotAction.Action.Copy:
                if (saveDir === "") {
                    // not saving the screenshot, just copy to clipboard
                    return ["bash", "-c", `${cropToStdout} | wl-copy && ${cleanup}`]
                    break;
                }
                return [
                    "bash", "-c",
                    `mkdir -p '${StringUtils.shellSingleQuoteEscape(saveDir)}' && \
                    saveFileName="screenshot-$(date '+%Y-%m-%d_%H.%M.%S').png" && \
                    savePath="${saveDir}/$saveFileName" && \
                    ${cropToStdout} | tee >(wl-copy) > "$savePath" && \
                    ${cleanup}`
                ]

                break;
            case ScreenshotAction.Action.Edit:
                return ["bash", "-c", `${cropToStdout} | ${annotationCommand} && ${cleanup}`]
                break;
            case ScreenshotAction.Action.Search:
                if (root.imageSearchEngineBaseUrl.includes("lens.google.com")) {
                    // The browser uploads the crop to Lens itself, so no third-party host sees it.
                    const lensScript = StringUtils.shellSingleQuoteEscape(Directories.lensSearchScriptPath)
                    // lens-search.sh exits 3 when the browser didn't open.
                    return ["bash", "-c", `if ${cropInPlace}; then bash '${lensScript}' '${shotPath}' "$4"; rc=$?; else rc=1; fi; `
                        + `if [ $rc = 3 ]; then notify-send -a 'Google Lens' "$1" "$3"; `
                        + `elif [ $rc != 0 ]; then notify-send -a 'Google Lens' "$1" "$2"; fi; `
                        + `${cleanup}`,
                        "_",
                        Translation.tr("Image search didn't start"),
                        Translation.tr("Couldn't prepare the screenshot for Google Lens. Try selecting the area again."),
                        Translation.tr("Couldn't open a browser for the search. Make sure a default browser is set, then try again."),
                        Translation.tr("Uploading to Google Lens…")]
                }
                return ["bash", "-c", `if ${cropInPlace}; then url=$(${uploadAndGetUrl(screenshotPath)}); `
                    + `if [ -n "$url" ] && [ "$url" != null ]; then xdg-open "${root.imageSearchEngineBaseUrl}$url"; `
                    + `else notify-send -a "$1" "$2" "$3"; fi; fi; ${cleanup}`,
                    "_",
                    Translation.tr("Screen snip"),
                    Translation.tr("Image search didn't start"),
                    Translation.tr("The screenshot upload failed for this image search engine, so nothing opened. Google Lens doesn't need an upload service.")]
                break;
            case ScreenshotAction.Action.CharRecognition:
                return ["bash", "-c", `${cropInPlace} && tesseract '${shotPath}' stdout -l $(tesseract --list-langs | awk 'NR>1{print $1}' | tr '\\n' '+' | sed 's/\\+$/\\n/') | wl-copy && ${cleanup}`]
                break;
            case ScreenshotAction.Action.Record:
                return ["bash", "-c", `${Directories.recordScriptPath} --region '${slurpRegion}'`]
                break;
            case ScreenshotAction.Action.RecordWithSound:
                return ["bash", "-c", `${Directories.recordScriptPath} --region '${slurpRegion}' --sound`]
                break;
            default:
                console.warn("[Region Selector] Unknown snip action, skipping snip.");
                return;
        }
    }
}
