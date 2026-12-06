/* SPDX-License-Identifier: BSL-1.0 */
/*
 * Fluxion Data, the C core: the byte format of a Fluxion Data file.
 * See ../fluxion_data.h for the contract of every function here.
 *
 * Word-at-a-time throughout: a varint is a 7-bit shift loop over a
 * uint64_t (two of them for 128 bits), the CRC-32 is slicing-by-8, and a
 * run of integers is encoded or decoded in one call with the common case -
 * a value under 128, one byte - taken first.
 */
#include "fluxion_data.h"

#include <string.h>

#include "crc32_tables.inc"

uint32_t fx_data_abi_version(void) { return FX_DATA_ABI_VERSION; }

const char *fx_data_status_name(int status) {
    switch (status) {
    case FX_DATA_OK: return "ok";
    case FX_DATA_NO_SPACE: return "no space";
    case FX_DATA_TRUNCATED: return "truncated";
    case FX_DATA_OVERFLOW: return "overflow";
    case FX_DATA_BAD_BOOL: return "bad bool";
    case FX_DATA_BAD_ENUM: return "bad enum";
    case FX_DATA_BAD_UNION: return "bad union";
    case FX_DATA_TOO_MANY_ELEMENTS: return "too many elements";
    case FX_DATA_NOT_FLUXION_DATA: return "not fluxion data";
    case FX_DATA_UNSUPPORTED_VERSION: return "unsupported version";
    case FX_DATA_SCHEMA_MISMATCH: return "schema mismatch";
    case FX_DATA_BAD_CHECKSUM: return "bad checksum";
    case FX_DATA_OUT_OF_MEMORY: return "out of memory";
    case FX_DATA_INVALID_ARGUMENT: return "invalid argument";
    case FX_DATA_BAD_SCHEMA: return "bad schema";
    default: return "unknown status";
    }
}

/* ------------------------------------------------------------ little endian */

static FX_ALWAYS_INLINE uint32_t load32(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
static FX_ALWAYS_INLINE uint64_t load64(const uint8_t *p) { return (uint64_t)load32(p) | (uint64_t)load32(p + 4) << 32; }
static FX_ALWAYS_INLINE void store16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
}
static FX_ALWAYS_INLINE void store32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
    p[3] = (uint8_t)(v >> 24);
}
static FX_ALWAYS_INLINE void store64(uint8_t *p, uint64_t v) {
    store32(p, (uint32_t)v);
    store32(p + 4, (uint32_t)(v >> 32));
}
static int host_is_little(void) {
    const uint16_t one = 1;
    uint8_t first;
    memcpy(&first, &one, 1);
    return first == 1;
}

/* ------------------------------------------------------------------ CRC-32 */

uint32_t fx_data_crc32_update(uint32_t crc, const void *bytes, size_t length) {
    const uint8_t *p = (const uint8_t *)bytes;
    uint32_t c = ~crc;
    if (!p) return crc;
    while (length && ((uintptr_t)p & 7)) {
        c = fx_data_crc_table[0][(c ^ *p++) & 0xFF] ^ (c >> 8);
        --length;
    }
    while (length >= 8) {
        uint32_t a = load32(p) ^ c;
        uint32_t b = load32(p + 4);
        c = fx_data_crc_table[7][a & 0xFF] ^ fx_data_crc_table[6][(a >> 8) & 0xFF] ^ fx_data_crc_table[5][(a >> 16) & 0xFF] ^
            fx_data_crc_table[4][a >> 24] ^ fx_data_crc_table[3][b & 0xFF] ^ fx_data_crc_table[2][(b >> 8) & 0xFF] ^
            fx_data_crc_table[1][(b >> 16) & 0xFF] ^ fx_data_crc_table[0][b >> 24];
        p += 8;
        length -= 8;
    }
    while (length--) c = fx_data_crc_table[0][(c ^ *p++) & 0xFF] ^ (c >> 8);
    return ~c;
}

uint32_t fx_data_crc32(const void *bytes, size_t length) { return fx_data_crc32_update(0, bytes, length); }

/* ------------------------------------------------------------------- XXH64 */

#define XXP1 UINT64_C(0x9E3779B185EBCA87)
#define XXP2 UINT64_C(0xC2B2AE3D27D4EB4F)
#define XXP3 UINT64_C(0x165667B19E3779F9)
#define XXP4 UINT64_C(0x85EBCA77C2B2AE63)
#define XXP5 UINT64_C(0x27D4EB2F165667C5)

static FX_ALWAYS_INLINE uint64_t rotl64(uint64_t x, unsigned r) { return (x << r) | (x >> (64 - r)); }
static FX_ALWAYS_INLINE uint64_t xx_round(uint64_t acc, uint64_t input) { return rotl64(acc + input * XXP2, 31) * XXP1; }
static FX_ALWAYS_INLINE uint64_t xx_merge(uint64_t h, uint64_t v) { return (h ^ xx_round(0, v)) * XXP1 + XXP4; }

uint64_t fx_data_xxh64(const void *bytes, size_t length, uint64_t seed) {
    const uint8_t *p = (const uint8_t *)bytes;
    const uint8_t *end = p + length;
    uint64_t h;
    if (!p) length = 0, end = p;
    if (length >= 32) {
        uint64_t v1 = seed + XXP1 + XXP2, v2 = seed + XXP2, v3 = seed, v4 = seed - XXP1;
        const uint8_t *limit = end - 32;
        do {
            v1 = xx_round(v1, load64(p));
            v2 = xx_round(v2, load64(p + 8));
            v3 = xx_round(v3, load64(p + 16));
            v4 = xx_round(v4, load64(p + 24));
            p += 32;
        } while (p <= limit);
        h = rotl64(v1, 1) + rotl64(v2, 7) + rotl64(v3, 12) + rotl64(v4, 18);
        h = xx_merge(h, v1);
        h = xx_merge(h, v2);
        h = xx_merge(h, v3);
        h = xx_merge(h, v4);
    } else {
        h = seed + XXP5;
    }
    h += (uint64_t)length;
    while (p + 8 <= end) {
        h = rotl64(h ^ xx_round(0, load64(p)), 27) * XXP1 + XXP4;
        p += 8;
    }
    if (p + 4 <= end) {
        h = rotl64(h ^ (uint64_t)load32(p) * XXP1, 23) * XXP2 + XXP3;
        p += 4;
    }
    while (p < end) {
        h = rotl64(h ^ (uint64_t)(*p) * XXP5, 11) * XXP1;
        ++p;
    }
    h ^= h >> 33;
    h *= XXP2;
    h ^= h >> 29;
    h *= XXP3;
    h ^= h >> 32;
    return h;
}

uint64_t fx_data_fingerprint(const char *description, size_t length) { return fx_data_xxh64(description, length, 0); }

/* ------------------------------------------------------------------ zigzag */

static FX_ALWAYS_INLINE uint64_t mask64(uint32_t bits) { return bits >= 64 ? UINT64_MAX : ((UINT64_C(1) << bits) - 1); }

uint64_t fx_data_zigzag(int64_t value, uint32_t bits) {
    if (!bits || bits > 64) return 0;
    return (((uint64_t)value << 1) ^ (uint64_t)(value >> 63)) & mask64(bits);
}

int64_t fx_data_unzigzag(uint64_t value, uint32_t bits) {
    if (!bits || bits > 64) return 0;
    value &= mask64(bits);
    return (int64_t)((value >> 1) ^ (UINT64_C(0) - (value & 1)));
}

/* Mask (lo, hi) to `bits` of 1..128. */
static FX_ALWAYS_INLINE void mask128(uint64_t *lo, uint64_t *hi, uint32_t bits) {
    if (bits <= 64) {
        *lo &= mask64(bits);
        *hi = 0;
    } else {
        *hi &= mask64(bits - 64);
    }
}

void fx_data_zigzag128(uint64_t *lo, uint64_t *hi, uint32_t bits) {
    if (!lo || !hi || !bits || bits > 128) return;
    /* The sign is the top bit of the value as `bits` wide; the caller's
       halves are sign-extended, so the top bit of hi is the same bit. */
    uint64_t sign = (bits <= 64) ? (UINT64_C(0) - ((*lo >> (bits - 1)) & 1)) : (UINT64_C(0) - ((*hi >> (bits - 65)) & 1));
    uint64_t l = *lo << 1;
    uint64_t h = (*hi << 1) | (*lo >> 63);
    l ^= sign;
    h ^= sign;
    mask128(&l, &h, bits);
    *lo = l;
    *hi = h;
}

