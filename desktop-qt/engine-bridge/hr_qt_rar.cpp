/* HowRead Qt CBR 解包桥（2026-12-03 复核修复）：
 *  - 动态宽度转换（B2-11：原 1024 定长忽略返回值 → 非 NUL 结尾栈越界读 UB）
 *  - 仅解出图片白名单条目（png/jpg/jpeg/gif/bmp/webp/tif/tiff），其余 RAR_SKIP
 *  - 跳过所有重定向条目（符号链接/junction/硬链接，RedirType != 0）
 *  - 路径穿越按路径分量判断（不再误杀 vol1..02.jpg）
 *  - 密码状态改为回调 UserData 传递（消除进程级 g_rarPw 粘性）
 *  - 加密 rar（无密码 UI）返回 4；未编 unrar 返回 100。
 */
#include "hr_bridge.h"

#if defined(HR_HAVE_UNRAR)
#include <windows.h> /* must precede dll.hpp (needs CALLBACK/LPARAM types) */
#include "dll.hpp"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>

static int CALLBACK rarPwCb(UINT msg, LPARAM lParam, LPARAM P1, LPARAM P2)
{
    (void)P1; (void)P2;
    /* UserData = int*（是否遇到密码请求）；只取消密码询问，其余消息继续 */
    if (msg == UCM_NEEDPASSWORD || msg == UCM_NEEDPASSWORDW)
    {
        if (lParam) *(int *)lParam = 1;
        return -1; /* 取消（无密码 UI） */
    }
    return 0;
}

static wchar_t *hr_rar_wide(const char *s)
{
    if (!s) return NULL;
    int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, NULL, 0);
    if (n <= 0) return NULL;
    wchar_t *w = (wchar_t *)malloc((size_t)n * sizeof(wchar_t));
    if (!w) return NULL;
    if (MultiByteToWideChar(CP_UTF8, 0, s, -1, w, n) <= 0) { free(w); return NULL; }
    return w;
}

/* 是否存在 ".." 路径分量（按 / 与 \ 切分） */
static int hr_rar_has_dotdot(const wchar_t *nm)
{
    const wchar_t *s = nm;
    while (s && *s)
    {
        const wchar_t *e = s;
        while (*e && *e != L'/' && *e != L'\\') ++e;
        if (e - s == 2 && s[0] == L'.' && s[1] == L'.') return 1;
        s = *e ? e + 1 : e;
    }
    return 0;
}

static int hr_rar_is_image(const wchar_t *nm)
{
    const wchar_t *dot = wcsrchr(nm, L'.');
    if (!dot || !dot[1]) return 0;
    static const wchar_t *const exts[] = {
        L"jpg", L"jpeg", L"png", L"gif", L"bmp", L"webp", L"tif", L"tiff"
    };
    for (size_t i = 0; i < sizeof(exts) / sizeof(exts[0]); ++i)
        if (_wcsicmp(dot + 1, exts[i]) == 0) return 1;
    return 0;
}

extern "C" int hr_qt_rar_extract(const char *rarPath, const char *destDir,
                                 char *outName, int outLen)
{
    if (!rarPath || !destDir) return 1;
    wchar_t *wsrc = hr_rar_wide(rarPath);
    wchar_t *wdst = hr_rar_wide(destDir);
    if (!wsrc || !wdst) { free(wsrc); free(wdst); return 1; }

    int rarPw = 0;
    RAROpenArchiveDataEx od;
    memset(&od, 0, sizeof od);
    od.ArcNameW = wsrc;
    od.OpenMode = RAR_OM_EXTRACT;
    od.Callback = rarPwCb;
    od.UserData = (LPARAM)&rarPw;
    HANDLE h = RAROpenArchiveEx(&od);
    if (!h || od.OpenResult != 0)
    {
        if (h) RARCloseArchive(h);
        free(wsrc);
        free(wdst);
        return 2;
    }
    int rc = 0, files = 0, lastRr = 0;
    RARHeaderDataEx hd;
    for (;;)
    {
        memset(&hd, 0, sizeof hd);
        const int rr = RARReadHeaderEx(h, &hd);
        if (rr != 0) { lastRr = rr; break; } /* ERAR_END_ARCHIVE 或错误 */
        const wchar_t *nm = hd.FileNameW;
        const int isDir = (hd.Flags & RHDF_DIRECTORY) != 0;
        const int bad = hr_rar_has_dotdot(nm) || nm[0] == L'/' || nm[0] == L'\\' ||
                        (nm[0] && nm[1] == L':') || hd.RedirType != 0;
        if (bad || isDir || !hr_rar_is_image(nm))
        {
            if (RARProcessFile(h, RAR_SKIP, NULL, NULL) != 0) { rc = 3; break; }
            continue;
        }
        if (files >= 5000)
        {
            if (RARProcessFile(h, RAR_SKIP, NULL, NULL) != 0) { rc = 3; break; }
            continue;
        }
        if (RARProcessFileW(h, RAR_EXTRACT, wdst, NULL) != 0)
        {
            if (rarPw) { rc = 4; break; } /* 加密 rar：整体失败 */
            continue; /* 单条目失败跳过 */
        }
        files++;
    }
    RARCloseArchive(h);
    free(wsrc);
    free(wdst);
    if (rc == 0 && files == 0) rc = rarPw ? 4 : 6;
    if (outName && outLen > 0)
        snprintf(outName, (size_t)outLen, rc == 0 ? "cbr" : "rr=%d files=%d", lastRr, files);
    return rc;
}
#else
extern "C" int hr_qt_rar_extract(const char *, const char *, char *, int)
{
    return 100; /* 未编 unrar（缺库自动降级） */
}
#endif
