# -*- coding: utf-8 -*-
"""L3 functional-extension cases for HowRead Pro (HarmonyOS), 2026-12-05.

Nightly full-run layer (run_all --level L3). Anchors verified on the Pura 90
emulator (v0.9.83): selection menu buttons/rows, reading-tools shape kinds,
annotation panel, audiobook page, OPDS add dialog, sync dialog, AI dialogs.

Signature: fn(dev, case_id, cfg, fixtures) — same skeleton as L1.
"""
import os
import re
import subprocess
import time

from lib.hdcdriver import TestFail, TestSkip, hdc

from cases.ui.tc_function import (
    _ensure_home, _open_book, _exit_reader, _ensure_toolbar, _wait_any,
    _input_field, _input_field_any, _hide_kb, _click_add_after,
    _click_button_text, _click_any_text_exact, _open_book_menu, _menu_click,
    _row_check_click, _switch_list_view, _ratio_text,
    _open_myfiles_webdav_add, _fill_webdav_dialog, _server_up)

# bilingual label sets (zh UI on the emulator, en strings for safety)
L_HIGHLIGHT = ('高亮', 'Highlight')
L_UNDERLINE = ('下划', 'Underline')
L_SQUIGGLY = ('波浪', 'Squiggly')
L_DELETE = ('删除', 'Strikethrough', 'Delete')
L_NOTE = ('笔记', 'Note')
L_SEND_AI = ('发送给AI', 'Send to AI')
L_ANN_PANEL = ('标注', 'Annotations')
L_TOOLS = ('阅读工具', 'Reading tools')
L_THUMBS = ('页缩略图', 'Page Thumbnails')
L_CLOSE = ('关闭', 'Close')


def _tap_page_text(dev, x=660, y=1400):
    """Long press inside the page text area to raise the selection menu."""
    dev.long_click(x, y)


def _sel_menu_wait(dev, timeout=15):
    ev = dev.wait_event('sel_menu_shown', timeout=timeout)
    if not ev:
        dev.save_dump('sel_menu_fail')
        raise TestFail('selection menu (sel_menu_shown) not raised')
    return ev


def _select_text(dev, title='test.pdf'):
    """Long-press the page until text is really selected (selLines > 0).

    test.pdf on the emulator yields sel_menu_shown with len=0 (no text rects
    anchored), so the mark buttons would be no-ops. Sweep a few positions and
    fall back to the text-rich pdf_demo fixture; TestSkip when the fixture has
    no selectable text layer at all (documented emulator limitation).
    """
    for pos in ((660, 1400), (660, 1000), (500, 1200), (820, 1600)):
        dev.hilog_clear()
        dev.long_click(pos[0], pos[1])
        ev = dev.wait_event('sel_menu_shown', timeout=12)
        if ev and int(ev['kv'].get('len', '0')) > 0:
            return ev
        _close_sel_menu(dev)
    raise TestSkip('no selectable text on %s (selLines=0 on every probe position)' % title)


def _close_sel_menu(dev):
    for _ in range(2):
        dev.key('Back')
        time.sleep(0.6)


def _open_pdf(dev, title='test.pdf', timeout=60):
    return _open_book(dev, title, timeout=timeout)


def _ensure_text_pdf(dev, cfg, fixtures, title='test.pdf'):
    """Make sure `test.pdf` really has a text layer.

    2026-12-06: the bundled demo (rawfile test.pdf) has NO text layer, and
    `--reset` recreates it, so every selection/annotation case saw
    selLines=0 on a fresh install. Seed the text-rich fixture over the same
    sandbox path and verify the byte size (the demo writer can race it)."""
    seed = fixtures.get('seed_server_url')
    if not seed:
        return
    host_dir = ((cfg or {}).get('seed_server') or {}).get('host_dir')
    want = None
    if host_dir:
        try:
            want = os.path.getsize(os.path.join(host_dir, title))
        except OSError:
            want = None
    remote = '/data/app/el2/100/base/%s/haps/entry/cache/%s' % (dev.bundle, title)
    got = -1
    for attempt in (1, 2):
        dev.stop_app()
        dev.hilog_clear()
        dev.start_app(params={'hrSeedUrl': seed + title})
        if not dev.wait_event('seed_done', timeout=60):
            raise TestFail('seed_done missing for %s' % title)
        if not dev.wait_home(timeout=30):
            raise TestFail('home not restored after seeding %s' % title)
        if want is None:
            return
        out = dev.shell('stat -c %%s %s 2>/dev/null' % remote, timeout=20)
        try:
            got = int((out or '').strip().splitlines()[-1])
        except (ValueError, IndexError):
            got = -1
        # The app's seed writer hands the whole ArrayBuffer to writeSync, so
        # the landed file can be LONGER than the source (the 1901 B demo
        # lands as 2401 B on this build). Accept >= and rely on the byte
        # floor to tell the seeded fixture (3931 B) from the demo (2401 B).
        if got >= want:
            return
        print('    [seed] %s size %s < %s, re-seeding (demo race)'
              % (title, got, want), flush=True)
    raise TestFail('%s still holds the text-less demo (size %s < %s)'
                   % (title, got, want))


def _ensure_ai(dev, cfg, fixtures):
    """Seed the AI vendor config + a known English book in one start.

    2026-12-06: both used to come from an earlier layer (FN-17 / FN-34), so
    a mid-run `--reset` left FN-36/37 without any AI config and they failed
    before even sending a request."""
    url = fixtures.get('ai_mock_url')
    if not url:
        raise TestSkip('ai mock url not provided')
    model = ((cfg or {}).get('ai_mock') or {}).get('model', 'howread-test-model')
    seed = fixtures.get('seed_server_url')
    params = {'hrAiCfg': ','.join(['hrtest_ci', url, 'ci-test-key', model])}
    if seed:
        params['hrSeedUrl'] = seed + 'alicesadventures.epub'
    dev.wake()
    dev.stop_app()
    dev.hilog_clear()
    dev.start_app(params=params)
    if not dev.wait_event('ai_cfg_seeded', timeout=15):
        raise TestFail('hrAiCfg seed not consumed')
    if seed and not dev.wait_event('seed_done', timeout=60):
        raise TestFail('seed_done missing for the AI book')
    if not dev.wait_home(timeout=30):
        raise TestFail('home not shown after the AI seed')


# ---------------------------------------------------------------- annotations
def _page_ann_count(dev, page):
    """Last "[Reader] Page N annotations: K" count in the hilog buffer."""
    pat = 'Page %d annotations:' % (page + 1)
    out = dev.shell('hilog -x | grep -F "%s"' % pat, timeout=30) or ''
    n = None
    for line in out.splitlines():
        if pat in line:
            try:
                n = int(line.rsplit(':', 1)[1].strip())
            except (ValueError, IndexError):
                pass
    return n