void fx_data_unzigzag128(uint64_t *lo, uint64_t *hi, uint32_t bits) {
    if (!lo || !hi || !bits || bits > 128) return;
    uint64_t l = *lo, h = *hi;
    mask128(&l, &h, bits);
    uint64_t sign = UINT64_C(0) - (l & 1);
    l = (l >> 1) | (h << 63);
    h >>= 1;
    *lo = l ^ sign;
    *hi = h ^ sign;
}

/* ----------------------------------------------------------------- varints */

static FX_ALWAYS_INLINE size_t put_varint64(uint8_t *out, uint64_t v) {
    if (FX_LIKELY(v < 0x80)) {
        out[0] = (uint8_t)v;
        return 1;
    }
    size_t n = 0;
    do {
        out[n++] = (uint8_t)(v | 0x80);
        v >>= 7;
    } while (v >= 0x80);
    out[n++] = (uint8_t)v;
    return n;
}

static FX_ALWAYS_INLINE size_t put_varint128(uint8_t *out, uint64_t lo, uint64_t hi) {
    if (!hi) return put_varint64(out, lo);
    size_t n = 0;
    while (hi || lo >= 0x80) {
        out[n++] = (uint8_t)(lo | 0x80);
        lo = (lo >> 7) | (hi << 57);
        hi >>= 7;
    }
    out[n++] = (uint8_t)lo;
    return n;
}

size_t fx_data_varint_put(uint8_t *out, uint64_t value) { return out ? put_varint64(out, value) : 0; }
size_t fx_data_varint_put128(uint8_t *out, uint64_t lo, uint64_t hi) { return out ? put_varint128(out, lo, hi) : 0; }

size_t fx_data_varint_size(uint64_t value) {
    size_t n = 1;
    while (value >= 0x80) {
        value >>= 7;
        ++n;
    }
    return n;
}

/* An unsigned varint that must fit in `bits` (1..64). The shift stops
   growing once it is past the type, so endless 0x80 padding is read, as the
   format has always read it, without the shift wrapping. */
static FX_ALWAYS_INLINE int get_varint64(const uint8_t *p, size_t n, uint32_t bits, uint64_t *value, size_t *consumed) {
    if (FX_LIKELY(n != 0 && p[0] < 0x80)) {
        uint64_t v = p[0];
        if (FX_UNLIKELY(bits < 7 && (v >> bits) != 0)) return FX_DATA_OVERFLOW;
        *value = v;
        *consumed = 1;
        return FX_DATA_OK;
    }
    uint64_t r = 0;
    uint32_t shift = 0;
    for (size_t i = 0; i < n; ++i) {
        uint64_t s = p[i] & 0x7F;
        if (shift >= bits) {
            if (s) return FX_DATA_OVERFLOW;
        } else {
            if (bits - shift < 7 && (s >> (bits - shift)) != 0) return FX_DATA_OVERFLOW;
            r |= s << shift;
            shift += 7;
        }
        if (!(p[i] & 0x80)) {
            *value = r;
            *consumed = i + 1;
            return FX_DATA_OK;
        }
    }
    return FX_DATA_TRUNCATED;
}

static FX_ALWAYS_INLINE int get_varint128(const uint8_t *p, size_t n, uint32_t bits, uint64_t *lo, uint64_t *hi, size_t *consumed) {
    uint64_t l = 0, h = 0;
    uint32_t shift = 0;
    for (size_t i = 0; i < n; ++i) {
        uint64_t s = p[i] & 0x7F;
        if (shift >= bits) {
            if (s) return FX_DATA_OVERFLOW;
        } else {
            if (bits - shift < 7 && (s >> (bits - shift)) != 0) return FX_DATA_OVERFLOW;
            if (shift < 64) {
                l |= s << shift;
                if (shift > 57) h |= s >> (64 - shift);
            } else {
                h |= s << (shift - 64);
            }
            shift += 7;
        }
        if (!(p[i] & 0x80)) {
            *lo = l;
            *hi = h;
            *consumed = i + 1;
            return FX_DATA_OK;
        }
    }
    return FX_DATA_TRUNCATED;
}

int fx_data_varint_get(const uint8_t *bytes, size_t length, uint32_t bits, uint64_t *value, size_t *consumed) {
    if ((!bytes && length) || !value || !consumed || !bits || bits > 64) return FX_DATA_INVALID_ARGUMENT;
    return get_varint64(bytes, length, bits, value, consumed);
}

int fx_data_varint_get128(const uint8_t *bytes, size_t length, uint32_t bits, uint64_t *lo, uint64_t *hi, size_t *consumed) {
    if ((!bytes && length) || !lo || !hi || !consumed || !bits || bits > 128) return FX_DATA_INVALID_ARGUMENT;
    return get_varint128(bytes, length, bits, lo, hi, consumed);
}

/* ---------------------------------------------------------- integer fields */

/* Does a sign-extended int64 fit in a signed integer of `bits`? */
static FX_ALWAYS_INLINE int fits_signed(int64_t v, uint32_t bits) {
    if (bits >= 64) return 1;
    int64_t lo = -(INT64_C(1) << (bits - 1));
    int64_t hi = (INT64_C(1) << (bits - 1)) - 1;
    return v >= lo && v <= hi;
}

static FX_ALWAYS_INLINE size_t encode_uint(uint8_t *out, uint64_t v, uint32_t bits) {
    if (bits <= 8) {
        out[0] = (uint8_t)v;
        return 1;
    }
    return put_varint64(out, v);
}

static FX_ALWAYS_INLINE size_t encode_int(uint8_t *out, int64_t v, uint32_t bits) {
    if (bits <= 8) {
        out[0] = (uint8_t)(int8_t)v;
        return 1;
    }
    return put_varint64(out, (((uint64_t)v << 1) ^ (uint64_t)(v >> 63)) & mask64(bits));
}

size_t fx_data_encode_uint(uint8_t *out, uint64_t value, uint32_t bits) {
    if (!out || !bits || bits > 64 || (value & ~mask64(bits))) return 0;
    return encode_uint(out, value, bits);
}

size_t fx_data_encode_int(uint8_t *out, int64_t value, uint32_t bits) {
    if (!out || !bits || bits > 64 || !fits_signed(value, bits)) return 0;
    return encode_int(out, value, bits);
}

/* Do (lo, hi) hold a value of `bits` - zero-extended unsigned, or
   sign-extended signed? */
static int fits128(uint64_t lo, uint64_t hi, uint32_t bits, uint32_t is_signed) {
    if (!is_signed) {
        if (bits >= 128) return 1;
        if (bits >= 64) return (hi & ~mask64(bits - 64)) == 0;
        return hi == 0 && (lo & ~mask64(bits)) == 0;
    }
    uint64_t sign_word = (uint64_t)((int64_t)hi >> 63);
    if (bits >= 128) return 1;
    if (bits > 64) {
        /* bits 64..127 of the value above bit (bits-1) must equal the sign */
        uint64_t above = (uint64_t)((int64_t)hi >> (bits - 65));
        return above == sign_word;
    }
    if (hi != sign_word) return 0;
    if (bits == 64) return (lo >> 63) == (hi & 1);
    uint64_t above = (uint64_t)((int64_t)lo >> (bits - 1));
    return above == sign_word;
}

size_t fx_data_encode_int128(uint8_t *out, uint64_t lo, uint64_t hi, uint32_t bits, uint32_t is_signed) {
    if (!out || !bits || bits > 128 || !fits128(lo, hi, bits, is_signed)) return 0;
    if (bits <= 8) {
        out[0] = (uint8_t)lo;
        return 1;
    }
    if (is_signed) fx_data_zigzag128(&lo, &hi, bits);
    return put_varint128(out, lo, hi);
}

size_t fx_data_int_size(uint64_t lo, uint64_t hi, uint32_t bits, uint32_t is_signed) {
    uint8_t scratch[FX_DATA_MAX_INT_SIZE];
    return fx_data_encode_int128(scratch, lo, hi, bits, is_signed);
}

