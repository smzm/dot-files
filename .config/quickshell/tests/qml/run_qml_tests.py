#!/usr/bin/env python3
"""Headless UI tests for the Scheduler card (Milestone 5: item actions) and
the feed reader card.

Builds a throw-away flat copy of every popup's QML (popups/*, common/, bar/) next to stub singletons (Theme,
SchedulerData, CityStore, and FeedData made from the real FeedData.qml with
its processes faked) so the real QML runs without Quickshell, then drives it
with Qt Quick Test: right-click menus, selection mode, bulk actions, the
confirmed-delete cross, the update sheet and the frozen-project rules; the
feed list, its right-to-left rows, groups, read state and the manage page.

    pip install PySide6-Essentials
    python3 tests/qml/run_qml_tests.py

Skips (exit 0) when PySide6 is not installed.
"""

import os
import shutil
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SHELL = HERE.parents[1]


def feed_data_stub(source):
    """The real FeedData.qml, minus Quickshell: its two Process objects become
    plain recorders, and opening a link is written to `opened`. A test plays
    the script's part by calling FeedData.apply() with its answer."""
    import re

    text = source.replace("import Quickshell\nimport Quickshell.Io\n", "")
    text = text.replace("Singleton {", "Item {", 1)
    text = text.replace('import "Feeds.js"', 'import "widgets/Feeds.js"')
    text = text.replace('Quickshell.shellPath("popups/feeds/scripts/rss-ctl.py")', '"rss-ctl.py"')
    text = text.replace("Quickshell.execDetached(", "root.opened.push(")
    # Each Process { id: x ... } block, up to its closing brace at column 4.
    for name in ("storeProc", "refreshProc", "articleProc", "streamProc", "subtitleProc", "transcriptProc", "downloadProc", "offlineProc", "folderProc"):
        text, n = re.subn(
            r"    Process \{\n        id: " + name + r"\n.*?\n    \}\n",
            "    QtObject { id: " + name + "; property bool running: false;"
            " property var command: [] }\n",
            text, flags=re.S)
        assert n == 1, name
    text = text.replace("    property var queue: []",
                        "    property var opened: []\n    property var proc: storeProc\n"
                        "    property var queue: []", 1)
    return text


def flash_data_stub(source):
    """The real FlashData.qml, minus Quickshell: its Process objects become
    recorders. A test plays the script by calling FlashData.finish() with the
    command's arguments and its JSON answer."""
    import re

    text = source.replace("import Quickshell\nimport Quickshell.Io\n", "")
    text = text.replace("Singleton {", "Item {", 1)
    text = text.replace('Quickshell.shellPath("popups/flashcards/scripts/anki-ctl.py")', '"anki-ctl.py"')
    for name in ("storeProc", "mediaProc", "audioProc"):
        text, n = re.subn(
            r"    Process \{\n        id: " + name + r"\n.*?\n    \}\n",
            "    QtObject { id: " + name + "; property bool running: false;"
            " property var command: []; property string input: \"\" }\n",
            text, flags=re.S)
        assert n == 1, name
    text = text.replace("    Component.onCompleted: enqueue([\"state\"])\n", "")
    text = text.replace("    property var queueOfJobs: []",
                        "    property var proc: storeProc\n    property var media: mediaProc\n"
                        "    property var queueOfJobs: []", 1)
    return text


def dictionary_data_stub(source):
    """The real DictionaryData.qml with its processes faked."""
    import re

    text = source.replace("import Quickshell\nimport Quickshell.Io\n", "")
    text = text.replace("Singleton {", "Item {", 1)
    text = text.replace('Quickshell.shellPath("popups/feeds/scripts/dictionary.py")', '"dictionary.py"')
    for name in ("manage", "finder"):
        text, n = re.subn(
            r"    Process \{\n        id: " + name + r"\n.*?\n    \}\n",
            "    QtObject { id: " + name + "; property bool running: false;"
            " property var command: [] }\n",
            text, flags=re.S)
        assert n == 1, name
    return text


def flatten(target):
    """The tests were written against one flat widgets/ folder. The source is
    now split per popup, so rebuild that flat folder: every non-singleton QML
    and JS file side by side, the cross-folder imports dropped (everything is
    in one folder again) and `import ".."` added for the stub singletons."""
    import re

    target.mkdir()
    for folder in ("common", "bar", "popups"):
        for path in sorted((SHELL / folder).rglob("*")):
            if path.suffix not in (".qml", ".js") or "tests" in path.parts:
                continue
            text = path.read_text()
            if "pragma Singleton" in text:
                continue
            if path.suffix == ".qml":
                text = re.sub(r'^import "([^"]*/)([^"/]+\.js)"', r'import "\2"', text, flags=re.M)
                text = re.sub(r'^import "(\.\./)+[^"]*"\n', "", text, flags=re.M)
                text = text.replace("\nimport QtQuick\n", '\nimport QtQuick\nimport ".."\n', 1) \
                    if "\nimport QtQuick\n" in text else 'import ".."\n' + text
            (target / path.name).write_text(text)


