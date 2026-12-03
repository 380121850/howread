/* HowRead Qt 分支 M0：引擎 C 桥接实现（渲染管线逐行复刻 DocumentHandle.render）。
 * v1.15.14（2026-12-03 复核修复）：
 *   ① g_glock 改为读写锁：ctx 级写操作（init/shutdown/set_css/defer_images）独占，
 *      全部 open/render/page_* / search/paragraphs/pdf 导出共享读锁，借 MuPDF fork 在
 *      open/layout/render 内读取共享 ctx->style->user_css 的窗口，消除 set_css 释放
 *      user_css 与并发解析的堆 UAF（B1-08）；同时闭合 t_ctx_get 无锁读 g_ctx 与
 *      hr_qt_shutdown 的竞态（B1-05）。
 *   ② hr_doc 引用计数：hr_qt_retain/hr_qt_release（B1-04），hr_qt_close 只释放句柄
 *      主引用；在飞 worker 由应用层 retain。
 *   ③ hr_qt_page_paragraphs：缓冲倍增/判空/NUL 预留（B1-01/B1-NEW-01）、CJK 取整码点
 *      （B1-NEW-07）。
 *   ④ PDF 高亮导出：本地文件走独立临时文档隔离（不污染 hd->fz），流式文档走注解回滚；
 *      quad 顶点序修正、pdf_drop_annot 配对、UTF-16 原子替换（B1-02/B1-03/B1-NEW-02/03）。
 *   ⑤ hr_qt_render 出参归零、宽度校验、fz_close_device 移出 fz_always（B1-06/B1-NEW-04）。
 *   ⑥ DJVU 四个入口全部纳入 dlock（B1-15）。
 *   ⑦ save_accel 唯一临时文件名 + UTF-16 Wide API 原子替换（B1-07/B1-NEW-05）。
 */
#include "hr_bridge.h"
#include "mupdf/fitz.h"
#include "mupdf/pdf.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <ctype.h>
#include <string.h>

#ifdef _WIN32
#define _WIN32_WINNT 0x0601
#include <windows.h>
/* MuPDF 官方配方=每个 FZ_LOCK_* 锁号一把独立互斥量（1.23.7 存在
 * GLYPHCACHE→FREETYPE 嵌套持锁，单锁映射=自锁死）。 */
static SRWLOCK g_fzlocks[FZ_LOCK_MAX];
static SRWLOCK g_glock = SRWLOCK_INIT;
static void hr_glock_r(void) { AcquireSRWLockShared(&g_glock); }
static void hr_glock_w(void) { AcquireSRWLockExclusive(&g_glock); }
static void hr_gunlock_r(void) { ReleaseSRWLockShared(&g_glock); }
static void hr_gunlock_w(void) { ReleaseSRWLockExclusive(&g_glock); }
static void hr_mupdf_lock(void *user, int lock)
{
	(void)user;
	if (lock < 0 || lock >= FZ_LOCK_MAX) lock = 0;
	AcquireSRWLockExclusive(&g_fzlocks[lock]);
}
static void hr_mupdf_unlock(void *user, int lock)
{
	(void)user;
	if (lock < 0 || lock >= FZ_LOCK_MAX) lock = 0;
	ReleaseSRWLockExclusive(&g_fzlocks[lock]);
}
static fz_locks_context g_lockcfg;
typedef SRWLOCK hr_mutex_t;
#define hr_mutex_init(p) InitializeSRWLock(p)
#define hr_mutex_lock(p) AcquireSRWLockExclusive(p)
#define hr_mutex_unlock(p) ReleaseSRWLockExclusive(p)
#define hr_mutex_destroy(p) ((void)(p))
typedef volatile LONG hr_atomic_int;
#define hr_atomic_init(p) (*(p) = 1)
#define hr_atomic_dec(p) InterlockedDecrement(p)
#define hr_atomic_cas(p, want, set) (InterlockedCompareExchange((p), (set), (want)) == (want))
#else
#include <pthread.h>
#include <unistd.h>
static pthread_mutex_t g_fzlocks[FZ_LOCK_MAX];
static pthread_rwlock_t g_glock = PTHREAD_RWLOCK_INITIALIZER;
static int g_fzlocks_ready = 0;
static void hr_glock_r(void) { pthread_rwlock_rdlock(&g_glock); }
static void hr_glock_w(void) { pthread_rwlock_wrlock(&g_glock); }
static void hr_gunlock_r(void) { pthread_rwlock_unlock(&g_glock); }
static void hr_gunlock_w(void) { pthread_rwlock_unlock(&g_glock); }
static void hr_mupdf_lock(void *user, int lock)
{
	(void)user;
	if (lock < 0 || lock >= FZ_LOCK_MAX) lock = 0;
	pthread_mutex_lock(&g_fzlocks[lock]);
}
static void hr_mupdf_unlock(void *user, int lock)
{
	(void)user;
	if (lock < 0 || lock >= FZ_LOCK_MAX) lock = 0;
	pthread_mutex_unlock(&g_fzlocks[lock]);
}
static fz_locks_context g_lockcfg;
typedef pthread_mutex_t hr_mutex_t;
#define hr_mutex_init(p) pthread_mutex_init((p), NULL)
#define hr_mutex_lock(p) pthread_mutex_lock(p)
#define hr_mutex_unlock(p) pthread_mutex_unlock(p)
#define hr_mutex_destroy(p) pthread_mutex_destroy(p)
typedef volatile int hr_atomic_int;
#define hr_atomic_init(p) (*(p) = 1)
#define hr_atomic_dec(p) __sync_sub_and_fetch((p), 1)
#define hr_atomic_cas(p, want, set) __sync_bool_compare_and_swap((p), (want), (set))
#endif

/* 来自 hr_sysfont.c（同 target）：与桌面现版同一套系统字体钩子 */
extern fz_font *hr_sysfont_generic(fz_context *ctx, const char *name, int bold, int italic, int needs_exact_metrics);
extern fz_font *hr_sysfont_cjk(fz_context *ctx, const char *name, int ordering, int serif);
extern fz_font *hr_sysfont_fallback(fz_context *ctx, int script, int language, int serif, int bold, int italic);

static fz_context *g_ctx = NULL;
/* 错误串线程局部（不同 doc 并发后全局缓冲会互踩） */
static __thread char g_err[1024] = {0};

static void hr_set_err(const char *m) { snprintf(g_err, sizeof g_err, "%s", m ? m : ""); }
const char *hr_qt_last_error(void) { return g_err; }
void hr_qt_free(void *p) { free(p); }

/* 每线程克隆上下文（共享 store/style/字体；错误栈线程独立）。调用方必须持
 * g_glock 读锁或写锁，保证 g_ctx 在本线程使用期间不被 shutdown 释放。 */
