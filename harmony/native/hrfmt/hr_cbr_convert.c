/* hr_cbr_convert.c - CBR (RAR4/RAR5) -> CBZ via libarchive + miniz.
 *
 * Streams image entries straight out of the RAR into a new zip: no temp
 * directory, one pass. Entries are renumbered 00001.<ext>, ... to keep the
 * archive order (MuPDF's CBZ handler sorts by name; original names may be
 * non-numeric or contain non-ASCII text).
 */
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include <archive.h>
#include <archive_entry.h>

#define MINIZ_HEADER_FILE_ONLY
#define MINIZ_NO_ZLIB_COMPATIBLE_NAMES
#include "miniz.c"

#include "hr_format.h"

#define CBR_MAX_ENTRIES 5000
#define CBR_MAX_ENTRY_BYTES (100u * 1024u * 1024u)
#define CBR_MAX_TOTAL_BYTES (2048u * 1024u * 1024u)

extern pthread_mutex_t hr_fmt_global_mu;
extern void hr_fmt_set_err(char *err, int err_len, const char *msg);

static int cbr_is_image_ext(const char *ext)
{
    static const char *kImageExts[] = {
        "jpg", "jpeg", "png", "webp", "gif", "bmp", "tif", "tiff", NULL
    };
    int i = 0;
    while (kImageExts[i] != NULL) {
        if (strcmp(ext, kImageExts[i]) == 0) {
            return 1;
        }
        i++;
    }
    return 0;
}

/* Lowercased extension of a path; returns "" when there is none. */
static void cbr_ext_of(const char *name, char *out, size_t out_len)
{
    const char *dot = NULL;
    const char *p = name;
    size_t n = 0;
    out[0] = '\0';
    while (*p != '\0') {
        if (*p == '.') {
            dot = p;
        } else if (*p == '/' || *p == '\\') {
            dot = NULL;
        }
        p++;
    }
    if (dot == NULL || dot[1] == '\0') {
        return;
    }
    dot++;
    while (dot[n] != '\0' && n + 1 < out_len) {
        char c = dot[n];
        if (c >= 'A' && c <= 'Z') {
            c = (char)(c - 'A' + 'a');
        }
        out[n] = c;
        n++;
    }
    out[n] = '\0';
}

/* Pick an extension from the entry's magic bytes when the name has none. */
static const char *cbr_sniff_ext(const unsigned char *b, size_t n)
{
    if (n >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
        return "jpg";
    }
    if (n >= 8 && b[0] == 0x89 && b[1] == 'P' && b[2] == 'N' && b[3] == 'G') {
        return "png";
    }
    if (n >= 6 && (memcmp(b, "GIF87a", 6) == 0 || memcmp(b, "GIF89a", 6) == 0)) {
        return "gif";
    }
    if (n >= 2 && b[0] == 'B' && b[1] == 'M') {
        return "bmp";
    }
    if (n >= 4 && ((b[0] == 'I' && b[1] == 'I' && b[2] == 0x2A && b[3] == 0) ||
                   (b[0] == 'M' && b[1] == 'M' && b[2] == 0 && b[3] == 0x2A))) {
        return "tif";
    }
    if (n >= 12 && memcmp(b, "RIFF", 4) == 0 && memcmp(b + 8, "WEBP", 4) == 0) {
        return "webp";
    }
    return NULL;
}

static int cbr_skip_entry(const char *name)
{
    if (name == NULL || name[0] == '\0') {
        return 1;
    }
    if (name[0] == '.') {
        return 1; /* .DS_Store and friends */
    }
    if (strncmp(name, "__MACOSX", 8) == 0 || strstr(name, "/__MACOSX/") != NULL) {
        return 1;
    }
    return 0;
}