def main():
    try:
        from PySide6.QtQuickTest import QUICK_TEST_MAIN
    except ImportError:
        print("PySide6 is not installed: skipping the Scheduler QML tests")
        return 0

    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    with tempfile.TemporaryDirectory(prefix="scheduler-qml-") as tmp:
        work = Path(tmp)
        flatten(work / "widgets")
        shutil.copy(SHELL / "popups/feeds/LyricsView.qml", work / "widgets/LyricsView.qml")
        p = work / "widgets/LyricsView.qml"; p.write_text(p.read_text().replace('import "../../common"\n', 'import ".."\n'))
        theme = (SHELL / "common" / "Theme.qml").read_text()
        theme = theme.replace("pragma Singleton\nimport Quickshell\nimport QtQuick\n\nSingleton {",
                              "pragma Singleton\nimport QtQuick\n\nQtObject {")
        (work / "Theme.qml").write_text(theme)
        # Theme now reads the bar's persisted appearance preferences. Keep a
        # tiny deterministic singleton in this isolated test harness so the
        # real Theme.qml can still be exercised without Quickshell's FileView.
        (work / "BarState.qml").write_text(
            "pragma Singleton\nimport QtQuick\nQtObject {\n"
            " property string fontFamily: \"JetBrainsMono Nerd Font\"\n"
            " property int fontSize: 13\n"
            " property string accentPreset: \"blue\"\n"
            " property real backgroundOpacity: 0.0\n"
            " property string barSize: \"standard\"\n"
            "}\n"
        )
        shutil.copy(HERE / "SchedulerDataStub.qml", work / "SchedulerData.qml")
        shutil.copy(HERE / "CityStoreStub.qml", work / "CityStore.qml")
        (work / "FeedData.qml").write_text(feed_data_stub((SHELL / "popups" / "feeds" / "FeedData.qml").read_text()))
        (work / "FlashData.qml").write_text(flash_data_stub((SHELL / "popups" / "flashcards" / "FlashData.qml").read_text()))
        (work / "DictionaryData.qml").write_text(dictionary_data_stub(
            (SHELL / "popups" / "feeds" / "DictionaryData.qml").read_text()))
        (work / "TranscriptStyle.qml").write_text(
            "pragma Singleton\nimport QtQuick\nQtObject {\n"
            " id: root\n"
            " property QtObject values: QtObject { property bool dictEnabled: false;"
            " property string dictTarget: \"\" }\n"
            " function set(key, value) { values[key] = value }\n"
            "}\n"
        )
        # Stands in for the system output, which needs PipeWire.
        (work / "MediaData.qml").write_text(
            "pragma Singleton\nimport QtQuick\nQtObject {\n"
            " property bool sinkReady: true\n"
            " property real sinkVolume: 0.5\n"
            " property bool sinkMuted: false\n"
            " readonly property real volume: sinkVolume\n"
            " readonly property bool muted: sinkMuted || sinkVolume < 0.005\n"
            " function setVolume(v) { sinkVolume = v; sinkMuted = false }\n"
            " function changeVolume(d) { setVolume(Math.max(0, Math.min(1, (sinkMuted ? 0 : sinkVolume) + d))) }\n"
            " function toggleMute() { sinkMuted = !sinkMuted }\n"
            "}\n"
        )
        (work / "qmldir").write_text(
            "singleton DictionaryData 1.0 DictionaryData.qml\n"
            "singleton TranscriptStyle 1.0 TranscriptStyle.qml\n"
            "singleton Theme 1.0 Theme.qml\n"
            "singleton BarState 1.0 BarState.qml\n"
            "singleton SchedulerData 1.0 SchedulerData.qml\n"
            "singleton CityStore 1.0 CityStore.qml\n"
            "singleton FeedData 1.0 FeedData.qml\n"
            "singleton FlashData 1.0 FlashData.qml\n"
            "singleton MediaData 1.0 MediaData.qml\n"
        )
        # QML_TESTS=feeds runs only the files whose name contains "feeds".
        only = os.environ.get("QML_TESTS", "")
        for test in sorted(SHELL.glob("popups/*/tests/tst_*.qml")):
            if only in test.name:
                shutil.copy(test, work / test.name)
        return QUICK_TEST_MAIN("scheduler", sys.argv, str(work))


if __name__ == "__main__":
    sys.exit(main())
