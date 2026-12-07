/* host stand-in for miniz's tinfl (absw_png.c), over zlib */
#include <stdlib.h>
#include <zlib.h>
#define TINFL_FLAG_PARSE_ZLIB_HEADER 1
static inline void *tinfl_decompress_mem_to_heap(const void *src, size_t len, size_t *out_len, int flags) {
  (void)flags;
  size_t cap = len * 4 + 1024;
  unsigned char *out = malloc(cap);
  z_stream z = {0};
  inflateInit(&z);
  z.next_in = (unsigned char *)src, z.avail_in = (uInt)len;
  for (;;) {
    z.next_out = out + z.total_out, z.avail_out = (uInt)(cap - z.total_out);
    int r = inflate(&z, Z_NO_FLUSH);
    if (r == Z_STREAM_END)
      break;
    if (r != Z_OK && r != Z_BUF_ERROR) {
      inflateEnd(&z);
      free(out);
      return NULL;
    }
    if (z.avail_out == 0) {
      cap *= 2;
      out = realloc(out, cap);
    } else if (r == Z_BUF_ERROR) {
      inflateEnd(&z);
      free(out);
      return NULL;
    }
  }
  *out_len = z.total_out;
  inflateEnd(&z);
  return out;
}
static inline void mz_free(void *p) { free(p); }
#define TINFL_DECOMPRESS_MEM_TO_MEM_FAILED ((size_t)(-1))
static inline size_t tinfl_decompress_mem_to_mem(void *out, size_t out_len, const void *src, size_t src_len, int flags) {
  z_stream z = {0};
  inflateInit2(&z, (flags & TINFL_FLAG_PARSE_ZLIB_HEADER) ? 15 : -15);
  z.next_in = (unsigned char *)src, z.avail_in = (uInt)src_len;
  z.next_out = out, z.avail_out = (uInt)out_len;
  int r = inflate(&z, Z_FINISH);
  size_t n = z.total_out;
  inflateEnd(&z);
  return (r == Z_STREAM_END || r == Z_OK || r == Z_BUF_ERROR) ? n : TINFL_DECOMPRESS_MEM_TO_MEM_FAILED;
}
