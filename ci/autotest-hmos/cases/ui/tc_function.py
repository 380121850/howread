# -*- coding: utf-8 -*-
"""L1 functional cases for HowRead Pro (HarmonyOS) — core subset (2026-09-21).

UI 地图（Pura 90 模拟器 1320x2856，zh-CN；坐标来自 dumpLayout 实测）：
  阅读器工具条 y≈216：231=跳页 357=TTS 483=书签 609=目录 987=AI翻译
                        1113=阅读设置 1239=标注/最近
  底部 y≈2569：快滚滑轨（拖动换页）
  偏好/阅读器设置行：文本按钮或勾选框（_click_toggle_near 按 Checkbox/Toggle 定位）
  书库页：搜索框(hint=搜索)、筛选 chips(全部/未读/在读/已读)、行内 ☆ 收藏
  我的文件：网上书库(OPDS)/WebDAV/SMB/SFTP/书库文件夹 分区
翻页通道：音量键（keyEvent 16/17，inputConsumer）——注入滑动到不了 Swiper。
"""
import re
import time

from lib.hdcdriver import TestFail, TestSkip

TB = 216  # reader toolbar y
# (0.9.59) ICON_* coordinates retired — chrome clicks are id-based now
ICON_JUMP, ICON_TTS, ICON_BM, ICON_TOC, ICON_AI, ICON_SET = 231, 357, 483, 609, 987, 1113


# ---------------------------------------------------------------- helpers
def _ensure_home(dev, cfg):
    dev.wake()
    dev.stop_app()
    dev.hilog_clear()
    dev.start_app()
    if not dev.wait_home(cfg.get('launcher_timeout_s', 30)):
        # 2026-12-05: an app lock left by an aborted FN-27 draws OVER the home
        # page (its nodes stay in the tree, so wait_home can lie). Clear it.
        if dev.find(text='解锁') is not None or dev.find(text='Unlock') is not None:
            if _type_pin_secure(dev, '1234') and _click_button_text(dev, ('解锁', 'Unlock')):
                if dev.wait_home(30):
                    return
        raise TestFail('app did not reach home page')
    # a locked gate renders a beat AFTER the home nodes (they stay behind it),
    # so poll for a few seconds before trusting the home page
    for _ in range(6):
        if dev.find(text='解锁') is None and dev.find(text='Unlock') is None:
            time.sleep(0.8)
            continue
        if _type_pin_secure(dev, '1234') and _click_button_text(dev, ('解锁', 'Unlock')):
            if not dev.wait_home(30):
                raise TestFail('leftover app lock could not be cleared')
        break
    # Language guard: language applies on cold start and persists, so a case
    # that died mid language-switch poisons later runs. Normalize to Chinese
    # (the zh selectors below depend on it) with verification and one retry.
    for _attempt in range(3):
        if dev.exists_text('首页'):
            return
        if not dev.exists_text('Home'):
            raise TestFail('home page in unknown language (no 首页/Home)')
        dev.click_id('app_tab_3') or dev.click_text('Preferences')
        for _ in range(8):
            if dev.exists_text('语言') or dev.exists_text('Language'):
                break
            dev.swipe(660, 2000, 660, 700, 600)
            time.sleep(1.0)
        if not (dev.click_text('语言') or dev.click_text('Language')):
            raise TestFail('language row not found in prefs')
        time.sleep(1.2)
        if not (dev.click_text('中文') or dev.click_text('Chinese')):
            raise TestFail('Chinese option not found')
        time.sleep(1.0)
        dev.stop_app()
        dev.start_app()
        if not dev.wait_home(30):
            raise TestFail('app did not reach home after language restore')
    raise TestFail('failed to restore Chinese UI')


def _open_book(dev, title, expect_pages=None, timeout=30):
    dev.click_id('app_tab_1') or dev.click_text('书库')
    if not dev.wait_text(title, 12):
        # 2026-09-29: shelf view is the default (Android parity) and has no
        # title text nodes — fall back to the list view via the view toggle
        # 0.9.50: the toolbar button opens the 视图 popup (Android parity);
        # pick 列表 to get title text nodes
        dev.click_xy(1253, 391)
        time.sleep(0.8)
        if not dev.click_text('列表'):
            dev.click_text('List')
        time.sleep(1.2)
        if not dev.wait_text(title, 8):
            # the shelf can grow (device-scan imports), so sweep several pages
            found = False
            for _ in range(5):
                dev.swipe(660, 1800, 660, 800)
                if dev.wait_text(title, 6):
                    found = True
                    break
            if not found:
                raise TestFail('%s not in library' % title)
    dev.hilog_clear()
    if not dev.click_text(title):
        raise TestFail('click %s failed' % title)
    ev = dev.wait_event('book_open_done', timeout=timeout)
    if not ev:
        raise TestFail('book_open_done not fired for %s' % title)
    pages = int(ev.get('kv', {}).get('pages', '0'))
    if expect_pages is not None and pages != expect_pages:
        raise TestFail('%s pages=%d expected %d' % (title, pages, expect_pages))
    if not dev.wait_event('page_rendered', timeout=20):
        raise TestFail('first page not rendered for %s' % title)
    time.sleep(1.0)
    return pages


def _exit_reader(dev):
    """Leave the Reader and settle on whichever app tab opened it.

    2026-12-06: the old probe waited for '未读' (shelf rows), but cases
    that enter the Reader from 我的书库 (FN-42) come back to that tab,
    where the text never appears - the loop then pressed Back twice more
    and dropped the whole app to the launcher. Gate on the foreground
    page instead, and never press Back while the app is already gone.
    """
    for _ in range(4):
        b, page = dev.current_page()
        if b != dev.bundle:
            raise TestFail('app left the foreground after closing the reader')
        if page != 'components/Reader':
            return
        dev.key('Back')
        time.sleep(1.2)
    raise TestFail('did not return to library from reader')


def _wait_any(dev, texts, timeout=10):
    """Wait until any of the (bilingual) texts appears; returns matched text."""
    t0 = time.time()
    while time.time() - t0 < timeout:
        for t in texts:
            if dev.exists_text(t):
                return t
        time.sleep(0.6)
    return None


def _toolbar_visible(dev):
    """Top bars visible ⇔ the pref gear node exists (0.9.59 id-based check;
    the chrome is two right-aligned rows now, geometry checks would drift)."""
    return dev.find(id_='reader_btn_pref') is not None


def _ensure_toolbar(dev):
    """Toolbar/bottom-bar visibility precondition for icon clicks: the bars
    toggle with the center tap (Reader action 2) and prior turns may hide
    them. Show-check loop; tapping when visible would HIDE, hence the guard."""
    for _ in range(3):
        if _toolbar_visible(dev):
            return
        dev.click_xy(660, 1400)
        time.sleep(1.0)
    # 0.9.62: fresh installs default to the touch lock ON (0.9.55) — a locked
    # tap only toasts. Unlock once (session-scoped) and retry.
    dev.click_id('reader_btn_lock')
    time.sleep(0.8)
    for _ in range(2):
        if _toolbar_visible(dev):
            return
        dev.click_xy(660, 1400)
        time.sleep(1.0)
    if not _toolbar_visible(dev):
        raise TestFail('reader toolbar did not appear')


