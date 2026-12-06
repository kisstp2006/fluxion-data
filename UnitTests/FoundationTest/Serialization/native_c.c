/* SPDX-License-Identifier: BSL-1.0 */
/* The C API from C: a save written field by field, framed, read back,
   checked against bytes the Zig library writes for the same value, and
   walked by its schema description. */
#include "fluxion_test.h"
#include "fluxion_data.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void *heap(void *context, void *ptr, size_t old_size, size_t new_size) {
    (void)context;
    (void)old_size;
    if (!new_size) {
        free(ptr);
        return NULL;
    }
    return realloc(ptr, new_size);
}

/* struct{name:[]u8,level:u16,at:struct{x:f32,y:f32},tint:enum(u8){red,green,blue},
          carrying:?u32,scores:[3]i16,shapes:[]union{circle:f32,box:struct{x:f32,y:f32},nothing:bool}}
   = { "Ada", 4096, {1.5, -2.25}, green, 7, {-1, 0, 32000}, {circle 2.5, box {3, 4}, nothing true} },
   as the Zig library writes it, checksum on. */
static const char player_schema[] =
    "struct{name:[]u8,level:u16,at:struct{x:f32,y:f32},tint:enum(u8){red,green,blue},carrying:?u32,"
    "scores:[3]i16,shapes:[]union{circle:f32,box:struct{x:f32,y:f32},nothing:bool}}";
static const uint8_t player_file[] = {
    0x46, 0x58, 0x44, 0x54, 0x01, 0x01, 0x19, 0xb6, 0x9f, 0x97, 0xfa, 0x50, 0xf2, 0x6b, 0x03, 0x41, 0x64, 0x61,
    0x80, 0x20, 0x00, 0x00, 0xc0, 0x3f, 0x00, 0x00, 0x10, 0xc0, 0x01, 0x01, 0x07, 0x01, 0x00, 0x80, 0xf4, 0x03,
    0x03, 0x00, 0x00, 0x00, 0x20, 0x40, 0x01, 0x00, 0x00, 0x40, 0x40, 0x00, 0x00, 0x80, 0x40, 0x02, 0x01, 0xc2,
    0x39, 0xea, 0xd4};

static void write_player(fx_data_writer *w, uint64_t fingerprint) {
    size_t start;
    const int16_t scores[3] = {-1, 0, 32000};
    const float box[2] = {3, 4};
    FX_CHECK(fx_data_write_frame_begin(w, &start) == FX_DATA_OK);
    fx_data_write_bytes(w, "Ada", 3);
    fx_data_write_uint(w, 4096, 16);
    fx_data_write_f32(w, 1.5f);
    fx_data_write_f32(w, -2.25f);
    fx_data_write_uint(w, 1, 8);
    fx_data_write_optional(w, 1);
    fx_data_write_uint(w, 7, 32);
    fx_data_write_ints(w, scores, 3, sizeof scores[0], 16, 1);
    fx_data_write_length(w, 3);
    fx_data_write_length(w, 0);
    fx_data_write_f32(w, 2.5f);
    fx_data_write_length(w, 1);
    fx_data_write_f32s(w, box, 2);
    fx_data_write_length(w, 2);
    fx_data_write_bool(w, 1);
    FX_CHECK(fx_data_write_frame_end(w, start, fingerprint, 1) == FX_DATA_OK);
}