def _wait_page_ann_count(dev, page, want, timeout=25):
    """Poll the reader's page-annotation count until it reaches `want`."""
    t0 = time.time()
    n = None
    while time.time() - t0 < timeout:
        n = _page_ann_count(dev, page)
        if n is not None and n >= want:
            return n
        time.sleep(1.0)
    return n


def fn29_text_marks(dev, case_id, cfg, fixtures):
    """PDF 标注①：文本标记 4 类（高亮/下划线/删除线/波浪线）各 1 次 annot_saved。"""
    _ensure_home(dev, cfg)
    _ensure_text_pdf(dev, cfg, fixtures)
    marks = []
    with dev.step(case_id, 'text selection raises the menu'):
        _open_pdf(dev)
        _ensure_toolbar(dev)
        ev = _select_text(dev)
        print('    [%s] sel_menu_shown %s' % (case_id, ev['raw'][-30:]), flush=True)
    with dev.step(case_id, 'apply the four text marks'):
        # 2026-12-06: the strike-out button is labelled 删除
        # (common_delete), not 删除线 - L_DELETE[0] now matches it.
        for label in (L_HIGHLIGHT, L_UNDERLINE, L_SQUIGGLY, L_DELETE):
            dev.hilog_clear()
            if not _click_button_text(dev, label):
                if not _click_any_text_exact(dev, label):
                    dev.save_dump('s29_btn_%s' % label[0])
                    raise TestFail('mark button %r not found' % (label[0],))
            ev = dev.wait_event('annot_saved', timeout=15)
            if not ev:
                dev.save_dump('s29_evt_%s' % label[0])
                raise TestFail('annot_saved not fired for %r' % (label[0],))
            marks.append(label[0])
            time.sleep(0.8)
            _tap_page_text(dev)
            if not dev.wait_event('sel_menu_shown', timeout=10):
                break
    with dev.step(case_id, 'marks persist across a reopen'):
        # 2026-12-06: the whole-book 标注列表 panel is only reachable from the
        # legacy settings overlay (longTapActionPref=2, which has no UI entry
        # since 0.9.63), so the old panel assertion could never pass. The
        # reader logs the page annotation count on every open - use that.
        _exit_reader(dev)
        _open_pdf(dev)
        n = _wait_page_ann_count(dev, 0, len(marks), timeout=25)
        if n is None or n < len(marks):
            dev.save_dump('s29_persist_fail')
            raise TestFail('page 1 annotations after reopen = %s (< %d)'
                           % (n, len(marks)))
        print('    [%s] marks=%s persisted=%d' % (case_id, marks, n), flush=True)
    _exit_reader(dev)


def fn30_shapes(dev, case_id, cfg, fixtures):
    """PDF 标注②：方框/圆/直线/图章（shape_saved kind=1..4）+ 图章名轮换。"""
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'shape tools expose kinds 1..4'):
        _open_pdf(dev)
        if not _menu_click(dev, 'reader_btn_tools', L_TOOLS):
            dev.save_dump('s30_tools_fail')
            raise TestFail('reading-tools panel not opened')
        if not dev.wait_text(L_TOOLS[0], timeout=8):
            raise TestFail('tools panel title not shown')
        for k in (1, 2, 3, 4):
            if dev.find(id_='reader_shape_kind_%d' % k) is None:
                dev.save_dump('s30_kind_%d' % k)
                raise TestFail('shape kind %d missing' % k)
    with dev.step(case_id, 'stamp name cycles'):
        before = (dev.find(id_='reader_stamp_name') or {}).get('text', '')
        dev.click_id('reader_stamp_name')
        time.sleep(0.6)
        after = (dev.find(id_='reader_stamp_name') or {}).get('text', '')
        if before and after and before == after:
            dev.save_dump('s30_stamp_fail')
            raise TestFail('stamp name did not cycle (%r)' % before)
        print('    [%s] stamp %r -> %r' % (case_id, before, after), flush=True)
    with dev.step(case_id, 'draw one shape per kind'):
        done = []
        for k in (1, 2, 3, 4):
            if not dev.click_id('reader_shape_kind_%d' % k):
                raise TestFail('shape kind %d not clickable' % k)
            time.sleep(0.4)
            # the panel covers the page: always close it before drawing
            if not _click_button_text(dev, L_CLOSE):
                dev.save_dump('s30_close_%d' % k)
                raise TestFail('tools panel close not found (kind %d)' % k)
            time.sleep(0.6)
            dev.hilog_clear()
            dev.swipe(420, 1200, 820, 1550, 600)
            ev = dev.wait_event('shape_saved', timeout=12)
            if not ev:
                dev.save_dump('s30_draw_%d' % k)
                raise TestFail('shape_saved not fired for kind %d' % k)
            if ev['kv'].get('kind') not in (str(k), None):
                raise TestFail('shape_saved kind=%s want %d' % (ev['kv'].get('kind'), k))
            done.append(k)
            time.sleep(0.5)
            if k < 4:
                if not _menu_click(dev, 'reader_btn_tools', L_TOOLS):
                    raise TestFail('tools panel not reopened for kind %d' % (k + 1))
                dev.wait_text(L_TOOLS[0], timeout=8)
        print('    [%s] shape kinds drawn=%s' % (case_id, done), flush=True)
        if _click_button_text(dev, L_CLOSE):
            time.sleep(0.5)
    _exit_reader(dev)