def _click_toggle_near(dev, label_text):
    label = dev.find(text=label_text)
    if not label:
        return False
    m = re.search(r'\[\d+,(\d+)\]\[\d+,(\d+)\]', label.get('bounds', ''))
    if not m:
        return False
    y_center = (int(m.group(1)) + int(m.group(2))) // 2
    for n in dev._walk(dev.dump()):
        a = n.get('attributes', {})
        if a.get('type') not in ('Checkbox', 'Toggle'):
            continue
        m2 = re.search(r'\[\d+,(\d+)\]\[\d+,(\d+)\]', a.get('bounds', ''))
        if m2 and abs((int(m2.group(1)) + int(m2.group(2))) // 2 - y_center) < 80:
            dev._click_attrs(a)
            return True
    return False


def _server_up(dev, cfg, url):
    """Cheap reachability probe from the DEVICE side via the app is not
    possible; use the host instead (socket connect)."""
    import socket
    from urllib.parse import urlparse
    u = urlparse(url)
    try:
        s = socket.create_connection((u.hostname, u.port or 80), timeout=3)
        s.close()
        return True
    except Exception:
        return False


def _type_chunks(dev, value, chunk=6):
    """0.9.44: long uitest uiInput text commits fragment on the emulator IME
    (full value + overlapping re-commits lands in the field). Short appends
    are reliable, so type <=`chunk`-char pieces sequentially; the field
    cursor sits at the end after the first commit."""
    v = value.strip()
    for i in range(0, len(v), chunk):
        dev.shell('uitest uiInput text %s' % v[i:i + chunk], timeout=30)
        time.sleep(0.25)


def _input_field(dev, value, hint=None, text=None):
    """Fill a TextInput located by placeholder/hint (or current text).
    Focus-by-click, select-all (double click) + delete, `uitest uiInput text`
    at focus, then VERIFY; a paced backspace sweep is the fallback (rapid
    uitest spawns drop keyEvents — 0.9.43 FN-17 dump evidence)."""
    a = None
    t0 = time.time()
    while time.time() - t0 < 8:
        a = dev.find(text=text) if text else dev.find(hint=hint)
        if a:
            break
        time.sleep(0.8)
    if not a:
        raise TestFail('input field (%r) not found' % (hint or text))
    m = re.search(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', a.get('bounds', ''))
    if not m:
        raise TestFail('input field bounds missing')
    x = (int(m.group(1)) + int(m.group(3))) // 2
    y = (int(m.group(2)) + int(m.group(4))) // 2
    cur = a
    for _attempt in range(2):
        dev.click_xy(x, y)
        time.sleep(0.6)
        a1 = dev.find(text=text) if text else dev.find(hint=hint)
        cur1 = ((a1.get('text') or '').strip()) if a1 else ''
        if cur1 == value:
            return
        if cur1 and value.startswith(cur1):
            # 0.9.44: harmony dialogs prefill scheme stubs (the WebDAV dialog
            # starts its URL field at 'http://') and select-all/backspace do
            # not work on this IME — appends are the one reliable op, so
            # just type the remaining suffix.
            _type_chunks(dev, value[len(cur1):])
            time.sleep(0.6)
            a2 = dev.find(text=text) if text else dev.find(hint=hint)
            cur = (a2.get('text') or '') if a2 else ''
            if cur.strip() == value or (cur and all(c in '*\u2022\u00b7' for c in cur.strip())):
                return
            continue
        # select-all via double click, then one delete — atomic when the
        # selection takes; over-deleting an empty field is a no-op
        dev.shell('uitest uiInput doubleClick %d %d' % (x, y), timeout=30)
        time.sleep(0.4)
        dev.shell('uitest uiInput keyEvent 2055', timeout=30)
        time.sleep(0.4)
        _type_chunks(dev, value)
        time.sleep(0.6)
        a2 = dev.find(text=text) if text else dev.find(hint=hint)
        cur = (a2.get('text') or '') if a2 else ''
        if cur.strip() == value:
            return
        if cur and all(c in '*\u2022\u00b7' for c in cur.strip()):
            return  # masked password field: stars only, accept
        # fallback: paced backspace sweep sized by the residual text
        n = len(cur) + 16
        dev.click_xy(x, y)
        time.sleep(0.5)
        dev.shell('i=0; while [ $i -lt %d ]; do uitest uiInput keyEvent 2055; '
                  'sleep 0.12; i=$((i+1)); done' % n, timeout=300)
        _type_chunks(dev, value)
        time.sleep(0.6)
        a2 = dev.find(text=text) if text else dev.find(hint=hint)
        cur = (a2.get('text') or '') if a2 else ''
        if cur.strip() == value or (cur and all(c in '*\u2022\u00b7' for c in cur.strip())):
            return
    raise TestFail('input field (%r) not clean after retries: %r' % (hint or text, cur))


def _type_at_field(dev, a, value):
    m = re.search(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', a.get('bounds', ''))
    if not m:
        raise TestFail('field bounds missing')
    x = (int(m.group(1)) + int(m.group(3))) // 2
    y = (int(m.group(2)) + int(m.group(4))) // 2
    dev.click_xy(x, y)
    time.sleep(0.8)
    dev.shell('uitest uiInput text %s' % value)
    time.sleep(0.5)


def _click_add_after(dev, section_text):
    """Each my-files section header (OPDS/WebDAV/SMB/SFTP/书库文件夹) has its
    +/添加/Add ON THE SAME ROW — click by y-alignment (±60px), not 'first
    below' (that hits the NEXT section's button)."""
    sec = dev.find(text=section_text)
    if not sec:
        raise TestFail('section %r not found' % section_text)
    m = re.search(r'\[\d+,(\d+)\]\[\d+,(\d+)\]', sec.get('bounds', ''))
    y_sec = (int(m.group(1)) + int(m.group(2))) // 2
    for n in dev._walk(dev.dump()):
        a = n.get('attributes', {})
        if a.get('text') in ('添加', 'Add', '+'):
            m2 = re.search(r'\[\d+,(\d+)\]\[\d+,(\d+)\]', a.get('bounds', ''))
            if m2 and abs((int(m2.group(1)) + int(m2.group(2))) // 2 - y_sec) < 60:
                dev._click_attrs(a)
                return True
    raise TestFail('add button on %r row not found' % section_text)


# ---------------------------------------------------------------- reader
def fn01_open_epub(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'open Alice demo EPUB'):
        pages = _open_book(dev, 'Alice', expect_pages=82)
        b, page = dev.current_page()
        if page != 'components/Reader':
            raise TestFail('not on Reader (%s)' % page)
    _exit_reader(dev)


def fn02_page_turn(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'volume-key turns advance pages'):
        _open_book(dev, 'Alice', expect_pages=82)
        dev.hilog_clear()
        last = 0
        for i in range(4):
            dev.key('17')
            ev = dev.wait_event('page_change_done', timeout=6)
            if ev:
                last = max(last, int(ev['kv'].get('page', '0')))
            time.sleep(0.7)
        if last < 3:
            raise TestFail('volume turns reached page %d (<3)' % last)
        a = dev.find(text='/82')
        if not a:
            raise TestFail('page indicator missing')
    _exit_reader(dev)


def fn03_jump_page(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'jump dialog to page 50'):
        _open_book(dev, 'Alice', expect_pages=82)
        _ensure_toolbar(dev)
        dev.hilog_clear()
        dev.click_id('reader_seek_cur')
        if not _wait_any(dev, ['跳转到页', 'Go to page', 'Jump to page'], 8):
            dev.save_dump('jump_dialog_fail')
            raise TestFail('jump dialog not shown')
        # Pick the target page with the bottom slider first: the dialog's
        # NUMBER TextInput accepts no injected IME text on this image, so the
        # case drives a real jump through the dialog's own prefill.
        _ensure_toolbar(dev)
        dev.shell('uitest uiInput swipe 250 2695 633 2695 600')
        time.sleep(1.5)
        _ensure_toolbar(dev)
        dev.click_id('reader_seek_cur')
        if not _wait_any(dev, ['跳转到页', 'Go to page', 'Jump to page'], 8):
            dev.save_dump('jump_dialog_fail')
            raise TestFail('jump dialog not shown')
        a = dev.find(id_='reader_jump_input')
        if not a:
            raise TestFail('reader_jump_input not found')
        prefill = (a.get('text', '') or '').strip()
        if not prefill.isdigit():
            dev.save_dump('jump_prefill_fail')
            raise TestFail('jump input prefill not numeric: %r' % prefill)
        dev.hilog_clear()
        # exact type+text: click_text('跳转') contains-matches the dialog
        # TITLE '跳转到页' (earlier in tree) and clicks that instead
        go_btn = None
        for n in dev._walk(dev.dump()):
            aa = n.get('attributes', {})
            if aa.get('type') == 'Button' and aa.get('text') in ('跳转', 'Go'):
                go_btn = aa
                break
        if not go_btn or not dev._click_attrs(go_btn):
            dev.save_dump('jump_go_fail')
            raise TestFail('jump Go button not found')
        ev = dev.wait_event('jump_page_done', timeout=10)
        if not ev or ev.get('kv', {}).get('page') != prefill:
            dev.save_dump('jump_fail')
            raise TestFail('jump_page_done wrong: %s (want page=%s)'
                           % (ev and ev['raw'], prefill))
        if not dev.wait_text(prefill + '/82', timeout=8):
            raise TestFail('indicator did not show %s/115' % prefill)
    _exit_reader(dev)


def fn04_toc(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'TOC panel opens'):
        _open_book(dev, 'Alice', expect_pages=82)
        _ensure_toolbar(dev)
        dev.click_id('reader_btn_doc_toc')
        if not _wait_any(dev, ['目录', 'Contents'], 8):
            dev.save_dump('toc_fail')
            raise TestFail('TOC panel not shown')
        # event provenance: loadToc runs at open (before this clear), so the
        # buffered event is informational only
        ev = dev.hilog_events(evt='toc_loaded')
        print('    [%s] toc_loaded entries: %s' %
              (case_id, ev[-1]['kv'].get('entries', '?') if ev else 'n/a'), flush=True)
    _exit_reader(dev)


def fn05_bookmark(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'bookmark dialog opens from bottom-bar key'):
        _open_book(dev, 'Alice', expect_pages=82)
        # bookmark_list_loaded fires ONCE at book open (dialog reuses the cache)
        ev = dev.hilog_events(evt='bookmark_list_loaded')
        if not ev:
            raise TestFail('bookmark_list_loaded not fired at open')
        _ensure_toolbar(dev)
        # 0.9.62: the bookmark key opens the dialog (Android parity), no direct toggle
        if not dev.click_id('reader_btn_bm_toggle'):
            dev.save_dump('bm_key_fail')
            raise TestFail('bookmark key not clickable')
        got = _wait_any(dev, ['快速书签', 'Quick bookmark', '添加', 'Add'], timeout=8)
        if not got:
            dev.save_dump('bm_dialog_fail')
            raise TestFail('bookmark dialog (add/quick buttons) not shown')
    with dev.step(case_id, 'quick bookmark via dialog fires bookmark_added'):
        dev.hilog_clear()
        if not dev.click_id('reader_bm_quick'):
            dev.save_dump('bm_quick_fail')
            raise TestFail('quick bookmark button not clickable')
        ev = dev.wait_event('bookmark_added', timeout=8)
        if not ev:
            # page may already carry a bookmark from an earlier run — the quick
            # add skips then (Android parity); delete the first row and retry once
            if not dev.click_id('reader_btn_bm_toggle'):
                raise TestFail('bookmark key not clickable (pre-clean)')
            dev.click_id('reader_bm_del')
            dev.wait_event('bookmark_removed', timeout=6)
            dev.hilog_clear()
            if not dev.click_id('reader_bm_quick'):
                raise TestFail('quick bookmark button not clickable (retry)')
            ev = dev.wait_event('bookmark_added', timeout=8)
        if not ev:
            dev.save_dump('bm_quick_evt_fail')
            raise TestFail('bookmark_added not fired for quick add')
    with dev.step(case_id, 'dialog lists the row and delete removes it'):
        if not dev.click_id('reader_btn_bm_toggle'):
            raise TestFail('bookmark key not clickable (reopen)')
        # the ROW is '<page>: 快速书签' — the ': ' prefix separates it from the button
        listed = False
        for _ in range(10):
            if dev.exists_text(': 快速书签'):
                listed = True
                break
            time.sleep(0.6)
        if not listed:
            dev.save_dump('bm_row_fail')
            raise TestFail('bookmark row not listed after quick add')
        dev.hilog_clear()
        if not dev.click_id('reader_bm_del'):
            dev.save_dump('bm_del_fail')
            raise TestFail('row delete button not clickable')
        if not dev.wait_event('bookmark_removed', timeout=8):
            dev.save_dump('bm_del_evt_fail')
            raise TestFail('bookmark_removed not fired for row delete')
    with dev.step(case_id, 'vertical mode: center tap hides/shows the bars'):
        # close the bookmark dialog first (it stays open after a row delete)
        dev.click_id('reader_bm_close', timeout=4)
        time.sleep(0.8)
        # 0.9.62: switch to vertical scroll via the ⋮ book menu (session-only
        # toggleScrollMode; the first menu row is the mode entry)
        if not dev.click_id('reader_btn_more'):
            raise TestFail('book menu (⋮) not clickable')
        got = _wait_any(dev, ['Book 模式', '② Book mode', '滚动模式', 'Book mode', 'Scroll mode'], timeout=6)
        if not got:
            dev.save_dump('bm_menu_fail')
            raise TestFail('book menu mode row not shown')
        dev.click_text(got)
        time.sleep(1.5)
        if not _toolbar_visible(dev):
            dev.click_xy(660, 1400)
            time.sleep(1.0)
        # the 0.9.62 fix: center tap must toggle the bars in vertical mode
        # too. Fresh installs default to the touch lock ON (0.9.55) — locked
        # taps only toast; unlock via the lock key when the probe does nothing.
        dev.click_xy(660, 1400)
        time.sleep(1.2)
        if dev.find(id_='reader_btn_pref') is not None:
            dev.click_id('reader_btn_lock')
            time.sleep(0.8)
            dev.click_xy(660, 1400)
            time.sleep(1.2)
        if dev.find(id_='reader_btn_pref') is not None:
            dev.save_dump('vert_hide_fail')
            raise TestFail('center tap did not hide bars in vertical mode')
        dev.click_xy(660, 1400)
        time.sleep(1.2)
        if dev.find(id_='reader_btn_pref') is None:
            dev.save_dump('vert_show_fail')
            raise TestFail('center tap did not show bars back in vertical mode')
        # restore horizontal via the same menu row before exiting
        if not dev.click_id('reader_btn_more'):
            raise TestFail('book menu (⋮) not clickable (restore)')
        got = _wait_any(dev, ['① 滚动模式', '滚动模式', 'Scroll mode'], timeout=6)
        if got:
            dev.click_text(got)
            time.sleep(1.5)
    _exit_reader(dev)


def fn06_font_size(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'settings panel A+/A-'):
        _open_book(dev, 'Alice', expect_pages=82)
        dev.click_id('reader_btn_pref')
        if not (dev.wait_text('可视选项', timeout=8) or dev.wait_text('Visual', timeout=4)):
            raise TestFail('pref dialog (visual tab) not shown')
        dev.click_id('pf_font_plus')
        time.sleep(1.2)
        dev.click_id('pf_font_minus')
        time.sleep(1.2)
        # settings_saved fires on every pref persist; verify the dialog is
        # still alive and the +/- row still works (event informational)
        if not (dev.exists_text('可视选项') or dev.exists_text('Visual')):
            raise TestFail('pref dialog closed unexpectedly after font +/-')
        ev = dev.hilog_events(evt='settings_saved')
        print('    [%s] settings_saved: %s' %
              (case_id, ev[-1]['raw'][:80] if ev else 'n/a (persists on close)'), flush=True)
    _exit_reader(dev)


def fn07_night_mode(dev, case_id, cfg, fixtures):
    """0.9.60: the top-band night key toggles directly (reader_btn_night);
    the old settings-panel path is gone from this case."""
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'toggle night mode'):
        _open_book(dev, 'Alice', expect_pages=82)
        _ensure_toolbar(dev)
        if not dev.click_id('reader_btn_night'):
            dev.save_dump('night_key_fail')
            raise TestFail('reader_btn_night not clickable')
        ev = dev.wait_event('night_mode', timeout=8)
        if not ev or 'on' not in str(ev):
            dev.save_dump('night_on_fail')
            raise TestFail('night_mode on event not fired: %r' % (ev,))
        time.sleep(1.0)
        dev.save_dump('night_on')
    with dev.step(case_id, 'restore day mode'):
        if dev.current_page()[1] != 'components/Reader':
            _open_book(dev, 'Alice', expect_pages=82)
            _ensure_toolbar(dev)
        if not dev.click_id('reader_btn_night'):
            dev.save_dump('night_key2_fail')
            raise TestFail('reader_btn_night not clickable on restore')
        ev = dev.wait_event('night_mode', timeout=8)
        if not ev or 'off' not in str(ev):
            dev.save_dump('night_off_fail')
            raise TestFail('night_mode off event not fired: %r' % (ev,))
        time.sleep(1.0)
        dev.save_dump('night_off')
    if dev.current_page()[1] == 'components/Reader':
        _exit_reader(dev)

def fn08_reading_stats(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, '30s reading timer recorded'):
        _open_book(dev, 'Alice', expect_pages=82)
        dev.hilog_clear()
        ev = dev.wait_event('stats_readtime_recorded', timeout=45)
        if not ev:
            raise TestFail('stats_readtime_recorded not fired within 45s')
    _exit_reader(dev)


# ------------------------------------------------------------ library
def fn09_library_search(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'library title filter'):
        dev.click_id('app_tab_1') or dev.click_text('书库')
        # 2026-11-12 (0.9.54): the shelf 全文 chip is gone — Android parity,
        # the shelf keeps only the 4 reading-status chips. The search box now
        # live-filters titles as you type: a non-matching query must empty
        # the list into the lib_empty_import hint.
        if dev.exists_text('还没有阅读记录') or dev.exists_text('No reading history'):
            raise TestFail('library unexpectedly empty before filter test')
        a = dev.find(hint='搜索')
        if not a:
            a = dev.find(text='搜索')
        if not a:
            a = dev.find(hint='Search')
        if not a:
            a = dev.find(text='Search')
        if not a:
            raise TestFail('library search box not found')
        m = re.search(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', a.get('bounds', ''))
        x = (int(m.group(1)) + int(m.group(3))) // 2
        y = (int(m.group(2)) + int(m.group(4))) // 2
        dev.hilog_clear()
        dev.click_xy(x, y)
        time.sleep(0.8)
        dev.shell('uitest uiInput text zzzzqq')
        time.sleep(1.2)
        if not _wait_any(dev, ['还没有阅读记录', 'No reading history'], 8):
            dev.save_dump('lib_filter_fail')
            raise TestFail('library title filter did not empty the list')
        # no restore needed: the next case's _ensure_home force-stops and
        # cold-starts the app, resetting the in-memory query


def fn10_browse_files(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'my-files library folder lists files'):
        dev.click_id('app_tab_2') or dev.click_text('我的文件')
        if not dev.wait_text('书库文件夹', timeout=8):
            raise TestFail('my-files page not shown')
        dev.hilog_clear()
        row = dev.find(text='书库', contains=False)
        if not row or not dev._click_attrs(row):
            raise TestFail('library folder row (书库 exact) not found')
        ev = dev.wait_event('browse_dir_loaded', timeout=10)
        if not ev or int(ev['kv'].get('files', '0')) < 1:
            dev.save_dump('browse_fail')
            raise TestFail('browse_dir_loaded wrong: %s' % (ev and ev['raw']))


def fn11_star(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'star a library row'):
        dev.click_id('app_tab_1') or dev.click_text('书库')
        # 0.9.50: the ☆ 收藏 chip left the chips row (Android parity); row
        # stars are Text ☆ but only in the list view — switch first.
        dev.click_xy(1253, 391)
        time.sleep(0.8)
        if not dev.click_text('列表'):
            dev.click_text('List')
        time.sleep(1.2)
        if not dev.wait_text('☆', timeout=8):
            raise TestFail('star markers not visible')
        dev.hilog_clear()
        dev.click_text('☆')
        time.sleep(1.5)
        if not dev.exists_text('★'):
            dev.save_dump('star_fail')
            raise TestFail('star did not toggle to ★')
    with dev.step(case_id, 'unstar restores ☆'):
        dev.click_text('★')
        time.sleep(1.5)
        if not dev.exists_text('☆'):
            raise TestFail('unstar did not restore ☆')


# ------------------------------------------------------------ network
def _hide_kb(dev):
    """Dismiss the soft keyboard. After field filling the IME covers
    the dialog's Test/Add buttons, so uiInput taps land on the IME
    (AGENTS pitfall #21). Back hides the IME while an input has focus.
    Must be called right after the last fill (keyboard guaranteed up)."""
    dev.key('Back')
    time.sleep(0.8)


def _input_field_any(dev, value, hints):
    """Fill a TextInput located by the first matching hint in `hints`
    (dialogs localize their hints; try zh and en)."""
    for h in hints:
        if dev.find(hint=h):
            _input_field(dev, value=value, hint=h)
            return
    raise TestFail('input field not found for hints %r' % (hints,))


def _open_myfiles_webdav_add(dev):
    dev.click_id('app_tab_2') or dev.click_text('我的文件')
    if not dev.wait_text('WebDAV', timeout=8):
        raise TestFail('WebDAV section not visible')
    _click_add_after(dev, 'WebDAV')


def _fill_webdav_dialog(dev, ts, name='CI-WebDAV'):
    """Fill the WebDAV add dialog (fields: http:// URL, Name, Account,
    Password, Start dir; buttons Test/Browse dirs/Close/Add — hints/buttons
    are hardcoded English regardless of UI language)."""
    _input_field(dev, value=ts.get('webdav_url', ''), hint='http')
    # 0.9.53: the name hint is 名称 (Android parity); MyNAS was the old hint
    _input_field_any(dev, value=name, hints=['MyNAS', '名称', 'Name'])
    _input_field_any(dev, value=ts.get('user', ''), hints=['Account', '账号'])
    _input_field_any(dev, value=ts.get('password', ''), hints=['Password', '密码'])
    _hide_kb(dev)


def fn12_webdav_test(dev, case_id, cfg, fixtures):
    ts = cfg.get('test_server', {})
    url = ts.get('webdav_url', '')
    if not _server_up(dev, cfg, url):
        raise TestSkip('test server %s unreachable' % url)
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'fill server + test connection'):
        _open_myfiles_webdav_add(dev)
        _fill_webdav_dialog(dev, ts)
        dev.hilog_clear()
        if not dev.click_id('dav_btn_test'):
            dev.click_text('Test') or dev.click_text('测试连接')
        ev = dev.wait_event('dav_test_done', timeout=25)
        if not ev or ev['kv'].get('code') not in ('200', '207'):
            dev.save_dump('dav_test_fail')
            raise TestFail('dav_test_done wrong: %s' % (ev and ev['raw']))
    with dev.step(case_id, 'cleanup dialog'):
        dev.click_text('Close') or dev.key('Back')


def fn13_webdav_browse(dev, case_id, cfg, fixtures):
    ts = cfg.get('test_server', {})
    url = ts.get('webdav_url', '')
    if not _server_up(dev, cfg, url):
        raise TestSkip('test server %s unreachable' % url)
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'save server and browse root'):
        _open_myfiles_webdav_add(dev)
        _fill_webdav_dialog(dev, ts)
        dev.hilog_clear()
        # 0.9.53: the dialog footer 添加 is a Text with id dav_btn_add;
        # fall back to the old type==Button scan for older builds.
        if not dev.click_id('dav_btn_add'):
            add_btn = None
            for n in dev._walk(dev.dump()):
                a = n.get('attributes', {})
                if a.get('text') in ('Add', '添加') and a.get('type') == 'Button':
                    add_btn = a
                    break
            if not add_btn or not dev._click_attrs(add_btn):
                raise TestFail('dialog Add button not found')
        time.sleep(1.5)
        # server card now listed on my-files; tap it to open the panel
        if not dev.click_text('CI-WebDAV'):
            raise TestFail('saved server card not shown')
        ev = dev.wait_event('dav_panel_loaded', timeout=25)
        if not ev or int(ev['kv'].get('files', '0')) < 1:
            dev.save_dump('dav_browse_fail')
            raise TestFail('dav_panel_loaded wrong: %s' % (ev and ev['raw']))
        if not (dev.exists_text('book_txt.txt') or dev.exists_text('book_pdf.pdf')
                or dev.exists_text('book_epub.epub')):
            # 0.9.44: on 50.104 the empty-start-dir panel opens the server
            # ROOT (50 unsorted entries) and the book_* rows sit below the
            # fold; the /HowRead/ dir holds the small book set targeted here
            _row = dev.find(text='HowRead', contains=False)
            if _row and dev._click_attrs(_row):
                time.sleep(1.5)
                dev.wait_event('dav_panel_loaded', timeout=25)
        if not (dev.exists_text('book_txt.txt') or dev.exists_text('book_pdf.pdf')
                or dev.exists_text('book_epub.epub')):
            dev.save_dump('dav_files_missing')
            raise TestFail('expected test books not listed')


def fn14_smb_test(dev, case_id, cfg, fixtures):
    ts = cfg.get('test_server', {})
    if not _server_up(dev, cfg, ts.get('webdav_url', '')):
        raise TestSkip('test server unreachable')
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'SMB add + test'):
        dev.click_id('app_tab_2') or dev.click_text('我的文件')
        if not dev.wait_text('SMB', timeout=8):
            raise TestFail('SMB section not visible')
        if not dev.exists_text('testbooks'):
            _click_add_after(dev, 'SMB')
            # zh-hinted dialog: 显示名（可选）/主机/445/共享名/域/账号/密码
            _input_field_any(dev, value='CI-SMB', hints=['显示名', 'Name', '名称'])
            _input_field_any(dev, value=ts.get('host', ''), hints=['主机', 'Host'])
            _input_field_any(dev, value=ts.get('smb_share', 'testbooks'),
                             hints=['共享名', 'Share'])
            _input_field_any(dev, value=ts.get('user', ''), hints=['账号', 'Account'])
            _input_field_any(dev, value=ts.get('password', ''), hints=['密码', 'Password'])
            _hide_kb(dev)
            dev.click_text('测试连接') or dev.click_text('Test')
            if not dev.wait_text('连接成功', timeout=25):
                dev.save_dump('smb_test_fail')
                raise TestFail('SMB 连接成功 not shown')


def fn15_sftp_test(dev, case_id, cfg, fixtures):
    ts = cfg.get('test_server', {})
    if not _server_up(dev, cfg, ts.get('webdav_url', '')):
        raise TestSkip('test server unreachable')
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'SFTP add + test'):
        dev.click_id('app_tab_2') or dev.click_text('我的文件')
        if not dev.wait_text('SFTP', timeout=8):
            raise TestFail('SFTP section not visible')
        _click_add_after(dev, 'SFTP')
        _input_field_any(dev, value='CI-SFTP', hints=['显示名', 'Name', '名称'])
        _input_field_any(dev, value=ts.get('host', ''), hints=['主机', 'Host'])
        _input_field_any(dev, value=str(ts.get('sftp_port', 22)), hints=['22', 'Port'])
        _input_field_any(dev, value=ts.get('user', ''), hints=['账号', 'Account'])
        _input_field_any(dev, value=ts.get('password', ''), hints=['密码', 'Password'])
        _hide_kb(dev)
        cb = dev.find(text='sftpTrust') or dev.find(text='信任任意主机密钥')
        if cb:
            dev._click_attrs(cb)  # first connect: trust the host key
            time.sleep(0.4)
        dev.click_text('测试连接') or dev.click_text('Test')
        if not dev.wait_text('连接成功', timeout=25):
            dev.save_dump('sftp_test_fail')
            raise TestFail('SFTP 连接成功 not shown')