static fz_context *t_ctx_get(void)
{
	static __thread fz_context *tc = NULL;
	if (!tc)
	{
		if (!g_ctx) return NULL;
		tc = fz_clone_context(g_ctx);
	}
	return tc;
}

/* ---- 统一句柄（mupdf 文档 / DJVU 会话二选一） ---- */
struct hr_doc
{
	int isDjvu;
	fz_document *fz;
	void *dctx;
	void *ddoc;
	char *srcPath;      /* 本地源路径（PDF 高亮导出隔离用） */
	hr_atomic_int refs; /* 句柄引用计数（hr_qt_retain/release） */
	hr_mutex_t dlock;
};

static void dlock(void *docv) { hr_mutex_lock(&((struct hr_doc *)docv)->dlock); }
static void dunlock(void *docv) { hr_mutex_unlock(&((struct hr_doc *)docv)->dlock); }

/* DJVU 后端（hr_qt_djvu.c，同 target 内部符号，不走 .def 导出） */
void *hr_djv_create(void);
void *hr_djv_open(void *ctx, const char *path);
int hr_djv_count(void *doc);
int hr_djv_page_size(void *ctx, void *doc, int page, int *w, int *h);
int hr_djv_render(void *ctx, void *doc, int page, int width, unsigned int **outPx, int *outW, int *outH);
void hr_djv_release_doc(void *ctx, void *doc);
void hr_djv_release_ctx(void *ctx);

/* 扩展名小写比较（.djvu/.djv 判定；免 stricmp 平台差异） */
static int hr_ext_is(const char *path, const char *ext)
{
	size_t n = strlen(ext);
	const char *dot = strrchr(path, '.');
	if (!dot || strlen(dot + 1) != n) return 0;
	for (size_t i = 0; i < n; i++)
		if (tolower((unsigned char)dot[i + 1]) != (unsigned char)ext[i]) return 0;
	return 1;
}

static struct hr_doc *hr_doc_alloc(void)
{
	struct hr_doc *hd = (struct hr_doc *)calloc(1, sizeof *hd);
	if (!hd) return NULL;
	hr_mutex_init(&hd->dlock);
	hr_atomic_init(&hd->refs);
	return hd;
}

int hr_qt_init(void)
{
	hr_glock_w();
	if (g_ctx) { hr_gunlock_w(); return 0; }
#ifndef _WIN32
	if (!g_fzlocks_ready)
	{
		for (int i = 0; i < FZ_LOCK_MAX; i++) pthread_mutex_init(&g_fzlocks[i], NULL);
		g_fzlocks_ready = 1;
	}
#endif
	g_lockcfg.user = g_fzlocks;
	g_lockcfg.lock = hr_mupdf_lock;
	g_lockcfg.unlock = hr_mupdf_unlock;
	fz_context *ctx = fz_new_context(NULL, &g_lockcfg, FZ_STORE_UNLIMITED);
	if (!ctx) { hr_set_err("fz_new_context failed"); hr_gunlock_w(); return -1; }
	fz_try(ctx)
	{
		fz_register_document_handlers(ctx);
		fz_install_load_system_font_funcs(ctx, hr_sysfont_generic, hr_sysfont_cjk, hr_sysfont_fallback);
	}
	fz_catch(ctx)
	{
		hr_set_err(fz_caught_message(ctx));
		fz_drop_context(ctx);
		hr_gunlock_w();
		return -2;
	}
	g_ctx = ctx;
	hr_gunlock_w();
	return 0;
}

void hr_qt_shutdown(void)
{
	hr_glock_w(); /* 等待所有在飞读操作退出后再释放基上下文 */
	if (g_ctx) { fz_drop_context(g_ctx); g_ctx = NULL; }
	hr_gunlock_w();
}

void hr_qt_set_css(const char *css, int use_document_css)
{
	hr_glock_w();
	if (g_ctx)
	{
		fz_set_user_css(g_ctx, css ? css : "");
		fz_set_use_document_css(g_ctx, use_document_css != 0);
	}
	hr_gunlock_w();
}

void hr_qt_defer_images(int defer)
{
	hr_glock_w();
	if (g_ctx) fz_set_defer_html_images(g_ctx, defer != 0);
	hr_gunlock_w();
}

/* 句柄引用计数：0=失败（句柄已关闭） */
int hr_qt_retain(void *docv)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd) return 0;
	for (;;)
	{
		int r = (int)hd->refs;
		if (r <= 0) return 0;
		if (hr_atomic_cas(&hd->refs, r, r + 1)) return 1;
	}
}

/* 释放一个引用；最后一个引用负责真正销毁文档 */
void hr_qt_release(void *docv)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd) return;
	if (hr_atomic_dec(&hd->refs) > 0) return;
	/* 最后一个引用：独占引擎锁，确保没有并发 API 还在使用 hd */
	hr_glock_w();
	if (hd->isDjvu)
	{
		if (hd->ddoc) hr_djv_release_doc(hd->dctx, hd->ddoc);
		if (hd->dctx) hr_djv_release_ctx(hd->dctx);
	}
	else if (hd->fz)
	{
		fz_context *tc = t_ctx_get();
		if (tc)
		{
			dlock(hd);
			fz_drop_document(tc, hd->fz);
			dunlock(hd);
		}
		/* tc==NULL（已 shutdown）：无法安全 drop，接受泄漏而非崩溃 */
	}
	hr_gunlock_w();
	hr_mutex_destroy(&hd->dlock);
	free(hd->srcPath);
	free(hd);
}

void *hr_qt_open(const char *path)
{
	if (!path) { hr_set_err("bad args"); return NULL; }
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_set_err("not init"); hr_gunlock_r(); return NULL; }
	struct hr_doc *hd = hr_doc_alloc();
	if (!hd) { hr_set_err("oom"); hr_gunlock_r(); return NULL; }
	hd->srcPath = (char *)malloc(strlen(path) + 1);
	if (hd->srcPath) strcpy(hd->srcPath, path);
	if (hr_ext_is(path, "djvu") || hr_ext_is(path, "djv"))
	{
		hd->isDjvu = 1;
		hd->dctx = hr_djv_create();
		hd->ddoc = hd->dctx ? hr_djv_open(hd->dctx, path) : NULL;
		if (!hd->ddoc)
		{
			if (hd->dctx) hr_djv_release_ctx(hd->dctx);
			free(hd->srcPath);
			free(hd);
			hr_set_err("djvu open failed");
			hr_gunlock_r();
			return NULL;
		}
		hr_gunlock_r();
		return hd;
	}
	fz_document *doc = NULL;
	fz_try(tc)
		doc = fz_open_document(tc, path);
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		doc = NULL;
	}
	if (!doc)
	{
		free(hd->srcPath);
		free(hd);
		hr_gunlock_r();
		return NULL;
	}
	hd->fz = doc;
	hr_gunlock_r();
	return hd;
}

