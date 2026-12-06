#include "ShelfEncoder.h"
#include <lame.h>
#include <stdlib.h>
#include <errno.h>

int shelf_write_all(ShelfWrite write, void *context, const unsigned char *bytes, size_t count) {
    if (!write || (!bytes && count)) return SHELF_INVALID;
    while (count) {
        long n = write(context, bytes, count);
        if (n <= 0 || (size_t)n > count) return SHELF_IO;
        bytes += n;
        count -= (size_t)n;
    }
    return SHELF_OK;
}
typedef struct {
    FILE *file;
    int error;
} ShelfFileWriter;
static long file_write(void *context, const unsigned char *bytes, size_t count) {
    ShelfFileWriter *writer = context;
    errno = 0;
    size_t n = fwrite(bytes, 1, count, writer->file);
    if (ferror(writer->file) || n == 0) {
        writer->error = errno ? errno : EIO;
        return -1;
    }
    return (long)n;
}
int shelf_encode(const char *destination, int rate, int channels,
                 ShelfRead read, ShelfCancelled cancelled, void *context) {
    return shelf_encode_bitrate(destination, rate, channels, 192, read, cancelled, context);
}
int shelf_encode_bitrate(const char *destination, int rate, int channels, int bitrate,
                         ShelfRead read, ShelfCancelled cancelled, void *context) {
    return shelf_encode_bitrate_with_error(destination, rate, channels, bitrate,
                                           read, cancelled, context, NULL);
}
int shelf_encode_bitrate_with_error(const char *destination, int rate, int channels, int bitrate,
                                    ShelfRead read, ShelfCancelled cancelled, void *context,
                                    int *storage_error) {
    if (storage_error) *storage_error = 0;
    if (!destination || !read || (channels != 1 && channels != 2) ||
        (rate != 32000 && rate != 44100 && rate != 48000) ||
        (bitrate != 128 && bitrate != 192 && bitrate != 256 && bitrate != 320)) return SHELF_INVALID;
    if (cancelled && cancelled(context)) return SHELF_CANCELLED;
    lame_t encoder = lame_init();
    if (!encoder) return SHELF_ENCODER;
    int result = SHELF_ENCODER;
    FILE *file = NULL;
    if (lame_set_in_samplerate(encoder, rate) < 0 ||
        lame_set_out_samplerate(encoder, rate) < 0 ||
        lame_set_num_channels(encoder, channels) < 0 ||
        lame_set_brate(encoder, bitrate) < 0 || lame_set_quality(encoder, 2) < 0 ||
        lame_init_params(encoder) < 0) goto done;
    /* Exclusive creation: never truncate or append to an existing user file. */
    errno = 0;
    file = fopen(destination, "wbx");
    if (!file) {
        if (storage_error) *storage_error = errno ? errno : EIO;
        result = SHELF_IO;
        goto done;
    }
    ShelfFileWriter writer = {file, 0};
    int16_t pcm[4096 * 2];
    /* LAME requires at least 1.25 * frames + 7200 bytes. */
    unsigned char output[16384];
    size_t total = 0;
    for (;;) {
        if (cancelled && cancelled(context)) { result = SHELF_CANCELLED; break; }
        long frames = read(context, pcm, 4096);
        if (frames < 0 || frames > 4096) { result = SHELF_IO; break; }
        if (cancelled && cancelled(context)) { result = SHELF_CANCELLED; break; }
        if (!frames) {
            if (!total) { result = SHELF_INVALID; break; }
            int n = lame_encode_flush(encoder, output, sizeof(output));
            result = n < 0 ? SHELF_ENCODER : shelf_write_all(file_write, &writer, output, (size_t)n);
            break;
        }
        /* One hour maximum; bound storage/work even for a bad reader. */
        total += (size_t)frames;
        if (total > (size_t)rate * 3600) { result = SHELF_INVALID; break; }
        int n = channels == 2
            ? lame_encode_buffer_interleaved(encoder, pcm, (int)frames, output, sizeof(output))
            : lame_encode_buffer(encoder, pcm, pcm, (int)frames, output, sizeof(output));
        if (n < 0) { result = SHELF_ENCODER; break; }
        result = shelf_write_all(file_write, &writer, output, (size_t)n);
        if (result != SHELF_OK) break;
    }
    if (cancelled && cancelled(context)) result = SHELF_CANCELLED;
    errno = 0;
    if (fflush(file) != 0 && result == SHELF_OK) {
        writer.error = errno ? errno : EIO;
        result = SHELF_IO;
    }
    errno = 0;
    if (fclose(file) != 0 && result == SHELF_OK) {
        writer.error = errno ? errno : EIO;
        result = SHELF_IO;
    }
    file = NULL;
    // Preserve the original failure before cleanup can change errno.
    if (result == SHELF_IO && storage_error) *storage_error = writer.error;
    if (result != SHELF_OK) remove(destination);
done:
    lame_close(encoder);
    return result;
}