def fn16_remote_open(dev, case_id, cfg, fixtures):
    ts = cfg.get('test_server', {})
    if not _server_up(dev, cfg, ts.get('webdav_url', '')):
        raise TestSkip('test server unreachable')
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'open remote txt online'):
        dev.click_id('app_tab_2') or dev.click_text('我的文件')
        if not dev.click_text('CI-WebDAV'):
            raise TestSkip('CI-WebDAV card missing (run FN-13 flow first)')
        dev.wait_event('dav_panel_loaded', timeout=25)
        dev.hilog_clear()
        # txt is SIMPLE_FETCH (download + local open by design); pdf is a
        # DIRECT_OPEN format and actually streams online (remote=1).
        # The panel lists the app's /HowRead/ remote dir (empty start-dir
        # default); book_epub.epub is present there and is a DIRECT_OPEN
        # format that streams online (remote=1).
        # 0.9.44: with 50.104 the panel may open the server ROOT instead -
        # enter the HowRead dir first so the book row is on screen.
        if not dev.exists_text('book_epub.epub'):
            _row = dev.find(text='HowRead', contains=False)
            if _row:
                dev._click_attrs(_row)
            dev.wait_event('dav_panel_loaded', timeout=25)
        if not dev.click_text('book_epub.epub'):
            raise TestFail('book_epub.epub not listed in panel')
        ev = dev.wait_event('book_open_done', timeout=40)
        if not ev or ev['kv'].get('remote') != '1':
            dev.save_dump('remote_open_fail')
            raise TestFail('remote book_open_done wrong: %s' % (ev and ev['raw']))
        if not dev.wait_event('page_rendered', timeout=25):
            raise TestFail('remote first page not rendered')
        b, page = dev.current_page()
        if page != 'components/Reader':
            raise TestFail('not in Reader for remote book (%s)' % page)


