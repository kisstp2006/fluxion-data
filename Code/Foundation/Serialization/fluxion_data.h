/* SPDX-License-Identifier: BSL-1.0 */
/*
 * Fluxion Data - the C core.
 *
 * The byte format of a Fluxion Data file, for any language with a C ABI:
 * varints and zigzag, every integer width from 1 to 128 bits, lengths and
 * union arms, the 14-byte header, the CRC-32 after the payload, the
 * xxHash64 fingerprint of a schema description, and a walker that checks a
 * payload against a description at run time.
 *
 * The Zig module builds its comptime, type-driven encode/decode on these
 * same functions; C#, C3 and C call them field by field, in the order the
 * schema gives.
 *
 * Conventions
 *   - Every function that can fail returns an fx_data_status (0 = FX_DATA_OK).
 *   - Nothing allocates except through an fx_data_realloc_fn the caller hands in.
 *   - A failed read leaves the reader where it was; a failed write leaves the
 *     writer's length where it was and the error sticks in `status`.
 *   - 128-bit values travel as two uint64_t halves, `lo` and `hi`, in two's
 *     complement for the signed ones.
 *   - An integer of `bits` <= 8 is one byte (a signed one sign-extended to
 *     eight bits); a wider one is a LEB128 varint, zigzagged first if signed.
 */
#ifndef FLUXION_DATA_H
#define FLUXION_DATA_H

#include <stddef.h>
#include <stdint.h>

#include "fluxion_basics.h"

#if !defined(FX_DATA_SHARED)
# define FX_DATA_API
#elif defined(FX_DATA_BUILD)
# define FX_DATA_API FX_EXPORT
#else
# define FX_DATA_API FX_IMPORT
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define FX_DATA_ABI_VERSION 1u

/* The four bytes every file starts with: 'F' 'X' 'D' 'T'. */
#define FX_DATA_MAGIC_0 0x46u
#define FX_DATA_MAGIC_1 0x58u
#define FX_DATA_MAGIC_2 0x44u
#define FX_DATA_MAGIC_3 0x54u
/* The container's own version, which is not the schema's. */
#define FX_DATA_FORMAT_VERSION 1u
/* Four of magic, one of version, one of flags, eight of fingerprint. */
#define FX_DATA_HEADER_SIZE 14u
/* Flag bit 0: a CRC-32 of the payload follows it. */
#define FX_DATA_FLAG_CHECKSUM 1u
#define FX_DATA_CHECKSUM_SIZE 4u
/* The most bytes one integer field can take: a 128-bit varint. */
#define FX_DATA_MAX_INT_SIZE 19u
/* The most bytes a length or a 64-bit varint can take. */
#define FX_DATA_MAX_VARINT64_SIZE 10u

typedef enum fx_data_status {
    FX_DATA_OK = 0,
    /* A fixed output buffer has no room left. */
    FX_DATA_NO_SPACE = 1,
    /* The bytes ran out in the middle of a value. */
    FX_DATA_TRUNCATED = 2,
    /* A varint carrying more bits than its type holds, or a small integer
       out of its type's range. */
    FX_DATA_OVERFLOW = 3,
    /* A byte that is neither zero nor one where a bool or an optional's tag
       was written. */
    FX_DATA_BAD_BOOL = 4,
    /* A number no member of that enum has. */
    FX_DATA_BAD_ENUM = 5,
    /* An arm number the union has not got. */
    FX_DATA_BAD_UNION = 6,
    /* A length claiming more elements than the rest of the bytes could hold. */
    FX_DATA_TOO_MANY_ELEMENTS = 7,
    /* The first four bytes are not this format's, or there are fewer than 14. */
    FX_DATA_NOT_FLUXION_DATA = 8,
    /* A container version this build does not know how to frame. */
    FX_DATA_UNSUPPORTED_VERSION = 9,
    /* The file holds a different schema than the one asked for. */
    FX_DATA_SCHEMA_MISMATCH = 10,
    /* The payload does not match the CRC written after it. */
    FX_DATA_BAD_CHECKSUM = 11,
    /* An fx_data_realloc_fn refused. */
    FX_DATA_OUT_OF_MEMORY = 12,
    /* A null pointer, a width outside 1..64 / 1..128, a value wider than
       its width, and the like: a caller's mistake rather than a file's. */
    FX_DATA_INVALID_ARGUMENT = 13,
    /* A schema description that does not parse, or describes a type the
       format refuses. */
    FX_DATA_BAD_SCHEMA = 14
} fx_data_status;

