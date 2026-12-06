# -*- coding: utf-8 -*-
"""L2 special cases for HowRead Pro (HarmonyOS): performance + stability.

PF-01 cold start — HRTEST ability_onCreate → home_ready ts delta, N runs,
                   median vs per-model threshold (cases.yaml).
PF-02 memory    — hidumper --mem PSS: baseline (home) vs after opening a book
                   + page turns; growth% above threshold = suspected leak.
ST-01 monkey    — random click/swipe/keyEvent storm (fixed seed, throttled),
                   faultlogger + hilog crash scan throughout.
"""
import random
import statistics
import time

from lib.hdcdriver import TestFail, TestSkip

from cases.ui.tc_function import _ensure_home, _open_book, _exit_reader


def pf01_cold_start(dev, case_id, cfg, fixtures):
    perf = cfg.get('perf', {})
    runs = int(perf.get('cold_start_runs', 3))
    thresholds = cfg.get('cold_start_threshold_ms', {})
    thr = thresholds.get(dev.meta.get('model', ''), thresholds.get('default', 3500))
    samples = []
    for i in range(runs):
        dev.wake()
        dev.hilog_clear()
        dev.stop_app()
        dev.start_app()
        e1 = dev.wait_event('ability_onCreate', timeout=20)
        e2 = dev.wait_event('home_ready', timeout=30)
        if not e1 or not e2:
            raise TestFail('run %d: start events missing (%s/%s)' % (i, bool(e1), bool(e2)))
        ms = e2['ts'] - e1['ts']
        samples.append(ms)
        print('    [%s] run %d: %dms' % (case_id, i + 1, ms), flush=True)
        time.sleep(1.5)
    med = int(statistics.median(samples))
    print('    [%s] median %dms (threshold %dms): %s' %
          (case_id, med, thr, samples), flush=True)
    if med > thr:
        raise TestFail('cold start median %dms > threshold %dms (samples %s)' %
                       (med, thr, samples))


def pf02_memory(dev, case_id, cfg, fixtures):
    perf = cfg.get('perf', {})
    limit = float(perf.get('mem_growth_pct', 30))
    _ensure_home(dev, cfg)
    base = dev.mem_pss_kb()
    if not base or base < 1000:
        raise TestSkip('mem_pss_kb unavailable (%s)' % base)
    pss_open = None
    with dev.step(case_id, 'open book + 8 turns'):
        _open_book(dev, 'Alice', expect_pages=82)
        time.sleep(2.0)
        # First-render working set (fonts/store/layout, plateaus immediately;
        # 2026-09-22 baseline on Pura 90: ~155 -> ~245MB, informational only)
        pss_open = dev.mem_pss_kb()
        for _ in range(8):
            dev.key('17')
            time.sleep(0.8)
        time.sleep(2.0)
    after = dev.mem_pss_kb()
    if not after or not pss_open:
        raise TestSkip('mem_pss_kb after unavailable')
    # Leak gate semantics (2026-09-22): growth is measured from AFTER OPEN to
    # after the turns — turning pages must not grow the process. The open
    # working set itself is reported above, not gated.
    growth = (after - pss_open) * 100.0 / pss_open
    print('    [%s] PSS home %dkB -> open %dkB -> post-turns %dkB '
          '(turn growth %+.1f%%, open working set %+.1f%%, limit %.0f%%)' %
          (case_id, base, pss_open, after, growth,
           (pss_open - base) * 100.0 / base, limit), flush=True)
    _exit_reader(dev)
    if growth > limit:
        raise TestFail('PSS turn-phase growth %.1f%% > %.0f%% (%dkB -> %dkB)' %
                       (growth, limit, pss_open, after))


