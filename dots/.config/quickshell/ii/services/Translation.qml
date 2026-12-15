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

    property bool _languagesScanned: false

    function scanLanguages() {
        if (root._languagesScanned)
            return;
        root._languagesScanned = true;
        scanLanguagesProcess.running = true;
        scanGeneratedLanguagesProcess.running = true;
    }

    // Only auxiliary windows (Settings, Welcome) show a language picker; defer
    // via callLater so shell.qml marks Directories._clearCachesEnabled first.
    Component.onCompleted: {
        Qt.callLater(() => {
            if (!Directories._clearCachesEnabled)
                root.scanLanguages();
        });
    }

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
        translationFileView.languageCode = root.languageCode;
        generatedTranslationFileView.languageCode = root.languageCode;
        if (root.languageCode === "en_US") {
            // Source strings are already en_US; skip reading/parsing en_US.json at runtime.
            translationFileView.path = "";
            root.translations = ({});
            root.isLoading = false;
        } else {
            translationFileView.reread();
        }
        generatedTranslationFileView.reread();
    }

    TranslationReader {
        id: translationFileView
        translationsDir: root.translationsDir
        languageCode: root.languageCode
        onContentLoaded: (data) => {
            root.translations = data;
            root.isLoading = false;
        }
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
        }
    }

    component TranslationReader: FileView {
        id: translationReader
        required property string translationsDir
        property string languageCode: root.languageCode
        signal contentLoaded(var data)

        function reread() { // Proper reload in case the file was incorrect before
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
        }
    }
}
