/* hr_archive.c - generic archive browsing (zip / tar / rar / cpio ...).
 *
 * Backed by the same libarchive used by CBR conversion. Two operations:
 *   hr_archive_list    -> JSON array of entries (name/size/isDir/encrypted)
 *   hr_archive_extract -> write one entry (exact name) to a caller path
 * Formats available depend on the libarchive build: rar/rar5, zip, tar,
 * cpio and the filter set compiled in (none/gzip). 7z needs LZMA, which the
 * HarmonyOS build does not link.
 */
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <archive.h>
#include <archive_entry.h>

#include "hr_format.h"

extern pthread_mutex_t hr_fmt_global_mu;
extern void hr_fmt_set_err(char *err, int err_len, const char *msg);

static void arc_json_escape(const char *s, char *out, size_t out_len)
{
    size_t o = 0;
    if (out_len == 0) {
        return;
    }
    for (const unsigned char *p = (const unsigned char *)(s != NULL ? s : ""); *p != '\0'; p++) {
        unsigned char c = *p;
        const char *rep = NULL;
        char buf[8];
        if (c == '"') {
            rep = "\\\"";
        } else if (c == '\\') {
            rep = "\\\\";
        } else if (c == '\n') {
            rep = "\\n";
        } else if (c == '\r') {
            rep = "\\r";
        } else if (c == '\t') {
            rep = "\\t";
        } else if (c < 0x20) {
            snprintf(buf, sizeof(buf), "\\u%04x", c);
            rep = buf;
        }
        if (rep != NULL) {
            size_t rl = strlen(rep);
            if (o + rl + 1 >= out_len) {
                break;
            }
            memcpy(out + o, rep, rl);
            o += rl;
        } else {
            if (o + 2 >= out_len) {
                break;
            }
            out[o++] = (char)c;
        }
    }
    out[o] = '\0';
}

static struct archive *arc_open(const char *in_path, char *err, int err_len)
{
    struct archive *a = archive_read_new();
    if (a == NULL) {
        hr_fmt_set_err(err, err_len, "out of memory");
        return NULL;
    }
    archive_read_support_filter_all(a);
    archive_read_support_format_zip(a);
    archive_read_support_format_tar(a);
    archive_read_support_format_cpio(a);
    archive_read_support_format_rar(a);
    archive_read_support_format_rar5(a);
    if (archive_read_open_filename(a, in_path, 64 * 1024) != ARCHIVE_OK) {
        hr_fmt_set_err(err, err_len, "cannot open archive");
        archive_read_free(a);
        return NULL;
    }
    return a;
}

int hr_archive_list(const char *in_path, char **out_json,
                    char *err, int err_len)
{
    struct archive *a = NULL;
    struct archive_entry *entry = NULL;
    char *json = NULL;
    size_t len = 0;
    size_t cap = 0;
    int rc = HR_FMT_OK;
    int first = 1;
    int count = 0;

    if (in_path == NULL || out_json == NULL) {
        hr_fmt_set_err(err, err_len, "null path");
        return HR_FMT_IO;
    }
    *out_json = NULL;

    pthread_mutex_lock(&hr_fmt_global_mu);

    a = arc_open(in_path, err, err_len);
    if (a == NULL) {
        rc = HR_FMT_UNSUPPORTED;
        goto out;
    }

    cap = 4096;
    json = (char *)malloc(cap);
    if (json == NULL) {
        hr_fmt_set_err(err, err_len, "out of memory");
        rc = HR_FMT_OOM;
        goto out;
    }
    json[0] = '[';
    len = 1;

    for (;;) {
        int r = archive_read_next_header(a, &entry);
        if (r == ARCHIVE_EOF) {
            break;
        }
        if (r != ARCHIVE_OK) {
            break;
        }
        {
            const char *name = archive_entry_pathname(entry);
            char esc[4096];
            char item[4600];
            int is_dir = (archive_entry_filetype(entry) == AE_IFDIR);
            int enc = archive_entry_is_encrypted(entry) ? 1 : 0;
            long long size = (long long)archive_entry_size(entry);
            if (name == NULL || name[0] == '\0') {
                continue;
            }
            arc_json_escape(name, esc, sizeof(esc));
            snprintf(item, sizeof(item),
                     "%s{\"name\":\"%s\",\"size\":%lld,\"isDir\":%s,\"enc\":%s}",
                     first ? "" : ",", esc, size, is_dir ? "true" : "false",
                     enc ? "true" : "false");
            {
                size_t need = strlen(item) + 2;
                if (len + need > cap) {
                    size_t ncap = (cap * 2 > len + need) ? cap * 2 : len + need + 4096;
                    char *nb = (char *)realloc(json, ncap);
                    if (nb == NULL) {
                        hr_fmt_set_err(err, err_len, "out of memory");
                        rc = HR_FMT_OOM;
                        goto out;
                    }
                    json = nb;
                    cap = ncap;
                }
                memcpy(json + len, item, strlen(item));
                len += strlen(item);
                json[len] = '\0';
            }
            first = 0;
            count++;
            if (count >= 20000) {
                break; /* sane cap for pathological archives */
            }
        }
    }

    if (len + 2 > cap) {
        char *nb = (char *)realloc(json, len + 2);
        if (nb == NULL) {
            hr_fmt_set_err(err, err_len, "out of memory");
            rc = HR_FMT_OOM;
            goto out;
        }
        json = nb;
    }
    json[len++] = ']';
    json[len] = '\0';
    *out_json = json;
    json = NULL;

out:
    if (a != NULL) {
        archive_read_free(a);
    }
    if (json != NULL) {
        free(json);
    }
    pthread_mutex_unlock(&hr_fmt_global_mu);
    return rc;
}