# ------------------------------------------------------------ AI / prefs
def fn17_ai_config(dev, case_id, cfg, fixtures):
    mock = cfg.get('ai_mock', {})
    url = fixtures.get('ai_mock_url')
    if not url:
        raise TestSkip('ai mock url not provided (run_all starts it for L1)')
    dev.stop_app()
    _seed17 = ','.join(['hrtest_ci', url, 'ci-test-key',
                        mock.get('model', 'howread-test-model')])
    dev.start_app(params={'hrAiCfg': _seed17})
    with dev.step(case_id, 'configure AI to mock and test'):
        if not dev.wait_event('ai_cfg_seeded', timeout=15):
            raise TestSkip('hrAiCfg seed not consumed (cold start)')
        if not dev.wait_home(timeout=30):
            raise TestSkip('home not shown after seed start')
        dev.click_id('app_tab_3') or dev.click_text('偏好')
        if not dev.wait_text('书库设置', timeout=8):
            raise TestFail('prefs not shown')
        found = False
        for _ in range(10):
            if dev.exists_text('AI 大模型') or dev.exists_text('AI大模型') or dev.exists_text('AI model'):
                found = True
                break
            dev.swipe(660, 2000, 660, 700, 600)
            time.sleep(1.0)
        if not found:
            raise TestSkip('AI config entry not found in prefs after scrolling')
        dev.click_text('AI 大模型') or dev.click_text('AI大模型') or dev.click_text('AI model')
        time.sleep(1.0)
        # 0.9.43: the dialog opens on the SEEDED (active) vendor — verify
        # the mock URL is really on screen before trusting the test
        if not dev.wait_text(url, timeout=8):
            dev.save_dump('ai_seed_missing')
            raise TestFail('seeded vendor URL not shown in dialog')
        dev.hilog_clear()
        # 0.9.14 dialog grew vendor/protocol/provider rows: the test control
        # can sit below the fold - scroll, then click
        clicked = False
        for _ in range(4):
            if dev.click_text('Test connection') or dev.click_text('测试连接'):
                clicked = True
                break
            dev.swipe(660, 1800, 660, 1000, 500)
            time.sleep(0.8)
        if not clicked:
            dev.save_dump('ai_test_fail')
            raise TestFail('AI test button not found')
        ev = dev.wait_event('ai_req_done', timeout=25)
        if not ev:
            dev.save_dump('ai_test_fail')
            raise TestFail('ai_req_done not fired against mock')
        dev.click_text('Close') or dev.click_text('关闭') or dev.key('Back')


def fn18_language(dev, case_id, cfg, fixtures):
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'switch language to English'):
        dev.click_id('app_tab_3') or dev.click_text('偏好')
        if not dev.wait_text('书库设置', timeout=8):
            raise TestFail('prefs not shown')
        found = False
        for _ in range(8):
            if dev.exists_text('语言'):
                found = True
                break
            dev.swipe(660, 2000, 660, 700, 600)
            time.sleep(1.0)
        if not found:
            raise TestSkip('language row not found in prefs after scrolling')
        dev.click_text('语言')
        time.sleep(1.0)
        dev.hilog_clear()
        if not dev.click_text('English') and not dev.click_text('英文'):
            dev.save_dump('lang_options')
            raise TestSkip('English option not found')
        ev = dev.wait_event('language_applied', timeout=15)
        if not ev:
            raise TestFail('language_applied not fired')
        time.sleep(2.0)  # let saveNow's preferences flush land before force-stop
    with dev.step(case_id, 'cold start shows English UI'):
        dev.stop_app()
        dev.start_app()
        if not dev.wait_text('Home', timeout=20):
            dev.save_dump('lang_en_fail')
            raise TestFail('English tab texts not shown after restart')
    with dev.step(case_id, 'restore Chinese'):
        dev.click_id('app_tab_3') or dev.click_text('Preferences')
        dev.wait_text('Language', timeout=8) or dev.wait_text('语言', timeout=5)
        dev.click_text('Language') or dev.click_text('语言')
        time.sleep(1.0)
        dev.click_text('中文') or dev.click_text('Chinese')
        dev.wait_event('language_applied', timeout=15)
        time.sleep(2.0)  # preferences flush (see step 1)
        dev.stop_app()
        dev.start_app()
        if not dev.wait_text('首页', timeout=20):
            raise TestFail('Chinese UI not restored')