static FX_ALWAYS_INLINE int decode_small(const uint8_t *p, size_t n, uint32_t bits, uint32_t is_signed, int64_t *out) {
    if (FX_UNLIKELY(n == 0)) return FX_DATA_TRUNCATED;
    if (is_signed) {
        int64_t v = (int8_t)p[0];
        if (!fits_signed(v, bits)) return FX_DATA_OVERFLOW;
        *out = v;
    } else {
        uint64_t v = p[0];
        if (bits < 8 && (v >> bits)) return FX_DATA_OVERFLOW;
        *out = (int64_t)v;
    }
    return FX_DATA_OK;
}

static FX_ALWAYS_INLINE int decode_uint(const uint8_t *p, size_t n, uint32_t bits, uint64_t *value, size_t *consumed) {
    if (bits <= 8) {
        int64_t v;
        int s = decode_small(p, n, bits, 0, &v);
        if (s) return s;
        *value = (uint64_t)v;
        *consumed = 1;
        return FX_DATA_OK;
    }
    return get_varint64(p, n, bits, value, consumed);
}

static FX_ALWAYS_INLINE int decode_int(const uint8_t *p, size_t n, uint32_t bits, int64_t *value, size_t *consumed) {
    if (bits <= 8) {
        int s = decode_small(p, n, bits, 1, value);
        if (s) return s;
        *consumed = 1;
        return FX_DATA_OK;
    }
    uint64_t raw;
    int s = get_varint64(p, n, bits, &raw, consumed);
    if (s) return s;
    *value = (int64_t)((raw >> 1) ^ (UINT64_C(0) - (raw & 1)));
    return FX_DATA_OK;
}

int fx_data_decode_uint(const uint8_t *bytes, size_t length, uint32_t bits, uint64_t *value, size_t *consumed) {
    if ((!bytes && length) || !value || !consumed || !bits || bits > 64) return FX_DATA_INVALID_ARGUMENT;
    return decode_uint(bytes, length, bits, value, consumed);
}

int fx_data_decode_int(const uint8_t *bytes, size_t length, uint32_t bits, int64_t *value, size_t *consumed) {
    if ((!bytes && length) || !value || !consumed || !bits || bits > 64) return FX_DATA_INVALID_ARGUMENT;
    return decode_int(bytes, length, bits, value, consumed);
}

int fx_data_decode_int128(const uint8_t *bytes, size_t length, uint32_t bits, uint32_t is_signed, uint64_t *lo, uint64_t *hi, size_t *consumed) {
    if ((!bytes && length) || !lo || !hi || !consumed || !bits || bits > 128) return FX_DATA_INVALID_ARGUMENT;
    if (bits <= 8) {
        int64_t v;
        int s = decode_small(bytes, length, bits, is_signed, &v);
        if (s) return s;
        *lo = (uint64_t)v;
        *hi = is_signed ? (uint64_t)(v >> 63) : 0;
        *consumed = 1;
        return FX_DATA_OK;
    }
    uint64_t l, h;
    int s = get_varint128(bytes, length, bits, &l, &h, consumed);
    if (s) return s;
    if (is_signed) {
        fx_data_unzigzag128(&l, &h, bits);
    }
    *lo = l;
    *hi = h;
    return FX_DATA_OK;
}

static FX_ALWAYS_INLINE int decode_count(const uint8_t *p, size_t n, size_t min_size, uint64_t *count, size_t *consumed) {
    uint64_t claimed;
    size_t used;
    int s = get_varint64(p, n, 64, &claimed, &used);
    if (s) return s;
    if (min_size == 0) min_size = 1;
    if (claimed > (uint64_t)((n - used) / min_size)) return FX_DATA_TOO_MANY_ELEMENTS;
    *count = claimed;
    *consumed = used;
    return FX_DATA_OK;
}

int fx_data_decode_count(const uint8_t *bytes, size_t length, size_t min_element_size, uint64_t *count, size_t *consumed) {
    if ((!bytes && length) || !count || !consumed) return FX_DATA_INVALID_ARGUMENT;
    return decode_count(bytes, length, min_element_size, count, consumed);
}

int fx_data_decode_arm(const uint8_t *bytes, size_t length, uint64_t arm_count, uint64_t *arm, size_t *consumed) {
    if ((!bytes && length) || !arm || !consumed) return FX_DATA_INVALID_ARGUMENT;
    uint64_t v;
    size_t used;
    int s = get_varint64(bytes, length, 64, &v, &used);
    if (s) return s;
    if (v >= arm_count) return FX_DATA_BAD_UNION;
    *arm = v;
    *consumed = used;
    return FX_DATA_OK;
}

/* ------------------------------------------------------ runs of integers */

static FX_ALWAYS_INLINE uint64_t load_native(const uint8_t *p, size_t stride) {
    switch (stride) {
    case 1: return *p;
    case 2: { uint16_t v; memcpy(&v, p, 2); return v; }
    case 4: { uint32_t v; memcpy(&v, p, 4); return v; }
    default: { uint64_t v; memcpy(&v, p, 8); return v; }
    }
}

static FX_ALWAYS_INLINE void store_native(uint8_t *p, size_t stride, uint64_t v) {
    switch (stride) {
    case 1: *p = (uint8_t)v; break;
    case 2: { uint16_t x = (uint16_t)v; memcpy(p, &x, 2); break; }
    case 4: { uint32_t x = (uint32_t)v; memcpy(p, &x, 4); break; }
    default: memcpy(p, &v, 8); break;
    }
}

static int stride_ok(size_t stride, uint32_t bits) {
    if (stride != 1 && stride != 2 && stride != 4 && stride != 8) return 0;
    return bits >= 1 && bits <= 64 && (size_t)(bits + 7) / 8 <= stride;
}

/* The wire value of one element: the low `bits`, zigzagged if signed. For a
   width of eight or less this is the byte itself. */
static FX_ALWAYS_INLINE uint64_t wire_value(uint64_t raw, uint32_t bits, uint32_t is_signed) {
    uint64_t m = mask64(bits);
    if (bits <= 8) {
        if (!is_signed) return raw & m;
        /* sign-extend from `bits` to eight */
        uint64_t v = raw & m;
        if (v >> (bits - 1)) v |= ~m;
        return v & 0xFF;
    }
    if (!is_signed) return raw & m;
    uint64_t v = raw & m;
    uint64_t sign = UINT64_C(0) - (v >> (bits - 1));
    return ((v << 1) ^ sign) & m;
}

/* A loop specialised per stride and signedness, so the common []u32 is a
   tight load-test-store over memory. */
#define FX_DATA_ENCODE_LOOP(STRIDE, SIGNED)                                                         \
    for (; i < count; ++i) {                                                                    \
        uint64_t v = wire_value(load_native(src + i * (STRIDE), (STRIDE)), bits, (SIGNED));     \
        if (small) {                                                                            \
            if (pos == capacity) break;                                                         \
            out[pos++] = (uint8_t)v;                                                            \
        } else if (FX_LIKELY(v < 0x80 && pos < capacity)) {                                    \
            out[pos++] = (uint8_t)v;                                                            \
        } else if (FX_LIKELY(capacity - pos >= FX_DATA_MAX_VARINT64_SIZE)) {                       \
            pos += put_varint64(out + pos, v);                                                  \
        } else {                                                                                \
            uint8_t tmp[FX_DATA_MAX_VARINT64_SIZE];                                                 \
            size_t k = put_varint64(tmp, v);                                                    \
            if (k > capacity - pos) break;                                                      \
            memcpy(out + pos, tmp, k);                                                          \
            pos += k;                                                                           \
        }                                                                                       \
    }