int hr_qt_count(void *docv)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd) return 0;
	hr_glock_r();
	int n = 0;
	if (hd->isDjvu)
	{
		dlock(docv);
		n = hr_djv_count(hd->ddoc);
		dunlock(docv);
	}
	else
	{
		fz_context *tc = t_ctx_get();
		if (tc)
		{
			dlock(docv);
			fz_try(tc)
				n = fz_count_pages(tc, hd->fz);
			fz_catch(tc)
			{
				hr_set_err(fz_caught_message(tc));
				n = 0;
			}
			dunlock(docv);
		}
	}
	hr_gunlock_r();
	return n;
}

int hr_qt_count_chapters(void *docv)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd) return 0;
	if (hd->isDjvu) return 1;
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	int n = 0;
	if (tc)
	{
		dlock(docv);
		fz_try(tc)
			n = fz_count_chapters(tc, hd->fz);
		fz_catch(tc)
		{
			hr_set_err(fz_caught_message(tc));
			n = 0;
		}
		dunlock(docv);
	}
	hr_gunlock_r();
	return n > 0 ? n : 1;
}

int hr_qt_count_pages_of(void *docv, int chapter)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd || hd->isDjvu) return 0;
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	int n = 0;
	if (tc)
	{
		dlock(docv);
		fz_try(tc)
			n = fz_count_chapter_pages(tc, hd->fz, chapter);
		fz_catch(tc)
		{
			hr_set_err(fz_caught_message(tc));
			n = 0;
		}
		dunlock(docv);
	}
	hr_gunlock_r();
	return n;
}

#ifdef _WIN32
/* UTF-8 → 宽字符串（堆分配，调用方 free）；失败返回 NULL */
static wchar_t *hr_utf8_to_wide(const char *s)
{
	if (!s) return NULL;
	int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, NULL, 0);
	if (n <= 0) return NULL;
	wchar_t *w = (wchar_t *)malloc((size_t)n * sizeof(wchar_t));
	if (!w) return NULL;
	if (MultiByteToWideChar(CP_UTF8, 0, s, -1, w, n) <= 0) { free(w); return NULL; }
	return w;
}

/* 宽字符 → UTF-8（堆分配，调用方 free） */
static char *hr_wide_to_utf8(const wchar_t *w)
{
	if (!w) return NULL;
	int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
	if (n <= 0) return NULL;
	char *s = (char *)malloc((size_t)n);
	if (!s) return NULL;
	if (WideCharToMultiByte(CP_UTF8, 0, w, -1, s, n, NULL, NULL) <= 0) { free(s); return NULL; }
	return s;
}

/* 原子替换（同卷 MoveFileExW；跨卷先复制到目标同目录再替换） */
static int hr_replace_file_utf8(const char *tmpUtf8, const char *destUtf8)
{
	wchar_t *wt = hr_utf8_to_wide(tmpUtf8);
	wchar_t *wd = hr_utf8_to_wide(destUtf8);
	if (!wt || !wd) { free(wt); free(wd); return 0; }
	int ok = MoveFileExW(wt, wd, MOVEFILE_REPLACE_EXISTING) ? 1 : 0;
	if (!ok && GetLastError() == ERROR_NOT_SAME_DEVICE)
	{
		wchar_t stage[MAX_PATH * 2];
		_snwprintf(stage, MAX_PATH * 2 - 1, L"%s.tmp.%lu", wd,
		           (unsigned long)GetCurrentProcessId());
		stage[MAX_PATH * 2 - 1] = 0;
		if (CopyFileW(wt, stage, FALSE))
		{
			ok = MoveFileExW(stage, wd, MOVEFILE_REPLACE_EXISTING) ? 1 : 0;
			if (!ok) DeleteFileW(stage);
		}
	}
	if (ok) DeleteFileW(wt);
	free(wt);
	free(wd);
	return ok;
}
#endif

/* 排版加速器保存（fz_save_accelerator；0=ok） */
int hr_qt_save_accel(void *docv, const char *accelPath)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd || hd->isDjvu || !accelPath || !accelPath[0]) return -1;
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_gunlock_r(); return -1; }
	static volatile long g_accel_seq = 0;
	int rc = -2;
#ifdef _WIN32
	wchar_t tmDir[MAX_PATH];
	DWORD tn = GetTempPathW(MAX_PATH, tmDir);
	if (tn == 0 || tn >= MAX_PATH) wcscpy(tmDir, L".\\");
	size_t tl = wcslen(tmDir);
	if (tl > 0 && tmDir[tl - 1] != L'\\' && tl + 1 < MAX_PATH) wcscat(tmDir, L"\\");
	wchar_t wtmp[MAX_PATH * 2];
	_snwprintf(wtmp, MAX_PATH * 2 - 1, L"%shr_accel_%lu_%lu_%ld.tmp", tmDir,
	           (unsigned long)GetCurrentProcessId(), (unsigned long)GetCurrentThreadId(),
	           (long)InterlockedIncrement((volatile LONG *)&g_accel_seq));
	wtmp[MAX_PATH * 2 - 1] = 0;
	char *tmpUtf8 = hr_wide_to_utf8(wtmp);
	if (!tmpUtf8) { hr_set_err("accel tmp path failed"); hr_gunlock_r(); return -3; }
	dlock(docv);
	fz_try(tc)
		fz_save_accelerator(tc, hd->fz, tmpUtf8);
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		rc = -3;
	}
	dunlock(docv);
	if (rc == 0)
	{
		rc = hr_replace_file_utf8(tmpUtf8, accelPath) ? 0 : -4;
		if (rc != 0) DeleteFileW(wtmp);
	}
	free(tmpUtf8);
#else
	char tm[520], tmp[1100];
	const char *td = getenv("TMPDIR");
	snprintf(tm, sizeof tm, "%s", (td && td[0]) ? td : "/tmp");
	size_t tl = strlen(tm);
	const long seq = __sync_add_and_fetch(&g_accel_seq, 1);
	snprintf(tmp, sizeof tmp, "%shr_accel_%u_%ld.tmp", tm, (unsigned)getpid(), seq);
	dlock(docv);
	fz_try(tc)
		fz_save_accelerator(tc, hd->fz, tmp);
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		rc = -3;
	}
	dunlock(docv);
	if (rc == 0)
	{
		if (rename(tmp, accelPath) != 0) rc = -4;
		if (rc != 0) unlink(tmp);
	}
	(void)tl;
