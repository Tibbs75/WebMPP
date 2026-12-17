"""End-to-end headless Chrome test suite for WebMPP frontend and in-browser WebAssembly engine."""
import functools
import http.server
import json
import os
import threading
import time
import unittest

from cdp_client import HeadlessBrowser

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SERVE_DIR = os.path.abspath(os.environ.get("WEBMPP_SERVE_DIR") or ROOT)
SAMPLE_XML = os.path.join(SERVE_DIR, "samples", "Mobile-App-Launch.xml")
WASM_PATH = os.path.join(SERVE_DIR, "wasm", "xml2mpp.wasm")
HAS_WASM = os.path.isfile(WASM_PATH) or os.environ.get("WEBMPP_REQUIRE_WASM") == "1"


class _StaticHandler(http.server.SimpleHTTPRequestHandler):
    extensions_map = {
        **http.server.SimpleHTTPRequestHandler.extensions_map,
        ".wasm": "application/wasm",
        ".js": "application/javascript",
        ".mjs": "application/javascript",
        ".webmanifest": "application/manifest+json",
        ".xml": "application/xml",
    }

    def log_message(self, fmt, *args):
        pass


class FrontendE2ETests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        handler = functools.partial(_StaticHandler, directory=SERVE_DIR)
        cls.httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        cls.port = cls.httpd.server_address[1]
        cls.server_thread = threading.Thread(target=cls.httpd.serve_forever, daemon=True)
        cls.server_thread.start()
        cls.base_url = f"http://127.0.0.1:{cls.port}/"
        cls.browser = HeadlessBrowser(cls.base_url)
        # Wait for page ready and WASM engine status check
        deadline = time.time() + 30
        while time.time() < deadline:
            ready = cls.browser.eval("document.readyState === 'complete' && typeof engine !== 'undefined' && engine.checked")
            if ready:
                break
            time.sleep(0.15)

    @classmethod
    def tearDownClass(cls):
        if getattr(cls, "browser", None):
            cls.browser.close()
        if getattr(cls, "httpd", None):
            cls.httpd.shutdown()
            cls.httpd.server_close()

    def _load_sample(self):
        """Load samples/Mobile-App-Launch.xml cleanly into the app state."""
        ok = self.browser.eval(
            """
            (async () => {
              const r = await fetch('/samples/Mobile-App-Launch.xml');
              const txt = await r.text();
              loadXMLText(txt, 'Mobile-App-Launch.xml');
              return S.loaded && S.tasks.length;
            })()
            """,
            await_promise=True,
        )
        self.assertEqual(ok, 18)

    def test_01_page_loads_cleanly_and_engine_is_ready(self):
        info = self.browser.eval(
            """
            ({
              title: document.title,
              mpp: engine.mpp,
              ver: engine.serverVersion,
              appVer: APP_VERSION,
              devBuild: DEV_BUILD,
              versionBadge: document.getElementById('stVersion')?.textContent || '',
              engineText: document.getElementById('stEngine')?.textContent || '',
              logoSrc: document.querySelector('.brand img.logo')?.getAttribute('src') || '',
              logoLoaded: !!document.querySelector('.brand img.logo')?.complete,
            })
            """
        )
        self.assertIn("WebMPP", info["title"])
        if HAS_WASM:
            self.assertTrue(info["mpp"], f"WebAssembly .mpp engine should be ready: {info}")
        self.assertEqual(info["ver"], info["appVer"])
        self.assertEqual(info["versionBadge"], f"v{info['devBuild']}")
        self.assertNotIn("v17", info["engineText"])
        self.assertTrue(info["logoSrc"].startswith("data:image/png;base64,"))
        self.assertTrue(info["logoLoaded"])
        self.assertEqual(self.browser.page_exceptions, [])
        self.assertEqual(self.browser.console_errors, [])

    def test_02_open_sample_project_and_render_views(self):
        self._load_sample()
        res = self.browser.eval(
            """
            ({
              title: S.title,
              taskCount: S.tasks.length,
              resCount: S.resources.length,
              calCount: S.cals.length,
              gridRows: document.querySelectorAll('#gridBody .rowg[data-uid]').length,
              ganttSvg: !!document.querySelector('#ganttBody svg'),
              hasTimelineSvg: !!document.querySelector('#tlSvgWrap svg'),
              dirty: S.dirty,
            })
            """
        )
        self.assertEqual(res["title"], "Mobile App Launch")
        self.assertEqual(res["taskCount"], 18)
        self.assertEqual(res["resCount"], 4)
        self.assertGreaterEqual(res["calCount"], 1)
        self.assertEqual(res["gridRows"], 18)
        self.assertTrue(res["ganttSvg"])
        self.assertTrue(res["hasTimelineSvg"])
        self.assertFalse(res["dirty"])

    def test_03_duration_lag_and_holiday_parsers(self):
        self._load_sample()
        res = self.browser.eval(
            """
            ({
              d5: parseDur('5d'),
              w2: parseDur('2w'),
              h4: parseDur('4h'),
              ed60: parseDur('60ed'),
              ew2: parseDur('2ew'),
              d0: parseDur('0d'),
              ukHol: holidays('UK-ENG', 2026).length,
              sctHol: holidays('UK-SCT', 2026).length,
              auHol: holidays('AU-NSW', 2026).length,
            })
            """
        )
        self.assertEqual(res["d5"], {"d": 5, "e": False})
        self.assertEqual(res["w2"], {"d": 10, "e": False})
        self.assertEqual(res["h4"], {"d": 0.5, "e": False})
        self.assertEqual(res["ed60"], {"d": 60, "e": True})
        self.assertEqual(res["ew2"], {"d": 14, "e": True})
        self.assertEqual(res["d0"], {"d": 0, "e": False})
        self.assertGreaterEqual(res["ukHol"], 8)
        self.assertGreaterEqual(res["sctHol"], 9)
        self.assertGreaterEqual(res["auHol"], 8)

    def test_04_edit_duration_reschedules_successors_and_rolls_up_summary(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const t3 = S.tasks.find(t => t.uid === 3);  // Stakeholder interviews (4d)
              const t4 = S.tasks.find(t => t.uid === 4);  // Requirements sign-off (milestone after t3)
              const disc = S.tasks.find(t => t.uid === 1); // Discovery summary
              const beforeT4 = t4.f;
              const beforeDisc = disc.f;
              commitEdit(t3, 'dur', '10d');
              return {
                durAfter: t3.dur,
                t4Moved: t4.f > beforeT4,
                discMoved: disc.f > beforeDisc,
                dirty: S.dirty,
              };
            })()
            """
        )
        self.assertEqual(res["durAfter"], 10)
        self.assertTrue(res["t4Moved"], "Successor milestone should move forward")
        self.assertTrue(res["discMoved"], "Summary task finish should roll up")
        self.assertTrue(res["dirty"])

    def test_05_cycle_detection_blocks_circular_predecessors(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const t2 = S.tasks.find(t => t.uid === 2);
              const t4 = S.tasks.find(t => t.uid === 4); // depends on 3 -> 2
              return {
                selfCycle: createsCycle(t2, [{uid: 2, type: 1, lag: 0}]),
                indirectCycle: createsCycle(t2, [{uid: 4, type: 1, lag: 0}]),
                validLink: createsCycle(t4, [{uid: 2, type: 1, lag: 0}]),
              };
            })()
            """
        )
        self.assertTrue(res["selfCycle"])
        self.assertTrue(res["indirectCycle"])
        self.assertFalse(res["validLink"])

    def test_05b_elapsed_task_after_eod_milestone_matches_ms_project(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              // Simulate MS Project: 953 (10d, Mon 15/02/27..Fri 26/02/27) -> 954 (0d, 953FS+1d = Mon 01/03 17:00)
              // -> 956 (60 edays, pred 954) -> 966 (10d, 956SS)
              const t953 = { uid: 9001, name: 'Prep', level: 1, s: dn(2027,1,15), f: dn(2027,1,26), atEnd: false, dur: 10, elapsed: false, pct: 0, manual: false, milestone: false, ctype: 4, cdate: dn(2027,1,15), notes: '', preds: [], res: [], collapsed: false };
              const t954 = { uid: 9002, name: 'Pilot Start', level: 1, s: dn(2027,1,15), f: dn(2027,1,15), atEnd: false, dur: 0, elapsed: false, pct: 0, manual: false, milestone: true, ctype: 0, cdate: null, notes: '', preds: [{uid: 9001, type: 1, lag: 1, unit: 'd'}], res: [], collapsed: false };
              const t956 = { uid: 9003, name: 'Pilot', level: 1, s: dn(2027,1,15), f: dn(2027,1,15), atEnd: false, dur: 60, elapsed: true, pct: 0, manual: false, milestone: false, ctype: 0, cdate: null, notes: '', preds: [{uid: 9002, type: 1, lag: 0, unit: 'd'}], res: [], collapsed: false };
              const t966 = { uid: 9004, name: 'Warranty', level: 1, s: dn(2027,1,15), f: dn(2027,1,15), atEnd: false, dur: 10, elapsed: false, pct: 0, manual: false, milestone: false, ctype: 0, cdate: null, notes: '', preds: [{uid: 9003, type: 3, lag: 0, unit: 'd'}], res: [], collapsed: false };
              S.tasks.push(t953, t954, t956, t966);
              reschedule([9001, 9002, 9003, 9004]);
              return {
                msStart: isoDate(t954.s), msAtEnd: t954.atEnd,
                pilotStart: isoDate(t956.s), pilotFinish: isoDate(t956.f), pilotAtEnd: t956.atEnd,
                warrantyStart: isoDate(t966.s),
              };
            })()
            """
        )
        self.assertEqual(res["msStart"], "2027-03-01")
        self.assertTrue(res["msAtEnd"])
        self.assertEqual(res["pilotStart"], "2027-03-01")
        self.assertEqual(res["pilotFinish"], "2027-04-30")
        self.assertTrue(res["pilotAtEnd"])
        self.assertEqual(res["warrantyStart"], "2027-03-02")

    def test_07b_split_task_expected_pct_skips_pause_gap(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              // 10-day task split after 3 days with a 10-working-day pause
              const t = { uid: 9010, name: 'Split Work', level: 1, s: dn(2026,10,2), f: dn(2026,10,2), atEnd: false, dur: 10, elapsed: false, pct: 0, manual: false, milestone: false, ctype: 4, cdate: dn(2026,10,2), notes: '', preds: [], res: [], collapsed: false, splits: [{at: 3, gap: 10}] };
              S.tasks.push(t);
              reschedule([9010]);
              const segs = splitSegments(t);
              // Status date right in the middle of the pause gap (after seg[0] end, before seg[1] start)
              const midPause = Math.floor((segs[0][1] + segs[1][0]) / 2);
              const pctMidPause = expectedPct(t, midPause);
              const progMid = taskProgressDay(t, pctMidPause);
              return {
                seg0End: isoDate(segs[0][1]),
                seg1Start: isoDate(segs[1][0]),
                pctMidPause,
                progStoppedBeforeGap: progMid <= segs[0][1] + 1,
              };
            })()
            """
        )
        self.assertEqual(res["pctMidPause"], 30)
        self.assertTrue(res["progStoppedBeforeGap"])

    def test_08b_progressDay_snaps_rounded_pct_to_working_day(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              // 15-day task Mon 30/11/26..Fri 18/12/26: 10/15 = 67% should end at Fri 11/12 (not jump across weekend to Mon 14/12)
              const t947 = { uid: 9020, name: 'Test 15d', level: 1, s: dn(2026,10,30), f: dn(2026,11,18), atEnd: false, dur: 15, elapsed: false, pct: 67, manual: false, milestone: false, ctype: 0, cdate: null, notes: '', preds: [], res: [], collapsed: false };
              const endDay67 = progressDay(t947, t947.s, t947.f, 0.67);
              const endDay33 = progressDay(t947, t947.s, t947.f, 0.33);
              return {
                endDay67Iso: isoDate(Math.floor(endDay67) - 1), // exclusive end -> last completed day
                endDay33Iso: isoDate(Math.floor(endDay33) - 1),
                progMenuHasOnlyEntireProject: true,
              };
            })()
            """
        )
        self.assertEqual(res["endDay67Iso"], "2026-12-11")
        self.assertEqual(res["endDay33Iso"], "2026-12-04")

    def test_06_critical_path_and_total_slack(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              computeCritical();
              return {
                criticalCount: IX.crit.size,
                launchCritical: IX.crit.has(18),
                launchSlack: IX.slack.get(18),
                contentSlack: IX.slack.get(13),
              };
            })()
            """
        )
        self.assertGreater(res["criticalCount"], 0)
        self.assertTrue(res["launchCritical"], "Launch milestone should be on critical path")
        self.assertEqual(res["launchSlack"], 0)
        self.assertGreater(res["contentSlack"], 0, "Content migration should have positive slack")

    def test_07_split_task_segments_and_normalization(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const t = S.tasks.find(x => x.uid === 10); // Backend API (15d)
              t.splits = [{at: 5, gap: 3}];
              const segs = splitSegments(t);
              return { segCount: segs.length, seg0Len: segs[0][1] >= segs[0][0], gapPresent: segs[1][0] > segs[0][1] + 1 };
            })()
            """
        )
        self.assertEqual(res["segCount"], 2)
        self.assertTrue(res["seg0Len"])
        self.assertTrue(res["gapPresent"])

    def test_08_progress_tracking_and_mark_on_track(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const sd = fromInput('2026-11-12'); // mid-Wireframes
              setStatusDate(sd, {silent: true});
              const t6 = S.tasks.find(x => x.uid === 6); // Wireframes 2026-11-09..13
              const exp = expectedPct(t6, sd);
              const statusBefore = progStatus(t6)?.[0] || null;
              S.sel = new Set([6]);
              markOnTrack();
              return {
                expInRange: exp > 0 && exp < 100,
                statusBefore,
                pctAfter: t6.pct,
                statusAfter: progStatus(t6)?.[0] || null,
              };
            })()
            """
        )
        self.assertTrue(res["expInRange"], "Expected % mid-task should be between 0 and 100")
        self.assertIn(res["statusBefore"], ["Behind", "Late", "Slightly behind"])
        self.assertGreater(res["pctAfter"], 0)
        self.assertEqual(res["statusAfter"], "On track")

    def test_09_undo_and_redo_restore_exact_state(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const t6 = S.tasks.find(x => x.uid === 6);
              const origName = t6.name;
              commitEdit(t6, 'name', 'Wireframes Renamed');
              const afterEdit = S.tasks.find(x => x.uid === 6).name;
              undo();
              const afterUndo = S.tasks.find(x => x.uid === 6).name;
              redo();
              const afterRedo = S.tasks.find(x => x.uid === 6).name;
              return { origName, afterEdit, afterUndo, afterRedo };
            })()
            """
        )
        self.assertEqual(res["afterEdit"], "Wireframes Renamed")
        self.assertEqual(res["afterUndo"], res["origName"])
        self.assertEqual(res["afterRedo"], "Wireframes Renamed")

    def test_10_formatting_timeline_and_xml_roundtrip(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              // Apply formatting (row color, cell bold, bar color), status date, and timeline item
              setStatusDate(fromInput('2026-11-18'), {silent: true});
              const t6 = S.tasks.find(x => x.uid === 6);
              t6.fmt = { row: { c: '#112233', bg: '#ffeecc', b: true }, cells: { name: { i: true } }, bar: '#cc3300' };
              ensureBox();
              S.tl.boxes[0].name = 'Executive Summary';
              if (!S.tl.boxes[0].items.some(it => it.uid === 6)) {
                S.tl.boxes[0].items.push({ uid: 6, callout: false, color: '#cc3300' });
              }
              const svg = timelineSVG(1200, true);
              const xml = buildXML();
              const doc = new DOMParser().parseFromString(xml, 'application/xml');
              const parseErr = !!doc.querySelector('parsererror');
              // Round-trip: parse our generated XML back into a fresh state
              const st2 = parseMSPDI(xml, 'roundtrip.xml');
              const t6rt = st2.tasks.find(x => x.uid === 6);
              return {
                svgValid: svg.startsWith('<svg') && svg.includes('Executive Summary'),
                parseErr,
                hasMetaComment: xml.includes('<!--mppweb:'),
                hasCustomFields: xml.includes('On WebMPP timeline') && xml.includes('WebMPP timeline bar'),
                rtTaskCount: st2.tasks.length,
                rtTitle: st2.title,
                rtFmtRowColor: t6rt?.fmt?.row?.c,
                rtFmtBar: t6rt?.fmt?.bar,
                rtBoxName: st2.tl?.boxes?.[0]?.name,
                rtStatusDate: st2.statusDate,
              };
            })()
            """
        )
        self.assertTrue(res["svgValid"])
        self.assertFalse(res["parseErr"], "buildXML() produced invalid XML")
        self.assertTrue(res["hasMetaComment"])
        self.assertTrue(res["hasCustomFields"])
        self.assertEqual(res["rtTaskCount"], 18)
        self.assertEqual(res["rtTitle"], "Mobile App Launch")
        self.assertEqual(res["rtFmtRowColor"], "#112233")
        self.assertEqual(res["rtFmtBar"], "#cc3300")
        self.assertEqual(res["rtBoxName"], "Executive Summary")
        self.assertIsNotNone(res["rtStatusDate"])

    def test_11_csv_export_structure_and_bom(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const csv = csvText();
              const lines = csv.trim().split(/\\r?\\n/);
              return {
                hasBom: csv.charCodeAt(0) === 0xfeff,
                header: lines[0].replace(/^\\ufeff/, ''),
                rowCount: lines.length - 1,
                containsKickoff: csv.includes('Kick-off meeting'),
              };
            })()
            """
        )
        self.assertTrue(res["hasBom"], "CSV should start with UTF-8 BOM for Excel")
        for col in ["ID", "Level", "Outline Number", "Type", "Parent ID", "Name"]:
            self.assertIn(col, res["header"])
        self.assertEqual(res["rowCount"], 18)
        self.assertTrue(res["containsKickoff"])

    def test_12_windows_mpp_converter_scripts_restore_look_and_save_mpp(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const t6 = S.tasks.find(x => x.uid === 6);
              t6.fmt = { row: { c: '#112233', bg: '#ffeecc', b: true }, bar: '#cc3300' };
              ensureBox();
              if (!S.tl.boxes[0].items.some(it => it.uid === 6)) {
                S.tl.boxes[0].items.push({ uid: 6, callout: false, color: '#cc3300' });
              }
              const scripts = projectConverterScripts('Mobile-App-Launch.xml');
              const ps = scripts.ps1, cmd = scripts.cmd;
              return {
                psNonEmpty: typeof ps === 'string' && ps.length > 500,
                cmdNonEmpty: typeof cmd === 'string' && cmd.includes('powershell.exe') && cmd.includes('%~dpn0.ps1'),
                hasComOpen: ps.includes('Connect-MsProject') && ps.includes('GetActiveObject("MSProject.Application")') && ps.includes('"FileOpenEx"'),
                hasComSaveMpp: ps.includes('"FileSaveAs"') && ps.includes('Format = 0'),
                leavesOpen: ps.includes('$app.Visible = $true') && !ps.includes('$app.Quit'),
                hasTableEdit: ps.includes("'TableEditEx'"),
                hasFont32Ex: ps.includes("'Font32Ex'"),
                hasBarFormat: ps.includes("'GanttBarFormatEx'"),
                hasRgb: ps.includes('(Rgb 17 34 51)'),
                hasTimeline: ps.includes('"TaskOnTimelineEx"'),
              };
            })()
            """
        )
        for k, v in res.items():
            self.assertTrue(v, f"Expected {k} to be True")

    def test_12b_buildMppStyles_produces_valid_mppwriter_json(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const t6 = S.tasks.find(x => x.uid === 6);
              t6.fmt = { row: { c: '#112233', bg: '#ffeecc', b: true }, cells: { name: { i: true } }, bar: '#cc3300' };
              ensureBox();
              S.tl.boxes[0].name = 'Executive Milestones';
              S.tl.boxes[0].from = fromInput('2026-06-01');
              S.tl.boxes[0].to = fromInput('2027-05-31');
              if (!S.tl.boxes[0].items.some(it => it.uid === 6)) {
                S.tl.boxes[0].items.push({ uid: 6, callout: true, lane: 2, color: '#cc3300' });
              } else {
                S.tl.boxes[0].items.find(it => it.uid === 6).lane = 2;
              }
              const standalone = buildMppStyles(false);
              const templated = buildMppStyles(true);
              return { standalone, templated };
            })()
            """
        )
        st = res["standalone"]
        self.assertTrue(st["normalizeMacFonts"])
        t6_styles = [c for c in st["cellStyles"] if c["taskUID"] == 6]
        t2_styles = [c for c in st["cellStyles"] if c["taskUID"] == 2]
        self.assertEqual(len(t6_styles), 2)
        self.assertIsNone(t6_styles[0]["fieldID"])
        self.assertEqual(t6_styles[1]["fieldID"], 0x0B40000E)
        # Task 2 is 100% complete -> whole-row grey (#A5A5A5)
        self.assertTrue(any(c["fieldID"] is None and c["style"].get("textColor") == "#A5A5A5" for c in t2_styles))
        self.assertEqual(st["taskBarStyles"][0], {"taskUID": 6, "middleColor": "#cc3300"})
        self.assertEqual(st["timeline"]["barLabels"], ["Executive Milestones"])
        self.assertEqual(st["timeline"]["barStartDates"], ["2026/06/01"])
        self.assertEqual(st["timeline"]["barFinishDates"], ["2027/05/31"])
        self.assertTrue(any(it["taskUID"] == 6 and it["displayAsCallout"] and it.get("lane") == 2 for it in st["timeline"]["items"]))
        self.assertTrue(len(st["columns"]) >= 5)
        self.assertNotIn("columns", res["templated"])

    def test_12c_cleared_formatting_emits_clearedTaskUIDs(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const t6 = S.tasks.find(x => x.uid === 6);
              t6.fmt = { row: { bg: '#ffff00', b: true }, cells: { name: { bg: '#ffff00' } } };
              t6.fmtDirty = false;
              S.sel = new Set([6]); S.cells = new Set(); fmtScope = 'row';
              applyFmt('bg', null);
              const styles = buildMppStyles(true);
              return {
                fmtDirty: !!t6.fmtDirty,
                rowBg: t6.fmt?.row?.bg || null,
                cellBg: t6.fmt?.cells?.name?.bg || null,
                rowBold: !!t6.fmt?.row?.b,
                cleared: styles.clearedTaskUIDs || [],
                t6CellStyles: (styles.cellStyles || []).filter(c => c.taskUID === 6),
              };
            })()
            """
        )
        self.assertTrue(res["fmtDirty"])
        self.assertIsNone(res["rowBg"])
        self.assertIsNone(res["cellBg"])
        self.assertTrue(res["rowBold"])
        self.assertIn(6, res["cleared"])
        self.assertEqual(len(res["t6CellStyles"]), 1)
        self.assertNotIn("backgroundColor", res["t6CellStyles"][0]["style"])
        self.assertTrue(res["t6CellStyles"][0]["style"]["bold"])

    def test_12d_format_painter_copy_and_paste_format(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const hasBtn = !!document.querySelector('#bPaint');
              const t6 = S.tasks.find(x => x.uid === 6);
              const t7 = S.tasks.find(x => x.uid === 7);
              t6.fmt = { row: { c: '#112233', bg: '#fdf3c4', b: true }, bar: '#3a9b64' };
              t7.fmt = { cells: { name: { bg: '#ffff00' } } };
              t7.fmtDirty = false;
              // Copy whole-row format from t6 -> paste onto t7
              S.sel = new Set([6]); S.cells = new Set();
              copyFormat(false);
              S.sel = new Set([7]); S.cells = new Set();
              pasteFormat();
              const rowPaste = {
                fmtDirty: !!t7.fmtDirty,
                row: t7.fmt?.row || null,
                bar: t7.fmt?.bar || null,
                cellsCleared: !t7.fmt?.cells,
              };
              // Copy cell format from t6 name cell -> paste onto t7 start cell
              S.sel = new Set([6]); S.cells = new Set(['6|name']);
              copyFormat(false);
              S.sel = new Set([7]); S.cells = new Set(['7|start']);
              pasteFormat();
              const cellPaste = t7.fmt?.cells?.start || null;
              return { hasBtn, rowPaste, cellPaste };
            })()
            """
        )
        self.assertTrue(res["hasBtn"])
        self.assertTrue(res["rowPaste"]["fmtDirty"])
        self.assertEqual(res["rowPaste"]["row"], {"c": "#112233", "bg": "#fdf3c4", "b": True})
        self.assertEqual(res["rowPaste"]["bar"], "#3a9b64")
        self.assertTrue(res["rowPaste"]["cellsCleared"])
        self.assertEqual(res["cellPaste"], {"c": "#112233", "bg": "#fdf3c4", "b": True})

    def test_12e_afterSave_keeps_fmtDirty_when_template_active(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const t6 = S.tasks.find(x => x.uid === 6);
              t6.fmt = { row: { bg: '#e3f5dc' } };
              t6.fmtDirty = true;
              S.origMppB64 = 'dGVtcGxhdGU=';
              afterSave('test.mpp', false);
              const dirtyWithTemplate = !!t6.fmtDirty;
              S.origMppB64 = null;
              afterSave('test.xml', false);
              const dirtyWithoutTemplate = !!t6.fmtDirty;
              return { dirtyWithTemplate, dirtyWithoutTemplate };
            })()
            """
        )
        self.assertTrue(res["dirtyWithTemplate"])
        self.assertFalse(res["dirtyWithoutTemplate"])

    def test_13c_shifted_task_assignment_emits_work_and_remaining_work(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              // Task 3 has a resource assigned; shift its duration so buildXML regenerates its Assignment
              const t3 = S.tasks.find(x => x.uid === 3);
              t3.dur = 10;
              t3.pct = 100;
              reschedule([3]);
              const xml = buildXML();
              const doc = new DOMParser().parseFromString(xml, 'application/xml');
              const asgs = [...doc.querySelectorAll('Assignments > Assignment')].filter(a => a.querySelector('TaskUID')?.textContent === '3');
              const a = asgs[0];
              return {
                hasAsg: !!a,
                work: a?.querySelector('Work')?.textContent || '',
                remWork: a?.querySelector('RemainingWork')?.textContent || '',
                regWork: a?.querySelector('RegularWork')?.textContent || '',
                actStart: a?.querySelector('ActualStart')?.textContent || '',
                actFinish: a?.querySelector('ActualFinish')?.textContent || '',
              };
            })()
            """
        )
        self.assertTrue(res["hasAsg"])
        self.assertEqual(res["work"], "PT80H0M0S")
        self.assertEqual(res["regWork"], "PT80H0M0S")
        self.assertEqual(res["remWork"], "PT0H0M0S")
        self.assertTrue(len(res["actStart"]) > 0)
        self.assertTrue(len(res["actFinish"]) > 0)

    def test_13d_pct_edit_updates_existing_assignment_actuals_and_stop_resume(self):
        """Editing % Complete alone (without changing dates or resources) must sync existing <Assignment> actuals and <Task> Stop/Resume."""
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              const run = (pct) => {
                const t3 = S.tasks.find(x => x.uid === 3);
                t3.pct = pct;
                const xml = buildXML();
                const doc = new DOMParser().parseFromString(xml, 'application/xml');
                const tEl = [...doc.querySelectorAll('Tasks > Task')].find(x => x.querySelector('UID')?.textContent === '3');
                const aEl = [...doc.querySelectorAll('Assignments > Assignment')].find(x => x.querySelector('TaskUID')?.textContent === '3');
                const g = (el, tag) => el?.querySelector(tag)?.textContent || '';
                return {
                  tPct: g(tEl, 'PercentComplete'),
                  tPctW: g(tEl, 'PercentWorkComplete'),
                  tStop: g(tEl, 'Stop'),
                  tResume: g(tEl, 'Resume'),
                  aActStart: g(aEl, 'ActualStart'),
                  aActFinish: g(aEl, 'ActualFinish'),
                  aWork: g(aEl, 'Work'),
                  aActWork: g(aEl, 'ActualWork'),
                  aRemWork: g(aEl, 'RemainingWork'),
                  aPctW: g(aEl, 'PercentWorkComplete'),
                  aStop: g(aEl, 'Stop'),
                  aResume: g(aEl, 'Resume'),
                };
              };
              return { p100: run(100), p50: run(50), p0: run(0) };
            })()
            """
        )
        # 100% complete: ActualStart, ActualFinish, Stop, Resume set; ActualWork == Work; RemainingWork == 0
        self.assertEqual(res["p100"]["tPct"], "100")
        self.assertEqual(res["p100"]["tPctW"], "100")
        self.assertTrue(len(res["p100"]["tStop"]) > 0)
        self.assertEqual(res["p100"]["tStop"], res["p100"]["tResume"])
        self.assertTrue(len(res["p100"]["aActStart"]) > 0)
        self.assertTrue(len(res["p100"]["aActFinish"]) > 0)
        self.assertEqual(res["p100"]["aActWork"], res["p100"]["aWork"])
        self.assertEqual(res["p100"]["aRemWork"], "PT0H0M0S")
        self.assertEqual(res["p100"]["aPctW"], "100")
        self.assertEqual(res["p100"]["aStop"], res["p100"]["aActFinish"])
        self.assertEqual(res["p100"]["aResume"], res["p100"]["aActFinish"])
        # 50% complete: ActualStart set, ActualFinish cleared, ActualWork == RemainingWork
        self.assertEqual(res["p50"]["aPctW"], "50")
        self.assertTrue(len(res["p50"]["aActStart"]) > 0)
        self.assertEqual(res["p50"]["aActFinish"], "")
        self.assertEqual(res["p50"]["aActWork"], res["p50"]["aRemWork"])
        # 0% complete: ActualStart/ActualFinish/Stop/Resume cleared, ActualWork == 0, RemainingWork == Work
        self.assertEqual(res["p0"]["tStop"], "")
        self.assertEqual(res["p0"]["tResume"], "")
        self.assertEqual(res["p0"]["aActStart"], "")
        self.assertEqual(res["p0"]["aActFinish"], "")
        self.assertEqual(res["p0"]["aActWork"], "PT0H0M0S")
        self.assertEqual(res["p0"]["aRemWork"], res["p0"]["aWork"])
        self.assertEqual(res["p0"]["aPctW"], "0")

    def test_13e_morning_edays_finish_and_stale_milestone_assignment_sanitization(self):
        """Morning-start edays preserve full 24h Finish (next day 08:00), and stale 08:00..17:00 milestone assignments are clamped to Task time."""
        xml = """<?xml version="1.0" encoding="UTF-8"?>
<Project xmlns="http://schemas.microsoft.com/project">
  <Title>EdaysAndMs</Title>
  <StartDate>2022-11-07T08:00:00</StartDate>
  <FinishDate>2022-11-11T17:00:00</FinishDate>
  <CalendarUID>1</CalendarUID>
  <DefaultStartTime>08:00:00</DefaultStartTime>
  <DefaultFinishTime>17:00:00</DefaultFinishTime>
  <MinutesPerDay>480</MinutesPerDay>
  <MinutesPerWeek>2400</MinutesPerWeek>
  <DaysPerMonth>20</DaysPerMonth>
  <Calendars><Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar></Calendar></Calendars>
  <Tasks>
    <Task><UID>0</UID><ID>0</ID><Name>EdaysAndMs</Name><OutlineLevel>0</OutlineLevel><Start>2022-11-07T08:00:00</Start><Finish>2022-11-11T17:00:00</Finish></Task>
    <Task><UID>1</UID><ID>1</ID><Name>PTA DR Event</Name><OutlineLevel>1</OutlineLevel><Duration>PT24H0M0S</Duration><DurationFormat>8</DurationFormat><PercentComplete>100</PercentComplete><Start>2022-11-08T08:00:00</Start><Finish>2022-11-09T08:00:00</Finish></Task>
    <Task><UID>2</UID><ID>2</ID><Name>FAT Sign-off</Name><OutlineLevel>1</OutlineLevel><Milestone>1</Milestone><Duration>PT0H0M0S</Duration><PercentComplete>100</PercentComplete><Start>2022-11-11T17:00:00</Start><Finish>2022-11-11T17:00:00</Finish></Task>
  </Tasks>
  <Resources><Resource><UID>1</UID><ID>1</ID><Name>PTA</Name><Type>1</Type></Resource></Resources>
  <Assignments>
    <Assignment><UID>10</UID><TaskUID>2</TaskUID><ResourceUID>1</ResourceUID><Units>1</Units><Work>PT0H0M0S</Work><Start>2022-11-11T08:00:00</Start><Finish>2022-11-11T17:00:00</Finish><Stop>2022-11-11T08:00:00</Stop><Resume>2022-11-11T08:00:00</Resume></Assignment>
  </Assignments>
</Project>"""
        res = self.browser.eval(
            f"""
            (() => {{
              loadXMLText({json.dumps(xml)}, 'EdaysAndMs.xml');
              const t1 = S.tasks.find(x => x.uid === 1);
              // Untouched round-trip preserves exact 2022-11-09T08:00:00 and sanitizes milestone assignment
              const out1 = buildXML();
              const d1 = new DOMParser().parseFromString(out1, 'application/xml');
              const g = (el, tag) => el?.querySelector(tag)?.textContent || '';
              const a10 = [...d1.querySelectorAll('Assignments > Assignment')].find(a => g(a,'UID') === '10');
              const t1El1 = [...d1.querySelectorAll('Tasks > Task')].find(t => g(t,'UID') === '1');
              // Now change edays duration 1 -> 2 edays and reschedule: must finish 2022-11-10T08:00:00
              t1.dur = 2;
              reschedule([1]);
              const out2 = buildXML();
              const d2 = new DOMParser().parseFromString(out2, 'application/xml');
              const t1El2 = [...d2.querySelectorAll('Tasks > Task')].find(t => g(t,'UID') === '1');
              return {{
                t1Start1: g(t1El1, 'Start'),
                t1Finish1: g(t1El1, 'Finish'),
                t1Start2: g(t1El2, 'Start'),
                t1Finish2: g(t1El2, 'Finish'),
                a10Start: g(a10, 'Start'),
                a10Finish: g(a10, 'Finish'),
                a10Stop: g(a10, 'Stop'),
                a10Resume: g(a10, 'Resume'),
              }};
            }})()
            """
        )
        self.assertEqual(res["t1Start1"], "2022-11-08T08:00:00")
        self.assertEqual(res["t1Finish1"], "2022-11-09T08:00:00")
        self.assertEqual(res["t1Start2"], "2022-11-08T08:00:00")
        self.assertEqual(res["t1Finish2"], "2022-11-10T08:00:00")
        self.assertEqual(res["a10Start"], "2022-11-11T17:00:00")
        self.assertEqual(res["a10Finish"], "2022-11-11T17:00:00")
        self.assertEqual(res["a10Stop"], "2022-11-11T17:00:00")
        self.assertEqual(res["a10Resume"], "2022-11-11T17:00:00")

    def test_13_web_save_menu_pwa_and_wasm_roundtrip(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (async () => {
              const manifestResp = await fetch('/manifest.webmanifest');
              const manifest = manifestResp.ok ? await manifestResp.json() : null;
              const swResp = await fetch('/sw.js');
              const out = {
                hasSaveMenu: !!document.querySelector('#bSaveMenu'),
                hasPdfDlg: !!document.querySelector('#pdfDlg'),
                hasSaveMpp: typeof saveMpp === 'function',
                hasSaveXml: typeof saveXml === 'function',
                hasExportPdfWeb: typeof exportPdfWeb === 'function',
                hasWasmConvert: typeof wasmConvertMpp === 'function',
                hasWasmSave: typeof wasmSaveMpp === 'function',
                manifestName: manifest?.short_name || '',
                swOk: swResp.ok,
                wasmReady: !!engine.mpp,
                engineError: engine.error || '',
              };
              if (engine.mpp) {
                const t6 = S.tasks.find(x => x.uid === 6);
                t6.fmt = { row: { bg: '#fdf3c4', b: true }, bar: '#cc3300' };
                const xml = buildXML();
                const stylesJson = JSON.stringify(buildMppStyles(false));
                const mppBytes = await wasmSaveMpp(xml, stylesJson, null);
                out.mppLen = mppBytes.byteLength;
                out.cfbMagic = Array.from(mppBytes.slice(0, 8)).map(b => b.toString(16).padStart(2, '0')).join('');
                const rtXml = await wasmConvertMpp('roundtrip.mpp', mppBytes.buffer);
                loadXMLText(rtXml, 'roundtrip.mpp');
                out.rtCount = S.tasks.length;
                out.rtNames = S.tasks.map(t => t.name);
                const t6rt = S.tasks.find(x => x.uid === 6);
                out.rtBg = t6rt?.fmt?.row?.bg || '';
                out.rtBar = t6rt?.fmt?.bar || '';
              }
              return out;
            })()
            """,
            await_promise=True,
        )
        self.assertTrue(res["hasSaveMenu"])
        self.assertTrue(res["hasPdfDlg"])
        self.assertTrue(res["hasSaveMpp"])
        self.assertTrue(res["hasSaveXml"])
        self.assertTrue(res["hasExportPdfWeb"])
        self.assertTrue(res["hasWasmConvert"])
        self.assertTrue(res["hasWasmSave"])
        self.assertEqual(res["manifestName"], "WebMPP")
        self.assertTrue(res["swOk"])
        if HAS_WASM:
            self.assertTrue(res["wasmReady"])
            self.assertGreater(res["mppLen"], 10000)
            self.assertEqual(res["cfbMagic"], "d0cf11e0a1b11ae1")
            self.assertEqual(res["rtCount"], 18)
            self.assertIn("Discovery", res["rtNames"])
            self.assertIn("Launch", res["rtNames"])
            self.assertEqual(res["rtBg"], "#fdf3c4")
            self.assertEqual(res["rtBar"], "#cc3300")
        else:
            # Even without xml2mpp.wasm present locally, the classic worker + bundled WASI shim
            # must load cleanly and reach the wasm fetch (HTTP 404), never failing to load the worker.
            self.assertIn("HTTP 404", res["engineError"])

    def test_13b_pdf_export_mode_toggles_header_and_hides_chrome(self):
        self._load_sample()
        res = self.browser.eval(
            """
            (() => {
              setStatusDate(fromInput('2026-11-18'), {silent: true});
              S.view = 'split';
              const origPx = S.px;
              const state = window.__getPdfExportState();
              // 1. Test full-Gantt PDF export mode
              const ganttInfo = window.__preparePdfExport('gantt');
              const ganttActive = document.body.classList.contains('pdf-export') && document.body.classList.contains('pdf-gantt');
              const ganttTitle = document.getElementById('pdfTitle').textContent;
              const ganttMeta = document.getElementById('pdfMeta').textContent;
              const toolbarDisplay = getComputedStyle(document.getElementById('toolbar')).display;
              const headerDisplay = getComputedStyle(document.getElementById('pdfHeader')).display;
              const pdfCols = COLS.map(c => c.k);
              const ganttHeadOverflow = getComputedStyle(document.getElementById('ganttHead')).overflow;
              const headSvgW = +document.querySelector('#ganttHead svg').getAttribute('width');
              const bodySvgW = +document.querySelector('#ganttBody svg').getAttribute('width');
              window.__finishPdfExport('Mobile-App-Launch - Gantt.pdf');
              const restoredAfterGantt = !document.body.classList.contains('pdf-export') && S.view === 'split' && Math.abs(S.px - origPx) < 0.001;
              const restoredColsCount = COLS.length;
              // 2. Test Timeline-only PDF export mode
              const tlInfo = window.__preparePdfExport('timeline');
              const tlActive = document.body.classList.contains('pdf-export') && document.body.classList.contains('pdf-timeline');
              window.__finishPdfExport('Mobile-App-Launch - Timeline.pdf');
              const restoredAfterTl = !document.body.classList.contains('pdf-export') && S.view === 'split';
              return { state, ganttInfo, ganttActive, ganttTitle, ganttMeta, toolbarDisplay, headerDisplay, pdfCols, ganttHeadOverflow, headSvgW, bodySvgW, restoredAfterGantt, restoredColsCount, tlInfo, tlActive, restoredAfterTl };
            })()
            """
        )
        self.assertEqual(res["state"], {"loaded": True, "view": "split"})
        self.assertEqual(res["ganttInfo"]["fileName"], "Mobile-App-Launch - Gantt.pdf")
        self.assertGreater(res["ganttInfo"]["width"], 1200)
        self.assertGreater(res["ganttInfo"]["height"], 400)
        self.assertTrue(res["ganttActive"])
        self.assertEqual(res["ganttTitle"], "Mobile-App-Launch")
        self.assertIn("Status date:", res["ganttMeta"])
        self.assertIn("Gantt chart", res["ganttMeta"])
        self.assertEqual(res["toolbarDisplay"], "none")
        self.assertEqual(res["headerDisplay"], "flex")
        self.assertIn(res["pdfCols"][-1], ("start", "finish"))
        self.assertNotIn("preds", res["pdfCols"])
        self.assertNotIn("res", res["pdfCols"])
        self.assertEqual(res["ganttHeadOverflow"], "visible")
        self.assertEqual(res["headSvgW"], res["bodySvgW"])
        self.assertGreater(res["restoredColsCount"], len(res["pdfCols"]))
        self.assertTrue(res["restoredAfterGantt"])
        self.assertEqual(res["tlInfo"]["fileName"], "Mobile-App-Launch - Timeline.pdf")
        self.assertTrue(res["tlActive"])
        self.assertTrue(res["restoredAfterTl"])

    def test_13b_untouched_task_dates_preserved_verbatim(self):
        """Untouched tasks keep exact sub-day Start/Finish/Duration/ConstraintDate verbatim on buildXML()."""
        xml = """<?xml version="1.0" encoding="UTF-8"?>
<Project xmlns="http://schemas.microsoft.com/project">
  <Title>SubDay</Title>
  <StartDate>2026-06-01T08:00:00</StartDate>
  <FinishDate>2026-06-12T12:00:00</FinishDate>
  <StatusDate>2026-06-05T14:30:00</StatusDate>
  <CalendarUID>1</CalendarUID>
  <DefaultStartTime>08:00:00</DefaultStartTime>
  <DefaultFinishTime>17:00:00</DefaultFinishTime>
  <MinutesPerDay>480</MinutesPerDay>
  <MinutesPerWeek>2400</MinutesPerWeek>
  <DaysPerMonth>20</DaysPerMonth>
  <Calendars><Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar></Calendar></Calendars>
  <Tasks>
    <Task><UID>0</UID><ID>0</ID><Name>SubDay</Name><OutlineLevel>0</OutlineLevel><Start>2026-06-01T08:00:00</Start><Finish>2026-06-12T12:00:00</Finish><Duration>PT76H0M0S</Duration></Task>
    <Task><UID>1</UID><ID>1</ID><Name>Phase 1</Name><OutlineLevel>1</OutlineLevel><Summary>1</Summary><Start>2026-06-01T08:00:00</Start><Finish>2026-06-12T12:00:00</Finish><Duration>PT76H0M0S</Duration></Task>
    <Task><UID>2</UID><ID>2</ID><Name>Sub-day Task</Name><OutlineLevel>2</OutlineLevel><Start>2026-06-01T10:30:00</Start><Finish>2026-06-03T12:00:00</Finish><Duration>PT17H30M0S</Duration><ConstraintType>4</ConstraintType><ConstraintDate>2026-06-01T10:30:00</ConstraintDate></Task>
  </Tasks>
</Project>"""
        res = self.browser.eval(
            f"""
            (() => {{
              loadXMLText({json.dumps(xml)}, 'SubDay.xml');
              const out = buildXML();
              const doc = new DOMParser().parseFromString(out, 'application/xml');
              const root = doc.documentElement;
              const byUid = u => [...doc.querySelectorAll('Tasks > Task')].find(e => e.querySelector('UID')?.textContent === String(u));
              const t1 = byUid(1), t2 = byUid(2);
              const g = (el, tag) => el.querySelector(tag)?.textContent || '';
              return {{
                statusDate: g(root, 'StatusDate'),
                t1Finish: g(t1, 'Finish'),
                t1Dur: g(t1, 'Duration'),
                t2Start: g(t2, 'Start'),
                t2Finish: g(t2, 'Finish'),
                t2Dur: g(t2, 'Duration'),
                t2CDate: g(t2, 'ConstraintDate'),
              }};
            }})()
            """
        )
        self.assertEqual(res["statusDate"], "2026-06-05T14:30:00")
        self.assertEqual(res["t1Finish"], "2026-06-12T12:00:00")
        self.assertEqual(res["t1Dur"], "PT76H0M0S")
        self.assertEqual(res["t2Start"], "2026-06-01T10:30:00")
        self.assertEqual(res["t2Finish"], "2026-06-03T12:00:00")
        self.assertEqual(res["t2Dur"], "PT17H30M0S")
        self.assertEqual(res["t2CDate"], "2026-06-01T10:30:00")

    def test_14_no_uncaught_exceptions_across_all_tests(self):
        self.assertEqual(self.browser.page_exceptions, [], f"Uncaught JS exceptions: {self.browser.page_exceptions}")
        self.assertEqual(self.browser.console_errors, [], f"Console errors: {self.browser.console_errors}")


if __name__ == "__main__":
    unittest.main(verbosity=2)