int fx_data_encode_ints(uint8_t *out, size_t capacity, const void *values, size_t count, size_t stride,
                    uint32_t bits, uint32_t is_signed, size_t *done, size_t *written) {
    if (!done || !written || (!out && capacity) || (!values && count) || !stride_ok(stride, bits)) return FX_DATA_INVALID_ARGUMENT;
    const uint8_t *src = (const uint8_t *)values;
    const int small = bits <= 8;
    size_t i = 0, pos = 0;
    is_signed = is_signed ? 1 : 0;
    if (is_signed) {
        switch (stride) {
        case 1: FX_DATA_ENCODE_LOOP(1, 1) break;
        case 2: FX_DATA_ENCODE_LOOP(2, 1) break;
        case 4: FX_DATA_ENCODE_LOOP(4, 1) break;
        default: FX_DATA_ENCODE_LOOP(8, 1) break;
        }
    } else {
        switch (stride) {
        case 1: FX_DATA_ENCODE_LOOP(1, 0) break;
        case 2: FX_DATA_ENCODE_LOOP(2, 0) break;
        case 4: FX_DATA_ENCODE_LOOP(4, 0) break;
        default: FX_DATA_ENCODE_LOOP(8, 0) break;
        }
    }
    *done = i;
    *written = pos;
    return i == count ? FX_DATA_OK : FX_DATA_NO_SPACE;
}

#define FX_DATA_DECODE_LOOP(STRIDE, SIGNED)                                                          \
    for (; i < count; ++i) {                                                                     \
        uint64_t v;                                                                              \
        if (small) {                                                                             \
            int64_t sv;                                                                          \
            if (pos == length) { status = FX_DATA_TRUNCATED; break; }                                \
            status = decode_small(src + pos, 1, bits, (SIGNED), &sv);                            \
            if (status) break;                                                                   \
            v = (uint64_t)sv;                                                                    \
            ++pos;                                                                               \
        } else if (FX_LIKELY(pos < length && src[pos] < 0x80 && (bits >= 7))) {                 \
            v = src[pos++];                                                                      \
            if (SIGNED) v = (v >> 1) ^ (UINT64_C(0) - (v & 1));                                  \
        } else {                                                                                 \
            size_t used;                                                                         \
            status = get_varint64(src + pos, length - pos, bits, &v, &used);                     \
            if (status) break;                                                                   \
            pos += used;                                                                         \
            if (SIGNED) v = (v >> 1) ^ (UINT64_C(0) - (v & 1));                                  \
        }                                                                                        \
        store_native(dst + i * (STRIDE), (STRIDE), v);                                           \
    }

int fx_data_decode_ints(const uint8_t *bytes, size_t length, void *values, size_t count, size_t stride,
                    uint32_t bits, uint32_t is_signed, size_t *done, size_t *consumed) {
    if (!done || !consumed || (!bytes && length) || (!values && count) || !stride_ok(stride, bits)) return FX_DATA_INVALID_ARGUMENT;
    const uint8_t *src = bytes;
    uint8_t *dst = (uint8_t *)values;
    const int small = bits <= 8;
    size_t i = 0, pos = 0;
    int status = FX_DATA_OK;
    if (is_signed) {
        switch (stride) {
        case 1: FX_DATA_DECODE_LOOP(1, 1) break;
        case 2: FX_DATA_DECODE_LOOP(2, 1) break;
        case 4: FX_DATA_DECODE_LOOP(4, 1) break;
        default: FX_DATA_DECODE_LOOP(8, 1) break;
        }
    } else {
        switch (stride) {
        case 1: FX_DATA_DECODE_LOOP(1, 0) break;
        case 2: FX_DATA_DECODE_LOOP(2, 0) break;
        case 4: FX_DATA_DECODE_LOOP(4, 0) break;
        default: FX_DATA_DECODE_LOOP(8, 0) break;
        }
    }
    *done = i;
    *consumed = pos;
    return status;
}

/* --------------------------------------------------------- header and frame */

int fx_data_header_write(uint8_t *out, size_t capacity, uint64_t fingerprint, uint32_t flags) {
    if (!out) return FX_DATA_INVALID_ARGUMENT;
    if (capacity < FX_DATA_HEADER_SIZE) return FX_DATA_NO_SPACE;
    out[0] = FX_DATA_MAGIC_0;
    out[1] = FX_DATA_MAGIC_1;
    out[2] = FX_DATA_MAGIC_2;
    out[3] = FX_DATA_MAGIC_3;
    out[4] = FX_DATA_FORMAT_VERSION;
    out[5] = (uint8_t)flags;
    store64(out + 6, fingerprint);
    return FX_DATA_OK;
}

int fx_data_header_read(const uint8_t *bytes, size_t length, uint64_t *fingerprint, uint32_t *flags) {
    if (!bytes && length) return FX_DATA_INVALID_ARGUMENT;
    if (length < FX_DATA_HEADER_SIZE) return FX_DATA_NOT_FLUXION_DATA;
    if (bytes[0] != FX_DATA_MAGIC_0 || bytes[1] != FX_DATA_MAGIC_1 || bytes[2] != FX_DATA_MAGIC_2 || bytes[3] != FX_DATA_MAGIC_3)
        return FX_DATA_NOT_FLUXION_DATA;
    if (bytes[4] != FX_DATA_FORMAT_VERSION) return FX_DATA_UNSUPPORTED_VERSION;
    if (fingerprint) *fingerprint = load64(bytes + 6);
    if (flags) *flags = bytes[5];
    return FX_DATA_OK;
}

size_t fx_data_frame_size(size_t payload_length, uint32_t checksum) {
    return FX_DATA_HEADER_SIZE + payload_length + (checksum ? FX_DATA_CHECKSUM_SIZE : 0);
}

int fx_data_frame_seal(uint8_t *file, size_t file_length, uint64_t fingerprint, uint32_t checksum) {
    size_t tail = checksum ? FX_DATA_CHECKSUM_SIZE : 0;
    if (!file || file_length < FX_DATA_HEADER_SIZE + tail) return FX_DATA_INVALID_ARGUMENT;
    fx_data_header_write(file, file_length, fingerprint, checksum ? FX_DATA_FLAG_CHECKSUM : 0);
    if (checksum) {
        size_t payload_length = file_length - FX_DATA_HEADER_SIZE - tail;
        store32(file + FX_DATA_HEADER_SIZE + payload_length, fx_data_crc32(file + FX_DATA_HEADER_SIZE, payload_length));
    }
    return FX_DATA_OK;
}

int fx_data_frame_open(const uint8_t *file, size_t length, uint64_t expected, uint32_t check_schema,
                   const uint8_t **payload, size_t *payload_length, uint64_t *fingerprint) {
    uint64_t held;
    uint32_t flags;
    int s = fx_data_header_read(file, length, &held, &flags);
    if (s) return s;
    if (check_schema && held != expected) return FX_DATA_SCHEMA_MISMATCH;
    const uint8_t *p = file + FX_DATA_HEADER_SIZE;
    size_t n = length - FX_DATA_HEADER_SIZE;
    if (flags & FX_DATA_FLAG_CHECKSUM) {
        if (n < FX_DATA_CHECKSUM_SIZE) return FX_DATA_TRUNCATED;
        uint32_t stated = load32(p + n - FX_DATA_CHECKSUM_SIZE);
        n -= FX_DATA_CHECKSUM_SIZE;
        if (fx_data_crc32(p, n) != stated) return FX_DATA_BAD_CHECKSUM;
    }
    if (payload) *payload = p;
    if (payload_length) *payload_length = n;
    if (fingerprint) *fingerprint = held;
    return FX_DATA_OK;
}

/* ------------------------------------------------------------------ writer */

void fx_data_writer_init_fixed(fx_data_writer *w, uint8_t *buffer, size_t capacity) {
    if (!w) return;
    w->bytes = buffer;
    w->length = 0;
    w->capacity = buffer ? capacity : 0;
    w->realloc_fn = 0;
    w->context = 0;
    w->status = FX_DATA_OK;
}

void fx_data_writer_init_alloc(fx_data_writer *w, fx_data_realloc_fn realloc_fn, void *context) {
    if (!w) return;
    w->bytes = 0;
    w->length = 0;
    w->capacity = 0;
    w->realloc_fn = realloc_fn;
    w->context = context;
    w->status = realloc_fn ? FX_DATA_OK : FX_DATA_INVALID_ARGUMENT;
}

void fx_data_writer_release(fx_data_writer *w) {
    if (!w) return;
    if (w->realloc_fn && w->bytes) w->realloc_fn(w->context, w->bytes, w->capacity, 0);
    w->bytes = 0;
    w->length = 0;
    w->capacity = 0;
}