#endif
	hr_gunlock_r();
	return rc;
}

void *hr_qt_open_accel(const char *path, const char *accelPath)
{
	if (!path || !accelPath) { hr_set_err("bad args"); return NULL; }
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_set_err("not init"); hr_gunlock_r(); return NULL; }
	struct hr_doc *hd = hr_doc_alloc();
	if (!hd) { hr_set_err("oom"); hr_gunlock_r(); return NULL; }
	hd->srcPath = (char *)malloc(strlen(path) + 1);
	if (hd->srcPath) strcpy(hd->srcPath, path);
	fz_document *doc = NULL;
	fz_try(tc)
		doc = fz_open_accelerated_document(tc, path, accelPath);
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		doc = NULL;
	}
	if (!doc)
	{
		free(hd->srcPath);
		free(hd);
		hr_gunlock_r();
		return NULL;
	}
	hd->fz = doc;
	hr_gunlock_r();
	return hd;
}

int hr_qt_layout(void *docv, float w, float h, float em)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd) return -1;
	if (hd->isDjvu) return 0;
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_gunlock_r(); return -1; }
	int rc = 0;
	dlock(docv);
	fz_try(tc)
		fz_layout_document(tc, hd->fz, w, h, em);
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		rc = -2;
	}
	dunlock(docv);
	hr_gunlock_r();
	return rc;
}

/* 输出变换查表（0..255 → 变换后值；恒等变换不建表走 memcpy） */
static void hr_build_lut(int mode, int tint, unsigned char *lr, unsigned char *lg, unsigned char *lb)
{
	for (int v = 0; v < 256; v++)
	{
		int r = v, g = v, b = v;
		if (mode == 2) { r = 255 - r; g = 255 - g; b = 255 - b; }
		else if (tint != 0)
		{
			int tr = (tint >> 16) & 255, tg = (tint >> 8) & 255, tb2 = tint & 255;
			r = r * tr / 255; g = g * tg / 255; b = b * tb2 / 255;
		}
		lr[v] = (unsigned char)r; lg[v] = (unsigned char)g; lb[v] = (unsigned char)b;
	}
}

int hr_qt_render(void *docv, int page, int width, int mode, int tint,
                 int *outW, int *outH, unsigned char **outRGB)
{
	if (!docv || !outW || !outH || !outRGB) return -1;
	*outW = 0; *outH = 0; *outRGB = NULL;
	if (width < 1) { hr_set_err("invalid width"); return -1; }
	struct hr_doc *hd = (struct hr_doc *)docv;
	hr_glock_r();
	if (hd->isDjvu)
	{
		unsigned int *px = NULL;
		int w = 0, h = 0;
		dlock(docv);
		const int drc = hr_djv_render(hd->dctx, hd->ddoc, page, width, &px, &w, &h);
		dunlock(docv);
		if (drc != 0 || !px || w <= 0 || h <= 0)
		{
			hr_set_err("djvu render failed");
			if (px) free(px);
			hr_gunlock_r();
			return -2;
		}
		unsigned char *buf = (unsigned char *)malloc((size_t)w * (size_t)h * 3);
		if (!buf) { free(px); hr_gunlock_r(); return -3; }
		const int identity = (mode != 2) && (tint == 0 || tint == 0xFFFFFF);
		unsigned char lr[256], lg[256], lb[256];
		if (!identity) hr_build_lut(mode, tint, lr, lg, lb);
		for (long long i = 0; i < (long long)w * h; i++)
		{
			unsigned int c = px[i];
			int r = (int)((c >> 16) & 255), g = (int)((c >> 8) & 255), b = (int)(c & 255);
			if (identity)
			{
				buf[i * 3] = (unsigned char)r; buf[i * 3 + 1] = (unsigned char)g; buf[i * 3 + 2] = (unsigned char)b;
			}
			else
			{
				buf[i * 3] = lr[r]; buf[i * 3 + 1] = lg[g]; buf[i * 3 + 2] = lb[b];
			}
		}
		free(px);
		*outW = w; *outH = h; *outRGB = buf;
		hr_gunlock_r();
		return 0;
	}
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_gunlock_r(); return -1; }
	fz_page *p = NULL;
	fz_pixmap *pm = NULL;
	fz_device *dev = NULL;
	unsigned char *buf = NULL;
	int rc = 0;
	dlock(docv);
	fz_var(p); fz_var(pm); fz_var(dev); fz_var(buf);
	fz_try(tc)
	{
		p = fz_load_page(tc, hd->fz, page);
		fz_rect b = fz_bound_page(tc, p);
		float pw = b.x1 - b.x0, ph = b.y1 - b.y0;
		if (pw < 1.0f) pw = 1.0f;
		if (ph < 1.0f) ph = 1.0f;
		float scale = width / pw;
		if (scale < 1e-4f) scale = 1e-4f;
		if ((pw * scale) * (ph * scale) > 40000000.0f)
			scale *= sqrtf(40000000.0f / ((pw * scale) * (ph * scale)));
		fz_matrix ctm = fz_scale(scale, scale);
		fz_rect tb = fz_transform_rect(b, ctm);
		fz_irect ir = fz_round_rect(tb);
		const int iw = ir.x1 - ir.x0, ih = ir.y1 - ir.y0;
		if (iw <= 0 || ih <= 0) fz_throw(tc, FZ_ERROR_GENERIC, "empty page bbox");
		pm = fz_new_pixmap_with_bbox(tc, fz_device_rgb(tc), ir, NULL, 0);
		fz_clear_pixmap_with_value(tc, pm, 0xff);
		dev = fz_new_draw_device(tc, ctm, pm);
		fz_run_page(tc, p, dev, fz_identity, NULL);
		fz_close_device(tc, dev);
		int w = pm->w, h = pm->h, n = pm->n;
		if (w <= 0 || h <= 0) fz_throw(tc, FZ_ERROR_GENERIC, "empty pixmap");
		buf = (unsigned char *)malloc((size_t)w * (size_t)h * 3);
		if (!buf) fz_throw(tc, FZ_ERROR_MEMORY, "oom");
		const int identity = (mode != 2) && (tint == 0 || tint == 0xFFFFFF);
		unsigned char lr[256], lg[256], lb[256];
		if (!identity) hr_build_lut(mode, tint, lr, lg, lb);
		for (int y = 0; y < h; y++)
		{
			const unsigned char *s = pm->samples + (size_t)y * pm->stride;
			unsigned char *d = buf + (size_t)y * w * 3;
			if (identity)
			{
				memcpy(d, s, (size_t)w * 3);
			}
			else
			{
				for (int x = 0; x < w; x++)
				{
					d[x * 3] = lr[s[x * n]];
					d[x * 3 + 1] = lg[s[x * n + 1]];
					d[x * 3 + 2] = lb[s[x * n + 2]];
				}
			}
		}
		*outW = w; *outH = h; *outRGB = buf; buf = NULL;
	}
	fz_always(tc)
	{
		if (dev) fz_drop_device(tc, dev);
		if (pm) fz_drop_pixmap(tc, pm);
		if (p) fz_drop_page(tc, p);
	}
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		rc = -2;
	}
	dunlock(docv);
	if (buf) free(buf);
	hr_gunlock_r();
	return rc;
}