int hr_convert_cbr(const char *in_path, const char *out_cbz,
                   HrProgressFn progress, void *user,
                   int *skipped_pages,
                   char *err, int err_len)
{
    struct archive *a = NULL;
    struct archive_entry *entry = NULL;
    mz_zip_archive zip;
    unsigned char *buf = NULL;
    size_t buf_cap = 0;
    unsigned long long total_bytes = 0;
    int index = 0;
    int rc = HR_FMT_OK;
    int saw_image = 0;
    int skipped = 0;
    long long file_size = 0;
    int last_percent = -1;

    memset(&zip, 0, sizeof(zip));

    if (in_path == NULL || out_cbz == NULL) {
        hr_fmt_set_err(err, err_len, "null path");
        return HR_FMT_IO;
    }

    pthread_mutex_lock(&hr_fmt_global_mu);

    a = archive_read_new();
    if (a == NULL) {
        hr_fmt_set_err(err, err_len, "out of memory");
        rc = HR_FMT_OOM;
        goto out;
    }
    archive_read_support_filter_none(a);
    archive_read_support_format_rar(a);
    archive_read_support_format_rar5(a);

    if (archive_read_open_filename(a, in_path, 64 * 1024) != ARCHIVE_OK) {
        hr_fmt_set_err(err, err_len, "cannot open archive (not RAR or corrupt)");
        rc = HR_FMT_CORRUPT;
        goto out;
    }

    {
        struct stat st;
        if (stat(in_path, &st) == 0) {
            file_size = (long long)st.st_size;
        }
    }

    if (!mz_zip_writer_init_file(&zip, out_cbz, 0)) {
        hr_fmt_set_err(err, err_len, "cannot create output archive");
        rc = HR_FMT_IO;
        goto out;
    }

    for (;;) {
        int r = archive_read_next_header(a, &entry);
        if (r == ARCHIVE_EOF) {
            break;
        }
        if (r == ARCHIVE_WARN) {
            /* recoverable header warning: skip the entry, but count it when
             * the name says it was one of the page images (V-12: silent loss) */
            const char *wname = entry != NULL ? archive_entry_pathname(entry) : NULL;
            char wext[16];
            if (wname != NULL) {
                cbr_ext_of(wname, wext, sizeof(wext));
                if (cbr_is_image_ext(wext)) {
                    skipped++;
                }
            }
            continue;
        }
        if (r != ARCHIVE_OK) {
            hr_fmt_set_err(err, err_len, "corrupt archive entry");
            rc = HR_FMT_CORRUPT;
            goto out;
        }

        {
            const char *name = archive_entry_pathname(entry);
            char ext[16];
            const char *use_ext = NULL;
            size_t got = 0;
            size_t want = 0;
            int entry_lost = 0;

            if (archive_entry_filetype(entry) == AE_IFDIR) {
                continue;
            }
            if (cbr_skip_entry(name)) {
                continue;
            }
            if (archive_entry_is_encrypted(entry)) {
                rc = HR_FMT_DRM;
                hr_fmt_set_err(err, err_len, "archive is encrypted");
                goto out;
            }
            cbr_ext_of(name, ext, sizeof(ext));
            if (ext[0] != '\0' && cbr_is_image_ext(ext)) {
                use_ext = ext;
            }

            if (index >= CBR_MAX_ENTRIES) {
                hr_fmt_set_err(err, err_len, "too many pages in archive");
                rc = HR_FMT_CORRUPT;
                goto out;
            }

            /* growable read: entry size may be unset (RAR4 store) */
            want = (size_t)archive_entry_size(entry);
            if (want == 0) {
                want = 64 * 1024;
            }
            if (want > CBR_MAX_ENTRY_BYTES) {
                if (use_ext != NULL) {
                    skipped++; /* oversized page image: dropped */
                }
                continue;
            }
            if (buf_cap < want) {
                unsigned char *nb = (unsigned char *)realloc(buf, want);
                if (nb == NULL) {
                    hr_fmt_set_err(err, err_len, "out of memory");
                    rc = HR_FMT_OOM;
                    goto out;
                }
                buf = nb;
                buf_cap = want;
            }

            for (;;) {
                if (got == buf_cap) {
                    size_t ncap = buf_cap * 2;
                    unsigned char *nb = NULL;
                    if (ncap > CBR_MAX_ENTRY_BYTES) {
                        entry_lost = 1; /* oversized */
                        break;
                    }
                    nb = (unsigned char *)realloc(buf, ncap);
                    if (nb == NULL) {
                        hr_fmt_set_err(err, err_len, "out of memory");
                        rc = HR_FMT_OOM;
                        goto out;
                    }
                    buf = nb;
                    buf_cap = ncap;
                }
                {
                    la_ssize_t n = archive_read_data(a, buf + got, buf_cap - got);
                    if (n < 0) {
                        if (use_ext != NULL || got > 0) {
                            /* partial data: drop this entry, keep going */
                            got = 0;
                            entry_lost = 1;
                        }
                        break;
                    }
                    if (n == 0) {
                        break;
                    }
                    got += (size_t)n;
                    if (got > CBR_MAX_ENTRY_BYTES) {
                        got = 0;
                        break;
                    }
                }
            }

            if (entry_lost) {
                if (use_ext != NULL) {
                    skipped++; /* image page whose data could not be read */
                }
                continue;
            }
            if (got == 0) {
                continue; /* empty/skipped entry */
            }
            if (use_ext == NULL) {
                /* no image extension in the name: sniff the magic bytes */
                use_ext = cbr_sniff_ext(buf, got);
                if (use_ext == NULL) {
                    continue; /* not an image: skip */
                }
            }

            total_bytes += got;
            if (total_bytes > CBR_MAX_TOTAL_BYTES) {
                hr_fmt_set_err(err, err_len, "archive expands beyond the size limit");
                rc = HR_FMT_CORRUPT;
                goto out;
            }

            {
                char zname[64];
                snprintf(zname, sizeof(zname), "%05d.%s", index, use_ext);
                if (!mz_zip_writer_add_mem(&zip, zname, buf, got, MZ_NO_COMPRESSION)) {
                    hr_fmt_set_err(err, err_len, "cannot write page to output archive");
                    rc = HR_FMT_IO;
                    goto out;
                }
            }
            index++;
            saw_image = 1;

            /* real progress: bytes consumed from the source archive */
            if (progress != NULL && file_size > 0) {
                la_int64_t consumed = archive_filter_bytes(a, -1);
                if (consumed > 0) {
                    int pct = (int)((consumed * 100) / file_size);
                    if (pct > 99) {
                        pct = 99;
                    }
                    if (pct != last_percent) {
                        last_percent = pct;
                        progress(pct, user);
                    }
                }
            }
        }
    }

    if (!saw_image) {
        hr_fmt_set_err(err, err_len, "no images found in archive");
        rc = HR_FMT_EMPTY;
        goto out;
    }

    if (!mz_zip_writer_finalize_archive(&zip)) {
        hr_fmt_set_err(err, err_len, "cannot finalize output archive");
        rc = HR_FMT_IO;
        goto out;
    }
    if (progress != NULL) {
        progress(100, user);
    }

out:
    if (skipped_pages != NULL) {
        *skipped_pages = skipped;
    }
    if (zip.m_pState != NULL) {
        if (!mz_zip_writer_end(&zip) && rc == HR_FMT_OK) {
            hr_fmt_set_err(err, err_len, "cannot close output archive");
            rc = HR_FMT_IO;
        }
    }
    if (a != NULL) {
        archive_read_free(a);
    }
    if (buf != NULL) {
        free(buf);
    }
    pthread_mutex_unlock(&hr_fmt_global_mu);
    return rc;
}