static int writer_grow(fx_data_writer *w, size_t additional) {
    if (!w->realloc_fn) return w->status = FX_DATA_NO_SPACE;
    if (additional > SIZE_MAX - w->length) return w->status = FX_DATA_OUT_OF_MEMORY;
    size_t need = w->length + additional;
    size_t cap = w->capacity ? w->capacity : 64;
    while (cap < need) cap = cap > SIZE_MAX / 2 ? need : cap * 2;
    uint8_t *p = (uint8_t *)w->realloc_fn(w->context, w->bytes, w->capacity, cap);
    if (!p) return w->status = FX_DATA_OUT_OF_MEMORY;
    w->bytes = p;
    w->capacity = cap;
    return FX_DATA_OK;
}

static FX_ALWAYS_INLINE int writer_room(fx_data_writer *w, size_t additional) {
    if (FX_UNLIKELY(w->status)) return w->status;
    if (FX_LIKELY(w->capacity - w->length >= additional)) return FX_DATA_OK;
    return writer_grow(w, additional);
}

int fx_data_writer_reserve(fx_data_writer *w, size_t additional) {
    if (!w) return FX_DATA_INVALID_ARGUMENT;
    return writer_room(w, additional);
}

int fx_data_write_raw(fx_data_writer *w, const void *bytes, size_t length) {
    if (!w || (!bytes && length)) return FX_DATA_INVALID_ARGUMENT;
    int s = writer_room(w, length);
    if (s) return s;
    if (length) memcpy(w->bytes + w->length, bytes, length);
    w->length += length;
    return FX_DATA_OK;
}

static int write_byte(fx_data_writer *w, uint8_t b) {
    int s = writer_room(w, 1);
    if (s) return s;
    w->bytes[w->length++] = b;
    return FX_DATA_OK;
}

int fx_data_write_bool(fx_data_writer *w, uint32_t value) { return w ? write_byte(w, value ? 1 : 0) : FX_DATA_INVALID_ARGUMENT; }
int fx_data_write_optional(fx_data_writer *w, uint32_t present) { return fx_data_write_bool(w, present); }

/* An integer field, which a fixed writer may only take if it fits whole. */
static int write_encoded(fx_data_writer *w, const uint8_t *tmp, size_t n) {
    if (!n) return w->status = FX_DATA_INVALID_ARGUMENT;
    return fx_data_write_raw(w, tmp, n);
}

int fx_data_write_uint(fx_data_writer *w, uint64_t value, uint32_t bits) {
    if (!w) return FX_DATA_INVALID_ARGUMENT;
    if (w->status) return w->status;
    if (FX_LIKELY(bits > 8 && bits <= 64 && w->capacity - w->length >= FX_DATA_MAX_VARINT64_SIZE && !(value & ~mask64(bits)))) {
        w->length += put_varint64(w->bytes + w->length, value);
        return FX_DATA_OK;
    }
    uint8_t tmp[FX_DATA_MAX_INT_SIZE];
    return write_encoded(w, tmp, fx_data_encode_uint(tmp, value, bits));
}

int fx_data_write_int(fx_data_writer *w, int64_t value, uint32_t bits) {
    if (!w) return FX_DATA_INVALID_ARGUMENT;
    if (w->status) return w->status;
    uint8_t tmp[FX_DATA_MAX_INT_SIZE];
    return write_encoded(w, tmp, fx_data_encode_int(tmp, value, bits));
}

int fx_data_write_int128(fx_data_writer *w, uint64_t lo, uint64_t hi, uint32_t bits, uint32_t is_signed) {
    if (!w) return FX_DATA_INVALID_ARGUMENT;
    if (w->status) return w->status;
    uint8_t tmp[FX_DATA_MAX_INT_SIZE];
    return write_encoded(w, tmp, fx_data_encode_int128(tmp, lo, hi, bits, is_signed));
}

int fx_data_write_f16(fx_data_writer *w, uint16_t bits) {
    uint8_t b[2];
    store16(b, bits);
    return fx_data_write_raw(w, b, 2);
}

int fx_data_write_f32(fx_data_writer *w, float value) {
    uint32_t bits;
    uint8_t b[4];
    memcpy(&bits, &value, 4);
    store32(b, bits);
    return fx_data_write_raw(w, b, 4);
}

int fx_data_write_f64(fx_data_writer *w, double value) {
    uint64_t bits;
    uint8_t b[8];
    memcpy(&bits, &value, 8);
    store64(b, bits);
    return fx_data_write_raw(w, b, 8);
}

int fx_data_write_length(fx_data_writer *w, uint64_t length) {
    if (!w) return FX_DATA_INVALID_ARGUMENT;
    if (w->status) return w->status;
    if (FX_LIKELY(w->capacity - w->length >= FX_DATA_MAX_VARINT64_SIZE)) {
        w->length += put_varint64(w->bytes + w->length, length);
        return FX_DATA_OK;
    }
    /* Grown, or - a fixed buffer - with room for this one exactly. */
    uint8_t tmp[FX_DATA_MAX_VARINT64_SIZE];
    return fx_data_write_raw(w, tmp, put_varint64(tmp, length));
}

int fx_data_write_bytes(fx_data_writer *w, const void *bytes, size_t length) {
    if (!w || (!bytes && length)) return FX_DATA_INVALID_ARGUMENT;
    size_t at = w->length;
    int s = fx_data_write_length(w, length);
    if (!s) s = fx_data_write_raw(w, bytes, length);
    if (s) w->length = at;
    return s;
}

int fx_data_write_ints(fx_data_writer *w, const void *values, size_t count, size_t stride, uint32_t bits, uint32_t is_signed) {
    if (!w) return FX_DATA_INVALID_ARGUMENT;
    if (w->status) return w->status;
    if (!stride_ok(stride, bits) || (!values && count)) return w->status = FX_DATA_INVALID_ARGUMENT;
    const uint8_t *src = (const uint8_t *)values;
    size_t start = w->length;
    while (count) {
        /* Room for the worst case where we can grow, else what there is. */
        if (w->realloc_fn) {
            size_t want = count > SIZE_MAX / FX_DATA_MAX_VARINT64_SIZE ? SIZE_MAX / 2 : count * FX_DATA_MAX_VARINT64_SIZE;
            size_t room = w->capacity - w->length;
            if (room < FX_DATA_MAX_VARINT64_SIZE || (room < want && room < 4096)) {
                int s = writer_room(w, want < 4096 ? want : 4096);
                if (s) {
                    w->length = start;
                    return s;
                }
            }
        }
        size_t done, written;
        int s = fx_data_encode_ints(w->bytes + w->length, w->capacity - w->length, src, count, stride, bits, is_signed, &done, &written);
        w->length += written;
        src += done * stride;
        count -= done;
        if (s == FX_DATA_NO_SPACE && !w->realloc_fn) {
            w->length = start;
            return w->status = FX_DATA_NO_SPACE;
        }
        if (s && s != FX_DATA_NO_SPACE) {
            w->length = start;
            return w->status = s;
        }
    }
    return FX_DATA_OK;
}

int fx_data_write_f32s(fx_data_writer *w, const float *values, size_t count) {
    if (!w || (!values && count)) return FX_DATA_INVALID_ARGUMENT;
    if (count > SIZE_MAX / 4) return w->status = FX_DATA_OUT_OF_MEMORY;
    int s = writer_room(w, count * 4);
    if (s) return s;
    if (host_is_little()) {
        if (count) memcpy(w->bytes + w->length, values, count * 4);
    } else {
        for (size_t i = 0; i < count; ++i) {
            uint32_t bits;
            memcpy(&bits, values + i, 4);
            store32(w->bytes + w->length + i * 4, bits);
        }
    }
    w->length += count * 4;
    return FX_DATA_OK;
}

int fx_data_write_f64s(fx_data_writer *w, const double *values, size_t count) {
    if (!w || (!values && count)) return FX_DATA_INVALID_ARGUMENT;
    if (count > SIZE_MAX / 8) return w->status = FX_DATA_OUT_OF_MEMORY;
    int s = writer_room(w, count * 8);
    if (s) return s;
    if (host_is_little()) {
        if (count) memcpy(w->bytes + w->length, values, count * 8);
    } else {
        for (size_t i = 0; i < count; ++i) {
            uint64_t bits;
            memcpy(&bits, values + i, 8);
            store64(w->bytes + w->length + i * 8, bits);
        }
    }
    w->length += count * 8;
    return FX_DATA_OK;
}