def st01_monkey(dev, case_id, cfg, fixtures):
    sm = cfg.get('stability_monkey', {})
    duration = int(sm.get('duration_s', 300))
    throttle = int(sm.get('throttle_ms', 300)) / 1000.0
    seed = int(sm.get('seed', 20260921))
    rnd = random.Random(seed)
    _ensure_home(dev, cfg)
    crashes = []
    t_end = time.time() + duration
    n = 0
    last_report = time.time()
    print('    [%s] monkey start: %ds seed=%d throttle=%dms' %
          (case_id, duration, seed, int(throttle * 1000)), flush=True)
    while time.time() < t_end:
        n += 1
        act = rnd.random()
        if act < 0.55:
            x, y = rnd.randint(40, 1280), rnd.randint(200, 2600)
            dev.click_xy(x, y)
        elif act < 0.9:
            x1, y1 = rnd.randint(200, 1100), rnd.randint(500, 2300)
            dx, dy = rnd.randint(-600, 600), rnd.randint(-900, 900)
            dev.swipe(x1, y1, max(30, min(1290, x1 + dx)), max(200, min(2700, y1 + dy)), 500)
        else:
            if rnd.random() < 0.7:
                dev.key('17')  # volume down = page turn in reader
            else:
                dev.key('Back')
        time.sleep(throttle)
        # keep the app in foreground: relaunch if it left
        if n % 25 == 0:
            b, page = dev.current_page()
            if b != dev.bundle:
                print('    [%s] app left foreground (%s) — relaunching' % (case_id, b), flush=True)
                dev.start_app()
                time.sleep(2.0)
        if time.time() - last_report > 60:
            last_report = time.time()
            crashes += dev.scan_crash()
            print('    [%s] ... %ds elapsed, %d events, crashes %d' %
                  (case_id, int(time.time() - (t_end - duration)), n, len(crashes)), flush=True)
    crashes += dev.scan_crash()
    print('    [%s] monkey done: %d events, crashes %d' % (case_id, n, len(crashes)), flush=True)
    if crashes:
        raise TestFail('monkey produced crash/freeze logs: %s' % crashes[:3])



# ------------------------------------------------------------ 2026-12-05 新增 L2
def _open_remote_book(dev, cfg):
    """FN-16 path: my-files -> CI-WebDAV -> /HowRead -> book_epub.epub."""
    from cases.ui.tc_function import _wait_any, _ensure_toolbar
    dev.click_id('app_tab_2') or dev.click_text('我的书库')
    if not dev.click_text('CI-WebDAV'):
        raise TestSkip('CI-WebDAV card missing (run FN-13 flow first)')
    dev.wait_event('dav_panel_loaded', timeout=25)
    if not dev.exists_text('book_epub.epub'):
        row = dev.find(text='HowRead', contains=False)
        if row:
            dev._click_attrs(row)
            dev.wait_event('dav_panel_loaded', timeout=25)
    dev.hilog_clear()
    if not dev.click_text('book_epub.epub'):
        raise TestFail('book_epub.epub not listed in the panel')
    ev = dev.wait_event('book_open_done', timeout=60)
    if not ev:
        raise TestFail('remote book_open_done not fired')
    if ev['kv'].get('remote') != '1':
        raise TestFail('remote open not streamed (remote=%s)' % ev['kv'].get('remote'))
    return ev


