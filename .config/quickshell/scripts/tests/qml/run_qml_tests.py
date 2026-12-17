#!/usr/bin/env python3
"""Headless UI tests for the Scheduler card (Milestone 5: item actions).

Builds a throw-away copy of widgets/ next to stub singletons (Theme,
SchedulerData, CityStore) so the real QML runs without Quickshell, then drives
it with Qt Quick Test: right-click menus, selection mode, bulk actions, the
confirmed-delete cross, the update sheet and the frozen-project rules.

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
        shutil.copy(HERE / "SchedulerDataStub.qml", work / "SchedulerData.qml")
        shutil.copy(HERE / "CityStoreStub.qml", work / "CityStore.qml")
        (work / "qmldir").write_text(
            "singleton Theme 1.0 Theme.qml\n"
            "singleton SchedulerData 1.0 SchedulerData.qml\n"
            "singleton CityStore 1.0 CityStore.qml\n"
        )
        for test in HERE.glob("tst_*.qml"):
            shutil.copy(test, work / test.name)
        return QUICK_TEST_MAIN("scheduler", sys.argv, str(work))


if __name__ == "__main__":
    sys.exit(main())