int fx_data_write_frame_begin(fx_data_writer *w, size_t *frame_start) {
    static const uint8_t blank[FX_DATA_HEADER_SIZE] = {0};
    if (!w || !frame_start) return FX_DATA_INVALID_ARGUMENT;
    size_t at = w->length;
    int s = fx_data_write_raw(w, blank, FX_DATA_HEADER_SIZE);
    if (s) return s;
    *frame_start = at;
    return FX_DATA_OK;
}

int fx_data_write_frame_end(fx_data_writer *w, size_t frame_start, uint64_t fingerprint, uint32_t checksum) {
    if (!w) return FX_DATA_INVALID_ARGUMENT;
    if (w->status) return w->status;
    if (frame_start > w->length || w->length - frame_start < FX_DATA_HEADER_SIZE) return w->status = FX_DATA_INVALID_ARGUMENT;
    if (checksum) {
        int s = writer_room(w, FX_DATA_CHECKSUM_SIZE);
        if (s) return s;
        w->length += FX_DATA_CHECKSUM_SIZE;
    }
    return fx_data_frame_seal(w->bytes + frame_start, w->length - frame_start, fingerprint, checksum);
}

/* ------------------------------------------------------------------ reader */

void fx_data_reader_init(fx_data_reader *r, const uint8_t *bytes, size_t length) {
    if (!r) return;
    r->bytes = bytes;
    r->length = bytes ? length : 0;
    r->at = 0;
}

size_t fx_data_reader_remaining(const fx_data_reader *r) { return r ? r->length - r->at : 0; }

int fx_data_reader_open(fx_data_reader *r, const uint8_t *file, size_t length, uint64_t expected, uint32_t check_schema) {
    if (!r) return FX_DATA_INVALID_ARGUMENT;
    const uint8_t *payload;
    size_t n;
    int s = fx_data_frame_open(file, length, expected, check_schema, &payload, &n, 0);
    if (s) return s;
    fx_data_reader_init(r, payload, n);
    return FX_DATA_OK;
}

#define RD_P(r) ((r)->bytes + (r)->at)
#define RD_N(r) ((r)->length - (r)->at)

int fx_data_read_raw(fx_data_reader *r, size_t length, const uint8_t **bytes) {
    if (!r || !bytes) return FX_DATA_INVALID_ARGUMENT;
    if (RD_N(r) < length) return FX_DATA_TRUNCATED;
    *bytes = RD_P(r);
    r->at += length;
    return FX_DATA_OK;
}

int fx_data_read_bool(fx_data_reader *r, uint8_t *value) {
    if (!r || !value) return FX_DATA_INVALID_ARGUMENT;
    if (!RD_N(r)) return FX_DATA_TRUNCATED;
    uint8_t b = *RD_P(r);
    if (b > 1) return FX_DATA_BAD_BOOL;
    *value = b;
    r->at += 1;
    return FX_DATA_OK;
}

int fx_data_read_optional(fx_data_reader *r, uint8_t *present) { return fx_data_read_bool(r, present); }

int fx_data_read_uint(fx_data_reader *r, uint32_t bits, uint64_t *value) {
    if (!r) return FX_DATA_INVALID_ARGUMENT;
    size_t used;
    int s = fx_data_decode_uint(RD_P(r), RD_N(r), bits, value, &used);
    if (!s) r->at += used;
    return s;
}

int fx_data_read_int(fx_data_reader *r, uint32_t bits, int64_t *value) {
    if (!r) return FX_DATA_INVALID_ARGUMENT;
    size_t used;
    int s = fx_data_decode_int(RD_P(r), RD_N(r), bits, value, &used);
    if (!s) r->at += used;
    return s;
}

int fx_data_read_int128(fx_data_reader *r, uint32_t bits, uint32_t is_signed, uint64_t *lo, uint64_t *hi) {
    if (!r) return FX_DATA_INVALID_ARGUMENT;
    size_t used;
    int s = fx_data_decode_int128(RD_P(r), RD_N(r), bits, is_signed, lo, hi, &used);
    if (!s) r->at += used;
    return s;
}

int fx_data_read_f16(fx_data_reader *r, uint16_t *bits) {
    const uint8_t *p;
    if (!bits) return FX_DATA_INVALID_ARGUMENT;
    int s = fx_data_read_raw(r, 2, &p);
    if (s) return s;
    *bits = (uint16_t)(p[0] | p[1] << 8);
    return FX_DATA_OK;
}

int fx_data_read_f32(fx_data_reader *r, float *value) {
    const uint8_t *p;
    if (!value) return FX_DATA_INVALID_ARGUMENT;
    int s = fx_data_read_raw(r, 4, &p);
    if (s) return s;
    uint32_t bits = load32(p);
    memcpy(value, &bits, 4);
    return FX_DATA_OK;
}

int fx_data_read_f64(fx_data_reader *r, double *value) {
    const uint8_t *p;
    if (!value) return FX_DATA_INVALID_ARGUMENT;
    int s = fx_data_read_raw(r, 8, &p);
    if (s) return s;
    uint64_t bits = load64(p);
    memcpy(value, &bits, 8);
    return FX_DATA_OK;
}

int fx_data_read_length(fx_data_reader *r, uint64_t *length) {
    if (!r) return FX_DATA_INVALID_ARGUMENT;
    size_t used;
    int s = fx_data_varint_get(RD_P(r), RD_N(r), 64, length, &used);
    if (!s) r->at += used;
    return s;
}

int fx_data_read_count(fx_data_reader *r, size_t min_element_size, size_t *count) {
    if (!r || !count) return FX_DATA_INVALID_ARGUMENT;
    uint64_t n;
    size_t used;
    int s = decode_count(RD_P(r), RD_N(r), min_element_size, &n, &used);
    if (s) return s;
    if (n > (uint64_t)SIZE_MAX) return FX_DATA_TOO_MANY_ELEMENTS;
    *count = (size_t)n;
    r->at += used;
    return FX_DATA_OK;
}

int fx_data_read_arm(fx_data_reader *r, uint64_t arm_count, uint64_t *arm) {
    if (!r) return FX_DATA_INVALID_ARGUMENT;
    size_t used;
    int s = fx_data_decode_arm(RD_P(r), RD_N(r), arm_count, arm, &used);
    if (!s) r->at += used;
    return s;
}

int fx_data_read_enum(fx_data_reader *r, uint32_t bits, uint32_t is_signed, const int64_t *members, size_t member_count, size_t *index) {
    if (!r || !index || (!members && member_count) || !bits || bits > 64) return FX_DATA_INVALID_ARGUMENT;
    size_t used;
    int64_t v;
    int s;
    if (is_signed) {
        s = decode_int(RD_P(r), RD_N(r), bits, &v, &used);
    } else {
        uint64_t u;
        s = decode_uint(RD_P(r), RD_N(r), bits, &u, &used);
        v = (int64_t)u;
    }
    if (s) return s;
    for (size_t i = 0; i < member_count; ++i) {
        if (members[i] == v) {
            *index = i;
            r->at += used;
            return FX_DATA_OK;
        }
    }
    return FX_DATA_BAD_ENUM;
}

int fx_data_read_bytes(fx_data_reader *r, const uint8_t **bytes, size_t *length) {
    if (!r || !bytes || !length) return FX_DATA_INVALID_ARGUMENT;
    size_t at = r->at, n;
    int s = fx_data_read_count(r, 1, &n);
    if (s) return s;
    s = fx_data_read_raw(r, n, bytes);
    if (s) {
        r->at = at;
        return s;
    }
    *length = n;
    return FX_DATA_OK;
}

int fx_data_read_ints(fx_data_reader *r, void *values, size_t count, size_t stride, uint32_t bits, uint32_t is_signed) {
    if (!r) return FX_DATA_INVALID_ARGUMENT;
    size_t done, used;
    int s = fx_data_decode_ints(RD_P(r), RD_N(r), values, count, stride, bits, is_signed, &done, &used);
    if (!s) r->at += used;
    return s;
}