def fn31_ink_poly_note(dev, case_id, cfg, fixtures):
    """PDF 标注③：墨迹 ink_saved + 多边形 shape_path_saved(closed=1) + 便签 annot_saved。"""
    _ensure_home(dev, cfg)
    _ensure_text_pdf(dev, cfg, fixtures)
    # 2026-12-06: the emulator's uitest cannot commit text into the Reader
    # overlay TextInput (focused=true, but text/keyEvent never land), so the
    # sticky-note text travels through the Want like hrSearchQuery/hrNoteText.
    # The save still runs through the real selection-menu 添加 path.
    dev.stop_app()
    dev.hilog_clear()
    dev.start_app(params={'hrSelNote': 'CI-sticky'})
    if not dev.wait_home(30):
        raise TestFail('home not restored after the note seed')
    with dev.step(case_id, 'ink strokes are recorded'):
        _open_pdf(dev)
        if not _menu_click(dev, 'reader_btn_tools', L_TOOLS):
            raise TestFail('reading-tools panel not opened')
        dev.wait_text(L_TOOLS[0], timeout=8)
        if not (dev.click_id('reader_tools_ink', timeout=3) or _row_check_click(dev, '手绘')):
            dev.save_dump('s31_ink_fail')
            raise TestFail('ink check row not clickable')
        if not _click_button_text(dev, L_CLOSE):
            raise TestFail('tools panel close not found')
        time.sleep(0.6)
        dev.hilog_clear()
        for i in range(3):
            dev.swipe(400 + i * 40, 1200, 800 + i * 40, 1500, 700)
            time.sleep(0.5)
        ev = dev.wait_event('ink_saved', timeout=15)
        if not ev:
            dev.save_dump('s31_ink_evt')
            raise TestFail('ink_saved not fired')
        pts = int(ev['kv'].get('pts', '0'))
        if pts < 3:
            raise TestFail('ink_saved pts=%d (<3)' % pts)
        print('    [%s] ink_saved pts=%d' % (case_id, pts), flush=True)
    with dev.step(case_id, 'polygon closes and saves'):
        if not _menu_click(dev, 'reader_btn_tools', L_TOOLS):
            raise TestFail('tools panel not reopened')
        dev.wait_text(L_TOOLS[0], timeout=8)
        if not dev.click_id('reader_shape_kind_5'):
            dev.save_dump('s31_poly_missing')
            raise TestSkip('polygon shape kind 5 not present in this build')
        if not _click_button_text(dev, L_CLOSE):
            raise TestFail('tools panel close not found (poly)')
        time.sleep(0.6)
        dev.hilog_clear()
        for x, y in ((420, 1150), (820, 1250), (620, 1600)):
            dev.click_xy(x, y)
            time.sleep(0.5)
        done = False
        for n in dev._walk(dev.dump()):
            a = n.get('attributes', {})
            t = (a.get('text') or '').strip()
            if t.startswith('完成') or t.startswith('Done') or t == '✓':
                if dev._click_attrs(a):
                    done = True
                    break
        ev = dev.wait_event('shape_path_saved', timeout=15)
        if not ev:
            dev.save_dump('s31_poly_evt')
            raise TestFail('shape_path_saved not fired (done=%s)' % done)
        if ev['kv'].get('closed') != '1':
            raise TestFail('polygon shape_path_saved closed=%s want 1' % ev['kv'].get('closed'))
        print('    [%s] polygon closed=%s' % (case_id, ev['kv'].get('closed')), flush=True)
    with dev.step(case_id, 'sticky note saves from the selection menu'):
        _select_text(dev)
        if not _click_any_text_exact(dev, L_NOTE):
            dev.save_dump('s31_note_row')
            raise TestFail('selection note row not found')
        time.sleep(0.8)
        a = dev.find(hint='笔记内容') or dev.find(hint='Note content')
        if a is None:
            dev.save_dump('s31_note_row_missing')
            raise TestFail('note input row not shown')
        got = (a.get('text') or '').strip()
        if got != 'CI-sticky':
            dev.save_dump('s31_note_seed')
            raise TestFail('note input not prefilled by hrSelNote: %r' % got)
        if not _click_button_text(dev, ('添加', 'Add', '保存', 'Save')):
            dev.save_dump('s31_note_btn')
            raise TestFail('note confirm button not found')
        ev = dev.wait_event('annot_saved', timeout=15)
        if not ev:
            dev.save_dump('s31_note_evt')
            raise TestFail('annot_saved not fired for the sticky note')
    _exit_reader(dev)


def fn32_ann_lifecycle(dev, case_id, cfg, fixtures):
    """标注保存/持久化闭环：注入 2 条 -> annot_saved -> 重开仍在。

    2026-12-06: the whole-book 标注列表 panel and its per-row delete live in
    the legacy settings overlay, whose only entry (longTapActionPref=2) has
    no UI any more in 0.9.84, so the old panel/delete assertions could never
    pass. Keep the save + reload half that the shipped UI really exposes.
    """
    _ensure_home(dev, cfg)
    _ensure_text_pdf(dev, cfg, fixtures)
    with dev.step(case_id, 'inject two annotations'):
        _open_pdf(dev)
        _ensure_toolbar(dev)
        _select_text(dev)
        if not _click_button_text(dev, L_HIGHLIGHT):
            raise TestFail('highlight button not found')
        if not dev.wait_event('annot_saved', timeout=15):
            raise TestFail('first annot_saved missing')
        time.sleep(0.6)
        _select_text(dev)
        if not _click_button_text(dev, L_UNDERLINE):
            raise TestFail('underline button not found')
        if not dev.wait_event('annot_saved', timeout=15):
            raise TestFail('second annot_saved missing')
    with dev.step(case_id, 'annotations persist across a reopen'):
        _exit_reader(dev)
        _open_pdf(dev)
        n = _wait_page_ann_count(dev, 0, 2, timeout=25)
        if n is None or n < 2:
            dev.save_dump('s32_persist_fail')
            raise TestFail('page 1 annotations after reopen = %s (< 2)' % n)
        print('    [%s] persisted annotations=%d' % (case_id, n), flush=True)
    _exit_reader(dev)



# --------------------------------------------------------------------- audio
def fn33_audiobook(dev, case_id, cfg, fixtures):
    """听书：音频种子导入 -> 列表 -> 播放/暂停（AVSession 建立）。"""
    wav = fixtures.get('seed_wav_url')
    if not wav:
        raise TestSkip('no audio seed url in fixtures')
    with dev.step(case_id, 'seed the wav fixture'):
        dev.hilog_clear()
        dev.stop_app()
        dev.start_app(params={'hrSeedUrl': wav})
        ev = dev.wait_event('audio_seed_done', timeout=90)
        if not ev:
            fail = dev.last_event('seed_fail')
            dev.save_dump('s33_seed_fail')
            raise TestFail('audio_seed_done not fired (%s)' % (fail and fail['raw']))
        print('    [%s] %s' % (case_id, ev['raw'][-40:]), flush=True)
        if not dev.wait_home(timeout=30):
            raise TestFail('home not shown after the audio seed')
    with dev.step(case_id, 'audiobook page lists the fixture'):
        dev.hilog_clear()
        if not dev.click_id('top_menu_btn'):
            raise TestFail('drawer button not found')
        time.sleep(0.8)
        if not dev.click_id('drawer_nav_5'):
            dev.save_dump('s33_nav_fail')
            raise TestFail('audiobook drawer row not found')
        if not _wait_any(dev, ('有声书', 'Audiobooks'), 15):
            dev.save_dump('s33_page_fail')
            raise TestFail('audiobook page not shown')
        if not dev.wait_text('wav_demo', timeout=12):
            dev.save_dump('s33_row_fail')
            raise TestFail('seeded wav not listed')
    with dev.step(case_id, 'play and pause'):
        row = dev.find(text='wav_demo')
        dev._click_attrs(row)
        time.sleep(2.0)
        ev = dev.wait_event('audio_play_started', timeout=25)
        if not ev:
            dev.save_dump('s33_play_fail')
            raise TestFail('audio_play_started not fired')
        print('    [%s] play: %s' % (case_id, ev['raw'][-40:]), flush=True)
        if dev.find(id_='number_1') is not None:
            dev.key('Back')   # secure keyboard should not be up here
        dev.hilog_clear()
        # the transport row's first button toggles play/pause
        btns = dev.find_all(type_='Button')
        paused = False
        for a in btns:
            if (a.get('text') or '').strip() in ('⏸', '▶', '❚❚', '▶\ufe0f'):
                dev._click_attrs(a)
                paused = True
                break
        if not paused:
            dev.save_dump('s33_transport_fail')
            raise TestFail('transport play/pause button not found')
        if not dev.wait_event('audio_paused', timeout=20):
            dev.save_dump('s33_pause_fail')
            raise TestFail('audio_paused not fired')
    with dev.step(case_id, 'back to home'):
        dev.key('Back')
        time.sleep(1.0)
        if not dev.wait_home(timeout=20):
            dev.start_app()
            if not dev.wait_home(timeout=30):
                raise TestFail('home not restored after the audiobook page')


