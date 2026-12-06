/* hr_mobi_convert.c - AZW/AZW3/MOBI -> EPUB (libmobi) and AZW4 -> PDF.
 *
 * Mirrors Android's LibMobi.convertToEpub() path: libmobi parses the book
 * (KF8/AZW3 included) into MOBIRawml, then the EPUB zip is written with the
 * bundled miniz. The create_epub() body is a copy of mobitool.c (libmobi
 * 0.12, LGPL-3.0-or-later) with one change: the output path is used EXACTLY
 * as given - create_path() is not called, so no ".epub" suffix is appended.
 *
 * AZW4 (Print Replica) books carry an embedded PDF as a T_PDF part after
 * mobi_parse_rawml(); hr_convert_azw4 writes that payload straight out.
 */
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "mobi.h"
/* libmobi ships a trimmed miniz.h (archive APIs disabled); the full miniz is
 * compiled once in hr_miniz.c - include miniz.c header-only for the decls. */
#define MINIZ_HEADER_FILE_ONLY
#define MINIZ_NO_ZLIB_COMPATIBLE_NAMES
#include "miniz.c"

#include "hr_format.h"

#define EPUB_CONTAINER "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
<container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\">\n\
  <rootfiles>\n\
    <rootfile full-path=\"OEBPS/content.opf\" media-type=\"application/oebps-package+xml\"/>\n\
  </rootfiles>\n\
</container>"
#define EPUB_MIMETYPE "application/epub+zip"

extern pthread_mutex_t hr_fmt_global_mu;
extern void hr_fmt_set_err(char *err, int err_len, const char *msg);

static void hr_progress(HrProgressFn progress, void *user, int percent)
{
    if (progress != NULL) {
        progress(percent, user);
    }
}

/* Copy of mobitool.c create_epub() writing to the exact given path. */
static int hr_write_epub(const MOBIRawml *rawml, const char *zipfile)
{
    if (rawml == NULL || zipfile == NULL) {
        return HR_FMT_CORRUPT;
    }

    mz_zip_archive zip;
    memset(&zip, 0, sizeof(mz_zip_archive));
    mz_bool mz_ret = mz_zip_writer_init_file(&zip, zipfile, 0);
    if (!mz_ret) {
        return HR_FMT_IO;
    }
    mz_ret = mz_zip_writer_add_mem(&zip, "mimetype", EPUB_MIMETYPE,
                                   sizeof(EPUB_MIMETYPE) - 1, MZ_NO_COMPRESSION);
    if (!mz_ret) {
        mz_zip_writer_end(&zip);
        return HR_FMT_IO;
    }
    mz_ret = mz_zip_writer_add_mem(&zip, "META-INF/container.xml", EPUB_CONTAINER,
                                   sizeof(EPUB_CONTAINER) - 1,
                                   (mz_uint)MZ_DEFAULT_COMPRESSION);
    if (!mz_ret) {
        mz_zip_writer_end(&zip);
        return HR_FMT_IO;
    }

    char partname[FILENAME_MAX];
    MOBIPart *curr = NULL;
    if (rawml->markup != NULL) {
        curr = rawml->markup;
        while (curr != NULL) {
            MOBIFileMeta file_meta = mobi_get_filemeta_by_type(curr->type);
            snprintf(partname, sizeof(partname), "OEBPS/part%05zu.%s",
                     curr->uid, file_meta.extension);
            mz_ret = mz_zip_writer_add_mem(&zip, partname, curr->data, curr->size,
                                           (mz_uint)MZ_DEFAULT_COMPRESSION);
            if (!mz_ret) {
                mz_zip_writer_end(&zip);
                return HR_FMT_IO;
            }
            curr = curr->next;
        }
    }
    if (rawml->flow != NULL) {
        /* skip the raw html/pdf file, like mobitool */
        curr = rawml->flow->next;
        while (curr != NULL) {
            MOBIFileMeta file_meta = mobi_get_filemeta_by_type(curr->type);
            snprintf(partname, sizeof(partname), "OEBPS/flow%05zu.%s",
                     curr->uid, file_meta.extension);
            mz_ret = mz_zip_writer_add_mem(&zip, partname, curr->data, curr->size,
                                           (mz_uint)MZ_DEFAULT_COMPRESSION);
            if (!mz_ret) {
                mz_zip_writer_end(&zip);
                return HR_FMT_IO;
            }
            curr = curr->next;
        }
    }
    if (rawml->resources != NULL) {
        curr = rawml->resources;
        while (curr != NULL) {
            MOBIFileMeta file_meta = mobi_get_filemeta_by_type(curr->type);
            if (curr->size > 0) {
                if (file_meta.type == T_OPF) {
                    snprintf(partname, sizeof(partname), "OEBPS/content.opf");
                } else {
                    snprintf(partname, sizeof(partname), "OEBPS/resource%05zu.%s",
                             curr->uid, file_meta.extension);
                }
                mz_ret = mz_zip_writer_add_mem(&zip, partname, curr->data, curr->size,
                                               (mz_uint)MZ_DEFAULT_COMPRESSION);
                if (!mz_ret) {
                    mz_zip_writer_end(&zip);
                    return HR_FMT_IO;
                }
            }
            curr = curr->next;
        }
    }

    mz_ret = mz_zip_writer_finalize_archive(&zip);
    if (!mz_ret) {
        mz_zip_writer_end(&zip);
        return HR_FMT_IO;
    }
    mz_ret = mz_zip_writer_end(&zip);
    if (!mz_ret) {
        return HR_FMT_IO;
    }
    return HR_FMT_OK;
}