int fx_data_read_f32s(fx_data_reader *r, float *values, size_t count) {
    if (!r || (!values && count)) return FX_DATA_INVALID_ARGUMENT;
    if (count > RD_N(r) / 4) return FX_DATA_TRUNCATED;
    const uint8_t *p = RD_P(r);
    if (host_is_little()) {
        if (count) memcpy(values, p, count * 4);
    } else {
        for (size_t i = 0; i < count; ++i) {
            uint32_t bits = load32(p + i * 4);
            memcpy(values + i, &bits, 4);
        }
    }
    r->at += count * 4;
    return FX_DATA_OK;
}

int fx_data_read_f64s(fx_data_reader *r, double *values, size_t count) {
    if (!r || (!values && count)) return FX_DATA_INVALID_ARGUMENT;
    if (count > RD_N(r) / 8) return FX_DATA_TRUNCATED;
    const uint8_t *p = RD_P(r);
    if (host_is_little()) {
        if (count) memcpy(values, p, count * 8);
    } else {
        for (size_t i = 0; i < count; ++i) {
            uint64_t bits = load64(p + i * 8);
            memcpy(values + i, &bits, 8);
        }
    }
    r->at += count * 8;
    return FX_DATA_OK;
}

/* ------------------------------------------------------------------ schema */
/*
 * One recursive-descent parser serves both entry points. With `walk` null
 * it only parses, and works out the minimum size and whether a value
 * allocates. With a walk it also steps through a payload, which for a
 * slice or an array means parsing the element type once per element - the
 * description is short and the walker is for tools, not hot paths.
 */

#define FX_DATA_SCHEMA_MAX_DEPTH 256

typedef struct schema_parser {
    const char *s;
    size_t n;
    size_t at;
    uint32_t depth;
} schema_parser;

typedef struct schema_walk {
    const uint8_t *p;
    size_t n;
    size_t at;
    uint32_t dense_enums;
} schema_walk;

typedef struct schema_type {
    uint64_t min_size;
    uint32_t allocates;
    /* What it is, for the checks a parent makes on a child. */
    char kind; /* 'b' bool, 'i' int, 'f' float, 'e' enum, '?' optional, 'a' array,
                  's' slice, 'S' struct, 'p' packed, 'u' union */
    /* Bits of a scalar, or of an enum's tag or a packed struct's integer;
       0 when it has none. */
    uint32_t bits;
} schema_type;

static uint64_t sat_add(uint64_t a, uint64_t b) { return a > UINT64_MAX - b ? UINT64_MAX : a + b; }
static uint64_t sat_mul(uint64_t a, uint64_t b) { return (a && b > UINT64_MAX / a) ? UINT64_MAX : a * b; }

static int sp_eat_n(schema_parser *p, const char *lit, size_t k) {
    if (p->n - p->at < k || memcmp(p->s + p->at, lit, k) != 0) return 0;
    p->at += k;
    return 1;
}
#define sp_eat(p, lit) sp_eat_n((p), (lit), sizeof(lit) - 1)

static int sp_digits(schema_parser *p, uint64_t *out) {
    size_t start = p->at;
    uint64_t v = 0;
    while (p->at < p->n && p->s[p->at] >= '0' && p->s[p->at] <= '9') {
        uint64_t d = (uint64_t)(p->s[p->at] - '0');
        if (v > (UINT64_MAX - d) / 10) return 0;
        v = v * 10 + d;
        ++p->at;
    }
    if (p->at == start) return 0;
    *out = v;
    return 1;
}

/* A field or member name: anything up to the next delimiter. */
static int sp_name(schema_parser *p, const char *stops) {
    size_t start = p->at;
    for (; p->at < p->n; ++p->at) {
        const char *q = stops;
        while (*q && *q != p->s[p->at]) ++q;
        if (*q) break;
    }
    return p->at > start;
}

static int walk_take(schema_walk *w, size_t k) {
    if (w->n - w->at < k) return FX_DATA_TRUNCATED;
    w->at += k;
    return FX_DATA_OK;
}

static int parse_type(schema_parser *p, schema_walk *w, int lenient, schema_type *t);

/* Parse an integer type name ("u16", "i7") and, with a walk, read one. */
static int parse_int(schema_parser *p, schema_walk *w, schema_type *t, int lenient) {
    char c = p->s[p->at];
    uint64_t bits;
    ++p->at;
    if (!sp_digits(p, &bits)) return FX_DATA_BAD_SCHEMA;
    if (!lenient && (bits == 0 || bits > 128)) return FX_DATA_BAD_SCHEMA;
    if (bits > 65535) return FX_DATA_BAD_SCHEMA;
    t->kind = 'i';
    t->bits = (uint32_t)bits;
    t->min_size = 1;
    t->allocates = 0;
    if (w) {
        uint64_t lo, hi;
        size_t used;
        if (bits == 0 || bits > 128) return FX_DATA_BAD_SCHEMA;
        int s = fx_data_decode_int128(w->p + w->at, w->n - w->at, (uint32_t)bits, c == 'i', &lo, &hi, &used);
        if (s) return s;
        w->at += used;
    }
    return FX_DATA_OK;
}

/*
 * The fields of a struct, packed struct or union, after the '{'. A struct
 * walks every field; a union walks only field `arm`. A packed struct's
 * fields are parsed leniently - Zig checks only its integer - and their
 * widths summed, when every one has a width.
 */
static int parse_fields(schema_parser *p, schema_walk *w, schema_type *t, int packed, int is_union, uint64_t arm, uint64_t *count_out) {
    uint64_t count = 0, sum = 0, smallest = UINT64_MAX, bit_sum = 0;
    uint32_t allocates = 0, bits_known = 1;
    if (!sp_eat(p, "}")) {
        for (;;) {
            schema_type f;
            if (!sp_name(p, ":,{}()")) return FX_DATA_BAD_SCHEMA;
            if (!sp_eat(p, ":")) return FX_DATA_BAD_SCHEMA;
            schema_walk *fw = (is_union && count != arm) ? 0 : w;
            int s = parse_type(p, fw, packed, &f);
            if (s) return s;
            sum = sat_add(sum, f.min_size);
            if (f.min_size < smallest) smallest = f.min_size;
            allocates |= f.allocates;
            if (f.bits && (f.kind == 'b' || f.kind == 'i' || f.kind == 'f' || f.kind == 'e' || f.kind == 'p'))
                bit_sum += f.bits;
            else
                bits_known = 0;
            ++count;
            if (sp_eat(p, ",")) continue;
            if (sp_eat(p, "}")) break;
            return FX_DATA_BAD_SCHEMA;
        }
    }
    *count_out = count;
    t->min_size = is_union ? sat_add(1, smallest) : sum;
    t->allocates = allocates;
    t->bits = (bits_known && count) ? (uint32_t)(bit_sum > 65535 ? 65535 : bit_sum) : 0;
    return FX_DATA_OK;
}

/* Count a union's arms without walking anything, from just after "union{". */
static int count_arms(const schema_parser *p, uint64_t *count) {
    schema_parser q = *p;
    schema_type t;
    return parse_fields(&q, 0, &t, 0, 1, UINT64_MAX, count);
}

/* Walk `count` elements of the type starting at `elem`. */
static int walk_elements(schema_parser *p, schema_walk *w, int lenient, size_t elem, uint64_t count) {
    for (uint64_t k = 0; k < count; ++k) {
        schema_type again;
        p->at = elem;
        int s = parse_type(p, w, lenient, &again);
        if (s) return s;
    }
    return FX_DATA_OK;
}