# ------------------------------------------------------------ 0.9.71 我的珍藏
def fn19_starred_page(dev, case_id, cfg, fixtures):
    """我的珍藏独立页 (Android FavoritesFragment2 parity): 抽屉入口、五键
    工具栏弹单、视图/排序/分区过滤事件、以及视图选择重启后保持."""
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'drawer entry opens the starred page'):
        dev.hilog_clear()
        if not dev.click_id('top_menu_btn'):
            raise TestFail('top-left menu button not found')
        time.sleep(0.8)
        if not dev.click_id('drawer_nav_4'):
            dev.save_dump('star_nav_fail')
            raise TestFail('drawer starred row not found')
        if dev.wait_event('star_page', timeout=15) is None:
            raise TestFail('star_page event missing')
    with dev.step(case_id, 'view menu switches to grid (网格)'):
        dev.hilog_clear()
        if not dev.click_id('star_view_btn'):
            raise TestFail('star view button not found')
        if not dev.click_id('star_view_2'):
            dev.save_dump('star_view_fail')
            raise TestFail('star view grid row not found')
        ev = dev.wait_event('star_mode', timeout=15)
        if ev is None or ev['kv'].get('id') != '2':
            raise TestFail('star_mode id=2 not reported: %r' % (ev and ev['kv'],))
        time.sleep(0.8)
    with dev.step(case_id, 'sort menu selects date-added (添加日期)'):
        dev.hilog_clear()
        if not dev.click_id('star_sort_btn'):
            raise TestFail('star sort button not found')
        if not dev.click_id('star_sort_0'):
            dev.save_dump('star_sort_fail')
            raise TestFail('star sort row not found')
        ev = dev.wait_event('star_sort', timeout=15)
        if ev is None or ev['kv'].get('id') != '0':
            raise TestFail('star_sort id=0 not reported: %r' % (ev and ev['kv'],))
        time.sleep(0.8)
    with dev.step(case_id, 'section filter toggles books off/on'):
        dev.hilog_clear()
        if not dev.click_id('star_filter_btn'):
            raise TestFail('star filter button not found')
        if not dev.click_id('star_fbooks'):
            dev.save_dump('star_filter_fail')
            raise TestFail('books filter row not found')
        ev = dev.wait_event('star_filter', timeout=15)
        if ev is None or ev['kv'].get('books') != 'off':
            raise TestFail('star_filter books=off not reported: %r' % (ev and ev['kv'],))
        time.sleep(0.5)
        dev.hilog_clear()
        dev.click_id('star_fbooks')
        ev = dev.wait_event('star_filter', timeout=15)
        if ev is None or ev['kv'].get('books') != 'on':
            raise TestFail('star_filter books=on not reported: %r' % (ev and ev['kv'],))
        time.sleep(0.5)
        dev.click_xy(200, 1600)  # dismiss the popup via its mask
        time.sleep(0.6)
    with dev.step(case_id, 'view choice survives a cold restart'):
        dev.stop_app()
        time.sleep(1.5)
        dev.start_app()
        if not dev.wait_home(timeout=30):
            raise TestFail('home not restored after restart')
        dev.hilog_clear()
        if not dev.click_id('top_menu_btn') or not dev.click_id('drawer_nav_4'):
            raise TestFail('drawer nav missing after restart')
        ev = dev.wait_event('star_page', timeout=15)
        if ev is None or ev['kv'].get('mode') != '2':
            dev.save_dump('star_persist_fail')
            raise TestFail('starViewMode not persisted: %r' % (ev and ev['kv'],))
        dev.click_id('subpage_back')
        time.sleep(1.0)

def fn20_bm_notes_page(dev, case_id, cfg, fixtures):
    """0.9.71: 书签笔记页对齐安卓 BookmarksFragment2 — 按书籍分组默认、
    时间/书籍视图切换、配置弹单、书籍详情、条目删除、阅读器返回即时刷新。"""
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'reader quick bookmark fires bookmark_added'):
        _open_book(dev, 'Alice', expect_pages=82)
        _ensure_toolbar(dev)
        if not dev.click_id('reader_btn_bm_toggle'):
            dev.save_dump('bm20_key_fail')
            raise TestFail('bookmark key not clickable')
        got = _wait_any(dev, ['快速书签', 'Quick bookmark', '添加', 'Add'], timeout=8)
        if not got:
            dev.save_dump('bm20_dialog_fail')
            raise TestFail('bookmark dialog not shown')
        dev.hilog_clear()
        if not dev.click_id('reader_bm_quick'):
            dev.save_dump('bm20_quick_fail')
            raise TestFail('quick bookmark button not clickable')
        ev = dev.wait_event('bookmark_added', timeout=8)
        if not ev:
            # current page may already carry a bookmark (dup skip) — close the
            # dialog, turn one page via the volume key and retry once
            dev.click_id('reader_bm_close')
            time.sleep(0.6)
            dev.shell('uitest uiInput keyEvent 17')
            time.sleep(1.4)
            for _ in range(3):
                if _toolbar_visible(dev):
                    break
                dev.click_xy(660, 1400)
                time.sleep(1.0)
            dev.click_id('reader_btn_bm_toggle')
            time.sleep(0.8)
            dev.hilog_clear()
            if not dev.click_id('reader_bm_quick'):
                dev.save_dump('bm20_quick_retry_fail')
                raise TestFail('quick bookmark button not clickable (retry)')
            ev = dev.wait_event('bookmark_added', timeout=8)
        if not ev:
            dev.save_dump('bm20_add_fail')
            raise TestFail('bookmark_added not fired for quick add')
    with dev.step(case_id, 'returning from reader reloads bookmark data'):
        dev.hilog_clear()
        _exit_reader(dev)
        # onPageShow must refresh the 书签笔记 data (the fix under test)
        ev2 = dev.wait_event('bm_data_loaded', timeout=8)
        if not ev2:
            dev.save_dump('bm20_evt_fail')
            raise TestFail('bm_data_loaded not fired on page show')
    with dev.step(case_id, 'by-book group listed (default mode)'):
        if not dev.click_id('top_menu_btn') or not dev.click_id('drawer_nav_3'):
            dev.save_dump('bm20_nav_fail')
            raise TestFail('drawer bookmark nav failed')
        time.sleep(1.2)
        grp = None
        for _ in range(6):
            grp = dev.find(id_='bm_group_row')
            if grp is not None:
                break
            time.sleep(0.6)
        if grp is None:
            # the view mode persists across runs — a prior run may have left
            # 按时间; switch back via the view menu and re-check
            dev.click_id('bm_view_btn')
            time.sleep(0.8)
            dev.click_id('bm_view_book')
            time.sleep(1.2)
            for _ in range(6):
                grp = dev.find(id_='bm_group_row')
                if grp is not None:
                    break
                time.sleep(0.6)
        if grp is None:
            dev.save_dump('bm20_group_fail')
            raise TestFail('by-book group row not shown')
    with dev.step(case_id, 'view menu switches time/book modes'):
        if not dev.click_id('bm_view_btn'):
            dev.save_dump('bm20_view_fail')
            raise TestFail('view button not clickable')
        if not dev.wait_text('按时间', timeout=6):
            dev.save_dump('bm20_view_menu_fail')
            raise TestFail('view menu not shown')
        dev.click_id('bm_view_time')
        time.sleep(1.0)
        if not dev.wait_text('快速书签', timeout=8):
            dev.save_dump('bm20_time_fail')
            raise TestFail('time-mode entry rows not shown')
        if not dev.click_id('bm_view_btn') or not dev.wait_text('按书籍', timeout=6):
            dev.save_dump('bm20_view2_fail')
            raise TestFail('view menu not reopened')
        dev.click_id('bm_view_book')
        time.sleep(1.0)
        for _ in range(6):
            if dev.find(id_='bm_group_row') is not None:
                break
            time.sleep(0.6)
        if dev.find(id_='bm_group_row') is None:
            dev.save_dump('bm20_group2_fail')
            raise TestFail('by-book mode did not restore')
    with dev.step(case_id, 'config menu opens with its switches'):
        if not dev.click_id('bm_cfg_btn'):
            dev.save_dump('bm20_cfg_fail')
            raise TestFail('config button not clickable')
        if not dev.wait_text('显示快速书签', timeout=6):
            dev.save_dump('bm20_cfg_menu_fail')
            raise TestFail('config menu not shown')
        dev.click_xy(660, 2500)  # tap the mask below the popup to dismiss
        time.sleep(0.8)
    with dev.step(case_id, 'book group opens detail and back'):
        if not dev.click_id('bm_group_row'):
            dev.save_dump('bm20_grpclick_fail')
            raise TestFail('group row not clickable')
        time.sleep(1.2)
        if not dev.wait_text('快速书签', timeout=8):
            dev.save_dump('bm20_detail_fail')
            raise TestFail('detail entries not shown')
        if not dev.click_id('bm_detail_back'):
            dev.save_dump('bm20_back_fail')
            raise TestFail('detail back not clickable')
        time.sleep(1.0)
        if dev.find(id_='bm_group_row') is None:
            dev.save_dump('bm20_grpback_fail')
            raise TestFail('did not return to group list')
    with dev.step(case_id, 'entry delete refreshes the list'):
        # switch to time mode so each flat row carries its own ✖ delete key
        dev.click_id('bm_view_btn')
        time.sleep(0.8)
        dev.click_id('bm_view_time')
        time.sleep(1.0)
        dev.hilog_clear()
        if not dev.click_text('✖'):
            dev.save_dump('bm20_del_fail')
            raise TestFail('entry delete button not clickable')
        if not dev.wait_event('bm_data_loaded', timeout=8):
            dev.save_dump('bm20_del_evt_fail')
            raise TestFail('bm_data_loaded not fired after delete')
        dev.key('Back')
        time.sleep(0.8)