/* realloc(ptr, old_size, new_size): new_size 0 frees and returns null;
   ptr null allocates. Return null on failure (for new_size > 0). */
typedef void *(*fx_data_realloc_fn)(void *context, void *ptr, size_t old_size, size_t new_size);

FX_DATA_API uint32_t fx_data_abi_version(void);
/* A short English name for a status, e.g. "truncated". Never null. */
FX_DATA_API const char *fx_data_status_name(int status);

/* ------------------------------------------------------------------ hashes */

/* CRC-32/ISO-HDLC (zlib's): polynomial 0xEDB88320 reflected, init and
   final xor 0xFFFFFFFF. fx_data_crc32_update(0, ...) is a fresh start, and
   feeding the result of one call into the next continues it. */
FX_DATA_API uint32_t fx_data_crc32(const void *bytes, size_t length);
FX_DATA_API uint32_t fx_data_crc32_update(uint32_t crc, const void *bytes, size_t length);
/* XXH64 with the given seed. */
FX_DATA_API uint64_t fx_data_xxh64(const void *bytes, size_t length, uint64_t seed);
/* The number a schema description is known by: XXH64, seed 0, over the
   description's bytes (no terminator). */
FX_DATA_API uint64_t fx_data_fingerprint(const char *description, size_t length);

/* ---------------------------------------------------------------- varints */

/* Zigzag over an integer of `bits` (1..64): 0,-1,1,-2 -> 0,1,2,3. The
   result is masked to `bits`. 0 for a width out of range. */
FX_DATA_API uint64_t fx_data_zigzag(int64_t value, uint32_t bits);
FX_DATA_API int64_t fx_data_unzigzag(uint64_t value, uint32_t bits);

/* The same over 128 bits (1..128), in place. */
FX_DATA_API void fx_data_zigzag128(uint64_t *lo, uint64_t *hi, uint32_t bits);
FX_DATA_API void fx_data_unzigzag128(uint64_t *lo, uint64_t *hi, uint32_t bits);

/* Plain unsigned LEB128 of a 64-bit number into `out`, which must have room
   for FX_DATA_MAX_VARINT64_SIZE bytes. Returns the bytes written (1..10). */
FX_DATA_API size_t fx_data_varint_put(uint8_t *out, uint64_t value);
/* The same for a 128-bit number; room for FX_DATA_MAX_INT_SIZE bytes. */
FX_DATA_API size_t fx_data_varint_put128(uint8_t *out, uint64_t lo, uint64_t hi);
/* Bytes fx_data_varint_put would write. */
FX_DATA_API size_t fx_data_varint_size(uint64_t value);
/* Read an unsigned LEB128 that must fit in `bits` (1..64, 1..128).
   Redundant 0x80 padding is accepted, as long as no bit past `bits` is set:
   FX_DATA_OVERFLOW if one is, FX_DATA_TRUNCATED if the bytes end first. */
FX_DATA_API int fx_data_varint_get(const uint8_t *bytes, size_t length, uint32_t bits, uint64_t *value, size_t *consumed);
FX_DATA_API int fx_data_varint_get128(const uint8_t *bytes, size_t length, uint32_t bits, uint64_t *lo, uint64_t *hi, size_t *consumed);

/* ------------------------------------------- integer fields (stateless) */
/*
 * The format's rule for one integer of `bits` and signedness, on plain
 * buffers. `out` must have room for FX_DATA_MAX_INT_SIZE bytes (10 is enough
 * when bits <= 64). The encode functions return the bytes written, or 0
 * when the width is out of range or the value does not fit in it.
 */