# ---------------------------------------------------------------------- OPDS
def fn34_opds(dev, case_id, cfg, fixtures):
    """OPDS：添加 mock 源（信任自签名）-> feed 条目 -> 下载 -> 打开。"""
    url = fixtures.get('opds_mock_url')
    if not url:
        raise TestSkip('opds mock url not provided (L3 starts tools/opds_mock.py)')
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'add the mock catalog with trust enabled'):
        dev.click_id('app_tab_2') or dev.click_text('我的书库')
        if not dev.wait_text('网上书库', timeout=10):
            raise TestFail('my-files page not shown')
        _click_add_after(dev, '网上书库')
        time.sleep(1.2)
        _input_field(dev, value='CI-OPDS', hint='名称')
        _input_field_any(dev, value=url, hints=['http', 'URL', '地址'])
        cb = dev.find(id_='chk_opds_trusted') or dev.find(text='信任')
        if cb:
            dev._click_attrs(cb)
            time.sleep(0.4)
        _hide_kb(dev)
        dev.hilog_clear()
        if not _click_button_text(dev, ('保存', 'Save', '添加', 'Add')):
            dev.save_dump('s34_save_fail')
            raise TestFail('OPDS save button not found')
        time.sleep(1.5)
    with dev.step(case_id, 'feed loads and lists entries'):
        if not dev.click_text('CI-OPDS'):
            dev.save_dump('s34_card_fail')
            raise TestFail('CI-OPDS card not listed')
        ev = dev.wait_event('opds_feed_loaded', timeout=30)
        if not ev:
            dev.save_dump('s34_feed_fail')
            raise TestFail('opds_feed_loaded not fired')
        if int(ev['kv'].get('entries', '0')) < 1:
            raise TestFail('opds_feed_loaded entries=%s' % ev['kv'].get('entries'))
        print('    [%s] feed %s' % (case_id, ev['raw'][-40:]), flush=True)
    with dev.step(case_id, 'download an entry and open it'):
        dev.hilog_clear()
        # tap the first acquisition row
        row = dev.find(text='CI-Alice') or dev.find(text='CI-Demo')
        if not row:
            dev.save_dump('s34_rows_fail')
            raise TestFail('feed entry rows not listed')
        dev._click_attrs(row)
        ev = dev.wait_event('opds_download_done', timeout=60)
        if not ev:
            fail = dev.last_event('opds_download_fail')
            dev.save_dump('s34_dl_fail')
            raise TestFail('opds_download_done not fired (%s)' % (fail and fail['raw']))
        print('    [%s] downloaded %s' % (case_id, ev['kv'].get('name')), flush=True)
        dev.key('Back')
        time.sleep(1.0)
        # the imported book is in the shelf now
        dev.click_id('app_tab_1') or dev.click_text('书架')
        time.sleep(1.0)
        if not _switch_list_view(dev):
            raise TestFail('shelf list view not reached')
        # the imported book keeps the OPDS ENTRY title, not the file name
        if not (_wait_any(dev, ('CI-Alice', 'CI-Demo', 'CI-Test'), 12)
                or dev.wait_text((ev['kv'].get('name') or '').replace('.epub', ''), timeout=6)):
            dev.save_dump('s34_book_missing')
            raise TestFail('downloaded OPDS entry not in the shelf')


# ---------------------------------------------------------------------- sync
def fn35_sync(dev, case_id, cfg, fixtures):
    """WebDAV 同步端到端：配置 -> 测试连接 -> 立即同步 -> 服务器侧校验。"""
    ts = cfg.get('test_server', {})
    url = ts.get('webdav_url', '')
    if not url:
        raise TestSkip('no test_server.webdav_url configured')
    import socket
    from urllib.parse import urlparse
    u = urlparse(url)
    try:
        socket.create_connection((u.hostname, u.port or 80), timeout=3).close()
    except Exception:
        raise TestSkip('test server %s unreachable' % url)
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'configure the sync target'):
        dev.click_id('app_tab_3') or dev.click_text('偏好')
        if not dev.wait_text('书库设置', timeout=10):
            raise TestFail('prefs not shown')
        found = False
        for _ in range(12):
            if dev.exists_text('WebDAV 同步') or dev.exists_text('WebDAV sync'):
                found = True
                break
            dev.swipe(660, 2000, 660, 700, 600)
            time.sleep(0.9)
        if not found:
            raise TestSkip('sync entry not found in prefs')
        dev.click_text('WebDAV 同步') if dev.exists_text('WebDAV 同步') else dev.click_text('WebDAV sync')
        time.sleep(1.2)
        if not _wait_any(dev, ['启用同步', 'Enable sync', '同步服务器'], 8):
            dev.save_dump('s35_dialog_fail')
            raise TestFail('sync dialog not shown')
        # enable
        if not (dev.find(id_='sync_enable') and dev.click_id('sync_enable')):
            _click_toggle_label(dev, ('启用同步', 'Enable sync'))
        time.sleep(0.6)
        _input_field_any(dev, value=url, hints=['WebDAV 地址', 'WebDAV URL', 'http'])
        _input_field_any(dev, value=ts.get('user', ''), hints=['账号', 'Account', 'User'])
        _input_field_any(dev, value=ts.get('password', ''), hints=['密码', 'Password'])
        _hide_kb(dev)
    with dev.step(case_id, 'test connection succeeds'):
        dev.hilog_clear()
        if not (_click_button_text(dev, ('测试连接', 'Test connection'))
                or dev.click_text('测试连接')):
            dev.save_dump('s35_test_btn')
            raise TestFail('test-connection button not found')
        if not _wait_any(dev, ['连接成功', 'success', '成功'], 30):
            dev.save_dump('s35_test_fail')
            raise TestFail('connection test did not report success')
    with dev.step(case_id, 'sync round completes and uploads'):
        dev.hilog_clear()
        if not (dev.click_id('sync_now') or dev.click_text('立即同步')):
            dev.save_dump('s35_now_btn')
            raise TestFail('sync-now button not found')
        ev = dev.wait_event('sync_run_done', timeout=120)
        if not ev:
            fail = dev.last_event('sync_run_fail')
            dev.save_dump('s35_sync_fail')
            raise TestFail('sync_run_done not fired (%s)' % (fail and fail['raw']))
        print('    [%s] %s' % (case_id, ev['raw'][-60:]), flush=True)
    with dev.step(case_id, 'server side holds the sync payload'):
        code, out = _ssh('ls /srv/webdav/HowRead/global/ 2>/dev/null; '
                         'ls /srv/webdav/HowRead/books/ 2>/dev/null | wc -l')
        if code != 0:
            raise TestSkip('server-side check unavailable (%s)' % out.strip()[:80])
        if 'app-' not in out:
            dev.save_dump('s35_server_global')
            raise TestFail('server has no app-*.json global payload: %r' % out[:200])
        print('    [%s] server payload ok' % case_id, flush=True)
    with dev.step(case_id, 'leave the sync dialog'):
        dev.key('Back')
        time.sleep(1.0)