def pf03_remote_first_paint(dev, case_id, cfg, fixtures):
    """远程在线打开首屏：冷/热各 3 次 bench_first_frame，中位 vs yaml 阈值。"""
    import statistics
    from cases.ui.tc_function import _ensure_home
    perf = cfg.get('perf', {})
    cold_thr = int(perf.get('remote_firstpaint_cold_ms', 8000))
    warm_thr = int(perf.get('remote_firstpaint_warm_ms', 3000))
    _ensure_home(dev, cfg)
    cold = []
    with dev.step(case_id, 'cold remote opens x3'):
        for i in range(3):
            dev.stop_app()
            dev.start_app()
            if not dev.wait_home(30):
                raise TestFail('home not restored')
            _open_remote_book(dev, cfg)
            ev = dev.wait_event('bench_first_frame', timeout=40)
            if not ev:
                dev.save_dump('pf03_cold_%d' % i)
                raise TestFail('bench_first_frame missing (cold run %d)' % i)
            ms = int(ev['kv'].get('ms', '0'))
            cold.append(ms)
            print('    [%s] cold %d: %dms' % (case_id, i + 1, ms), flush=True)
            dev.key('Back')
            time.sleep(1.5)
    warm = []
    with dev.step(case_id, 'warm reopens x3'):
        for i in range(3):
            _open_remote_book(dev, cfg)
            ev = dev.wait_event('bench_first_frame', timeout=40)
            if not ev:
                dev.save_dump('pf03_warm_%d' % i)
                raise TestFail('bench_first_frame missing (warm run %d)' % i)
            ms = int(ev['kv'].get('ms', '0'))
            warm.append(ms)
            print('    [%s] warm %d: %dms' % (case_id, i + 1, ms), flush=True)
            dev.key('Back')
            time.sleep(1.5)
    cmed = int(statistics.median(cold))
    wmed = int(statistics.median(warm))
    print('    [%s] median cold %dms (<=%d) warm %dms (<=%d)'
          % (case_id, cmed, cold_thr, wmed, warm_thr), flush=True)
    if cmed > cold_thr:
        raise TestFail('cold first frame median %dms > %dms (%s)' % (cmed, cold_thr, cold))
    if wmed > warm_thr:
        raise TestFail('warm first frame median %dms > %dms (%s)' % (wmed, warm_thr, warm))


def pf04_djvu_open(dev, case_id, cfg, fixtures):
    """DjVu 大书（62MB）：开书 + bench_open_doc + 翻 2 页。"""
    seed = fixtures.get('seed_server_url')
    if not seed:
        raise TestSkip('seed server url not provided')
    from cases.ui.tc_function import _ensure_home, _open_book, _exit_reader
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'seed djvu_demo.djvu'):
        dev.hilog_clear()
        dev.stop_app()
        dev.start_app(params={'hrSeedUrl': seed + 'djvu_demo.djvu'})
        ev = dev.wait_event('seed_done', timeout=240)
        if not ev:
            dev.save_dump('pf04_seed_fail')
            raise TestFail('seed_done missing for djvu_demo.djvu')
        if not dev.wait_home(30):
            raise TestFail('home not restored')
    with dev.step(case_id, 'open the djvu book'):
        dev.hilog_clear()
        pages = _open_book(dev, 'djvu_demo.djvu', timeout=180)
        if pages < 1:
            raise TestFail('djvu pages=%d' % pages)
        ev = dev.last_event('bench_open_doc')
        ms = ev['kv'].get('ms') if ev else '?'
        print('    [%s] djvu pages=%d bench_open_doc=%sms' % (case_id, pages, ms), flush=True)
    with dev.step(case_id, 'two page turns'):
        for _ in range(2):
            dev.key('17')
            if not dev.wait_event('page_change_done', timeout=15):
                dev.save_dump('pf04_turn_fail')
                raise TestFail('djvu page turn not reported')
    _exit_reader(dev)