FX_DATA_API size_t fx_data_encode_uint(uint8_t *out, uint64_t value, uint32_t bits);
FX_DATA_API size_t fx_data_encode_int(uint8_t *out, int64_t value, uint32_t bits);
FX_DATA_API size_t fx_data_encode_int128(uint8_t *out, uint64_t lo, uint64_t hi, uint32_t bits, uint32_t is_signed);
/* Bytes the matching encode would write; 0 for an invalid argument. */
FX_DATA_API size_t fx_data_int_size(uint64_t lo, uint64_t hi, uint32_t bits, uint32_t is_signed);
/* The value comes back zero- (unsigned) or sign-extended (signed) to the
   full 64 or 128 bits. */
FX_DATA_API int fx_data_decode_uint(const uint8_t *bytes, size_t length, uint32_t bits, uint64_t *value, size_t *consumed);
FX_DATA_API int fx_data_decode_int(const uint8_t *bytes, size_t length, uint32_t bits, int64_t *value, size_t *consumed);
FX_DATA_API int fx_data_decode_int128(const uint8_t *bytes, size_t length, uint32_t bits, uint32_t is_signed, uint64_t *lo, uint64_t *hi, size_t *consumed);
/* A slice length, then the check that `min_element_size` bytes per element
   (at least one) are still there after it: FX_DATA_TOO_MANY_ELEMENTS if not. */
FX_DATA_API int fx_data_decode_count(const uint8_t *bytes, size_t length, size_t min_element_size, uint64_t *count, size_t *consumed);
/* A union arm: a varint below `arm_count`, FX_DATA_BAD_UNION if not. */
FX_DATA_API int fx_data_decode_arm(const uint8_t *bytes, size_t length, uint64_t arm_count, uint64_t *arm, size_t *consumed);

/*
 * Arrays of integers of one width (1..64 bits), held in memory as native
 * integers `stride` bytes apart (stride 1, 2, 4 or 8, and at least the
 * width's bytes); only the low `bits` of each are looked at. What a tile
 * map's []u32 or a mesh's indices are, done in one call.
 *
 * fx_data_encode_ints writes as many whole elements as fit in `capacity`;
 * FX_DATA_NO_SPACE with *done < count means "call again with more room".
 * fx_data_decode_ints decodes all `count` or fails; on failure *consumed is
 * where the failing element started and *done how many were stored.
 */
FX_DATA_API int fx_data_encode_ints(uint8_t *out, size_t capacity, const void *values, size_t count, size_t stride,
                            uint32_t bits, uint32_t is_signed, size_t *done, size_t *written);
FX_DATA_API int fx_data_decode_ints(const uint8_t *bytes, size_t length, void *values, size_t count, size_t stride,
                            uint32_t bits, uint32_t is_signed, size_t *done, size_t *consumed);

/* ------------------------------------------------------- header and frame */

/* Write the 14 header bytes. `flags` is 0 or FX_DATA_FLAG_CHECKSUM. */
FX_DATA_API int fx_data_header_write(uint8_t *out, size_t capacity, uint64_t fingerprint, uint32_t flags);
/* Read a header: FX_DATA_NOT_FLUXION_DATA, FX_DATA_UNSUPPORTED_VERSION. Either out
   pointer may be null. */
FX_DATA_API int fx_data_header_read(const uint8_t *bytes, size_t length, uint64_t *fingerprint, uint32_t *flags);
/* The size of a whole file around a payload of `payload_length`. */
FX_DATA_API size_t fx_data_frame_size(size_t payload_length, uint32_t checksum);
/* Seal a file in place: `file` holds FX_DATA_HEADER_SIZE reserved bytes, then
   the payload, then (if `checksum`) 4 reserved bytes. Writes the header and
   the CRC-32 of the payload. `file_length` is the whole thing. */
FX_DATA_API int fx_data_frame_seal(uint8_t *file, size_t file_length, uint64_t fingerprint, uint32_t checksum);
/* Open a file: header, then (if `check_schema`) the fingerprint against
   `expected`, then the checksum if the file has one. On success the payload
   is the bytes between header and checksum. Any out pointer may be null. */
