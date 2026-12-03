/* hr_format.c - shared plumbing for the HarmonyOS format converters.
 *
 * One global mutex serialises every conversion: antiword keeps process-wide
 * state (options, diagram, output stream) and libmobi prints to stdout.
 * Conversion is a low-frequency operation, so serialising is acceptable.
 */
#include <pthread.h>
#include <stdio.h>
#include <string.h>

#include "hr_format.h"

pthread_mutex_t hr_fmt_global_mu = PTHREAD_MUTEX_INITIALIZER;

/* Small shared helpers (kept in C so the three converters stay standalone). */
void hr_fmt_set_err(char *err, int err_len, const char *msg)
{
    if (err != NULL && err_len > 0) {
        snprintf(err, err_len, "%s", msg != NULL ? msg : "");
    }
}