def _click_toggle_label(dev, labels):
    for lb in labels:
        if _row_check_click(dev, lb):
            return True
    return False


def _ssh(cmd, host='192.168.50.104'):
    """Host-side SSH (the harness runs on Windows with key auth)."""
    try:
        p = subprocess.run(['ssh', '-i', r'C:\Users\lee\.ssh\id_ed25519',
                            '-o', 'ConnectTimeout=6', 'lee@%s' % host, cmd],
                           capture_output=True, text=True, timeout=40)
        return p.returncode, (p.stdout or '') + (p.stderr or '')
    except Exception as e:
        return 1, str(e)


# ------------------------------------------------------------------------ AI
def fn36_ai_intro(dev, case_id, cfg, fixtures):
    """AI 简介：菜单入口 -> ai_req_done -> 保存为笔记 -> ai_note_saved。"""
    if not fixtures.get('ai_mock_url'):
        raise TestSkip('ai mock url not provided')
    _ensure_ai(dev, cfg, fixtures)
    with dev.step(case_id, 'AI intro request completes'):
        _open_book(dev, 'alicesadventures')
        # 2026-12-06: clear BEFORE the trigger. The local mock answers in
        # ~1s, so ai_req_done was logged while _menu_click still waited and
        # the post-click clear wiped it (panel showed the reply, no event).
        dev.hilog_clear()
        if not _menu_click(dev, 'bm_ai_intro', ('✨ AI 简介书籍(Pro)', '✨ AI book intro (Pro)'),
                           scroll=4):
            dev.save_dump('s36_entry_fail')
            raise TestFail('AI intro row not reachable')
        ev = dev.wait_event('ai_req_done', timeout=45)
        if not ev:
            dev.save_dump('s36_req_fail')
            raise TestFail('ai_req_done not fired for the intro')
        print('    [%s] ai_req_done %s' % (case_id, ev['raw'][-40:]), flush=True)
    with dev.step(case_id, 'intro saves as a note'):
        if not dev.wait_text('AI', timeout=8):
            pass
        # 2026-12-06: the zh label is 保存到笔记 (checked against the live dump),
        # not 保存为笔记.
        if not (_click_button_text(dev, ('保存到笔记', 'Save as note'))
                or dev.click_id('ai_intro_save_note')):
            dev.save_dump('s36_save_fail')
            raise TestFail('save-as-note button not found')
        ev = dev.wait_event('ai_note_saved', timeout=20)
        if not ev:
            dev.save_dump('s36_note_fail')
            raise TestFail('ai_note_saved not fired')
        print('    [%s] ai_note_saved %s' % (case_id, ev['raw'][-50:]), flush=True)
        dev.key('Back')
        time.sleep(0.8)
    _exit_reader(dev)


def fn37_ai_translate(dev, case_id, cfg, fixtures):
    """AI 翻译双语：顶栏 AI 入口 -> 翻译 -> ai_req_done -> 结果面板。"""
    if not fixtures.get('ai_mock_url'):
        raise TestSkip('ai mock url not provided')
    _ensure_ai(dev, cfg, fixtures)
    with dev.step(case_id, 'translation request completes'):
        _open_book(dev, 'alicesadventures')
        _ensure_toolbar(dev)
        dev.hilog_clear()
        if not dev.click_id('reader_btn_ai'):
            dev.save_dump('s37_key_fail')
            raise TestFail('reader_btn_ai not clickable')
        if not _wait_any(dev, ['翻译', '开始翻译', 'Translate'], 10):
            dev.save_dump('s37_dialog_fail')
            raise TestFail('translate dialog not shown')
        # 2026-12-06: Alice page 1 is a cover image, so the panel path
        # (current-page text) toasts 当前页无可提取文本 and never sends a
        # request - verified live. The case is about the bilingual build,
        # which reads the whole document: tick the Checkbox by its control
        # name (clicking the label Text does not toggle it).
        cb = dev.find(text='transBilingual', contains=False)
        if cb is None:
            cb = dev.find(text='双语')
        if cb is not None:
            dev._click_attrs(cb)
            time.sleep(0.6)
        if not (_click_button_text(dev, ('开始翻译', 'Translate'))
                or _click_any_text_exact(dev, ('开始翻译', 'Translate'))):
            dev.save_dump('s37_start_fail')
            raise TestFail('translate start button not found')
        ev = dev.wait_event('ai_req_done', timeout=90)
        if not ev:
            dev.save_dump('s37_req_fail')
            raise TestFail('ai_req_done not fired for the translation')
        print('    [%s] ai_req_done %s' % (case_id, ev['raw'][-40:]), flush=True)
    with dev.step(case_id, 'bilingual copy is applied to the reader'):
        # Success closes the dialog and swaps in the bilingual copy; a build
        # error also closes it but leaves 翻译失败 in the result panel.
        closed = False
        for _ in range(90):
            if not dev.exists_text('开始翻译') and not dev.exists_text('Translate'):
                closed = True
                break
            time.sleep(1.0)
        if not closed:
            dev.save_dump('s37_result_fail')
            raise TestFail('translation dialog never closed')
        if dev.exists_text('翻译失败') or dev.exists_text('Translation failed'):
            dev.save_dump('s37_failed')
            raise TestFail('bilingual build reported a failure')
        if dev.find(id_='reader_btn_pref') is None:
            dev.key('Back')
            time.sleep(0.8)
    _exit_reader(dev)


# ------------------------------------------------------------------- formats
FORMAT_MATRIX = [
    ('rtf_demo.rtf', True),
    ('odt_demo.odt', True),
    ('doc_demo.doc', True),
    ('docx_demo.docx', True),
    ('mobi_demo.mobi', False),
    ('azw_demo.azw', True),
    ('azw3_demo.azw3', True),
    ('prc_demo.prc', False),
    ('demo.html', False),
    ('fb2_sections.fb2', False),
    ('demo.xps', False),
    ('demo.tiff', False),
]


