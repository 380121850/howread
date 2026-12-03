/* hr_miniz.c - the ONE translation unit that compiles miniz's implementation.
 *
 * libmobi vendors miniz as src/miniz.c (amalgamated) but its src/miniz.h
 * disables the archive APIs and stdio; the EPUB/CBZ writers need them, so the
 * full implementation lives here. MINIZ_NO_ZLIB_COMPATIBLE_NAMES keeps miniz
 * from redefining crc32/deflate (zlib is linked for libarchive).
 */
#define MINIZ_NO_ZLIB_COMPATIBLE_NAMES
#include "miniz.c"
