"""Tests for widgets/SchedulerLayout.js (the timeline's per-hour layout model).

The module is plain JavaScript with no QML types, so it runs under node.
The tests are skipped when node is not installed.
"""

import json
import shutil
import subprocess
import unittest
from pathlib import Path

MODULE = Path(__file__).resolve().parents[2] / "widgets" / "SchedulerLayout.js"
NODE = shutil.which("node")


def run_js(body):
    """Evaluate `body` (a JS expression using L = the module) and return JSON."""
    source = MODULE.read_text().replace(".pragma library", "")
    program = (
        "const L = (function () {\n%s\nreturn {%s};\n})();\n"
        "process.stdout.write(JSON.stringify(%s));\n"
    ) % (
        source,
        ", ".join(
            "%s: %s" % (n, n)
            for n in (
                "sleepZones foldedZones zoneLabel toggleExpansion hourStates "
                "targetHeights lerpHeights build layoutFor yOf minuteAt slotFor "
                "snapMinute blocksIn hiddenByFold dragResult escapeFold foldAnchor keepHourVisible "
                "NORMAL_H EXPANDED_H FOLD_H"
            ).split()
        ),
        body,
    )
    out = subprocess.run([NODE, "-e", program], capture_output=True, text=True, check=True)
    return json.loads(out.stdout)


SLEEP = "{on:true,start:23,end:7,open:false}"


