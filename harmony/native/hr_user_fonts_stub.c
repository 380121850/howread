/* HarmonyOS 0.9.24: defensive stub for the desktop external-user-font hook.
 *
 * Builder/mupdf-1.23.7/source/html/html-font.c (2026-10-26 desktop round)
 * declares `extern fz_font *hr_load_user_font(...)` unconditionally, but its
 * only call site is inside `#ifndef HR_NO_USER_FONTS`. The HarmonyOS engine
 * build defines HR_NO_USER_FONTS (harmony/native/CMakeLists.txt), so the
 * call is compiled out and this symbol is never referenced: the stub is NOT
 * part of the active link path today. It is kept as cheap defence in case
 * the guard or the macro ever changes; should HarmonyOS gain a user-font
 * directory feature, drop the macro and implement this function for real.
 * Returning NULL also matches the built-in-font fallback of html-font.c. */
#include "mupdf/fitz/font.h"

fz_font *hr_load_user_font(fz_context *ctx, const char *name, int bold,
                           int italic, int needs_exact_metrics)
{
    (void)ctx;
    (void)name;
    (void)bold;
    (void)italic;
    (void)needs_exact_metrics;
    return NULL;
}