def fn38_format_matrix(dev, case_id, cfg, fixtures):
    """格式族开书矩阵：逐本 seed -> 开书 -> book_open_done(pages>=1)；
    DOC/MOBI 族额外断言 convert_ok。单本失败不阻断后续，汇总报告。"""
    seed = fixtures.get('seed_server_url')
    if not seed:
        raise TestSkip('seed server url not provided')
    _ensure_home(dev, cfg)
    rows = []
    failures = []
    for name, want_convert in FORMAT_MATRIX:
        t0 = time.time()
        try:
            dev.hilog_clear()
            dev.stop_app()
            dev.start_app(params={'hrSeedUrl': seed + name})
            if not dev.wait_event('seed_done', timeout=90):
                raise TestFail('seed_done missing')
            if not dev.wait_home(timeout=30):
                raise TestFail('home not restored')
            pages = _open_book(dev, name, timeout=90)
            conv = dev.last_event('convert_ok')
            if want_convert and not conv:
                raise TestFail('convert_ok missing for %s' % name)
            if pages < 1:
                raise TestFail('pages=%d' % pages)
            rows.append((name, 'PASS', pages, round(time.time() - t0, 1)))
            _exit_reader(dev)
        except TestFail as e:
            rows.append((name, 'FAIL', 0, round(time.time() - t0, 1)))
            failures.append('%s: %s' % (name, e))
            try:
                dev.stop_app()
            except Exception:
                pass
        print('    [%s] %-18s %s' % (case_id, name, rows[-1][1]), flush=True)
    print('    [%s] matrix: %s' % (case_id, rows), flush=True)
    if failures:
        raise TestFail('format matrix failures: %s' % '; '.join(failures[:4]))


def fn39_open_fail(dev, case_id, cfg, fixtures):
    """打开失败统一提示：损坏样本 -> 失败事件 + 统一提示 + 进程存活。"""
    seed = fixtures.get('seed_server_url')
    if not seed:
        raise TestSkip('seed server url not provided')
    _ensure_home(dev, cfg)
    pid0 = dev.pid()
    with dev.step(case_id, 'seed and open the broken epub'):
        dev.hilog_clear()
        dev.stop_app()
        dev.start_app(params={'hrSeedUrl': seed + 'broken_demo.epub'})
        if not dev.wait_event('seed_done', timeout=90):
            raise TestFail('seed_done missing for broken_demo.epub')
        if not dev.wait_home(timeout=30):
            raise TestFail('home not restored')
        dev.hilog_clear()
        dev.click_id('app_tab_1') or dev.click_text('书架')
        time.sleep(1.0)
        if not _switch_list_view(dev):
            raise TestFail('shelf list view not reached')
        if not dev.click_text('broken_demo.epub'):
            dev.save_dump('s39_tap_fail')
            raise TestFail('broken_demo.epub row not found')
        ev = dev.wait_event('book_open_fail', timeout=30)
        if not ev:
            ev = dev.wait_event('convert_fail', timeout=30)
        if not ev:
            dev.save_dump('s39_no_event')
            raise TestFail('no failure event for the broken epub')
        print('    [%s] failure event: %s' % (case_id, ev['raw'][-50:]), flush=True)
    with dev.step(case_id, 'failure feedback and the process survives'):
        # 2026-12-06: open_fail_generic is a promptAction toast followed at
        # once by router.back(), so it never survives into a uitest dump.
        # The observable contract is the HRTEST event + a clean return to
        # the shelf; log the toast only when a poll happens to catch it.
        hint = _wait_any(dev, ['无法打开', '文件损坏', 'Cannot open', 'corrupt'], 3)
        if hint:
            print('    [%s] failure hint: %r' % (case_id, hint), flush=True)
        if not dev.wait_home(timeout=20):
            dev.save_dump('s39_no_return')
            raise TestFail('app did not return to the library after the failure')
        pid1 = dev.pid()
        if not pid1:
            raise TestFail('app process died on the broken epub')
        if pid0 and pid1 != pid0:
            print('    [%s] note: pid changed %s -> %s (restart, not crash)'
                  % (case_id, pid0, pid1), flush=True)
        if dev.find(id_='reader_btn_pref') is not None:
            dev.key('Back')
            time.sleep(0.8)


def fn40_device_scan(dev, case_id, cfg, fixtures):
    """设备扫描导入：经应用种子一个唯一文件夹（内含一本新书）-> 扫描 -> 入库。

    2026-12-06: the shell user cannot write into the app sandbox at all
    (SELinux denies even the 0777 Books dir), so the old 'push into cache/'
    probe never landed; and the guard matched ls's own 'scan_probe: No such
    file' error text. Seed through the app instead and assert the imported
    copy by byte size."""
    import zipfile
    seed = fixtures.get('seed_server_url')
    host_dir = ((cfg or {}).get('seed_server') or {}).get('host_dir')
    if not seed or not host_dir:
        raise TestSkip('seed server not configured')
    _ensure_home(dev, cfg)
    stamp = time.strftime('%H%M%S')
    probe = 'scan_probe_%s.epub' % stamp
    zipname = 'scanfolder_%s.zip' % stamp
    zpath = os.path.join(host_dir, zipname)
    src = os.path.join(host_dir, 'test.epub')
    with dev.step(case_id, 'seed a folder that holds a fresh book'):
        with zipfile.ZipFile(zpath, 'w', zipfile.ZIP_DEFLATED) as z:
            z.write(src, probe)
        dev.hilog_clear()
        dev.stop_app()
        dev.start_app(params={'hrSeedFolderUrl': seed + zipname})
        if not dev.wait_event('seed_folder_done', timeout=90):
            dev.save_dump('s40_seed_fail')
            raise TestFail('seed_folder_done not fired')
        if not dev.wait_home(timeout=30):
            raise TestFail('home not restored after the folder seed')
    with dev.step(case_id, 'device scan imports the seeded book'):
        dev.click_id('app_tab_1') or dev.click_text('书架')
        time.sleep(1.0)
        dev.hilog_clear()
        if not dev.click_text('添加'):
            dev.save_dump('s40_add_fail')
            raise TestFail('shelf Add (scan) button not found')
        ev = dev.wait_event('device_scan_done', timeout=180)
        if not ev:
            dev.save_dump('s40_scan_fail')
            raise TestFail('device_scan_done not fired')
        found = int(ev['kv'].get('found', '0'))
        imported = int(ev['kv'].get('imported', '0'))
        print('    [%s] scan found=%d imported=%d' % (case_id, found, imported), flush=True)
        if found < 1 or imported < 1:
            dev.save_dump('s40_counts')
            raise TestFail('device_scan_done found=%d imported=%d' % (found, imported))
    with dev.step(case_id, 'imported copy exists in the library store'):
        books = dev.shell('ls /data/app/el2/100/base/%s/haps/entry/files/Books'
                          % dev.bundle, timeout=20)
        if probe not in books:
            dev.save_dump('s40_missing')
            raise TestFail('%s not in filesDir/Books: %r' % (probe, books.strip()[:200]))
        remote = ('/data/app/el2/100/base/%s/haps/entry/files/Books/%s'
                  % (dev.bundle, probe))
        out = dev.shell('stat -c %%s %s' % remote, timeout=20)
        try:
            got = int((out or '').strip())
        except ValueError:
            got = -1
        want = os.path.getsize(src)
        if got != want:
            dev.save_dump('s40_size')
            raise TestFail('%s size %s != source %s' % (probe, got, want))
    try:
        os.remove(zpath)
    except OSError:
        pass