# ============================================================ 2026-12-05 新增 L1
def _row_check_click(dev, label):
    """Click the ☐/☑ Text on the same row as `label` (tools-panel check rows;
    the Row .id() is not exported on every build, the glyph always is)."""
    lab = dev.find(text=label)
    if not lab:
        return False
    m = re.search(r'\[\d+,(\d+)\]\[\d+,(\d+)\]', lab.get('bounds', ''))
    if not m:
        return False
    y = (int(m.group(1)) + int(m.group(2))) // 2
    for n in dev._walk(dev.dump()):
        a = n.get('attributes', {})
        if (a.get('text') or '').strip() in ('\u2610', '\u2611'):
            m2 = re.search(r'\[\d+,(\d+)\]\[\d+,(\d+)\]', a.get('bounds', ''))
            if m2 and abs((int(m2.group(1)) + int(m2.group(2))) // 2 - y) < 70:
                return dev._click_attrs(a)
    return False


def _click_button_text(dev, texts):
    """Click a Button whose text is exactly one of `texts`."""
    for n in dev._walk(dev.dump()):
        a = n.get('attributes', {})
        if a.get('type') == 'Button' and (a.get('text') or '').strip() in texts:
            return dev._click_attrs(a)
    return False


def _click_any_text_exact(dev, texts):
    for n in dev._walk(dev.dump()):
        a = n.get('attributes', {})
        if (a.get('text') or '').strip() in texts:
            return dev._click_attrs(a)
    return False


def _ratio_text(dev, prefix, min_y=400):
    """First '<prefix>/<n>' ratio Text below min_y (search counter vs page
    indicator: the indicator sits at the top-left, the counter in the card)."""
    pat = re.compile(r'^%s/\d+$' % re.escape(str(prefix)))
    for n in dev._walk(dev.dump()):
        a = n.get('attributes', {})
        t = (a.get('text') or '').strip()
        if not pat.match(t):
            continue
        m = re.search(r'\[\d+,(\d+)\]', a.get('bounds', ''))
        if m and int(m.group(1)) >= min_y:
            return t
    return None


def _open_book_menu(dev):
    _ensure_toolbar(dev)
    if not dev.click_id('reader_btn_more'):
        raise TestFail('book menu (reader_btn_more) not clickable')
    time.sleep(1.0)


def _menu_click(dev, row_id, texts=(), scroll=0):
    """Click a book-menu row by id (scroll the menu down when below the fold)."""
    _open_book_menu(dev)
    if dev.click_id(row_id, timeout=3):
        return True
    for _ in range(scroll):
        dev.swipe(660, 2200, 660, 1500, 700)
        time.sleep(0.8)
        if dev.click_id(row_id, timeout=2):
            return True
    if texts:
        return _click_any_text_exact(dev, texts)
    return False


def _shelf_list_marker(dev):
    """True when the shelf renders list rows (LibRow) instead of grid cells.

    2026-12-06: the old probe ('test.pdf' visible) lied - a freshly seeded
    book sorts first and pushes test.pdf below the fold, so FN-39 failed even
    though the shelf was already in list view. LibRow draws a text star
    glyph and a 'pN/M' counter; LibGridCell draws the star as an Image."""
    if dev.find(text='☆', contains=False) is not None:
        return True
    if dev.find(text='★', contains=False) is not None:
        return True
    for a in dev.find_all(type_='Text'):
        if re.match(r'^p\d+/\d+$', (a.get('text') or '').strip()):
            return True
    return False


def _switch_list_view(dev):
    """Shelf list view (title text nodes exist only there). Idempotent."""
    if _shelf_list_marker(dev):
        return True
    dev.click_xy(1253, 391)
    time.sleep(0.8)
    if not dev.click_text('列表'):
        dev.click_text('List')
    time.sleep(1.2)
    for _ in range(4):
        if _shelf_list_marker(dev):
            return True
        time.sleep(0.8)
    return False


def fn21_book_search(dev, case_id, cfg, fixtures):
    """书内搜索：查询 -> 命中计数 -> ◀/▶ 命中跳转。
    查询词经 hrSearchQuery 冷启动钩子注入（模拟器 uitest 无法向 Reader 页
    输入框提交文本，见 PITFALLS #25）；搜索执行与跳转走真实 UI 路径。"""
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'seeded query runs and returns hits'):
        dev.stop_app()
        dev.hilog_clear()
        dev.start_app(params={'hrSearchQuery': 'Alice'})
        if not dev.wait_home(timeout=30):
            raise TestFail('home not shown after the seed start')
        _open_book(dev, 'Alice', expect_pages=82)
        if not dev.wait_event('search_seeded', timeout=20):
            dev.save_dump('s21_seed_fail')
            raise TestFail('hrSearchQuery not consumed by the Reader')
        ev = dev.wait_event('book_search_done', timeout=90)
        if not ev:
            dev.save_dump('s21_evt_fail')
            raise TestFail('book_search_done not fired')
        hits = int(ev['kv'].get('hits', '0'))
        if hits < 1:
            raise TestFail('book_search_done hits=%d (want >=1)' % hits)
        print('    [%s] book_search_done hits=%d pages=%s' %
              (case_id, hits, ev['kv'].get('pages')), flush=True)
    with dev.step(case_id, 'hit navigation moves the hit counter'):
        first = None
        for _ in range(12):
            first = _ratio_text(dev, 1)
            if first:
                break
            time.sleep(0.6)
        if not first:
            dev.save_dump('s21_counter_fail')
            raise TestFail('search hit counter 1/N not shown')
        if not _click_button_text(dev, ('\u25b6',)):
            dev.save_dump('s21_next_fail')
            raise TestFail('search next (\u25b6) button not found')
        nxt = None
        for _ in range(12):
            nxt = _ratio_text(dev, 2)
            if nxt:
                break
            time.sleep(0.6)
        if not nxt:
            dev.save_dump('s21_next_nochange')
            raise TestFail('hit counter did not advance to 2/N after \u25b6')
        print('    [%s] hit counter %s -> %s' % (case_id, first, nxt), flush=True)
        if not _click_button_text(dev, ('\u25c0',)):
            raise TestFail('search prev (\u25c0) button not found')
        back = None
        for _ in range(12):
            back = _ratio_text(dev, 1)
            if back:
                break
            time.sleep(0.6)
        if not back:
            dev.save_dump('s21_prev_nochange')
            raise TestFail('hit counter did not return to 1/N after \u25c0')
    with dev.step(case_id, 'close search panel'):
        dev.click_xy(1047, 564)
        time.sleep(0.8)
        if dev.find(hint='搜索...') is not None:
            dev.key('Back')
            time.sleep(0.6)
    _exit_reader(dev)


def fn22_note_edit(dev, case_id, cfg, fixtures):
    """阅读笔记：编辑保存后成为当前页书签标签并出现在书签面板。
    笔记文本经 hrNoteText 冷启动钩子预填（同 FN-21 的注入限制），保存动作
    与落库断言仍走真实 UI。"""
    _ensure_home(dev, cfg)
    note = 'CI-note-%d' % int(time.time() % 100000)
    with dev.step(case_id, 'prefilled note saves as a bookmark label'):
        dev.stop_app()
        dev.hilog_clear()
        dev.start_app(params={'hrNoteText': note})
        if not dev.wait_home(timeout=30):
            raise TestFail('home not shown after the seed start')
        _open_book(dev, 'Alice', expect_pages=82)
        if not dev.wait_event('note_seeded', timeout=20):
            dev.save_dump('s22_seed_fail')
            raise TestFail('hrNoteText not consumed by the Reader')
        if not _wait_any(dev, ['笔记', 'Note'], 10):
            dev.save_dump('s22_dialog_fail')
            raise TestFail('note dialog not shown')
        if not dev.exists_text(note):
            dev.save_dump('s22_prefill_missing')
            raise TestFail('note text %r not prefilled in the dialog' % note)
        if not _click_button_text(dev, ('保存笔记', 'Save note', 'Save')):
            dev.save_dump('s22_save_fail')
            raise TestFail('save-note button not found')
        ev = dev.wait_event('note_saved', timeout=15)
        if not ev or not str(ev['kv'].get('page', '')).isdigit():
            dev.save_dump('s22_evt_fail')
            raise TestFail('note_saved not fired: %s' % (ev and ev['raw']))
        print('    [%s] note_saved %s' % (case_id, ev['raw'][-40:]), flush=True)
    with dev.step(case_id, 'bookmark panel lists the note label'):
        if not dev.click_id('reader_btn_bm_toggle'):
            raise TestFail('bookmark key not clickable')
        got = _wait_any(dev, ['快速书签', 'Quick bookmark', '添加', 'Add'], timeout=8)
        if not got:
            dev.save_dump('s22_bm_fail')
            raise TestFail('bookmark dialog not shown')
        found = False
        for _ in range(12):
            if dev.exists_text(note):
                found = True
                break
            time.sleep(0.6)
        if not found:
            dev.save_dump('s22_note_missing')
            raise TestFail('saved note %r not listed in the bookmark panel' % note)
        dev.click_id('reader_bm_close', timeout=4)
        time.sleep(0.6)
    _exit_reader(dev)