static void test_player(void) {
    fx_data_schema_info info;
    FX_CHECK(fx_data_schema_inspect(player_schema, sizeof player_schema - 1, &info) == FX_DATA_OK);
    FX_CHECK(info.fingerprint == 0x6bf250fa979fb619ull);
    FX_CHECK(info.allocates);
    FX_CHECK(info.minimum_size == 1 + 1 + 8 + 1 + 1 + 3 + 1);

    fx_data_writer w;
    fx_data_writer_init_alloc(&w, heap, NULL);
    write_player(&w, info.fingerprint);
    FX_CHECK(w.status == FX_DATA_OK);
    FX_CHECK(w.length == sizeof player_file);
    FX_CHECK(memcmp(w.bytes, player_file, sizeof player_file) == 0);
    fx_data_writer_release(&w);

    /* A fixed buffer exactly the right size takes it too. */
    uint8_t exact[sizeof player_file];
    fx_data_writer_init_fixed(&w, exact, sizeof exact);
    write_player(&w, info.fingerprint);
    FX_CHECK(w.status == FX_DATA_OK && memcmp(exact, player_file, sizeof exact) == 0);
    /* One byte short, it fails and says why. */
    uint8_t short_buffer[sizeof player_file - 1];
    fx_data_writer_init_fixed(&w, short_buffer, sizeof short_buffer);
    size_t start;
    fx_data_write_frame_begin(&w, &start);
    fx_data_write_raw(&w, player_file + 14, sizeof player_file - 18);
    FX_CHECK(fx_data_write_frame_end(&w, start, info.fingerprint, 1) == FX_DATA_NO_SPACE);

    /* Read back. */
    fx_data_reader r;
    FX_CHECK(fx_data_reader_open(&r, player_file, sizeof player_file, info.fingerprint, 1) == FX_DATA_OK);
    const uint8_t *name;
    size_t name_len;
    FX_CHECK(fx_data_read_bytes(&r, &name, &name_len) == FX_DATA_OK && name_len == 3 && memcmp(name, "Ada", 3) == 0);
    uint64_t level;
    FX_CHECK(fx_data_read_uint(&r, 16, &level) == FX_DATA_OK && level == 4096);
    float x, y;
    FX_CHECK(fx_data_read_f32(&r, &x) == FX_DATA_OK && x == 1.5f);
    FX_CHECK(fx_data_read_f32(&r, &y) == FX_DATA_OK && y == -2.25f);
    const int64_t colours[3] = {0, 1, 2};
    size_t tint;
    FX_CHECK(fx_data_read_enum(&r, 8, 0, colours, 3, &tint) == FX_DATA_OK && tint == 1);
    uint8_t present;
    uint64_t carrying;
    FX_CHECK(fx_data_read_optional(&r, &present) == FX_DATA_OK && present == 1);
    FX_CHECK(fx_data_read_uint(&r, 32, &carrying) == FX_DATA_OK && carrying == 7);
    int16_t scores[3];
    FX_CHECK(fx_data_read_ints(&r, scores, 3, sizeof scores[0], 16, 1) == FX_DATA_OK);
    FX_CHECK(scores[0] == -1 && scores[1] == 0 && scores[2] == 32000);
    size_t shapes;
    FX_CHECK(fx_data_read_count(&r, 2, &shapes) == FX_DATA_OK && shapes == 3);
    uint64_t arm;
    float f;
    FX_CHECK(fx_data_read_arm(&r, 3, &arm) == FX_DATA_OK && arm == 0);
    FX_CHECK(fx_data_read_f32(&r, &f) == FX_DATA_OK && f == 2.5f);
    FX_CHECK(fx_data_read_arm(&r, 3, &arm) == FX_DATA_OK && arm == 1);
    float b[2];
    FX_CHECK(fx_data_read_f32s(&r, b, 2) == FX_DATA_OK && b[0] == 3 && b[1] == 4);
    uint8_t truth;
    FX_CHECK(fx_data_read_arm(&r, 3, &arm) == FX_DATA_OK && arm == 2);
    FX_CHECK(fx_data_read_bool(&r, &truth) == FX_DATA_OK && truth == 1);
    FX_CHECK(fx_data_reader_remaining(&r) == 0);

    /* The walker agrees it is one whole value. */
    const uint8_t *payload;
    size_t payload_len, consumed;
    FX_CHECK(fx_data_frame_open(player_file, sizeof player_file, info.fingerprint, 1, &payload, &payload_len, NULL) == FX_DATA_OK);
    FX_CHECK(fx_data_schema_skip(player_schema, sizeof player_schema - 1, payload, payload_len, 1, &consumed) == FX_DATA_OK);
    FX_CHECK(consumed == payload_len);

    /* And every way the frame can be wrong. */
    uint8_t bent[sizeof player_file];
    memcpy(bent, player_file, sizeof bent);
    bent[20] ^= 0x40;
    FX_CHECK(fx_data_frame_open(bent, sizeof bent, info.fingerprint, 1, NULL, NULL, NULL) == FX_DATA_BAD_CHECKSUM);
    FX_CHECK(fx_data_frame_open(player_file, sizeof player_file, 1234, 1, NULL, NULL, NULL) == FX_DATA_SCHEMA_MISMATCH);
    FX_CHECK(fx_data_frame_open(player_file, 13, info.fingerprint, 1, NULL, NULL, NULL) == FX_DATA_NOT_FLUXION_DATA);
    memcpy(bent, player_file, sizeof bent);
    bent[4] = 2;
    FX_CHECK(fx_data_frame_open(bent, sizeof bent, info.fingerprint, 1, NULL, NULL, NULL) == FX_DATA_UNSUPPORTED_VERSION);
    FX_CHECK(fx_data_frame_open(player_file, 16, info.fingerprint, 1, NULL, NULL, NULL) == FX_DATA_TRUNCATED);
}