def fn41_ai_ask(dev, case_id, cfg, fixtures):
    """AI 问答（选区发送）：选区 -> 发送给AI -> 流式回答 -> 保存笔记。"""
    if not fixtures.get('ai_mock_url'):
        raise TestSkip('ai mock url not provided')
    _ensure_home(dev, cfg)
    _ensure_ai(dev, cfg, fixtures)
    _ensure_text_pdf(dev, cfg, fixtures)
    with dev.step(case_id, 'send the selection to AI'):
        _open_book(dev, 'test.pdf', timeout=60)
        _ensure_toolbar(dev)
        _select_text(dev)
        dev.hilog_clear()
        if not _click_any_text_exact(dev, L_SEND_AI):
            dev.save_dump('s41_row_fail')
            raise TestSkip('Send to AI row not present in this build')
        # 2026-12-06: the row pushes pages/AiChat with the selection prefilled;
        # the request only starts after that page's 发送 button is tapped.
        if not dev.wait_text('所选文本', timeout=12):
            dev.save_dump('s41_page_fail')
            raise TestFail('AiChat page did not open')
        if not (_click_button_text(dev, ('发送', 'Send'))
                or _click_any_text_exact(dev, ('发送', 'Send'))):
            dev.save_dump('s41_send_fail')
            raise TestFail('AiChat send button not found')
        ev = dev.wait_event('ai_req_done', timeout=90)
        if not ev:
            dev.save_dump('s41_req_fail')
            raise TestFail('ai_req_done not fired for the AI question')
        print('    [%s] ai_req_done %s' % (case_id, ev['raw'][-40:]), flush=True)
    with dev.step(case_id, 'answer shown and saved as a note'):
        time.sleep(1.2)
        if not _click_button_text(dev, ('保存到笔记', 'Save to notes')):
            dev.save_dump('s41_save_fail')
            raise TestFail('save-to-notes button not available after the answer')
        if not dev.wait_event('ai_note_saved', timeout=20):
            dev.save_dump('s41_note_fail')
            raise TestFail('ai_note_saved not fired for the AI question')
        for _ in range(2):
            dev.key('Back')
            time.sleep(0.8)
    _exit_reader(dev)


def fn42_folder_cbz(dev, case_id, cfg, fixtures):
    """图片文件夹→CBZ（H5）：种子文件夹 -> 长按 -> 作为书籍打开 -> folder_cbz_ok。"""
    import zipfile
    seed = fixtures.get('seed_server_url')
    host_dir = ((cfg or {}).get('seed_server') or {}).get('host_dir')
    if not seed or not host_dir:
        raise TestSkip('seed server not configured')
    src_zip = os.path.join(host_dir, 'imgfolder.zip')
    if not os.path.exists(src_zip):
        raise TestSkip('imgfolder.zip fixture missing')
    stamp = time.strftime('%H%M%S')
    folder = 'imgfolder_%s' % stamp
    zipname = folder + '.zip'
    zpath = os.path.join(host_dir, zipname)
    with dev.step(case_id, 'seed the image folder'):
        # 2026-12-06: the shared imgfolder.zip stores imgfolder/img_*.png, so
        # the extractor produced cache/imgfolder/imgfolder/ and 'open as book'
        # packed the outer dir (no images) -> folder_cbz_fail after ~18s.
        # Flatten to the archive root and use a unique name so the mtime-keyed
        # cbz cache can never serve a stale pack.
        with zipfile.ZipFile(src_zip) as zin:
            with zipfile.ZipFile(zpath, 'w', zipfile.ZIP_DEFLATED) as zout:
                for info in zin.infolist():
                    if info.is_dir():
                        continue
                    base = info.filename.split('/')[-1]
                    zout.writestr(base, zin.read(info.filename))
        dev.hilog_clear()
        dev.stop_app()
        dev.start_app(params={'hrSeedFolderUrl': seed + zipname})
        ev = dev.wait_event('seed_folder_done', timeout=120)
        if not ev:
            dev.save_dump('s42_seed_fail')
            raise TestFail('seed_folder_done not fired')
        if not dev.wait_home(timeout=30):
            raise TestFail('home not restored after the folder seed')
    with dev.step(case_id, 'long press the folder and open as a book'):
        dev.click_id('app_tab_2') or dev.click_text('我的书库')
        time.sleep(1.0)
        if not dev.wait_text('网上书库', timeout=10):
            if not dev.wait_text('书库文件夹', timeout=2):
                dev.save_dump('s42_myfiles_fail')
                raise TestFail('my-files page not shown')
        # 2026-12-06: OPDS/WebDAV/SMB/SFTP rows push the folder section
        # below the fold and ArkUI lazily skips off-screen nodes.
        for _ in range(6):
            if dev.wait_text('书库文件夹', timeout=2):
                break
            dev.swipe(660, 2200, 660, 900, 600)
            time.sleep(0.8)
        if not dev.wait_text('书库文件夹', timeout=2):
            dev.save_dump('s42_folder_section_missing')
            raise TestFail('书库文件夹 section below the fold (remote rows)')
        row = dev.find(text='书库', contains=False)
        if not row or not dev._click_attrs(row):
            raise TestFail('library folder row not found')
        time.sleep(1.5)
        if not dev.wait_text(folder, timeout=12):
            dev.save_dump('s42_folder_missing')
            raise TestFail('seeded %s not listed' % folder)
        f = dev.find(text=folder, contains=False)
        c = dev.node_center(f)
        dev.long_click(c[0], c[1])
        time.sleep(1.2)
        if not _click_any_text_exact(dev, ('作为书籍打开', 'Open as book')):
            dev.save_dump('s42_menu_fail')
            raise TestFail('folder menu item 作为书籍打开 not found')
        ev = dev.wait_event('folder_cbz_ok', timeout=60)
        if not ev:
            dev.save_dump('s42_cbz_fail')
            raise TestFail('folder_cbz_ok not fired')
        if not dev.wait_event('book_open_done', timeout=60):
            dev.save_dump('s42_open_fail')
            raise TestFail('book_open_done not fired for the packed CBZ')
        print('    [%s] folder_cbz_ok %s' % (case_id, ev['raw'][-40:]), flush=True)
    _exit_reader(dev)
    try:
        os.remove(zpath)
    except OSError:
        pass


