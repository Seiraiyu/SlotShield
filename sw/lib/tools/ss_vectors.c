/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_vectors.c: see ss_vectors.h. The parser is ss_mlkem_prog_test.c's (plan ss 5.A). */
#include "ss_vectors.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

uint32_t ss_le32(const uint8_t *b) {
  return (uint32_t)b[0] | (uint32_t)b[1] << 8 | (uint32_t)b[2] << 16 | (uint32_t)b[3] << 24;
}

const uint8_t *ss_vec(const struct ss_vecs *v, unsigned i) { return v->rec + (size_t)i * v->len; }

int ss_vecs_load(struct ss_vecs *v, const char *dir, const char *name, unsigned code) {
  char path[4096], line[1024];
  size_t cap = (size_t)1 << 20, n = 0, want;
  uint8_t *b = malloc(cap);
  FILE *f;
  memset(v, 0, sizeof *v);
  snprintf(path, sizeof path, "%s/%s", dir, name);
  f = fopen(path, "r");
  if (f == NULL || b == NULL) {
    printf("cannot read %s\n", path);
    if (f != NULL) fclose(f);
    free(b);
    return -1;
  }
  while (fgets(line, sizeof line, f) != NULL) {
    const char *p = line;
    while (*p == ' ' || *p == '\t') p++;
    if (p[0] == '/' && p[1] == '/') continue;
    for (;;) {
      unsigned x;
      int used;
      if (sscanf(p, " %2x%n", &x, &used) != 1) break;
      if (n == cap) {
        uint8_t *nb = realloc(b, cap * 2);
        if (nb == NULL) break;
        b = nb;
        cap *= 2;
      }
      b[n++] = (uint8_t)x;
      p += used;
    }
  }
  fclose(f);
  want = n >= 16 ? 16 + (size_t)ss_le32(b + 8) * ss_le32(b + 12) + 4 : 0;
  if (n < 20 || memcmp(b, "SSKV", 4) != 0 || b[4] != 1 || b[5] != code || n != want ||
      memcmp(b + n - 4, "END!", 4) != 0) {
    printf("%s: not an SSKV v1 file of function %u\n", path, code);
    free(b);
    return -1;
  }
  v->buf = b;
  v->rec = b + 16;
  v->count = ss_le32(b + 8);
  v->len = ss_le32(b + 12);
  return 0;
}

void ss_vecs_free(struct ss_vecs *v) {
  free(v->buf);
  memset(v, 0, sizeof *v);
}