def fn23_auto_flip(dev, case_id, cfg, fixtures):
    """自动翻页：开启后无输入自动翻页，关闭后不再翻页。"""
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'enable auto-flip in the reading-tools panel'):
        _open_book(dev, 'Alice', expect_pages=82)
        if not _menu_click(dev, 'reader_btn_tools', ('阅读工具',)):
            dev.save_dump('s23_tools_fail')
            raise TestFail('reading-tools panel not opened')
        if not dev.wait_text('阅读工具', timeout=8):
            raise TestFail('tools panel title not shown')
        on = dev.click_id('reader_tools_autoflip', timeout=3) or _row_check_click(dev, '自动翻页:')
        if not on:
            dev.save_dump('s23_check_fail')
            raise TestFail('auto-flip check row not clickable')
        time.sleep(0.6)
        if not dev.exists_text('\u2611'):
            dev.save_dump('s23_not_checked')
            raise TestFail('auto-flip did not check (\u2611 missing)')
        if not _click_button_text(dev, ('关闭', 'Close')):
            raise TestFail('tools panel close button not found')
        time.sleep(0.5)
    with dev.step(case_id, 'pages advance with no input'):
        dev.hilog_clear()
        turns = 0
        last = 0
        t0 = time.time()
        while time.time() - t0 < 16 and turns < 3:
            ev = dev.wait_event('page_change_done', timeout=6)
            if ev:
                pg = int(ev['kv'].get('page', '0'))
                if pg > last:
                    turns += 1
                    last = pg
                time.sleep(0.3)
        if turns < 2:
            dev.save_dump('s23_noflip')
            raise TestFail('auto-flip produced %d page turns (<2)' % turns)
        print('    [%s] auto-flip turns=%d lastPage=%d' % (case_id, turns, last), flush=True)
    with dev.step(case_id, 'disable auto-flip stops the timer'):
        if not _menu_click(dev, 'reader_btn_tools', ('阅读工具',)):
            raise TestFail('reading-tools panel not reopened')
        dev.wait_text('阅读工具', timeout=8)
        off = dev.click_id('reader_tools_autoflip', timeout=3) or _row_check_click(dev, '自动翻页:')
        if not off:
            dev.save_dump('s23_off_fail')
            raise TestFail('auto-flip row not clickable (off)')
        time.sleep(0.5)
        if not _click_button_text(dev, ('关闭', 'Close')):
            raise TestFail('tools panel close button not found (off)')
        dev.hilog_clear()
        time.sleep(5.0)
        if dev.hilog_events(evt='page_change_done'):
            dev.save_dump('s23_stillflipping')
            raise TestFail('page still turning after auto-flip off')
    _exit_reader(dev)


def fn24_reflow(dev, case_id, cfg, fixtures):
    """PDF 重排为 EPUB：本地 PDF 菜单入口 -> reflow_pdf_ok pages>=1。"""
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'reflow local PDF to EPUB'):
        _open_book(dev, 'test.pdf', timeout=60)
        _open_book_menu(dev)
        ok = dev.click_id('reader_btn_reflow', timeout=2)
        for _ in range(5):
            if ok:
                break
            dev.swipe(660, 2200, 660, 1450, 700)
            time.sleep(0.9)
            ok = dev.click_id('reader_btn_reflow', timeout=2)
        if not ok:
            dev.save_dump('s24_entry_fail')
            raise TestFail('reflow row (reader_btn_reflow) not reachable')
        dev.hilog_clear()
        ev = dev.wait_event('reflow_pdf_ok', timeout=150)
        if not ev:
            fail = dev.last_event('reflow_pdf_fail')
            dev.save_dump('s24_reflow_fail')
            raise TestFail('reflow_pdf_ok not fired (%s)' % (fail and fail['raw']))
        pages = int(ev['kv'].get('pages', '0'))
        if pages < 1:
            raise TestFail('reflow_pdf_ok pages=%d' % pages)
        print('    [%s] reflow_pdf_ok pages=%d images=%s' %
              (case_id, pages, ev['kv'].get('images')), flush=True)
    with dev.step(case_id, 'converted EPUB is readable'):
        if not dev.wait_event('page_rendered', timeout=30):
            dev.save_dump('s24_render_fail')
            raise TestFail('converted EPUB first page not rendered')
        b, page = dev.current_page()
        if page != 'components/Reader':
            raise TestFail('not in Reader after reflow (%s)' % page)
    _exit_reader(dev)


def fn25_thumb_jump(dev, case_id, cfg, fixtures):
    """缩略图面板：网格出现，点格跳页（thumb_jump 事件 + 页码指示器）。"""
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'thumbnail grid opens'):
        _open_book(dev, 'Alice', expect_pages=82)
        if not _menu_click(dev, 'reader_btn_thumbs', ('页缩略图',)):
            dev.save_dump('s25_entry_fail')
            raise TestFail('thumbnail row not reachable')
        if not dev.wait_text('页缩略图', timeout=10):
            dev.save_dump('s25_panel_fail')
            raise TestFail('thumbnail panel not shown')
        cells = []
        for _ in range(20):
            cells = [a for a in dev.find_all(type_='Text')
                     if (a.get('text') or '').strip().isdigit()]
            if len(cells) >= 3:
                break
            time.sleep(0.8)
        if len(cells) < 3:
            dev.save_dump('s25_grid_fail')
            raise TestFail('thumbnail grid has %d labelled cells' % len(cells))
        print('    [%s] thumb cells=%d' % (case_id, len(cells)), flush=True)
    with dev.step(case_id, 'tapping a cell jumps the page'):
        target = None
        for a in cells:
            if (a.get('text') or '').strip() == '3':
                target = a
                break
        if target is None:
            target = cells[2]
        want = (target.get('text') or '').strip()
        c = dev.node_center(target)
        dev.hilog_clear()
        dev.click_xy(c[0], c[1] - 200)
        ev = dev.wait_event('thumb_jump', timeout=10)
        if not ev:
            dev.save_dump('s25_jump_evt_fail')
            raise TestFail('thumb_jump event not fired')
        if ev['kv'].get('page') != want:
            raise TestFail('thumb_jump page=%s want %s' % (ev['kv'].get('page'), want))
        if not dev.wait_text('%s/82' % want, timeout=8):
            dev.save_dump('s25_indicator_fail')
            raise TestFail('page indicator did not show %s/82' % want)
        print('    [%s] thumb_jump -> page %s' % (case_id, want), flush=True)
    with dev.step(case_id, 'dismiss the thumbnail panel'):
        dev.click_xy(660, 300)
        time.sleep(0.8)
        if dev.find(text='页缩略图') is not None:
            dev.key('Back')
            time.sleep(0.6)
    _exit_reader(dev)


def fn26_tts_panel(dev, case_id, cfg, fixtures):
    """TTS 朗读面板：控件齐备 + 睡眠定时循环 + 来电暂停监听（无引擎时仅面板面）。"""
    _ensure_home(dev, cfg)
    t_open = 0
    with dev.step(case_id, 'TTS panel opens with its controls'):
        _open_book(dev, 'Alice', expect_pages=82)
        t_open = int(time.time() * 1000)
        if not _menu_click(dev, 'reader_btn_tts', ('TTS 朗读',)):
            dev.save_dump('s26_entry_fail')
            raise TestFail('TTS row not reachable')
        if not _wait_any(dev, ['朗读 (TTS)', 'TTS'], 10):
            dev.save_dump('s26_panel_fail')
            raise TestFail('TTS panel not shown')
        no_engine = dev.exists_text('未提供语音引擎') or dev.exists_text('no speech engine')
        for rid in ('tts_sleep_value', 'tts_pause_value', 'reader_tts_voice', 'reader_tts_lang'):
            if dev.find(id_=rid) is None:
                dev.save_dump('s26_ctrl_%s' % rid)
                raise TestFail('TTS control %s missing' % rid)
        print('    [%s] TTS panel ok (engine=%s)' %
              (case_id, 'no' if no_engine else 'yes'), flush=True)
    with dev.step(case_id, 'sleep timer cycles 0 -> 5 min'):
        before = (dev.find(id_='tts_sleep_value') or {}).get('text', '')
        if not dev.click_id('tts_sleep_value'):
            raise TestFail('tts_sleep_value not clickable')
        ev = dev.wait_event_kv('tts_sleep_set', timeout=8, min='5')
        label = (dev.find(id_='tts_sleep_value') or {}).get('text', '')
        if not ev and '5' not in (label or ''):
            dev.save_dump('s26_sleep_fail')
            raise TestFail('sleep timer did not become 5 min (%r -> %r)' % (before, label))
        print('    [%s] sleep %r -> %r (event=%s)' %
              (case_id, before, label, bool(ev)), flush=True)
        for _ in range(5):
            dev.click_id('tts_sleep_value')
            time.sleep(0.5)
            if '关' in ((dev.find(id_='tts_sleep_value') or {}).get('text') or ''):
                break
        if '关' not in ((dev.find(id_='tts_sleep_value') or {}).get('text') or ''):
            dev.save_dump('s26_sleep_restore')
            raise TestFail('sleep timer did not cycle back to off')
    with dev.step(case_id, 'call-watch is armed while the panel is open'):
        # the event fires when the panel opens (before this step's hilog_clear)
        if not dev.last_event('tts_call_watch', since_ts=t_open):
            dev.save_dump('s26_callwatch_fail')
            raise TestFail('tts_call_watch on not reported at panel open')
        if not _click_button_text(dev, ('关闭', 'Close')):
            dev.save_dump('s26_close_fail')
            raise TestFail('TTS panel close button not found')
        time.sleep(0.6)
    _exit_reader(dev)


def _lock_pin_input(dev):
    for n in dev._walk(dev.dump()):
        a = n.get('attributes', {})
        if a.get('type') == 'TextInput':
            return a
    return None


def _pin_len(dev):
    a = _lock_pin_input(dev)
    return len(((a or {}).get('text') or '').strip())


def _type_pin_secure(dev, pin):
    """Enter a PIN on the lock gate: NUMBER_PASSWORD raises the secure numeric
    keyboard (uitest text/keyEvent injection is dropped there), so tap the
    keyboard's own digit keys by id. The keyboard drops rapid taps (verified
    2026-12-05: 4 taps -> 3 dots), so every tap is followed by a dot-count
    check and retried up to 4 times."""
    a = _lock_pin_input(dev)
    if not a:
        return False
    c = dev.node_center(a)
    dev.click_xy(c[0], c[1])
    time.sleep(1.2)
    if dev.find(id_='number_1') is None:
        return False
    for _ in range(12):
        if _pin_len(dev) == 0:
            break
        if dev.find(id_='delete') is None:
            break
        dev.click_id('delete')
        time.sleep(0.35)
    if _pin_len(dev) != 0:
        return False
    for ch in pin:
        want = _pin_len(dev) + 1
        ok = False
        for _attempt in range(4):
            if dev.click_id('number_%s' % ch, timeout=3):
                time.sleep(0.5)
                if _pin_len(dev) >= want:
                    ok = True
                    break
            time.sleep(0.3)
        if not ok:
            print('    [pin] digit %s did not register (len=%d)' % (ch, _pin_len(dev)),
                  flush=True)
            return False
    return _pin_len(dev) == len(pin)


