pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common

Singleton {
    id: root

    property var translations: ({})
    property var generatedTranslations: ({})
    property var availableLanguages: ["en_US"]
    property var availableGeneratedLanguages: []
    property var allAvailableLanguages: {
        const combined = new Set([...root.availableLanguages, ...root.availableGeneratedLanguages]);
        return Array.from(combined).sort();
    }
    property bool isScanning: scanLanguagesProcess.running
    property bool isLoading: false
    property string translationKeepSuffix: "/*keep*/"
    property string translationsDir: Quickshell.shellPath("translations")
    property string generatedTranslationsDir: Directories.shellConfig + "/translations"

    property string languageCode: {
        var configLang = Config?.options.language.ui ?? "auto";

        if (configLang !== "auto")
            return configLang;

        return Qt.locale().name;
    }

    // Whose catalog is read: the language's own or, for a region without one such as Spain or
    // Austria, another region's in the same language.
    property string catalogCode: ""

    property bool _languagesScanned: false

    function scanLanguages() {
        if (root._languagesScanned)
            return;
        root._languagesScanned = true;
        scanLanguagesProcess.running = true;
        scanGeneratedLanguagesProcess.running = true;
    }

    // Callers that display a language picker (ServicesConfig, welcome-tutorial)
    // invoke scanLanguages() lazily so Settings cold starts don't fork `find`.

    TranslationScanner {
        id: scanLanguagesProcess
        translationsDir: root.translationsDir
        onLanguagesScanned: (languages) => {
            root.availableLanguages = languages.length > 0 ? [...languages] : ["en_US"];
        }
    }

    TranslationScanner {
        id: scanGeneratedLanguagesProcess
        translationsDir: root.generatedTranslationsDir
        fallbackLanguages: []
        onLanguagesScanned: (languages) => {
            root.availableGeneratedLanguages = [...languages];
        }
    }

    onLanguageCodeChanged: {
        print("[Translation] Language changed to", root.languageCode);
        root.readCatalogs(root.languageCode);
    }

    function readCatalogs(code) {
        root.catalogCode = code;
        translationFileView.missing = false;
        translationFileView.languageCode = code;
        generatedTranslationFileView.languageCode = code;
        if (code === "en_US") {
            // Source strings are already en_US; skip reading/parsing en_US.json at runtime.
            translationFileView.path = "";
            root.translations = ({});
            root.isLoading = false;
        } else {
            translationFileView.reread();
        }
        generatedTranslationFileView.reread();
    }

    function sameLanguage(code) {
        const written = { "zh_HK": "zh_TW", "zh_MO": "zh_TW", "zh_SG": "zh_CN" }[code];
        const language = code.split("_")[0];
        if (written || language === "en" || language === "C")
            return written ?? "en_US";
        if (!scanLanguagesProcess.scanned || !scanGeneratedLanguagesProcess.scanned) {
            root.scanLanguages();
            return "";
        }
        return [...[...root.availableLanguages].sort(), ...[...root.availableGeneratedLanguages].sort()]
            .find(other => other !== code && other.split("_")[0] === language) ?? "";
    }

    // Called later, since a file view drops a new path it's given while it reports the old one.
    function readSameLanguage() {
        if (!translationFileView.missing || !generatedTranslationFileView.missing || root.catalogCode !== root.languageCode)
            return;
        const code = root.sameLanguage(root.languageCode);
        if (code !== "")
            root.readCatalogs(code);
    }

    TranslationReader {
        id: translationFileView
        translationsDir: root.translationsDir
        languageCode: root.languageCode
        onContentLoaded: (data) => {
            root.translations = data;
            root.isLoading = false;
        }
        onMissingChanged: Qt.callLater(root.readSameLanguage)
    }

    TranslationReader {
        id: generatedTranslationFileView
        // Generated catalogs are optional; most languages never have one.
        printErrors: false
        translationsDir: root.generatedTranslationsDir
        languageCode: root.languageCode
        onContentLoaded: (data) => {
            root.generatedTranslations = data;
            root.isLoading = false;
        }
        onMissingChanged: Qt.callLater(root.readSameLanguage)
    }

    // A key may carry a context after "@@" ("Update@@page") to translate apart from the same English
    // elsewhere; untranslated, it shows the text before the marker.
    function tr(text) {
        // Special cases
        if (!text) return "";
        var key = text.toString();
        var marker = key.indexOf("@@");
        var source = marker >= 0 ? key.substring(0, marker) : key;
        if (root.isLoading || (!root?.translations?.hasOwnProperty(key) && !root?.generatedTranslations?.hasOwnProperty(key)))
            return source;

        // Normal cases
        var translation = root.translations[key] || root.generatedTranslations[key] || source;
        // print(key, "-> [", root.translations[key], root.generatedTranslations[key], key, "] ->", translation);
        if (translation.endsWith(root.translationKeepSuffix)) {
            translation = translation.substring(0, translation.length - root.translationKeepSuffix.length).trim();
        }
        return translation;
    }

    component TranslationScanner: Process {
        id: translationScanner
        required property string translationsDir
        property var fallbackLanguages: ["en_US"]
        property bool scanned: false
        signal languagesScanned(var languages)

        command: ["find", translationScanner.translationsDir, "-maxdepth", "1", "-name", "*.json", "-printf", "%f\n"]
        running: false

        stdout: StdioCollector {
            id: languagesCollector
            onStreamFinished: {
                const output = languagesCollector.text.trim();
                const files = output
                    ? output.split('\n').map(f => f.trim().replace(/\.json$/, "")).filter(Boolean)
                    : [];
                translationScanner.languagesScanned(files);
            }
        }

        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0) {
                translationScanner.languagesScanned(translationScanner.fallbackLanguages);
            }
            translationScanner.scanned = true;
            root.readSameLanguage();
        }
    }

    component TranslationReader: FileView {
        id: translationReader
        required property string translationsDir
        property string languageCode: root.languageCode
        property bool missing: false
        signal contentLoaded(var data)

        function reread() { // Proper reload in case the file was incorrect before
            translationReader.missing = false;
            translationReader.path = "";
            translationReader.path = `${translationReader.translationsDir}/${translationReader.languageCode}.json`;
            translationReader.reload();
        }
        path: ""

        onLoaded: {
            var textContent = "";
            try {
                textContent = text();
                var jsonData = JSON.parse(textContent);
                translationReader.contentLoaded(jsonData);
            } catch (e) {
                console.log("[Translation] Failed to load translations:", e);
                translationReader.contentLoaded({});
            }
        }
        onLoadFailed: error => {
            translationReader.contentLoaded({});
            translationReader.missing = translationReader.path != "";
        }
    }
}