FX_DATA_API int fx_data_frame_open(const uint8_t *file, size_t length, uint64_t expected, uint32_t check_schema,
                           const uint8_t **payload, size_t *payload_length, uint64_t *fingerprint);

/* ----------------------------------------------------------------- writer */

typedef struct fx_data_writer {
    uint8_t *bytes;
    size_t length;
    size_t capacity;
    /* Null for a fixed buffer: running out is FX_DATA_NO_SPACE. */
    fx_data_realloc_fn realloc_fn;
    void *context;
    /* The first error, which every later call returns without writing. */
    int status;
} fx_data_writer;

FX_DATA_API void fx_data_writer_init_fixed(fx_data_writer *w, uint8_t *buffer, size_t capacity);
FX_DATA_API void fx_data_writer_init_alloc(fx_data_writer *w, fx_data_realloc_fn realloc_fn, void *context);
/* Give back an allocating writer's memory. A fixed one only forgets it. */
FX_DATA_API void fx_data_writer_release(fx_data_writer *w);
/* Make room for `additional` more bytes; for callers that write in place. */
FX_DATA_API int fx_data_writer_reserve(fx_data_writer *w, size_t additional);

FX_DATA_API int fx_data_write_raw(fx_data_writer *w, const void *bytes, size_t length);
FX_DATA_API int fx_data_write_bool(fx_data_writer *w, uint32_t value);
/* The tag of an optional: 1 if a value follows, 0 if not. */
FX_DATA_API int fx_data_write_optional(fx_data_writer *w, uint32_t present);
FX_DATA_API int fx_data_write_uint(fx_data_writer *w, uint64_t value, uint32_t bits);
FX_DATA_API int fx_data_write_int(fx_data_writer *w, int64_t value, uint32_t bits);
FX_DATA_API int fx_data_write_int128(fx_data_writer *w, uint64_t lo, uint64_t hi, uint32_t bits, uint32_t is_signed);
/* Floats are their bits, little endian. */
FX_DATA_API int fx_data_write_f16(fx_data_writer *w, uint16_t bits);
FX_DATA_API int fx_data_write_f32(fx_data_writer *w, float value);
FX_DATA_API int fx_data_write_f64(fx_data_writer *w, double value);
/* A slice length, or a union arm: always a varint. */
FX_DATA_API int fx_data_write_length(fx_data_writer *w, uint64_t length);
/* A []u8: its length, then the bytes. */
FX_DATA_API int fx_data_write_bytes(fx_data_writer *w, const void *bytes, size_t length);
/* Many integers, as fx_data_encode_ints. No length is written. */
FX_DATA_API int fx_data_write_ints(fx_data_writer *w, const void *values, size_t count, size_t stride, uint32_t bits, uint32_t is_signed);
FX_DATA_API int fx_data_write_f32s(fx_data_writer *w, const float *values, size_t count);
FX_DATA_API int fx_data_write_f64s(fx_data_writer *w, const double *values, size_t count);

/* A whole file in one writer: begin reserves the header and returns where
   it starts; end writes the header there and appends the CRC-32. */
FX_DATA_API int fx_data_write_frame_begin(fx_data_writer *w, size_t *frame_start);
FX_DATA_API int fx_data_write_frame_end(fx_data_writer *w, size_t frame_start, uint64_t fingerprint, uint32_t checksum);

/* ----------------------------------------------------------------- reader */

typedef struct fx_data_reader {
    const uint8_t *bytes;
    size_t length;
    size_t at;
} fx_data_reader;

FX_DATA_API void fx_data_reader_init(fx_data_reader *r, const uint8_t *bytes, size_t length);
FX_DATA_API size_t fx_data_reader_remaining(const fx_data_reader *r);
/* Open a whole file and leave the reader on its payload. */
FX_DATA_API int fx_data_reader_open(fx_data_reader *r, const uint8_t *file, size_t length, uint64_t expected, uint32_t check_schema);