void hr_qt_close(void *docv)
{
	hr_qt_release(docv);
}

/* ---- M1 起新增 ---- */

struct hr_outline_ctx
{
	hr_outline_cb cb;
	void *ud;
	int stopped;
};

static int hr_outline_walk(fz_context *ctx, fz_document *doc, fz_outline *o, int level,
                           struct hr_outline_ctx *oc)
{
	int n = 0;
	for (; o && !oc->stopped; o = o->next)
	{
		int page = -1;
		if (o->uri && o->uri[0])
		{
			fz_location loc = { -1, -1 };
			float xp = 0, yp = 0;
			fz_try(ctx)
				loc = fz_resolve_link(ctx, doc, o->uri, &xp, &yp);
			fz_catch(ctx) { loc.page = -1; }
			if (loc.page >= 0)
			{
				fz_try(ctx)
					page = fz_page_number_from_location(ctx, doc, loc);
				fz_catch(ctx) { page = -1; }
			}
		}
		else if (o->page.chapter == 0 && o->page.page >= 0)
		{
			page = o->page.page;
		}
		if (oc->cb(oc->ud, level, o->title ? o->title : "", page) == 0)
		{
			oc->stopped = 1;
			return n;
		}
		n++;
		if (o->down && !oc->stopped) n += hr_outline_walk(ctx, doc, o->down, level + 1, oc);
	}
	return n;
}

int hr_qt_outline(void *docv, hr_outline_cb cb, void *ud)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd || !cb) return 0;
	if (hd->isDjvu) return 0;
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	int n = 0;
	if (tc)
	{
		fz_outline *ol = NULL;
		struct hr_outline_ctx oc = { cb, ud, 0 };
		dlock(docv);
		fz_var(ol);
		fz_try(tc)
		{
			ol = fz_load_outline(tc, hd->fz);
			if (ol) n = hr_outline_walk(tc, hd->fz, ol, 0, &oc);
		}
		fz_always(tc)
		{
			if (ol) fz_drop_outline(tc, ol);
		}
		fz_catch(tc)
		{
			hr_set_err(fz_caught_message(tc));
		}
		dunlock(docv);
	}
	hr_gunlock_r();
	return n;
}

int hr_qt_page_size(void *docv, int page, float *w, float *h)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd || !w || !h) return -1;
	hr_glock_r();
	if (hd->isDjvu)
	{
		int pw = 0, ph = 0;
		dlock(docv);
		const int rc = hr_djv_page_size(hd->dctx, hd->ddoc, page, &pw, &ph);
		dunlock(docv);
		if (rc != 0) { hr_gunlock_r(); return -2; }
		*w = (float)pw; *h = (float)ph;
		hr_gunlock_r();
		return 0;
	}
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_gunlock_r(); return -1; }
	fz_page *p = NULL;
	int rc = 0;
	dlock(docv);
	fz_var(p);
	fz_try(tc)
	{
		p = fz_load_page(tc, hd->fz, page);
		fz_rect b = fz_bound_page(tc, p);
		*w = b.x1 - b.x0;
		*h = b.y1 - b.y0;
	}
	fz_always(tc)
	{
		if (p) fz_drop_page(tc, p);
	}
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		rc = -2;
	}
	dunlock(docv);
	hr_gunlock_r();
	return rc;
}

const char *hr_qt_meta(void *docv, int key)
{
	static __thread char buf[512];
	buf[0] = 0;
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd || hd->isDjvu) return buf;
	const char *k = (key == 0) ? "info:Title" : (key == 1) ? "info:Author" : NULL;
	if (!k) return buf;
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	if (tc)
	{
		dlock(docv);
		fz_try(tc)
		{
			char tmp[512] = {0};
			int n = fz_lookup_metadata(tc, hd->fz, k, tmp, (int)sizeof tmp);
			if (n > 0) snprintf(buf, sizeof buf, "%s", tmp);
		}
		fz_catch(tc) { buf[0] = 0; }
		dunlock(docv);
	}
	hr_gunlock_r();
	return buf;
}

/* ---- M3 远程流式打开 ---- */

struct hr_stream_state
{
	hr_stream_read cb;
	void *ud;
	long long size;
	long long pos;
	unsigned char *bp;
	int cap;
};

static int hr_stream_next(fz_context *ctx, fz_stream *stm, size_t max)
{
	struct hr_stream_state *s = (struct hr_stream_state *)stm->state;
	if (s->pos >= s->size) return EOF;
	if (max > (size_t)s->cap) max = (size_t)s->cap;
	if (max > (size_t)(s->size - s->pos)) max = (size_t)(s->size - s->pos);
	if (max == 0) return EOF;
	int n = s->cb(s->ud, s->pos, s->bp, (int)max);
	if (n < 0) fz_throw(ctx, FZ_ERROR_GENERIC, "stream read failed");
	if (n == 0) return EOF;
	if (n > (int)max) n = (int)max; /* 防御违约回调 */
	stm->rp = s->bp;
	stm->wp = s->bp + n;
	s->pos += n;
	stm->pos += n;
	return *stm->rp++;
}

static void hr_stream_seek(fz_context *ctx, fz_stream *stm, int64_t offset, int whence)
{
	struct hr_stream_state *s = (struct hr_stream_state *)stm->state;
	switch (whence)
	{
	case SEEK_SET: s->pos = offset; break;
	case SEEK_CUR: s->pos += offset; break;
	case SEEK_END: s->pos = s->size + offset; break;
	default: break;
	}
	if (s->pos < 0) s->pos = 0;
	if (s->pos > s->size) s->pos = s->size;
	stm->pos = s->pos;
	stm->rp = NULL;
	stm->wp = NULL;
	stm->avail = 0;
	stm->eof = 0;
}

static void hr_stream_drop(fz_context *ctx, void *state)
{
	struct hr_stream_state *s = (struct hr_stream_state *)state;
	if (s) free(s->bp);
	free(state);
}