int hr_archive_extract(const char *in_path, const char *entry_name,
                       const char *out_path, char *err, int err_len)
{
    struct archive *a = NULL;
    struct archive_entry *entry = NULL;
    int rc = HR_FMT_CORRUPT;
    int found = 0;

    if (in_path == NULL || entry_name == NULL || out_path == NULL) {
        hr_fmt_set_err(err, err_len, "null path");
        return HR_FMT_IO;
    }

    pthread_mutex_lock(&hr_fmt_global_mu);

    a = arc_open(in_path, err, err_len);
    if (a == NULL) {
        rc = HR_FMT_UNSUPPORTED;
        goto out;
    }

    for (;;) {
        int r = archive_read_next_header(a, &entry);
        if (r == ARCHIVE_EOF) {
            break;
        }
        if (r != ARCHIVE_OK) {
            break;
        }
        {
            const char *name = archive_entry_pathname(entry);
            if (name == NULL || strcmp(name, entry_name) != 0) {
                continue;
            }
            if (archive_entry_filetype(entry) == AE_IFDIR) {
                hr_fmt_set_err(err, err_len, "entry is a directory");
                rc = HR_FMT_UNSUPPORTED;
                found = 1;
                break;
            }
            if (archive_entry_is_encrypted(entry)) {
                hr_fmt_set_err(err, err_len, "entry is encrypted");
                rc = HR_FMT_DRM;
                found = 1;
                break;
            }
            {
                FILE *out = fopen(out_path, "wb");
                unsigned char buf[64 * 1024];
                int io_fail = 0;
                if (out == NULL) {
                    hr_fmt_set_err(err, err_len, "cannot create output file");
                    rc = HR_FMT_IO;
                    found = 1;
                    break;
                }
                for (;;) {
                    la_ssize_t n = archive_read_data(a, buf, sizeof(buf));
                    if (n < 0) {
                        io_fail = 1;
                        break;
                    }
                    if (n == 0) {
                        break;
                    }
                    if (fwrite(buf, 1, (size_t)n, out) != (size_t)n) {
                        io_fail = 1;
                        break;
                    }
                }
                if (fclose(out) != 0) {
                    io_fail = 1;
                }
                if (io_fail) {
                    remove(out_path);   /* drop the half-written target (V-09) */
                    hr_fmt_set_err(err, err_len, "cannot extract entry data");
                    rc = HR_FMT_CORRUPT;
                } else {
                    rc = HR_FMT_OK;
                }
                found = 1;
                break;
            }
        }
    }

    if (!found) {
        hr_fmt_set_err(err, err_len, "entry not found in archive");
        rc = HR_FMT_CORRUPT;
    }

out:
    if (a != NULL) {
        archive_read_free(a);
    }
    pthread_mutex_unlock(&hr_fmt_global_mu);
    return rc;
}

void hr_free(void *p)
{
    free(p);
}