FX_DATA_API int fx_data_read_raw(fx_data_reader *r, size_t length, const uint8_t **bytes);
FX_DATA_API int fx_data_read_bool(fx_data_reader *r, uint8_t *value);
FX_DATA_API int fx_data_read_optional(fx_data_reader *r, uint8_t *present);
FX_DATA_API int fx_data_read_uint(fx_data_reader *r, uint32_t bits, uint64_t *value);
FX_DATA_API int fx_data_read_int(fx_data_reader *r, uint32_t bits, int64_t *value);
FX_DATA_API int fx_data_read_int128(fx_data_reader *r, uint32_t bits, uint32_t is_signed, uint64_t *lo, uint64_t *hi);
FX_DATA_API int fx_data_read_f16(fx_data_reader *r, uint16_t *bits);
FX_DATA_API int fx_data_read_f32(fx_data_reader *r, float *value);
FX_DATA_API int fx_data_read_f64(fx_data_reader *r, double *value);
/* A raw length, no plausibility check. */
FX_DATA_API int fx_data_read_length(fx_data_reader *r, uint64_t *length);
/* A slice length, checked against what is left (see fx_data_decode_count). */
FX_DATA_API int fx_data_read_count(fx_data_reader *r, size_t min_element_size, size_t *count);
FX_DATA_API int fx_data_read_arm(fx_data_reader *r, uint64_t arm_count, uint64_t *arm);
/* An enum: an integer of `bits`, which must be one of `members` (each the
   value as a 64-bit two's complement number). *index is which one. */
FX_DATA_API int fx_data_read_enum(fx_data_reader *r, uint32_t bits, uint32_t is_signed, const int64_t *members, size_t member_count, size_t *index);
/* A []u8: a counted length, then that many bytes, borrowed from the input. */
FX_DATA_API int fx_data_read_bytes(fx_data_reader *r, const uint8_t **bytes, size_t *length);
FX_DATA_API int fx_data_read_ints(fx_data_reader *r, void *values, size_t count, size_t stride, uint32_t bits, uint32_t is_signed);
FX_DATA_API int fx_data_read_f32s(fx_data_reader *r, float *values, size_t count);
FX_DATA_API int fx_data_read_f64s(fx_data_reader *r, double *values, size_t count);

/* ----------------------------------------------------------------- schema */
/*
 * The description grammar the Zig module writes for a type, e.g.
 *   struct{name:[]u8,level:u16,at:struct{x:f32,y:f32}}
 *
 *   type   = "bool" | ("u"|"i") digits | "f16" | "f32" | "f64"
 *          | "enum(" int "){" name ("," name)* "}"
 *          | "?" type | "[" digits "]" type | "[]" type
 *          | "struct{" [field ("," field)*] "}"
 *          | "packed(" uint "){" [field ("," field)*] "}"
 *          | "union{" field ("," field)* "}"
 *   field  = name ":" type
 *
 * It refuses what the format refuses: a float other than 16/32/64 bits, an
 * integer of 0 or more than 128 bits, an optional optional or an optional
 * slice, a packed struct whose fields' bits do not add up to its integer.
 */
typedef struct fx_data_schema_info {
    uint64_t fingerprint;
    /* The fewest bytes a value can take: what makes a length provably wrong. */
    uint64_t minimum_size;
    /* Non-zero when a value has a slice in it somewhere. */
    uint32_t allocates;
    /* How deeply the description nests. */
    uint32_t depth;
} fx_data_schema_info;

FX_DATA_API int fx_data_schema_inspect(const char *description, size_t length, fx_data_schema_info *info);
/*
 * Walk a payload as the description says, believing nothing: every length
 * against the bytes left, every bool, optional tag and union arm, every
 * integer against its width. An enum's member values are not in a
 * description (only its names), so an enum is checked as an integer of its
 * tag type and against the member count when the members are numbered
 * 0, 1, 2... - pass `enums_are_dense` 0 to skip that last check.
 * *consumed is the bytes the value took.
 */
FX_DATA_API int fx_data_schema_skip(const char *description, size_t length, const uint8_t *payload, size_t payload_length,
                            uint32_t enums_are_dense, size_t *consumed);

#ifdef __cplusplus
}
#endif
#endif