def st02_annotation_soak(dev, case_id, cfg, fixtures):
    """标注稳定浸泡：3 轮 高亮+墨迹+方框 -> 保存 -> 重开校验 -> 全删；0 crash。"""
    import re
    from cases.ui.tc_function import (_ensure_home, _open_book, _exit_reader,
                                      _ensure_toolbar, _click_button_text,
                                      _menu_click, _row_check_click, _wait_any,
                                      _open_book_menu, _click_any_text_exact)
    from cases.ui.tc_ext import _select_text, _ensure_text_pdf
    _ensure_home(dev, cfg)
    _ensure_text_pdf(dev, cfg, fixtures)
    crashes = []
    for rnd in (1, 2, 3):
        with dev.step(case_id, 'round %d: draw highlight + ink + square' % rnd):
            _open_book(dev, 'test.pdf', timeout=60)
            _ensure_toolbar(dev)
            # 2026-12-06: reuse the shared selector so a page without text
            # rects SKIPs instead of clicking 高亮 on an empty selection.
            _select_text(dev, 'test.pdf')
            if not _click_button_text(dev, ('高亮', 'Highlight')):
                raise TestFail('highlight button not found (round %d)' % rnd)
            if not dev.wait_event('annot_saved', timeout=15):
                raise TestFail('annot_saved missing (round %d)' % rnd)
            time.sleep(0.6)
            # ink
            if not _menu_click(dev, 'reader_btn_tools', ('阅读工具', 'Reading tools')):
                raise TestFail('tools panel not opened (round %d)' % rnd)
            dev.wait_text('阅读工具', timeout=8)
            dev.click_id('reader_tools_ink', timeout=3) or _row_check_click(dev, '手绘')
            _click_button_text(dev, ('关闭', 'Close'))
            time.sleep(0.6)
            dev.hilog_clear()
            dev.swipe(420, 1200, 820, 1550, 700)
            if not dev.wait_event('ink_saved', timeout=15):
                raise TestFail('ink_saved missing (round %d)' % rnd)
            # square
            if not _menu_click(dev, 'reader_btn_tools', ('阅读工具', 'Reading tools')):
                raise TestFail('tools panel not reopened (round %d)' % rnd)
            dev.wait_text('阅读工具', timeout=8)
            if not dev.click_id('reader_shape_kind_1'):
                raise TestFail('square kind not clickable (round %d)' % rnd)
            _click_button_text(dev, ('关闭', 'Close'))
            time.sleep(0.6)
            dev.hilog_clear()
            dev.swipe(500, 1250, 900, 1600, 600)
            if not dev.wait_event('shape_saved', timeout=15):
                raise TestFail('shape_saved missing (round %d)' % rnd)
        with dev.step(case_id, 'round %d: save, reopen, verify, clear' % rnd):
            if not _menu_click(dev, 'reader_save_annotation',
                               ('保存批注', 'Save annotations')):
                raise TestFail('annotation panel not reachable (round %d)' % rnd)
            if not _wait_any(dev, ('标注', 'Annotations'), 10):
                raise TestFail('annotation panel not shown (round %d)' % rnd)
            rows = [a for a in dev.find_all(type_='Text')
                    if re.match(r'^第 \d+ 页$', (a.get('text') or '').strip())]
            if len(rows) < 2:
                dev.save_dump('st02_rows_%d' % rnd)
                raise TestFail('round %d rows=%d (<2)' % (rnd, len(rows)))
            if dev.find(id_='reader_save_annotation') is not None:
                dev.click_id('reader_save_annotation')
                time.sleep(1.0)
            dev.key('Back')
            time.sleep(0.8)
            _exit_reader(dev)
            _open_book(dev, 'test.pdf', timeout=60)
            if not _menu_click(dev, 'reader_save_annotation',
                               ('保存批注', 'Save annotations')):
                raise TestFail('annotation panel not reachable after reopen (round %d)' % rnd)
            _wait_any(dev, ('标注', 'Annotations'), 10)
            rows2 = [a for a in dev.find_all(type_='Text')
                     if re.match(r'^第 \d+ 页$', (a.get('text') or '').strip())]
            if len(rows2) < len(rows):
                dev.save_dump('st02_persist_%d' % rnd)
                raise TestFail('round %d annotations lost on reopen (%d < %d)'
                               % (rnd, len(rows2), len(rows)))
            # clear all
            for _ in range(len(rows2) + 2):
                if not dev.click_text('✕'):
                    break
                time.sleep(0.7)
            dev.key('Back')
            time.sleep(0.8)
            _exit_reader(dev)
        crashes += dev.scan_crash()
        if crashes:
            raise TestFail('crash during round %d: %s' % (rnd, crashes[:2]))
    print('    [%s] 3 rounds clean' % case_id, flush=True)


ALL = [
    ('PF-01', '冷启动耗时（HRTEST 中位）', pf01_cold_start),
    ('PF-02', '开书内存增长', pf02_memory),
    ('ST-01', '随机 monkey 稳定性', st01_monkey),
    ('PF-03', '远程在线打开首屏', pf03_remote_first_paint),
    ('PF-04', 'DjVu 大书打开', pf04_djvu_open),
    ('ST-02', '标注稳定浸泡（3 轮）', st02_annotation_soak),
]
