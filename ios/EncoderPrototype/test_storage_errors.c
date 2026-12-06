#include "ShelfEncoder.h"
#include <assert.h>
#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

/* GNU linker wrappers simulate failures at the actual adapter I/O boundary. */
static int write_fault, flush_fault, close_fault;
extern size_t __real_fwrite(const void *, size_t, size_t, FILE *);
extern int __real_fflush(FILE *);
extern int __real_fclose(FILE *);
size_t __wrap_fwrite(const void *p, size_t s, size_t n, FILE *f) {
    if (write_fault) { errno = ENOSPC; return 0; }
    return __real_fwrite(p, s, n, f);
}
int __wrap_fflush(FILE *f) {
    if (flush_fault) { errno = ENOSPC; return EOF; }
    return __real_fflush(f);
}
int __wrap_fclose(FILE *f) {
    int status = __real_fclose(f);
    if (close_fault) { errno = EIO; return EOF; }
    return status;
}

typedef struct { int position; int fail; int cancel; } Input;
static long read_pcm(void *ctx, int16_t *out, size_t capacity) {
    Input *in = ctx;
    if (in->fail && in->position) return -1;
    int frames = 88200 - in->position;
    if (frames > (int)capacity) frames = (int)capacity;
    for (int i=0; i<frames; i++) {
        int16_t sample = (int16_t)(sin((in->position+i)*440.0*6.283185307/44100)*10000);
        out[i*2] = sample; out[i*2+1] = sample;
    }
    in->position += frames;
    return frames;
}
static int cancelled(void *ctx) {
    Input *in = ctx;
    return in->cancel && in->position > 0;
}
static int encode(const char *path, Input *input, int *error) {
    return shelf_encode_bitrate_with_error(path,44100,2,192,read_pcm,cancelled,input,error);
}
static void check_failure(const char *path, Input input, int expected_status, int expected_errno) {
    int error = -1;
    assert(encode(path, &input, &error) == expected_status);
    assert(error == expected_errno);
    assert(access(path, F_OK) != 0);
}
int main(void) {
    int error = -1;
    Input input={0};
    assert(encode("valid.mp3", &input, &error) == SHELF_OK && error == 0);
    puts("PASS: real PCM-to-MP3 encode, no storage error");
    FILE *f = fopen("occupied.mp3", "wb");
    assert(f && fputs("sentinel",f) >= 0 && fclose(f) == 0);
    input=(Input){0};
    assert(encode("occupied.mp3", &input, &error) == SHELF_IO && error == EEXIST);
    f = fopen("occupied.mp3","rb"); char sentinel[9]={0};
    assert(f && fread(sentinel,1,8,f) == 8 && fclose(f) == 0 && !strcmp(sentinel,"sentinel"));
    puts("PASS: exclusive-open failure preserves errno and existing bytes");
    check_failure("missing-dir/out.mp3", (Input){0}, SHELF_IO, ENOENT);
    puts("PASS: missing destination directory reports ENOENT");
    write_fault=1;
    check_failure("write-failed.mp3", (Input){0}, SHELF_IO, ENOSPC);
    write_fault=0;
    puts("PASS: write ENOSPC survives cleanup");
    flush_fault=1;
    check_failure("flush-failed.mp3", (Input){0}, SHELF_IO, ENOSPC);
    flush_fault=0;
    puts("PASS: flush ENOSPC survives cleanup");
    close_fault=1;
    check_failure("close-failed.mp3", (Input){0}, SHELF_IO, EIO);
    close_fault=0;
    puts("PASS: close EIO survives cleanup");
    check_failure("reader-failed.mp3", (Input){.fail=1}, SHELF_IO, 0);
    puts("PASS: PCM read failure not mislabeled storage failure");
    check_failure("cancelled.mp3", (Input){.cancel=1}, SHELF_CANCELLED, 0);
    puts("PASS: cancellation deletes partial output without storage error");
    input=(Input){0}; error=-1;
    assert(shelf_encode_bitrate_with_error("invalid-rate.mp3",44100,2,127,read_pcm,cancelled,&input,&error) == SHELF_INVALID && error == 0);
    assert(access("invalid-rate.mp3",F_OK)!=0);
    puts("PASS: invalid bitrate leaves no output or stale errno");
    input=(Input){0};
    assert(shelf_encode("legacy.mp3",44100,2,read_pcm,cancelled,&input) == SHELF_OK);
    puts("PASS: backward-compatible legacy encoder API");
    return 0;
}
