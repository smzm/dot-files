#!/usr/bin/env python3
"""Headless UI tests for the Scheduler card (Milestone 5: item actions) and
the feed reader card.

Builds a throw-away copy of widgets/ next to stub singletons (Theme,
SchedulerData, CityStore, and FeedData made from the real FeedData.qml with
its processes faked) so the real QML runs without Quickshell, then drives it
with Qt Quick Test: right-click menus, selection mode, bulk actions, the
confirmed-delete cross, the update sheet and the frozen-project rules; the
feed list, its right-to-left rows, groups, read state and the manage page.

    pip install PySide6-Essentials
    python3 scripts/tests/qml/run_qml_tests.py

Skips (exit 0) when PySide6 is not installed.
"""

import os
import shutil
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SHELL = HERE.parents[2]


def feed_data_stub(source):
    """The real FeedData.qml, minus Quickshell: its two Process objects become
    plain recorders, and opening a link is written to `opened`. A test plays
    the script's part by calling FeedData.apply() with its answer."""
    import re

    text = source.replace("import Quickshell\nimport Quickshell.Io\n", "")
    text = text.replace("Singleton {", "Item {", 1)
    text = text.replace('Quickshell.shellPath("scripts/rss-ctl.py")', '"rss-ctl.py"')
    text = text.replace("Quickshell.execDetached(", "root.opened.push(")
    # Each Process { id: x ... } block, up to its closing brace at column 4.
    for name in ("storeProc", "refreshProc", "articleProc"):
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


def main():
    try:
        from PySide6.QtQuickTest import QUICK_TEST_MAIN
    except ImportError:
        print("PySide6 is not installed: skipping the Scheduler QML tests")
        return 0

    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    with tempfile.TemporaryDirectory(prefix="scheduler-qml-") as tmp:
        work = Path(tmp)
        shutil.copytree(SHELL / "widgets", work / "widgets", ignore=shutil.ignore_patterns("*.qsb"))
        theme = (SHELL / "Theme.qml").read_text()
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
        (work / "FeedData.qml").write_text(feed_data_stub((SHELL / "FeedData.qml").read_text()))
        (work / "qmldir").write_text(
            "singleton Theme 1.0 Theme.qml\n"
            "singleton BarState 1.0 BarState.qml\n"
            "singleton SchedulerData 1.0 SchedulerData.qml\n"
            "singleton CityStore 1.0 CityStore.qml\n"
            "singleton FeedData 1.0 FeedData.qml\n"
        )
        # QML_TESTS=feeds runs only the files whose name contains "feeds".
        only = os.environ.get("QML_TESTS", "")
        for test in HERE.glob("tst_*.qml"):
            if only in test.name:
                shutil.copy(test, work / test.name)
        return QUICK_TEST_MAIN("scheduler", sys.argv, str(work))


if __name__ == "__main__":
    sys.exit(main())