void *hr_qt_open_stream(const char *magic, long long size, hr_stream_read cb, void *ud)
{
	if (!magic || !cb || size <= 0) { hr_set_err("open_stream: bad args"); return NULL; }
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_set_err("open_stream: not init"); hr_gunlock_r(); return NULL; }
	struct hr_doc *hd = hr_doc_alloc();
	if (!hd) { hr_set_err("open_stream: oom"); hr_gunlock_r(); return NULL; }
	struct hr_stream_state *s = (struct hr_stream_state *)malloc(sizeof *s);
	if (!s) { free(hd); hr_set_err("open_stream: oom"); hr_gunlock_r(); return NULL; }
	s->cb = cb; s->ud = ud; s->size = size; s->pos = 0;
	s->cap = 4096;
	s->bp = (unsigned char *)malloc(s->cap);
	if (!s->bp) { free(s); free(hd); hr_set_err("open_stream: oom2"); hr_gunlock_r(); return NULL; }
	fz_stream *stm = NULL;
	fz_document *doc = NULL;
	fz_var(stm);
	fz_try(tc)
	{
		stm = fz_new_stream(tc, s, hr_stream_next, hr_stream_drop);
		stm->seek = hr_stream_seek;
		doc = fz_open_document_with_stream(tc, magic, stm);
	}
	fz_always(tc)
	{
		if (stm) fz_drop_stream(tc, stm);
	}
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		doc = NULL;
	}
	if (!doc) { free(hd); hr_gunlock_r(); return NULL; }
	hd->fz = doc;
	hr_gunlock_r();
	return hd;
}

/* ---- M4 划词 / 搜索 / 段落 / PDF 注解 ---- */

static int hr_is_cjk_cp(unsigned int cp)
{
	return (cp >= 0x2E80 && cp <= 0x9FFF) || (cp >= 0x3000 && cp <= 0x30FF) ||
		   (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0xFF00 && cp <= 0xFFEF);
}

static int hr_put_utf8(char *buf, unsigned int cp)
{
	if (cp < 0x80) { buf[0] = (char)cp; return 1; }
	if (cp < 0x800) { buf[0] = (char)(0xC0 | (cp >> 6)); buf[1] = (char)(0x80 | (cp & 63)); return 2; }
	if (cp < 0x10000)
	{
		buf[0] = (char)(0xE0 | (cp >> 12));
		buf[1] = (char)(0x80 | ((cp >> 6) & 63));
		buf[2] = (char)(0x80 | (cp & 63));
		return 3;
	}
	buf[0] = (char)(0xF0 | (cp >> 18));
	buf[1] = (char)(0x80 | ((cp >> 12) & 63));
	buf[2] = (char)(0x80 | ((cp >> 6) & 63));
	buf[3] = (char)(0x80 | (cp & 63));
	return 4;
}

/* 倍增保证 cap >= need；失败返回 0 且不覆盖原指针 */
static int hr_buf_ensure(char **pbuf, size_t *pcap, size_t need)
{
	if (need <= *pcap) return 1;
	size_t ncap = *pcap ? *pcap : 256;
	while (ncap < need)
	{
		if (ncap > ((size_t)-1) / 2) return 0;
		ncap *= 2;
	}
	char *nb = (char *)realloc(*pbuf, ncap);
	if (!nb) return 0;
	*pbuf = nb;
	*pcap = ncap;
	return 1;
}

static int hr_stext_fill(fz_context *ctx, fz_document *docv, int page, fz_stext_page **outSt,
                         fz_page **outPage)
{
	fz_page *p = NULL;
	fz_stext_page *st = NULL;
	fz_device *dev = NULL;
	fz_var(p); fz_var(st); fz_var(dev);
	fz_try(ctx)
	{
		p = fz_load_page(ctx, docv, page);
		st = fz_new_stext_page(ctx, fz_bound_page(ctx, p));
		dev = fz_new_stext_device(ctx, st, NULL);
		fz_run_page(ctx, p, dev, fz_identity, NULL);
		fz_close_device(ctx, dev);
		*outSt = st; st = NULL;
		*outPage = p; p = NULL;
	}
	fz_always(ctx)
	{
		if (dev) fz_drop_device(ctx, dev);
		if (st) fz_drop_stext_page(ctx, st);
		if (p) fz_drop_page(ctx, p);
	}
	fz_catch(ctx)
		fz_rethrow(ctx);
	return 0;
}

int hr_qt_selection(void *docv, int page, float ax, float ay, float bx, float by,
                    int snap, char **outText, float **outRects, int *outRectN)
{
	if (!docv || !outText || !outRects || !outRectN) return -1;
	*outText = NULL; *outRects = NULL; *outRectN = 0;
	struct hr_doc *hd = (struct hr_doc *)docv;
	hr_glock_r();
	if (hd->isDjvu)
	{
		*outText = (char *)calloc(1, 1);
		hr_gunlock_r();
		return *outText ? 0 : -3;
	}
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_gunlock_r(); return -1; }
	fz_page *p = NULL;
	fz_stext_page *st = NULL;
	fz_quad *qs = NULL;
	char *text = NULL;
	float *rects = NULL;
	int rn = 0, rc = 0;
	dlock(docv);
	fz_var(p); fz_var(st); fz_var(qs); fz_var(text); fz_var(rects);
	fz_try(tc)
	{
		hr_stext_fill(tc, hd->fz, page, &st, &p);
		fz_point a = { ax, ay }, b = { bx, by };
		if (snap)
			fz_snap_selection(tc, st, &a, &b, FZ_SELECT_WORDS);
		char *sel = fz_copy_selection(tc, st, a, b, 1);
		text = (char *)calloc(1, 1);
		if (!text) { if (sel) fz_free(tc, sel); fz_throw(tc, FZ_ERROR_MEMORY, "oom"); }
		if (sel)
		{
			size_t sl = strlen(sel);
			char *nt = (char *)malloc(sl + 1);
			if (!nt) { fz_free(tc, sel); fz_throw(tc, FZ_ERROR_MEMORY, "oom"); }
			memcpy(nt, sel, sl + 1);
			free(text);
			text = nt;
			fz_free(tc, sel);
		}
		{
			int qcap = 512, qn = 0;
			qs = (fz_quad *)malloc(sizeof(fz_quad) * (size_t)qcap);
			if (!qs) fz_throw(tc, FZ_ERROR_MEMORY, "oom");
			for (;;)
			{
				qn = fz_highlight_selection(tc, st, a, b, qs, qcap);
				if (qn < qcap || qcap >= 65536) break;
				int ncap = qcap * 2;
				fz_quad *qs2 = (fz_quad *)realloc(qs, sizeof(fz_quad) * (size_t)ncap);
				if (!qs2) break;
				qs = qs2;
				qcap = ncap;
			}
			if (qn > 0)
			{
				rects = (float *)malloc(sizeof(float) * 4 * (size_t)qn);
				if (rects)
				{
					for (int i = 0; i < qn; i++)
					{
						rects[i * 4 + 0] = qs[i].ul.x;
						rects[i * 4 + 1] = qs[i].ul.y;
						rects[i * 4 + 2] = qs[i].lr.x;
						rects[i * 4 + 3] = qs[i].lr.y;
					}
					rn = qn;
				}
			}
		}
		*outText = text; text = NULL;
		*outRects = rects; rects = NULL;
		*outRectN = rn;
	}
	fz_always(tc)
	{
		if (st) fz_drop_stext_page(tc, st);
		if (p) fz_drop_page(tc, p);
		if (qs) free(qs);
		if (text) free(text);
		if (rects) free(rects);
	}
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		rc = -2;
	}
	dunlock(docv);
	hr_gunlock_r();
	return rc;
}

