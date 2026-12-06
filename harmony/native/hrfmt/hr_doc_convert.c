/* hr_doc_convert.c - legacy Word (6/95/97/2000/2002/2003) -> HTML (antiword).
 *
 * Mirrors Android's LibMobi.convertDocToHtml(): antiword runs in XML
 * (DocBook-ish) mode and its output is wrapped in <html><body>...</body></html>.
 * Android does this by freopen()ing stdout; here the diagram output stream is
 * redirected through the HR_ANTIWORD hook (Builder/jni/libantiword-1.3.1,
 * draw.c) instead - no process-wide stdout juggling.
 *
 * A corrupted document must never kill the app: antiword's werr(1) normally
 * calls exit(); the HR_ANTIWORD patch turns that into a longjmp back here.
 */
#include <limits.h>
#include <pthread.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "antiword.h"

#include "hr_format.h"

/* antiword global state hooks (see antiword.h, HR_ANTIWORD section). */
FILE *hr_antiword_out = NULL;
jmp_buf *hr_antiword_jmp = NULL;

extern pthread_mutex_t hr_fmt_global_mu;
extern void hr_fmt_set_err(char *err, int err_len, const char *msg);

static void hr_doc_set_options(void)
{
    /* Same as Android main_u.c setOptions(). Field order: wordtypes.h:98. */
    options_type tOptions = {
        0,
        conversion_xml,
        TRUE,
        TRUE,
        FALSE,
        encoding_utf_8,
        LONG_MAX,
        LONG_MAX,
        level_default,
    };
    vSetOptions(&tOptions);
}

int hr_convert_doc(const char *in_path, const char *out_html,
                   char *err, int err_len)
{
    FILE *fp = NULL;
    FILE *out = NULL;
    /* V-01 (2026-12-06 review): the pointer is written after setjmp and read
     * after a longjmp, so it must not live in a clobbered register. */
    volatile diagram_type *pDiag = NULL;
    long lFilesize = 0;
    int iWordVersion = 0;
    int rc = HR_FMT_OK;
    jmp_buf jb;

    if (in_path == NULL || out_html == NULL) {
        hr_fmt_set_err(err, err_len, "null path");
        return HR_FMT_IO;
    }

    pthread_mutex_lock(&hr_fmt_global_mu);

    fp = fopen(in_path, "rb");
    if (fp == NULL) {
        hr_fmt_set_err(err, err_len, "cannot open input file");
        rc = HR_FMT_IO;
        goto out;
    }

    lFilesize = lGetFilesize(in_path);
    if (lFilesize < 0) {
        hr_fmt_set_err(err, err_len, "cannot stat input file");
        rc = HR_FMT_IO;
        goto out;
    }

    hr_doc_set_options();

    /* Arm the jump target before the first antiword call: V-02 moved the
     * format validation ahead of the output truncation, and the version
     * guess itself may raise a fatal antiword error. */
    hr_antiword_out = NULL;
    hr_antiword_jmp = &jb;
    if (setjmp(jb) != 0) {
        /* longjmp from werr(1): corrupted/unsupported file. Do NOT run the
         * epilogue here - with the tag stack already broken it would hit the
         * same fatal error again with the jump target disarmed, which ends
         * the process (V-01). The diagram block below is freed raw. */
        hr_antiword_jmp = NULL;
        hr_antiword_out = NULL;
        hr_fmt_set_err(err, err_len, "document is corrupt or not a Word file");
        rc = HR_FMT_CORRUPT;
        goto out;
    }

    /* V-02: validate before out_html is created/truncated. */
    iWordVersion = iGuessVersionNumber(fp, lFilesize);
    if (iWordVersion < 0 || iWordVersion == 3) {
        hr_antiword_jmp = NULL;
        hr_antiword_out = NULL;
        hr_fmt_set_err(err, err_len, "not a Word 6/95/97-2003 document");
        rc = HR_FMT_UNSUPPORTED;
        goto out;
    }
    rewind(fp);

    out = fopen(out_html, "wb");
    if (out == NULL) {
        hr_antiword_jmp = NULL;
        hr_antiword_out = NULL;
        hr_fmt_set_err(err, err_len, "cannot open output file");
        rc = HR_FMT_IO;
        goto out;
    }
    if (fputs("<html><head><meta charset=\"utf-8\"></head><body>\n", out) == EOF) {
        hr_antiword_jmp = NULL;
        hr_antiword_out = NULL;
        hr_fmt_set_err(err, err_len, "cannot write output file");
        rc = HR_FMT_IO;
        goto out;
    }

    hr_antiword_out = out;

    pDiag = pCreateDiagram("HowRead", in_path);
    if (pDiag == NULL) {
        hr_antiword_jmp = NULL;
        hr_antiword_out = NULL;
        hr_fmt_set_err(err, err_len, "cannot create antiword diagram");
        rc = HR_FMT_OOM;
        goto out;
    }

    {
        BOOL ok = bWordDecryptor(fp, lFilesize, (diagram_type *)pDiag);
        /* Normal path: the epilogue runs while the jump target is still
         * armed, so a fatal error inside it is caught above. */
        vDestroyDiagram((diagram_type *)pDiag);
        pDiag = NULL;
        hr_antiword_jmp = NULL;
        hr_antiword_out = NULL;
        if (fputs("\n</body></html>\n", out) == EOF) {
            hr_fmt_set_err(err, err_len, "cannot write output file");
            rc = HR_FMT_IO;
        }
        if (!ok && rc == HR_FMT_OK) {
            hr_fmt_set_err(err, err_len, "cannot decode Word document");
            rc = HR_FMT_CORRUPT;
        }
    }

out:
    if (pDiag != NULL) {
        /* Error/jump path: release only, never re-enter the epilogue (V-01). */
        xfree((void *)pDiag);
        pDiag = NULL;
    }
    hr_antiword_jmp = NULL;
    hr_antiword_out = NULL;
    if (out != NULL) {
        if (fclose(out) != 0 && rc == HR_FMT_OK) {
            hr_fmt_set_err(err, err_len, "cannot write output file");
            rc = HR_FMT_IO;
        }
        out = NULL;
    }
    if (fp != NULL) {
        fclose(fp);
    }
    pthread_mutex_unlock(&hr_fmt_global_mu);
    return rc;
}