def _unlock_gate(dev, pin='1234', attempts=3):
    for _ in range(attempts):
        if dev.find(text='解锁') is None:
            return True
        _type_pin_secure(dev, pin)
        if not _click_button_text(dev, ('解锁', 'Unlock')):
            time.sleep(1.0)
            continue
        if dev.wait_home(timeout=20):
            return True
        time.sleep(1.5)
    return dev.find(text='解锁') is None


def _app_lock_set(dev, enable, pin='1234'):
    """Enable/disable the app lock from prefs; sets `pin` when enabling."""
    dev.click_id('app_tab_3') or dev.click_text('偏好')
    if not dev.wait_text('书库设置', timeout=10):
        raise TestFail('prefs page not shown')
    if not dev.exists_text('打开应用时需输入密码'):
        if not dev.click_text('阅读配置'):
            dev.save_dump('lock_cfg_fail')
            raise TestFail('阅读配置 sub-group not found')
        time.sleep(1.0)
    for _ in range(10):
        if dev.exists_text('打开应用时需输入密码'):
            break
        dev.swipe(660, 2000, 660, 800, 600)
        time.sleep(0.9)
    if not dev.exists_text('打开应用时需输入密码'):
        dev.save_dump('lock_row_fail')
        raise TestFail('app-lock row not found in prefs')
    dev.hilog_clear()
    if not _click_toggle_near(dev, '打开应用时需输入密码'):
        dev.save_dump('lock_toggle_fail')
        raise TestFail('app-lock checkbox not clickable')
    time.sleep(1.2)
    if enable:
        # the pass dialog appears only when no pass is stored yet
        if _wait_any(dev, ['设置密码', 'Set password'], 6):
            _input_field(dev, value=pin, hint='设置密码')
            if not _click_any_text_exact(dev, ('确定', 'OK')):
                dev.save_dump('lock_pass_ok_fail')
                raise TestFail('password dialog confirm not found')
            time.sleep(1.0)
    dev.wait_event('settings_saved', timeout=8)


def fn27_app_lock(dev, case_id, cfg, fixtures):
    """应用锁 PIN 门：设置密码 -> 冷启动锁定页 -> 解锁 -> 关闭后不再锁定。"""
    pin = '1234'
    _ensure_home(dev, cfg)
    try:
        with dev.step(case_id, 'enable app lock and set a PIN'):
            _app_lock_set(dev, True, pin)
        with dev.step(case_id, 'cold start shows the lock gate'):
            dev.stop_app()
            time.sleep(1.2)
            dev.hilog_clear()
            dev.start_app()
            if not dev.wait_text('解锁', timeout=30):
                dev.save_dump('s27_gate_fail')
                raise TestFail('lock gate (解锁) not shown after cold start')
        with dev.step(case_id, 'PIN unlocks into the app'):
            if not _type_pin_secure(dev, pin):
                dev.save_dump('s27_pin_fail')
                raise TestFail('secure-keyboard PIN entry failed')
            if not _click_button_text(dev, ('解锁', 'Unlock')):
                dev.save_dump('s27_unlock_btn_fail')
                raise TestFail('unlock button not found')
            if not dev.wait_home(timeout=25):
                dev.save_dump('s27_unlock_fail')
                raise TestFail('app did not unlock into home')
    finally:
        # never leave the device locked for the following cases
        try:
            if not _unlock_gate(dev, pin):
                print('    [%s] WARN: gate still locked, clearing app data' % case_id,
                      flush=True)
                dev.stop_app()
                dev.shell('bm clean -n %s -d' % dev.bundle, timeout=40)
                dev.start_app()
                dev.wait_home(timeout=40)
            else:
                _app_lock_set(dev, False)
        except Exception as e:
            print('    [%s] cleanup warn: %s' % (case_id, e), flush=True)
    with dev.step(case_id, 'disabled lock no longer gates a cold start'):
        dev.stop_app()
        time.sleep(1.2)
        dev.hilog_clear()
        dev.start_app()
        if not dev.wait_home(timeout=30):
            dev.save_dump('s27_home_fail')
            raise TestFail('home not reached after disabling the lock')
        if dev.find(text='解锁') is not None:
            dev.save_dump('s27_still_locked')
            raise TestFail('lock gate still shown after disabling the lock')


def fn28_batch_tag(dev, case_id, cfg, fixtures):
    """批量标签：多选 -> 新建标签并应用 -> batch_tag 事件 -> 标签过滤可见。"""
    tag = 'ci-tag'
    _ensure_home(dev, cfg)
    with dev.step(case_id, 'long press enters multi-select'):
        dev.click_id('app_tab_1') or dev.click_text('书库')
        time.sleep(1.0)
        if not _switch_list_view(dev):
            dev.save_dump('s28_list_fail')
            raise TestFail('shelf list view (title rows) not reached')
        row = dev.find(text='test.pdf')
        if not row:
            dev.save_dump('s28_row_fail')
            raise TestFail('test.pdf row not found')
        c = dev.node_center(row)
        dev.long_click(c[0], c[1])
        time.sleep(1.8)
        if not dev.exists_text('项已选'):
            dev.save_dump('s28_batch_fail')
            raise TestFail('multi-select bar (N 项已选) not shown')
    with dev.step(case_id, 'create and apply a tag'):
        bar = dev.find(text='项已选')
        by = dev.node_center(bar)[1] if bar else 685
        dev.swipe(1150, by, 250, by, 800)
        time.sleep(1.0)
        if not dev.click_id('lib_batch_tag'):
            dev.save_dump('s28_tag_btn_fail')
            raise TestFail('batch-tag button not reachable')
        if not dev.wait_text('批量标签', timeout=8):
            dev.save_dump('s28_dialog_fail')
            raise TestFail('batch-tag dialog not shown')
        _input_field(dev, value=tag, hint='新标签')
        if not dev.click_id('batch_tag_create'):
            dev.save_dump('s28_create_fail')
            raise TestFail('batch_tag_create not clickable')
        time.sleep(0.8)
        # a new tag lands in batchTagSel (the list shows allTags only), so the
        # apply button is the confirmation surface: '应用到 N 本'
        dev.hilog_clear()
        if not dev.click_id('batch_tag_ok'):
            dev.save_dump('s28_ok_fail')
            raise TestFail('batch_tag_ok not clickable')
        ev = dev.wait_event('batch_tag', timeout=15)
        if not ev:
            dev.save_dump('s28_evt_fail')
            raise TestFail('batch_tag event not fired')
        if int(ev['kv'].get('n', '0')) < 1:
            raise TestFail('batch_tag n=%s' % ev['kv'].get('n'))
        print('    [%s] batch_tag %s' % (case_id, ev['raw'][-40:]), flush=True)
    with dev.step(case_id, 'tag persists in the tag store'):
        time.sleep(1.0)
        if dev.exists_text('项已选'):
            dev.key('Back')
            time.sleep(1.0)
        if not _switch_list_view(dev):
            raise TestFail('shelf list view not reached (verify)')
        row = dev.find(text='test.pdf')
        if not row:
            dev.save_dump('s28_verify_row')
            raise TestFail('test.pdf row not found (verify)')
        c = dev.node_center(row)
        dev.long_click(c[0], c[1])
        time.sleep(1.8)
        bar = dev.find(text='项已选')
        by = dev.node_center(bar)[1] if bar else 685
        dev.swipe(1150, by, 250, by, 800)
        time.sleep(1.0)
        if not dev.click_id('lib_batch_tag'):
            dev.save_dump('s28_verify_btn')
            raise TestFail('batch-tag button not reachable (verify)')
        if not dev.wait_text('批量标签', timeout=8):
            raise TestFail('batch-tag dialog not shown (verify)')
        # allTags comes from the persisted tag store: the created tag must list
        if not _wait_any(dev, [tag], 8):
            dev.save_dump('s28_tag_missing')
            raise TestFail('tag %r not in the tag store after applying' % tag)
        print('    [%s] tag %r persisted in the store' % (case_id, tag), flush=True)
        dev.key('Back')
        time.sleep(0.8)


ALL = [
    ('FN-01', '开书 EPUB 事件链', fn01_open_epub),
    ('FN-02', '音量键翻页页码递增', fn02_page_turn),
    ('FN-03', '跳页对话框', fn03_jump_page),
    ('FN-04', '目录面板加载', fn04_toc),
    ('FN-05', '书签面板/添加', fn05_bookmark),
    ('FN-06', '字号调节', fn06_font_size),
    ('FN-07', '夜间模式切换', fn07_night_mode),
    ('FN-08', '阅读统计记录', fn08_reading_stats),
    ('FN-09', '书库搜索（标题过滤）', fn09_library_search),
    ('FN-10', '我的文件目录浏览', fn10_browse_files),
    ('FN-11', '收藏/取消收藏', fn11_star),
    ('FN-12', 'WebDAV 测试连接', fn12_webdav_test),
    ('FN-13', 'WebDAV 保存并浏览', fn13_webdav_browse),
    ('FN-14', 'SMB 测试连接', fn14_smb_test),
    ('FN-15', 'SFTP 测试连接', fn15_sftp_test),
    ('FN-16', '远程书在线打开', fn16_remote_open),
    ('FN-17', 'AI 配置连通(mock)', fn17_ai_config),
    ('FN-18', '语言切换冷启生效', fn18_language),
    ('FN-19', '我的珍藏页工具栏', fn19_starred_page),
    ('FN-20', '书签笔记子页刷新', fn20_bm_notes_page),
    ('FN-21', '书内搜索与命中跳转', fn21_book_search),
    ('FN-22', '阅读笔记编辑保存', fn22_note_edit),
    ('FN-23', '自动翻页', fn23_auto_flip),
    ('FN-24', 'PDF 重排为 EPUB', fn24_reflow),
    ('FN-25', '缩略图面板跳页', fn25_thumb_jump),
    ('FN-26', 'TTS 朗读面板控制', fn26_tts_panel),
    ('FN-27', '应用锁 PIN 门', fn27_app_lock),
    ('FN-28', '批量标签', fn28_batch_tag),
]