static int parse_type(schema_parser *p, schema_walk *w, int lenient, schema_type *t) {
    int s;
    if (++p->depth > FX_DATA_SCHEMA_MAX_DEPTH) return FX_DATA_BAD_SCHEMA;
    if (p->at >= p->n) return FX_DATA_BAD_SCHEMA;
    char c = p->s[p->at];
    t->bits = 0;

    if (sp_eat(p, "bool")) {
        t->kind = 'b';
        t->bits = 1;
        t->min_size = 1;
        t->allocates = 0;
        if (w) {
            if (w->at >= w->n) return FX_DATA_TRUNCATED;
            if (w->p[w->at] > 1) return FX_DATA_BAD_BOOL;
            w->at += 1;
        }
    } else if (sp_eat(p, "union{")) {
        uint64_t count, arm = UINT64_MAX;
        if (w) {
            uint64_t arms;
            size_t used;
            if ((s = count_arms(p, &arms))) return s;
            if ((s = fx_data_decode_arm(w->p + w->at, w->n - w->at, arms, &arm, &used))) return s;
            w->at += used;
        }
        if ((s = parse_fields(p, w, t, 0, 1, arm, &count))) return s;
        if (count == 0) return FX_DATA_BAD_SCHEMA;
        t->kind = 'u';
        t->bits = 0;
    } else if (c == 'u' || c == 'i') {
        if ((s = parse_int(p, w, t, lenient))) return s;
    } else if (c == 'f') {
        uint64_t bits;
        ++p->at;
        if (!sp_digits(p, &bits)) return FX_DATA_BAD_SCHEMA;
        if (!lenient && bits != 16 && bits != 32 && bits != 64) return FX_DATA_BAD_SCHEMA;
        if (bits > 65535) return FX_DATA_BAD_SCHEMA;
        t->kind = 'f';
        t->bits = (uint32_t)bits;
        t->min_size = bits / 8;
        t->allocates = 0;
        if (w && (s = walk_take(w, (size_t)(bits / 8)))) return s;
    } else if (sp_eat(p, "enum(")) {
        schema_type tag;
        if (p->at >= p->n || (p->s[p->at] != 'u' && p->s[p->at] != 'i')) return FX_DATA_BAD_SCHEMA;
        char sign = p->s[p->at];
        if ((s = parse_int(p, 0, &tag, 0))) return s;
        if (!sp_eat(p, "){")) return FX_DATA_BAD_SCHEMA;
        uint64_t members = 0;
        if (!sp_eat(p, "}")) {
            for (;;) {
                if (!sp_name(p, ",{}()")) return FX_DATA_BAD_SCHEMA;
                ++members;
                if (sp_eat(p, ",")) continue;
                if (sp_eat(p, "}")) break;
                return FX_DATA_BAD_SCHEMA;
            }
        }
        t->kind = 'e';
        t->bits = tag.bits;
        t->min_size = 1;
        t->allocates = 0;
        if (w) {
            uint64_t lo, hi;
            size_t used;
            s = fx_data_decode_int128(w->p + w->at, w->n - w->at, tag.bits, sign == 'i', &lo, &hi, &used);
            if (s) return s;
            if (w->dense_enums && (hi != 0 || lo >= members)) return FX_DATA_BAD_ENUM;
            w->at += used;
        }
    } else if (c == '?') {
        schema_type child;
        ++p->at;
        /* An optional optional, or an optional slice, is refused. */
        if (p->at < p->n && (p->s[p->at] == '?' || (p->s[p->at] == '[' && p->at + 1 < p->n && p->s[p->at + 1] == ']')))
            return FX_DATA_BAD_SCHEMA;
        int present = 0;
        if (w) {
            if (w->at >= w->n) return FX_DATA_TRUNCATED;
            uint8_t b = w->p[w->at];
            if (b > 1) return FX_DATA_BAD_BOOL;
            w->at += 1;
            present = b;
        }
        if ((s = parse_type(p, present ? w : 0, lenient, &child))) return s;
        t->kind = '?';
        t->min_size = 1;
        t->allocates = child.allocates;
    } else if (c == '[') {
        schema_type child;
        ++p->at;
        if (sp_eat(p, "]")) {
            size_t elem = p->at;
            if ((s = parse_type(p, 0, lenient, &child))) return s;
            if (w) {
                size_t end = p->at;
                uint64_t count;
                size_t used;
                uint64_t min = child.min_size;
                s = decode_count(w->p + w->at, w->n - w->at, (size_t)(min > SIZE_MAX ? SIZE_MAX : min), &count, &used);
                if (s) return s;
                w->at += used;
                if (child.kind == 'i' && child.bits <= 8) {
                    /* A run of bytes; only a narrower integer has values to
                       check, and walking them is what that takes. */
                    if (child.bits == 8) {
                        if ((s = walk_take(w, (size_t)count))) return s;
                    } else if ((s = walk_elements(p, w, lenient, elem, count))) {
                        return s;
                    }
                } else if ((s = walk_elements(p, w, lenient, elem, count))) {
                    return s;
                }
                p->at = end;
            }
            t->kind = 's';
            t->min_size = 1;
            t->allocates = 1;
        } else {
            uint64_t len;
            if (!sp_digits(p, &len) || !sp_eat(p, "]")) return FX_DATA_BAD_SCHEMA;
            size_t elem = p->at;
            if ((s = parse_type(p, 0, lenient, &child))) return s;
            /* An element of no bytes is nothing to walk, however many. */
            if (w && child.min_size != 0) {
                size_t end = p->at;
                if ((s = walk_elements(p, w, lenient, elem, len))) return s;
                p->at = end;
            }
            t->kind = 'a';
            t->min_size = sat_mul(len, child.min_size);
            t->allocates = child.allocates;
        }
    } else if (sp_eat(p, "struct{")) {
        uint64_t count;
        if ((s = parse_fields(p, w, t, 0, 0, UINT64_MAX, &count))) return s;
        t->kind = 'S';
        t->bits = 0;
    } else if (sp_eat(p, "packed(")) {
        schema_type backing, fields;
        uint64_t count;
        if (p->at >= p->n || (p->s[p->at] != 'u' && p->s[p->at] != 'i')) return FX_DATA_BAD_SCHEMA;
        char sign = p->s[p->at];
        if ((s = parse_int(p, 0, &backing, 0))) return s;
        if (!sp_eat(p, "){")) return FX_DATA_BAD_SCHEMA;
        if ((s = parse_fields(p, 0, &fields, 1, 0, UINT64_MAX, &count))) return s;
        if (fields.bits && fields.bits != backing.bits) return FX_DATA_BAD_SCHEMA;
        if (w) {
            uint64_t lo, hi;
            size_t used;
            s = fx_data_decode_int128(w->p + w->at, w->n - w->at, backing.bits, sign == 'i', &lo, &hi, &used);
            if (s) return s;
            w->at += used;
        }
        t->kind = 'p';
        t->bits = backing.bits;
        t->min_size = 1;
        t->allocates = 0;
    } else {
        return FX_DATA_BAD_SCHEMA;
    }
    --p->depth;
    return FX_DATA_OK;
}

static int schema_run(const char *description, size_t length, schema_walk *w, schema_type *t) {
    schema_parser p = {description, length, 0, 0};
    int s = parse_type(&p, w, 0, t);
    if (s) return s;
    if (p.at != p.n) return FX_DATA_BAD_SCHEMA;
    return FX_DATA_OK;
}

/* How deeply the description nests: the most brackets open at once. */
static uint32_t schema_depth(const char *s, size_t n) {
    uint32_t d = 0, most = 0;
    for (size_t i = 0; i < n; ++i) {
        if (s[i] == '{' || s[i] == '[') {
            if (++d > most) most = d;
        } else if ((s[i] == '}' || s[i] == ']') && d) {
            --d;
        }
    }
    return most;
}

int fx_data_schema_inspect(const char *description, size_t length, fx_data_schema_info *info) {
    if (!description || !info) return FX_DATA_INVALID_ARGUMENT;
    schema_type t;
    int s = schema_run(description, length, 0, &t);
    if (s) return s;
    info->fingerprint = fx_data_fingerprint(description, length);
    info->minimum_size = t.min_size;
    info->allocates = t.allocates;
    info->depth = schema_depth(description, length);
    return FX_DATA_OK;
}

int fx_data_schema_skip(const char *description, size_t length, const uint8_t *payload, size_t payload_length,
                    uint32_t enums_are_dense, size_t *consumed) {
    if (!description || (!payload && payload_length) || !consumed) return FX_DATA_INVALID_ARGUMENT;
    schema_walk w = {payload, payload_length, 0, enums_are_dense};
    schema_type t;
    int s = schema_run(description, length, &w, &t);
    if (s) return s;
    *consumed = w.at;
    return FX_DATA_OK;
}