static void test_integers(void) {
    uint8_t out[FX_DATA_MAX_INT_SIZE];
    size_t used;
    int64_t v;
    uint64_t u, lo, hi;
    /* Zigzag keeps a small negative small: -64..63 is one byte. */
    FX_CHECK(fx_data_encode_int(out, -64, 32) == 1 && out[0] == 127);
    FX_CHECK(fx_data_encode_int(out, 63, 32) == 1 && out[0] == 126);
    FX_CHECK(fx_data_encode_int(out, -65, 32) == 2);
    FX_CHECK(fx_data_decode_int(out, 2, 32, &v, &used) == FX_DATA_OK && v == -65 && used == 2);
    /* Eight bits or fewer is a byte, a signed one sign-extended. */
    FX_CHECK(fx_data_encode_int(out, -3, 3) == 1 && out[0] == 0xFD);
    FX_CHECK(fx_data_decode_int(out, 1, 3, &v, &used) == FX_DATA_OK && v == -3);
    out[0] = 0x04;
    FX_CHECK(fx_data_decode_int(out, 1, 3, &v, &used) == FX_DATA_OVERFLOW);
    FX_CHECK(fx_data_decode_uint(out, 1, 3, &u, &used) == FX_DATA_OK && u == 4);
    out[0] = 0x08;
    FX_CHECK(fx_data_decode_uint(out, 1, 3, &u, &used) == FX_DATA_OVERFLOW);
    /* 128 bits: the most negative i128 is the largest zigzag number. */
    FX_CHECK(fx_data_encode_int128(out, 0, 0x8000000000000000ull, 128, 1) == 19);
    FX_CHECK(out[18] == 0x03);
    FX_CHECK(fx_data_decode_int128(out, 19, 128, 1, &lo, &hi, &used) == FX_DATA_OK && lo == 0 && hi == 0x8000000000000000ull);
    FX_CHECK(fx_data_decode_int128(out, 18, 128, 1, &lo, &hi, &used) == FX_DATA_TRUNCATED);
    /* Counts and arms. */
    const uint8_t claim[] = {0xFF, 0xFF, 0xFF, 0xFF, 0x0F};
    uint64_t count;
    FX_CHECK(fx_data_decode_count(claim, sizeof claim, 1, &count, &used) == FX_DATA_TOO_MANY_ELEMENTS);
    const uint8_t nine[] = {9};
    FX_CHECK(fx_data_decode_arm(nine, 1, 3, &u, &used) == FX_DATA_BAD_UNION);
    FX_CHECK(fx_data_decode_arm(nine, 1, 10, &u, &used) == FX_DATA_OK && u == 9);
    /* Misuse is the caller's. */
    FX_CHECK(fx_data_decode_uint(out, 1, 0, &u, &used) == FX_DATA_INVALID_ARGUMENT);
    FX_CHECK(fx_data_encode_uint(out, 256, 8) == 0);
    FX_CHECK(fx_data_crc32("123456789", 9) == 0xCBF43926u);
    FX_CHECK(fx_data_xxh64("", 0, 0) == 0xEF46DB3751D8E999ull);
    FX_CHECK(strcmp(fx_data_status_name(FX_DATA_BAD_CHECKSUM), "bad checksum") == 0);
    FX_CHECK(fx_data_abi_version() == FX_DATA_ABI_VERSION);
}

static void test_runs(void) {
    uint32_t tiles[1000], back[1000];
    for (int i = 0; i < 1000; ++i) tiles[i] = (i % 4 == 0) ? (uint32_t)(i * 7 % 400) : 0;
    fx_data_writer w;
    fx_data_writer_init_alloc(&w, heap, NULL);
    FX_CHECK(fx_data_write_ints(&w, tiles, 1000, 4, 32, 0) == FX_DATA_OK);
    size_t one_by_one = 0;
    for (int i = 0; i < 1000; ++i) {
        uint8_t tmp[10];
        one_by_one += fx_data_encode_uint(tmp, tiles[i], 32);
    }
    FX_CHECK(w.length == one_by_one);
    fx_data_reader r;
    fx_data_reader_init(&r, w.bytes, w.length);
    FX_CHECK(fx_data_read_ints(&r, back, 1000, 4, 32, 0) == FX_DATA_OK && memcmp(tiles, back, sizeof tiles) == 0);
    fx_data_writer_release(&w);
}

int main(void) {
    test_player();
    test_integers();
    test_runs();
    return fx_test_result("C API tests");
}