int hr_qt_page_box(void *docv, int page, float box[4])
{
	if (!docv || !box) return -1;
	struct hr_doc *hd = (struct hr_doc *)docv;
	hr_glock_r();
	if (hd->isDjvu) { box[0] = box[1] = box[2] = box[3] = 0; hr_gunlock_r(); return -1; }
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_gunlock_r(); return -1; }
	fz_page *p = NULL;
	int rc = 0;
	dlock(docv);
	fz_var(p);
	fz_try(tc)
	{
		p = fz_load_page(tc, hd->fz, page);
		fz_rect b = fz_bound_page(tc, p);
		box[0] = b.x0; box[1] = b.y0; box[2] = b.x1; box[3] = b.y1;
	}
	fz_always(tc)
	{
		if (p) fz_drop_page(tc, p);
	}
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		rc = -2;
	}
	dunlock(docv);
	hr_gunlock_r();
	return rc;
}

int hr_qt_search_page(void *docv, int page, const char *needle)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd || !needle || !needle[0] || hd->isDjvu) return 0;
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_gunlock_r(); return 0; }
	fz_page *p = NULL;
	fz_stext_page *st = NULL;
	fz_quad *qs = NULL;
	int hits = 0;
	dlock(docv);
	fz_var(p); fz_var(st); fz_var(qs);
	fz_try(tc)
	{
		hr_stext_fill(tc, hd->fz, page, &st, &p);
		int cap = 256, n = 0;
		qs = (fz_quad *)malloc(sizeof(fz_quad) * (size_t)cap);
		if (!qs) fz_throw(tc, FZ_ERROR_MEMORY, "oom");
		for (;;)
		{
			n = fz_search_stext_page(tc, st, needle, NULL, qs, cap);
			if (n < cap || cap >= 65536) break;
			int ncap = cap * 2;
			fz_quad *qs2 = (fz_quad *)realloc(qs, sizeof(fz_quad) * (size_t)ncap);
			if (!qs2) break;
			qs = qs2;
			cap = ncap;
		}
		hits = n > 0 ? n : 0;
	}
	fz_always(tc)
	{
		if (st) fz_drop_stext_page(tc, st);
		if (p) fz_drop_page(tc, p);
		if (qs) free(qs);
	}
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		hits = 0;
	}
	dunlock(docv);
	hr_gunlock_r();
	return hits;
}

int hr_qt_page_paragraphs(void *docv, int page, hr_paras_cb cb, void *ud)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd || !cb || hd->isDjvu) return 0;
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_gunlock_r(); return 0; }
	fz_page *p = NULL;
	fz_stext_page *st = NULL;
	char *buf = NULL;
	size_t cap = 0;
	int count = 0;
	dlock(docv);
	fz_var(p); fz_var(st); fz_var(buf);
	fz_try(tc)
	{
		hr_stext_fill(tc, hd->fz, page, &st, &p);
		for (fz_stext_block *blk = st->first_block; blk; blk = blk->next)
		{
			if (blk->type != FZ_STEXT_BLOCK_TEXT) continue;
			size_t len = 0;
			unsigned int last_cp = 0;
			if (!hr_buf_ensure(&buf, &cap, 256)) fz_throw(tc, FZ_ERROR_MEMORY, "oom");
			for (fz_stext_line *ln = blk->u.t.first_line; ln; ln = ln->next)
			{
				for (fz_stext_char *ch = ln->first_char; ch; ch = ch->next)
				{
					char u8[5];
					int m = hr_put_utf8(u8, (unsigned int)ch->c);
					if (!hr_buf_ensure(&buf, &cap, len + (size_t)m + 1))
						fz_throw(tc, FZ_ERROR_MEMORY, "oom");
					memcpy(buf + len, u8, (size_t)m);
					len += (size_t)m;
					last_cp = (unsigned int)ch->c;
				}
				if (ln->next && len > 0)
				{
					if (!hr_is_cjk_cp(last_cp) && last_cp != ' ' && last_cp != '\t')
					{
						if (!hr_buf_ensure(&buf, &cap, len + 2))
							fz_throw(tc, FZ_ERROR_MEMORY, "oom");
						buf[len++] = ' ';
					}
				}
			}
			if (!hr_buf_ensure(&buf, &cap, len + 1))
				fz_throw(tc, FZ_ERROR_MEMORY, "oom");
			buf[len] = 0;
			count++;
			int stop = cb(ud, buf);
			if (!stop) break;
		}
	}
	fz_always(tc)
	{
		if (st) fz_drop_stext_page(tc, st);
		if (p) fz_drop_page(tc, p);
		if (buf) { free(buf); buf = NULL; }
	}
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
	}
	dunlock(docv);
	hr_gunlock_r();
	return count;
}

/* PDF 高亮导出辅助：临时文件路径（同目录保证同卷原子替换） */
static void hr_tmp_path_for(const char *dest, char *out, size_t outLen)
{
	static volatile long g_seq = 0;
	const long seq = __sync_add_and_fetch(&g_seq, 1);
#ifdef _WIN32
	snprintf(out, outLen, "%s.hrtmp.%lu.%lu.%ld", dest,
	         (unsigned long)GetCurrentProcessId(), (unsigned long)GetCurrentThreadId(), seq);
#else
	snprintf(out, outLen, "%s.hrtmp.%u.%ld", dest, (unsigned)getpid(), seq);
#endif
}

typedef struct hr_ann_rec
{
	fz_page *pg;
	pdf_page *pp;
	pdf_annot *ann;
} hr_ann_rec;

