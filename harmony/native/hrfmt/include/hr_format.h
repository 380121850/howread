/* hr_format.h - C API for the HarmonyOS format converters (libhrfmt).
 *
 * AZW/AZW3 -> EPUB   (libmobi)
 * AZW4     -> PDF    (libmobi Print Replica extraction)
 * DOC      -> HTML   (antiword)
 * CBR      -> CBZ    (libarchive RAR/RAR5 reader + miniz writer)
 * folder   -> CBZ    (miniz; image folder as a book)
 * archive list/extract (libarchive: zip/tar/rar/cpio)
 *
 * All converters write to the EXACT output path given by the caller (no
 * suffix is appended) and never rename; the ArkTS side owns .tmp -> final.
 * Every entry point takes a global lock, so calls are serialised (antiword
 * keeps global state; conversion is a low-frequency operation).
 */
#ifndef HR_FORMAT_H
#define HR_FORMAT_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    HR_FMT_OK = 0,
    HR_FMT_UNSUPPORTED = 1,
    HR_FMT_DRM = 2,
    HR_FMT_CORRUPT = 3,
    HR_FMT_IO = 4,
    HR_FMT_EMPTY = 5,      /* archive contains no images */
    HR_FMT_OOM = 6,
    HR_FMT_CANCELLED = 7
} HrFmtResult;

/* progress callback: percent 0..100, invoked from the worker thread */
typedef void (*HrProgressFn)(int percent, void *user);

/* AZW/MOBI/KF8 -> EPUB at out_epub (exact path, ".epub" included). */
int hr_convert_mobi(const char *in_path, const char *out_epub,
                    HrProgressFn progress, void *user,
                    char *err, int err_len);

/* AZW4 (Print Replica) -> embedded PDF at out_pdf (exact path). */
int hr_convert_azw4(const char *in_path, const char *out_pdf,
                    char *err, int err_len);

/* Word 6/95/97/2000/2002/2003 -> HTML at out_html (exact path). */
int hr_convert_doc(const char *in_path, const char *out_html,
                   char *err, int err_len);

/* CBR (RAR4/RAR5) -> CBZ at out_cbz (exact path); progress may be NULL.
 * skipped_pages (may be NULL) receives the number of page images dropped
 * because their header/data could not be read; 0 on a clean conversion. */
int hr_convert_cbr(const char *in_path, const char *out_cbz,
                   HrProgressFn progress, void *user,
                   int *skipped_pages,
                   char *err, int err_len);

/* Folder of images (natural filename order) -> CBZ at out_cbz. */
int hr_pack_cbz(const char *dir_path, const char *out_cbz,
                HrProgressFn progress, void *user,
                char *err, int err_len);

/* List archive entries as JSON: [{"name":"..","size":N,"isDir":bool,"enc":bool}]
 * On success *out_json is a malloc'ed NUL-terminated UTF-8 string (free with
 * hr_free) and HR_FMT_OK is returned. */
int hr_archive_list(const char *in_path, char **out_json,
                    char *err, int err_len);

/* Extract one entry (exact name) from an archive to out_path. */
int hr_archive_extract(const char *in_path, const char *entry_name,
                       const char *out_path, char *err, int err_len);

/* Free a string returned by hr_archive_list. */
void hr_free(void *p);

#ifdef __cplusplus
}
#endif
#endif /* HR_FORMAT_H */