int hr_convert_mobi(const char *in_path, const char *out_epub,
                    HrProgressFn progress, void *user,
                    char *err, int err_len)
{
    int rc = HR_FMT_OK;
    MOBIData *m = NULL;
    MOBIRawml *rawml = NULL;
    FILE *fp = NULL;

    if (in_path == NULL || out_epub == NULL) {
        hr_fmt_set_err(err, err_len, "null path");
        return HR_FMT_IO;
    }

    pthread_mutex_lock(&hr_fmt_global_mu);
    hr_progress(progress, user, 5);

    fp = fopen(in_path, "rb");
    if (fp == NULL) {
        hr_fmt_set_err(err, err_len, "cannot open input file");
        rc = HR_FMT_IO;
        goto out;
    }

    m = mobi_init();
    if (m == NULL) {
        hr_fmt_set_err(err, err_len, "out of memory");
        rc = HR_FMT_OOM;
        goto out;
    }

    {
        MOBI_RET r = mobi_load_file(m, fp);
        if (r != MOBI_SUCCESS) {
            hr_fmt_set_err(err, err_len, "not a valid MOBI/AZW3 file");
            rc = HR_FMT_CORRUPT;
            goto out;
        }
    }
    hr_progress(progress, user, 25);

    if (mobi_is_encrypted(m)) {
        hr_fmt_set_err(err, err_len, "file is DRM protected");
        rc = HR_FMT_DRM;
        goto out;
    }

    rawml = mobi_init_rawml(m);
    if (rawml == NULL) {
        hr_fmt_set_err(err, err_len, "out of memory");
        rc = HR_FMT_OOM;
        goto out;
    }

    {
        MOBI_RET r = mobi_parse_rawml(rawml, m);
        if (r == MOBI_FILE_ENCRYPTED) {
            hr_fmt_set_err(err, err_len, "file is DRM protected");
            rc = HR_FMT_DRM;
            goto out;
        }
        if (r != MOBI_SUCCESS) {
            hr_fmt_set_err(err, err_len, "cannot parse book content");
            rc = HR_FMT_CORRUPT;
            goto out;
        }
    }
    hr_progress(progress, user, 65);

    rc = hr_write_epub(rawml, out_epub);
    if (rc != HR_FMT_OK) {
        hr_fmt_set_err(err, err_len, "cannot write EPUB output");
    } else {
        hr_progress(progress, user, 100);
    }

out:
    if (rawml != NULL) {
        mobi_free_rawml(rawml);
    }
    if (m != NULL) {
        mobi_free(m);
    }
    if (fp != NULL) {
        fclose(fp);
    }
    pthread_mutex_unlock(&hr_fmt_global_mu);
    return rc;
}

/* Find the Print Replica PDF payload in parsed rawml (flow first, then
 * resources) and write it to out_pdf. */
int hr_convert_azw4(const char *in_path, const char *out_pdf,
                    char *err, int err_len)
{
    int rc = HR_FMT_OK;
    MOBIData *m = NULL;
    MOBIRawml *rawml = NULL;
    FILE *fp = NULL;

    if (in_path == NULL || out_pdf == NULL) {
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
    m = mobi_init();
    if (m == NULL) {
        hr_fmt_set_err(err, err_len, "out of memory");
        rc = HR_FMT_OOM;
        goto out;
    }
    if (mobi_load_file(m, fp) != MOBI_SUCCESS) {
        hr_fmt_set_err(err, err_len, "not a valid AZW4 file");
        rc = HR_FMT_CORRUPT;
        goto out;
    }
    if (!mobi_is_replica(m)) {
        hr_fmt_set_err(err, err_len, "not a Print Replica (AZW4) book");
        rc = HR_FMT_UNSUPPORTED;
        goto out;
    }
    if (mobi_is_encrypted(m)) {
        hr_fmt_set_err(err, err_len, "file is DRM protected");
        rc = HR_FMT_DRM;
        goto out;
    }

    rawml = mobi_init_rawml(m);
    if (rawml == NULL) {
        hr_fmt_set_err(err, err_len, "out of memory");
        rc = HR_FMT_OOM;
        goto out;
    }
    if (mobi_parse_rawml(rawml, m) != MOBI_SUCCESS) {
        hr_fmt_set_err(err, err_len, "cannot parse Print Replica content");
        rc = HR_FMT_CORRUPT;
        goto out;
    }

    {
        MOBIPart *found = NULL;
        MOBIPart *curr = rawml->flow;
        while (curr != NULL) {
            if (curr->type == T_PDF && curr->size > 4) {
                found = curr;
                break;
            }
            curr = curr->next;
        }
        if (found == NULL) {
            curr = rawml->resources;
            while (curr != NULL) {
                if (curr->type == T_PDF && curr->size > 4) {
                    found = curr;
                    break;
                }
                curr = curr->next;
            }
        }
        if (found == NULL) {
            hr_fmt_set_err(err, err_len, "no PDF payload in this AZW4");
            rc = HR_FMT_CORRUPT;
            goto out;
        }
        {
            FILE *out = fopen(out_pdf, "wb");
            if (out == NULL) {
                hr_fmt_set_err(err, err_len, "cannot open output file");
                rc = HR_FMT_IO;
                goto out;
            }
            if (fwrite(found->data, 1, found->size, out) != found->size) {
                fclose(out);
                hr_fmt_set_err(err, err_len, "cannot write PDF payload");
                rc = HR_FMT_IO;
                goto out;
            }
            if (fclose(out) != 0) {
                hr_fmt_set_err(err, err_len, "cannot write PDF payload");
                rc = HR_FMT_IO;
                goto out;
            }
        }
    }

out:
    if (rawml != NULL) {
        mobi_free_rawml(rawml);
    }
    if (m != NULL) {
        mobi_free(m);
    }
    if (fp != NULL) {
        fclose(fp);
    }
    pthread_mutex_unlock(&hr_fmt_global_mu);
    return rc;
}