int hr_qt_pdf_export_highlights(void *docv, const char *destPath,
                                const int *pages, const int *argbs,
                                const float *const *quadsArr, const int *quadNs, int nItems)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd || hd->isDjvu || !destPath || !destPath[0] || !pages || !argbs ||
	    !quadsArr || !quadNs || nItems <= 0)
		return 0;
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_gunlock_r(); return 0; }
	int ok = 0, tmpOk = 0;
	char tmpPath[1400];
	hr_tmp_path_for(destPath, tmpPath, sizeof tmpPath);
	dlock(docv);
	{
		fz_document *tdoc = NULL;
		pdf_document *pdf = NULL;
		fz_page *pg = NULL;
		pdf_page *pp = NULL;
		pdf_annot *ann = NULL;
		fz_quad *fqs = NULL;
		hr_ann_rec *recs = NULL;
		int recN = 0;
		fz_var(tdoc); fz_var(pg); fz_var(ann); fz_var(fqs); fz_var(recs);
		fz_try(tc)
		{
			if (hd->srcPath && hd->srcPath[0])
			{
				tdoc = fz_open_document(tc, hd->srcPath); /* 隔离：不污染阅读中的 hd->fz */
				pdf = pdf_specifics(tc, tdoc);
				if (!pdf) fz_throw(tc, FZ_ERROR_GENERIC, "not a pdf");
			}
			else
			{
				tdoc = fz_keep_document(tc, hd->fz); /* 远程流：就地加注解，落盘后回滚 */
				pdf = pdf_specifics(tc, tdoc);
				if (!pdf) fz_throw(tc, FZ_ERROR_GENERIC, "not a pdf");
				recs = (hr_ann_rec *)calloc((size_t)nItems, sizeof(hr_ann_rec));
				if (!recs) fz_throw(tc, FZ_ERROR_MEMORY, "oom");
			}
			const int totalPages = pdf_count_pages(tc, pdf);
			for (int i = 0; i < nItems; i++)
			{
				if (pages[i] < 0 || pages[i] >= totalPages) continue;
				const float *q = quadsArr[i];
				const int qn = quadNs[i];
				if (!q || qn <= 0 || (size_t)qn > ((size_t)-1) / sizeof(fz_quad)) continue;
				pg = fz_load_page(tc, tdoc, pages[i]);
				if (!pg) continue;
				pp = pdf_page_from_fz_page(tc, pg);
				if (!pp)
				{
					fz_drop_page(tc, pg);
					pg = NULL;
					continue;
				}
				fqs = (fz_quad *)malloc(sizeof(fz_quad) * (size_t)qn);
				if (!fqs) fz_throw(tc, FZ_ERROR_MEMORY, "oom");
				for (int k = 0; k < qn; k++)
				{
					float x0 = q[k * 4 + 0], y0 = q[k * 4 + 1];
					float x1 = q[k * 4 + 2], y1 = q[k * 4 + 3];
					if (x0 > x1) { float t = x0; x0 = x1; x1 = t; }
					if (y0 > y1) { float t = y0; y0 = y1; y1 = t; }
					fqs[k] = fz_quad_from_rect(fz_make_rect(x0, y0, x1, y1));
				}
				ann = pdf_create_annot(tc, pp, PDF_ANNOT_HIGHLIGHT);
				pdf_set_annot_quad_points(tc, ann, qn, fqs);
				float rgb[3] = { ((argbs[i] >> 16) & 255) / 255.0f,
				                 ((argbs[i] >> 8) & 255) / 255.0f,
				                 (argbs[i] & 255) / 255.0f };
				pdf_set_annot_color(tc, ann, 3, rgb);
				pdf_set_annot_opacity(tc, ann, 0.5f);
				pdf_update_annot(tc, ann);
				if (recs)
				{
					recs[recN].pg = pg;
					recs[recN].pp = pp;
					recs[recN].ann = ann;
					recN++;
					pg = NULL; ann = NULL; /* 记录接管，保存后回滚 */
				}
				else
				{
					pdf_drop_annot(tc, ann);
					ann = NULL;
					fz_drop_page(tc, pg);
					pg = NULL;
				}
				free(fqs);
				fqs = NULL;
			}
			pdf_save_document(tc, pdf, tmpPath, NULL);
			tmpOk = 1;
			ok = 1;
		}
		fz_always(tc)
		{
			if (fqs) free(fqs);
			if (ann) { pdf_drop_annot(tc, ann); }
			if (pg) fz_drop_page(tc, pg);
			if (recs)
			{
				for (int i = 0; i < recN; i++)
				{
					if (recs[i].ann)
					{
						if (tmpOk)
						{
							fz_try(tc)
								pdf_delete_annot(tc, recs[i].pp, recs[i].ann);
							fz_catch(tc)
								fz_warn(tc, "annot rollback failed: %s", fz_caught_message(tc));
						}
						pdf_drop_annot(tc, recs[i].ann);
					}
					if (recs[i].pg) fz_drop_page(tc, recs[i].pg);
				}
				free(recs);
			}
			if (tdoc) fz_drop_document(tc, tdoc);
		}
		fz_catch(tc)
		{
			hr_set_err(fz_caught_message(tc));
			ok = 0;
		}
	}
	dunlock(docv);
	hr_gunlock_r();
	if (ok && tmpOk)
	{
#ifdef _WIN32
		ok = hr_replace_file_utf8(tmpPath, destPath) ? 1 : 0;
#else
		ok = (rename(tmpPath, destPath) == 0) ? 1 : 0;
#endif
		if (!ok) hr_set_err("replace output failed");
	}
	if (!ok) remove(tmpPath);
	return ok;
}

int hr_qt_pdf_annotation_count(void *docv, int page)
{
	struct hr_doc *hd = (struct hr_doc *)docv;
	if (!hd) return -1;
	if (hd->isDjvu) return -1;
	hr_glock_r();
	fz_context *tc = t_ctx_get();
	if (!tc) { hr_gunlock_r(); return -1; }
	int n = -1;
	fz_page *pg = NULL;
	dlock(docv);
	fz_var(pg);
	fz_try(tc)
	{
		pdf_document *pdf = pdf_specifics(tc, hd->fz);
		if (!pdf)
		{
			n = -1;
		}
		else
		{
			pg = fz_load_page(tc, hd->fz, page);
			pdf_page *pp = pdf_page_from_fz_page(tc, pg);
			n = 0;
			if (pp)
				for (pdf_annot *a = pdf_first_annot(tc, pp); a; a = pdf_next_annot(tc, a))
					n++;
		}
	}
	fz_always(tc)
	{
		if (pg) fz_drop_page(tc, pg);
	}
	fz_catch(tc)
	{
		hr_set_err(fz_caught_message(tc));
		n = -1;
	}
	dunlock(docv);
	hr_gunlock_r();
	return n;
}