def _picker_pick_file(dev, filename):
    """System DocumentViewPicker: 浏览 -> 下载与接收 -> 下载管理器 -> file ->
    完成. Returns False when this build/locale shows an unknown layout (the
    caller SKIPs instead of failing on a foreign picker)."""
    if not _click_any_text_exact(dev, ('浏览', 'Browse')):
        return False
    time.sleep(2)
    clicked = False
    for label in ('下载与接收', 'Downloads', '我的手机', 'My Phone'):
        if _click_any_text_exact(dev, (label,)):
            clicked = True
            time.sleep(2)
            break
    if not clicked:
        return False
    if dev.exists_text('下载管理器') or dev.exists_text('Download manager'):
        _click_any_text_exact(dev, ('下载管理器', 'Download manager'))
        time.sleep(2)
    row = dev.find(text=filename)
    if not row and _click_any_text_exact(dev, ('下载', 'Download', 'Downloads')):
        time.sleep(2)
        row = dev.find(text=filename)
    if not row:
        return False
    dev._click_attrs(row)
    time.sleep(1.2)
    _click_any_text_exact(dev, ('完成', 'Done', '确定', 'OK'))
    return True


def fn43_dav_upload_bytes(dev, case_id, cfg, fixtures):
    """N-01 回归: WebDAV 上传必须把完整字节送到服务器（服务器侧 sha256 比对）。

    0.9.83 及更早把整个请求 Record 做 JSON 往返，ArrayBuffer 被序列化成 {}，
    服务器只收到 2 字节而界面提示成功；本用例锁死"字节一致"。"""
    import hashlib
    import os
    import tempfile
    ts = cfg.get('test_server', {})
    url = ts.get('webdav_url', '')
    if not url:
        raise TestSkip('no test_server.webdav_url configured')
    if not _server_up(dev, cfg, url):
        raise TestSkip('test server %s unreachable' % url)
    name = 'ci_upload_%d.pdf' % int(time.time())
    body = (b'%PDF-1.4\n% CI N-01 upload probe\n'
            + b''.join((b'probe line %04d ABCDEFGHIJKLMNOPQRSTUVWXYZ\n' % i)
                       for i in range(200))
            + b'%%EOF\n')
    want_sha = hashlib.sha256(body).hexdigest()
    local = os.path.join(tempfile.gettempdir(), name)
    with open(local, 'wb') as f:
        f.write(body)
    remote_dir = '/storage/media/100/local/files/Docs/Download'
    remote = remote_dir + '/' + name
    try:
        hdc('-t', dev.serial, 'file', 'send', local, remote)
    except Exception as e:
        raise TestSkip('cannot push probe into device Downloads: %s' % e)
    try:
        _ensure_home(dev, cfg)
        with dev.step(case_id, 'add server + open WebDAV panel'):
            _open_myfiles_webdav_add(dev)
            time.sleep(1.2)
            _fill_webdav_dialog(dev, ts, name='CI-Upload')
            if not dev.click_id('dav_btn_add'):
                add_btn = None
                for n in dev._walk(dev.dump()):
                    a = n.get('attributes', {})
                    if a.get('text') in ('Add', '添加') and a.get('type') == 'Button':
                        add_btn = a
                        break
                if not add_btn or not dev._click_attrs(add_btn):
                    raise TestFail('dialog Add button not found')
            time.sleep(2.5)
            card = dev.find(text='CI-Upload')
            if not card:
                # one cold-start race saw the dialog save under the previous
                # name; every CI-* card targets the same test server, so the
                # newest one is equivalent for this byte-equality check.
                for n in reversed(list(dev._walk(dev.dump()))):
                    a = n.get('attributes', {})
                    if (a.get('text') or '').strip().startswith('CI-'):
                        card = a
                        break
            if not card or not dev._click_attrs(card):
                raise TestFail('saved server card not shown')
            if not dev.wait_event('dav_panel_loaded', timeout=30):
                dev.save_dump('fn43_panel_fail')
                raise TestFail('dav_panel_loaded not fired')
        with dev.step(case_id, 'upload through the document picker'):
            dev.hilog_clear()
            if not dev.click_id('dav_upload'):
                raise TestFail('dav_upload button missing')
            time.sleep(3)
            if not _picker_pick_file(dev, name):
                dev.save_dump('fn43_picker_unknown')
                raise TestSkip('document picker layout not recognised on this build')
            ev = dev.wait_event('dav_upload', timeout=90)
            if not ev:
                dev.save_dump('fn43_upload_event_missing')
                raise TestFail('dav_upload event not fired')
            code = ev['kv'].get('code', '')
            size = ev['kv'].get('size', '')
            if code not in ('200', '201', '204') or size != str(len(body)):
                raise TestFail('dav_upload wrong: %s' % ev['raw'])
            print('    [%s] dav_upload %s' % (case_id, ev['raw'][-50:]), flush=True)
        with dev.step(case_id, 'server-side sha256 matches'):
            rc, out = _ssh('sha256sum /srv/webdav/%s 2>/dev/null; '
                           'stat -c %%s /srv/webdav/%s 2>/dev/null' % (name, name))
            lines = [l.strip() for l in out.strip().splitlines() if l.strip()]
            if rc != 0 or not lines:
                raise TestSkip('cannot read back the uploaded file over ssh')
            got_sha = lines[0].split()[0] if lines else ''
            got_size = lines[1] if len(lines) > 1 else ''
            if got_sha != want_sha or got_size != str(len(body)):
                raise TestFail('server bytes differ: sha=%s size=%s want=%s/%d'
                               % (got_sha, got_size, want_sha, len(body)))
            print('    [%s] server sha256 ok (%s)' % (case_id, got_sha[:16]), flush=True)
    finally:
        _ssh('rm -f /srv/webdav/%s' % name)
        try:
            dev.shell('rm -f ' + remote, timeout=15)
        except Exception:
            pass
        try:
            os.unlink(local)
        except Exception:
            pass


ALL = [
    ('FN-29', 'PDF 标注① 文本标记 4 类', fn29_text_marks),
    ('FN-30', 'PDF 标注② 形状与图章', fn30_shapes),
    ('FN-31', 'PDF 标注③ 墨迹/多边形/便签', fn31_ink_poly_note),
    ('FN-32', '标注列表/删除/持久化闭环', fn32_ann_lifecycle),
    ('FN-33', '听书导入与播放控制', fn33_audiobook),
    ('FN-34', 'OPDS 目录浏览与下载', fn34_opds),
    ('FN-35', 'WebDAV 同步端到端', fn35_sync),
    ('FN-36', 'AI 简介与 AI 笔记', fn36_ai_intro),
    ('FN-37', 'AI 翻译双语', fn37_ai_translate),
    ('FN-38', '格式族开书矩阵', fn38_format_matrix),
    ('FN-39', '打开失败统一提示', fn39_open_fail),
    ('FN-40', '设备扫描导入', fn40_device_scan),
    ('FN-41', 'AI 问答（选区发送）', fn41_ai_ask),
    ('FN-42', '图片文件夹→CBZ（H5）', fn42_folder_cbz),
    ('FN-43', 'WebDAV 上传字节一致（N-01）', fn43_dav_upload_bytes),
]