@unittest.skipUnless(NODE, "node is not installed")
class LayoutTests(unittest.TestCase):
    def test_plain_day_is_24_normal_hours(self):
        out = run_js("(function(){const l=L.layoutFor({on:false,start:0,end:7,open:false},null);"
                     "return [l.total,l.hourTop[1],L.yOf(l,90),L.minuteAt(l,96)]})()")
        self.assertEqual(out, [24 * 64, 64, 96, 90])

    def test_sleep_zone_wrapping_midnight(self):
        zones = run_js("L.sleepZones(%s)" % SLEEP)
        self.assertEqual(zones, [[0, 420], [1380, 1440]])
        self.assertEqual(run_js("L.sleepZones({on:true,start:1,end:6,open:false})"), [[60, 360]])
        self.assertEqual(run_js("L.sleepZones({on:false,start:1,end:6})"), [])
        self.assertEqual(run_js("L.sleepZones({on:true,start:5,end:5})"), [])

    def test_folding_squeezes_each_zone_to_one_thin_row(self):
        out = run_js("(function(){const l=L.layoutFor(%s,null);"
                     "return [l.total,L.yOf(l,420)-L.yOf(l,0),L.yOf(l,1440)-L.yOf(l,1380)]})()" % SLEEP)
        # 16 normal hours + two thin rows
        self.assertAlmostEqual(out[0], 16 * 64 + 2 * 36)
        self.assertAlmostEqual(out[1], 36)
        self.assertAlmostEqual(out[2], 36)

    def test_unfolded_sleep_keeps_every_hour_normal(self):
        total = run_js("L.layoutFor({on:true,start:23,end:7,open:true},null).total")
        self.assertEqual(total, 24 * 64)

    def test_mapping_round_trips_for_mixed_heights(self):
        ok = run_js("(function(){const l=L.layoutFor(%s,{from:9,to:11});"
                    "for(let m=0;m<=1440;m+=7){if(Math.abs(L.minuteAt(l,L.yOf(l,m))-m)>1e-6)return m}"
                    "return true})()" % SLEEP)
        self.assertIs(ok, True)

    def test_expansion_toggle_rules(self):
        # exactly the one hour under the cursor, between its two clock times
        self.assertEqual(run_js("L.toggleExpansion(null,10)"), {"from": 10, "to": 10})
        self.assertEqual(run_js("L.toggleExpansion(null,0)"), {"from": 0, "to": 0})
        self.assertEqual(run_js("L.toggleExpansion(null,23)"), {"from": 23, "to": 23})
        # inside the window collapses it, outside moves it
        self.assertIsNone(run_js("L.toggleExpansion({from:10,to:10},10)"))
        self.assertEqual(run_js("L.toggleExpansion({from:10,to:10},15)"), {"from": 15, "to": 15})

    def test_one_expanded_hour_stretches_only_that_hour(self):
        out = run_js("(function(){const s={on:false,start:0,end:7,open:false};"
                     "const l=L.layoutFor(s,L.toggleExpansion(null,10));"
                     "return [l.hourH[9],l.hourH[10],l.hourH[11],l.total]})()")
        self.assertEqual(out, [64, 112, 64, 23 * 64 + 112])

    def test_expanded_hours_are_taller_and_quarter_snapped(self):
        out = run_js("(function(){const s={on:false,start:0,end:7,open:false},e={from:9,to:11};"
                     "const st=L.hourStates(s,e);const l=L.layoutFor(s,e);"
                     "return [l.hourH[8],l.hourH[10],L.snapMinute(st,s,9*60+7),"
                     "L.snapMinute(st,s,9*60+8),L.snapMinute(st,s,14*60+14),L.snapMinute(st,s,14*60+16)]})()")
        self.assertEqual(out, [64, 112, 9 * 60, 9 * 60 + 15, 14 * 60, 14 * 60 + 30])

    def test_snapping_never_lands_inside_a_fold(self):
        out = run_js("(function(){const s=%s;const st=L.hourStates(s,null);"
                     "return [L.snapMinute(st,s,22*60+50),L.snapMinute(st,s,7*60-1)]})()" % SLEEP)
        # 22:50 rounds up to 23:00 (folded), so it floors to 22:30 instead.
        self.assertEqual(out[0], 22 * 60 + 30)
        # 06:59 rounds to 07:00, which is the first minute after the fold.
        self.assertEqual(out[1], 7 * 60)

    def test_snap_respects_max_start(self):
        out = run_js("(function(){const s={on:false,start:0,end:7,open:false};"
                     "const st=L.hourStates(s,null);return L.snapMinute(st,s,23*60+50,1440-60)})()")
        self.assertEqual(out, 1380)

    def test_folding_wins_over_expansion(self):
        states = run_js("L.hourStates(%s,{from:5,to:8})" % SLEEP)
        self.assertEqual(states[5:9], ["folded", "folded", "expanded", "expanded"])

    def test_items_inside_a_fold_are_hidden_but_counted(self):
        out = run_js("(function(){const s=%s;"
                     "const inside={start:120,end:180},over={start:400,end:480},free={start:600,end:660};"
                     "return [L.hiddenByFold(s,inside),L.hiddenByFold(s,over),L.hiddenByFold(s,free),"
                     "L.blocksIn([inside,over,free],0,420).length]})()" % SLEEP)
        self.assertEqual(out, [True, False, False, 2])

    def test_zone_labels(self):
        self.assertEqual(run_js("L.zoneLabel(%s,[0,420])" % SLEEP), "Sleep until 07:00")
        self.assertEqual(run_js("L.zoneLabel(%s,[1380,1440])" % SLEEP), "Sleep from 23:00")
        self.assertEqual(
            run_js("L.zoneLabel({on:true,start:1,end:6,open:false},[60,360])"), "Sleep  \u00b7  01:00\u201306:00"
        )


    def test_drag_move_snaps_and_stays_in_the_day(self):
        out = run_js("(function(){const s={on:false,start:0,end:7,open:false};"
                     "const st=L.hourStates(s,{from:10,to:10});const b={start:600,dur:60};"
                     "return [L.dragResult(st,s,'move',b,47,15),L.dragResult(st,s,'move',b,-5000,15),"
                     "L.dragResult(st,s,'move',b,5000,15),L.dragResult(st,s,'move',{start:300,dur:60},20,15)]})()")
        # 10:47 is inside the quarter-hour hour, so it snaps to 10:45
        self.assertEqual(out[0], {"start": 645, "dur": 60})
        self.assertEqual(out[1], {"start": 0, "dur": 60})
        self.assertEqual(out[2], {"start": 1380, "dur": 60})
        # 05:20 sits in a normal hour, so it snaps to the half hour
        self.assertEqual(out[3], {"start": 330, "dur": 60})

    def test_drag_resize_edges_keep_the_other_edge(self):
        out = run_js("(function(){const s={on:false,start:0,end:7,open:false};"
                     "const st=L.hourStates(s,null);const b={start:600,dur:60};"
                     "return [L.dragResult(st,s,'bottom',b,31,15),L.dragResult(st,s,'bottom',b,-500,15),"
                     "L.dragResult(st,s,'top',b,-31,15),L.dragResult(st,s,'top',b,500,15),"
                     "L.dragResult(st,s,'bottom',b,5000,15)]})()")
        self.assertEqual(out[0], {"start": 600, "dur": 90})
        self.assertEqual(out[1], {"start": 600, "dur": 15})
        self.assertEqual(out[2], {"start": 570, "dur": 90})
        self.assertEqual(out[3], {"start": 645, "dur": 15})
        self.assertEqual(out[4], {"start": 600, "dur": 840})

    def test_grabbing_a_short_block_does_not_change_its_length(self):
        out = run_js("(function(){const s={on:false,start:0,end:7,open:false};"
                     "const st=L.hourStates(s,null);"
                     "return [L.dragResult(st,s,'move',{start:600,dur:10},0,15),"
                     "L.dragResult(st,s,'move',{start:600,dur:45},0,15)]})()")
        self.assertEqual(out[0]["dur"], 15)  # raised to the minimum, never below
        self.assertEqual(out[1], {"start": 600, "dur": 45})

    def test_a_dropped_block_never_hides_inside_a_fold(self):
        out = run_js("(function(){const s=%s;const st=L.hourStates(s,null);"
                     "return [L.escapeFold(s,60,60),L.escapeFold(s,1380,60),L.escapeFold(s,600,60),"
                     "L.dragResult(st,s,'move',{start:600,dur:60},900,15)]})()" % SLEEP)
        self.assertEqual(out[0], 420)    # 01:00 inside 00:00-07:00 goes after the row
        self.assertEqual(out[1], 1320)   # 23:00 inside 23:00-24:00 goes before the row
        self.assertEqual(out[2], 600)
        self.assertEqual(out[3]["start"], 1320)

    def test_fold_anchor_keeps_what_is_on_screen_steady(self):
        out = run_js("(function(){const l=L.layoutFor({on:true,start:0,end:7,open:true},null);"
                     "const z=[0,420];"
                     "return [L.foldAnchor(l,z,{top:0,height:500}),L.foldAnchor(l,z,{top:100,height:500}),"
                     "L.foldAnchor(l,z,{top:900,height:500})]})()")
        # row start in view: its top edge stays where it is
        self.assertEqual(out[0], {"minute": 0, "screenY": 0})
        # row start above the view but its end in view: the end edge stays
        self.assertEqual(out[1], {"minute": 420, "screenY": 7 * 64 - 100})
        # row entirely above the view: the minute at the top of the view stays
        self.assertAlmostEqual(out[2]["minute"], 900 / 64 * 60)
        self.assertEqual(out[2]["screenY"], 0)

    def test_an_expanding_hour_is_lifted_only_when_it_would_fall_off_screen(self):
        out = run_js("[L.keepHourVisible(100,112,560),L.keepHourVisible(500,112,560),"
                     "L.keepHourVisible(-30,112,560),L.keepHourVisible(10,600,560)]")
        self.assertEqual(out, [100, 440, 8, 8])


if __name__ == "__main__":
    unittest.main()
