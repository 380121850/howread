/* hr_folder_convert.c - image folder -> CBZ (folder as a book).
 *
 * Android FolderContext parity: images in one directory are opened as a
 * comic. The HarmonyOS engine only opens archives, so the folder is packed
 * into a cached CBZ (natural filename order, 00001.<ext> naming).
 */
#include <ctype.h>
#include <dirent.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define MINIZ_HEADER_FILE_ONLY
#define MINIZ_NO_ZLIB_COMPATIBLE_NAMES
#include "miniz.c"

#include "hr_format.h"

#define FOLDER_MAX_ENTRIES 5000
#define FOLDER_MAX_ENTRY_BYTES (100u * 1024u * 1024u)

extern pthread_mutex_t hr_fmt_global_mu;
extern void hr_fmt_set_err(char *err, int err_len, const char *msg);

static int folder_is_image_ext(const char *ext)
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

static void folder_ext_of(const char *name, char *out, size_t out_len)
{
    const char *dot = strrchr(name, '.');
    size_t n = 0;
    out[0] = '\0';
    if (dot == NULL || dot[1] == '\0') {
        return;
    }
    dot++;
    while (dot[n] != '\0' && n + 1 < out_len) {
        out[n] = (char)tolower((unsigned char)dot[n]);
        n++;
    }
    out[n] = '\0';
}

/* Natural order so page2 sorts before page10 (camera/scan exports). */
static int folder_nat_cmp(const char *a, const char *b)
{
    while (*a != '\0' && *b != '\0') {
        if (isdigit((unsigned char)*a) && isdigit((unsigned char)*b)) {
            long na = strtol(a, (char **)&a, 10);
            long nb = strtol(b, (char **)&b, 10);
            if (na != nb) {
                return na < nb ? -1 : 1;
            }
        } else {
            int ca = tolower((unsigned char)*a);
            int cb = tolower((unsigned char)*b);
            if (ca != cb) {
                return ca < cb ? -1 : 1;
            }
            a++;
            b++;
        }
    }
    if (*a != '\0') {
        return 1;
    }
    return (*b != '\0') ? -1 : 0;
}

struct FolderEntry {
    char *name;
};

static int folder_entry_cmp(const void *pa, const void *pb)
{
    const struct FolderEntry *a = (const struct FolderEntry *)pa;
    const struct FolderEntry *b = (const struct FolderEntry *)pb;
    return folder_nat_cmp(a->name, b->name);
}

int hr_pack_cbz(const char *dir_path, const char *out_cbz,
                HrProgressFn progress, void *user,
                char *err, int err_len)
{
    DIR *dir = NULL;
    struct dirent *de = NULL;
    struct FolderEntry *entries = NULL;
    size_t count = 0;
    size_t cap = 0;
    mz_zip_archive zip;
    int rc = HR_FMT_OK;

    memset(&zip, 0, sizeof(zip));

    if (dir_path == NULL || out_cbz == NULL) {
        hr_fmt_set_err(err, err_len, "null path");
        return HR_FMT_IO;
    }

    pthread_mutex_lock(&hr_fmt_global_mu);

    dir = opendir(dir_path);
    if (dir == NULL) {
        hr_fmt_set_err(err, err_len, "cannot open folder");
        rc = HR_FMT_IO;
        goto out;
    }
    while ((de = readdir(dir)) != NULL) {
        char full[PATH_MAX];
        struct stat st;
        char ext[16];
        if (de->d_name[0] == '.') {
            continue;
        }
        folder_ext_of(de->d_name, ext, sizeof(ext));
        if (!folder_is_image_ext(ext)) {
            continue;
        }
        snprintf(full, sizeof(full), "%s/%s", dir_path, de->d_name);
        if (stat(full, &st) != 0 || !S_ISREG(st.st_mode)) {
            continue;
        }
        if (count >= FOLDER_MAX_ENTRIES) {
            break;
        }
        if (count == cap) {
            size_t ncap = (cap == 0) ? 64 : cap * 2;
            struct FolderEntry *nb = (struct FolderEntry *)realloc(entries, ncap * sizeof(*nb));
            if (nb == NULL) {
                hr_fmt_set_err(err, err_len, "out of memory");
                rc = HR_FMT_OOM;
                goto out;
            }
            entries = nb;
            cap = ncap;
        }
        entries[count].name = strdup(de->d_name);
        if (entries[count].name == NULL) {
            hr_fmt_set_err(err, err_len, "out of memory");
            rc = HR_FMT_OOM;
            goto out;
        }
        count++;
    }
    closedir(dir);
    dir = NULL;

    if (count == 0) {
        hr_fmt_set_err(err, err_len, "no images found in folder");
        rc = HR_FMT_EMPTY;
        goto out;
    }

    qsort(entries, count, sizeof(*entries), folder_entry_cmp);

    if (!mz_zip_writer_init_file(&zip, out_cbz, 0)) {
        hr_fmt_set_err(err, err_len, "cannot create output archive");
        rc = HR_FMT_IO;
        goto out;
    }

    for (size_t i = 0; i < count; i++) {
        char full[PATH_MAX];
        char ext[16];
        char zname[64];
        FILE *fp = NULL;
        long fsize = 0;
        size_t got = 0;
        unsigned char *buf = NULL;

        snprintf(full, sizeof(full), "%s/%s", dir_path, entries[i].name);
        fp = fopen(full, "rb");
        if (fp == NULL) {
            continue;
        }
        if (fseek(fp, 0, SEEK_END) != 0) {
            fclose(fp);
            continue;
        }
        fsize = ftell(fp);
        rewind(fp);
        if (fsize <= 0 || (size_t)fsize > FOLDER_MAX_ENTRY_BYTES) {
            fclose(fp);
            continue;
        }
        buf = (unsigned char *)malloc((size_t)fsize);
        if (buf == NULL) {
            fclose(fp);
            hr_fmt_set_err(err, err_len, "out of memory");
            rc = HR_FMT_OOM;
            goto out;
        }
        got = fread(buf, 1, (size_t)fsize, fp);
        fclose(fp);
        if (got != (size_t)fsize) {
            free(buf);   /* short read: drop the page (V-14) */
            continue;
        }
        folder_ext_of(entries[i].name, ext, sizeof(ext));
        snprintf(zname, sizeof(zname), "%05zu.%s", i + 1, ext);
        if (!mz_zip_writer_add_mem(&zip, zname, buf, got, MZ_NO_COMPRESSION)) {
            free(buf);
            hr_fmt_set_err(err, err_len, "cannot write page to output archive");
            rc = HR_FMT_IO;
            goto out;
        }
        free(buf);
        if (progress != NULL) {
            progress((int)((i + 1) * 100 / count), user);
        }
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
    if (zip.m_pState != NULL) {
        mz_zip_writer_end(&zip);
    }
    if (dir != NULL) {
        closedir(dir);
    }
    if (entries != NULL) {
        for (size_t i = 0; i < count; i++) {
            free(entries[i].name);
        }
        free(entries);
    }
    pthread_mutex_unlock(&hr_fmt_global_mu);
    return rc;
}
