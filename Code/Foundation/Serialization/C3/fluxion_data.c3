// SPDX-License-Identifier: BSL-1.0
<*
 Fluxion Data for C3: the binary format of a Fluxion Data file, through its
 C core (../fluxion_data.h). Link the static library
 (`zig build native` -> zig-out/lib/fluxion_data_static.lib or
 libfluxion_data_static.a) or the shared one.

 A value is written with a `Writer` and read with a `Reader`, field by field
 in the order its schema gives; a whole file is a frame around it:

 ```c3
 import fluxion::foundation::data;

 data::Writer w;
 w.init();
 defer w.free();
 w.begin_frame()!;
 w.write_string("Ada")!;
 w.write_uint(4096, 16)!;
 w.end_frame(data::fingerprint("struct{name:[]u8,level:u16}"))!;

 data::Reader r = data::open_reader(w.written(), fp)!;
 String name = r.read_string()!;
 ulong level = r.read_uint(16)!;
 ```

 Every fallible function returns an Optional whose excuse names what the C
 core said: `data::TRUNCATED`, `data::BAD_CHECKSUM` and the rest.
*>
module fluxion::foundation::data;
import libc;

// ------------------------------------------------------------------- C ABI

const uint ABI_VERSION = 1;
const usz HEADER_SIZE = 14;
const char FORMAT_VERSION = 1;
const uint FLAG_CHECKSUM = 1;
const usz MAX_INT_SIZE = 19;

alias ReallocFn = fn void*(void* context, void* ptr, usz old_size, usz new_size);

struct CWriter
{
	char* bytes;
	usz length;
	usz capacity;
	ReallocFn realloc_fn;
	void* context;
	CInt status;
}

struct CReader
{
	char* bytes;
	usz length;
	usz at;
}

struct SchemaInfo
{
	ulong fingerprint;
	ulong minimum_size;
	uint allocates;
	uint depth;
}

extern fn uint fx_data_abi_version();
extern fn ZString fx_data_status_name(CInt status);
extern fn uint fx_data_crc32(char* bytes, usz length);
extern fn uint fx_data_crc32_update(uint crc, char* bytes, usz length);
extern fn ulong fx_data_xxh64(char* bytes, usz length, ulong seed);
extern fn ulong fx_data_fingerprint(char* description, usz length);
extern fn ulong fx_data_zigzag(long value, uint bits);
extern fn long fx_data_unzigzag(ulong value, uint bits);
extern fn usz fx_data_varint_put(char* output, ulong value);
extern fn usz fx_data_varint_size(ulong value);
extern fn CInt fx_data_varint_get(char* bytes, usz length, uint bits, ulong* value, usz* consumed);
extern fn usz fx_data_encode_int128(char* output, ulong lo, ulong hi, uint bits, uint is_signed);
extern fn CInt fx_data_decode_int128(char* bytes, usz length, uint bits, uint is_signed, ulong* lo, ulong* hi, usz* consumed);
extern fn CInt fx_data_header_read(char* bytes, usz length, ulong* fingerprint, uint* flags);
extern fn CInt fx_data_frame_open(char* file, usz length, ulong expected, uint check_schema, char** payload, usz* payload_length, ulong* fingerprint);

extern fn void fx_data_writer_init_fixed(CWriter* w, char* buffer, usz capacity);
extern fn void fx_data_writer_init_alloc(CWriter* w, ReallocFn realloc_fn, void* context);
extern fn void fx_data_writer_release(CWriter* w);
extern fn CInt fx_data_write_raw(CWriter* w, void* bytes, usz length);
extern fn CInt fx_data_write_bool(CWriter* w, uint value);
extern fn CInt fx_data_write_optional(CWriter* w, uint present);
extern fn CInt fx_data_write_uint(CWriter* w, ulong value, uint bits);
extern fn CInt fx_data_write_int(CWriter* w, long value, uint bits);
extern fn CInt fx_data_write_int128(CWriter* w, ulong lo, ulong hi, uint bits, uint is_signed);
extern fn CInt fx_data_write_f16(CWriter* w, ushort bits);
extern fn CInt fx_data_write_f32(CWriter* w, float value);
extern fn CInt fx_data_write_f64(CWriter* w, double value);
extern fn CInt fx_data_write_length(CWriter* w, ulong length);
extern fn CInt fx_data_write_bytes(CWriter* w, void* bytes, usz length);
extern fn CInt fx_data_write_ints(CWriter* w, void* values, usz count, usz stride, uint bits, uint is_signed);
extern fn CInt fx_data_write_f32s(CWriter* w, float* values, usz count);
extern fn CInt fx_data_write_f64s(CWriter* w, double* values, usz count);
extern fn CInt fx_data_write_frame_begin(CWriter* w, usz* frame_start);
extern fn CInt fx_data_write_frame_end(CWriter* w, usz frame_start, ulong fingerprint, uint checksum);

extern fn void fx_data_reader_init(CReader* r, char* bytes, usz length);
extern fn CInt fx_data_read_raw(CReader* r, usz length, char** bytes);
extern fn CInt fx_data_read_bool(CReader* r, char* value);
extern fn CInt fx_data_read_optional(CReader* r, char* present);
extern fn CInt fx_data_read_uint(CReader* r, uint bits, ulong* value);
extern fn CInt fx_data_read_int(CReader* r, uint bits, long* value);
extern fn CInt fx_data_read_int128(CReader* r, uint bits, uint is_signed, ulong* lo, ulong* hi);
extern fn CInt fx_data_read_f16(CReader* r, ushort* bits);
extern fn CInt fx_data_read_f32(CReader* r, float* value);
extern fn CInt fx_data_read_f64(CReader* r, double* value);
extern fn CInt fx_data_read_length(CReader* r, ulong* length);
extern fn CInt fx_data_read_count(CReader* r, usz min_element_size, usz* count);
extern fn CInt fx_data_read_arm(CReader* r, ulong arm_count, ulong* arm);
extern fn CInt fx_data_read_enum(CReader* r, uint bits, uint is_signed, long* members, usz member_count, usz* index);
extern fn CInt fx_data_read_bytes(CReader* r, char** bytes, usz* length);
extern fn CInt fx_data_read_ints(CReader* r, void* values, usz count, usz stride, uint bits, uint is_signed);
extern fn CInt fx_data_read_f32s(CReader* r, float* values, usz count);
extern fn CInt fx_data_read_f64s(CReader* r, double* values, usz count);

extern fn CInt fx_data_schema_inspect(char* description, usz length, SchemaInfo* info);
extern fn CInt fx_data_schema_skip(char* description, usz length, char* payload, usz payload_length, uint enums_are_dense, usz* consumed);

// ------------------------------------------------------------------ status

excuse
{
	NO_SPACE,
	TRUNCATED,
	OVERFLOW,
	BAD_BOOL,
	BAD_ENUM,
	BAD_UNION,
	TOO_MANY_ELEMENTS,
	NOT_FLUXION_DATA,
	UNSUPPORTED_VERSION,
	SCHEMA_MISMATCH,
	BAD_CHECKSUM,
	OUT_OF_MEMORY,
	INVALID_ARGUMENT,
	BAD_SCHEMA,
}

<*
 The excuse for a non-zero fx_data_status.
*>
fn fault status_fault(CInt status)
{
	switch (status)
	{
		case 1: return NO_SPACE;
		case 2: return TRUNCATED;
		case 3: return OVERFLOW;
		case 4: return BAD_BOOL;
		case 5: return BAD_ENUM;
		case 6: return BAD_UNION;
		case 7: return TOO_MANY_ELEMENTS;
		case 8: return NOT_FLUXION_DATA;
		case 9: return UNSUPPORTED_VERSION;
		case 10: return SCHEMA_MISMATCH;
		case 11: return BAD_CHECKSUM;
		case 12: return OUT_OF_MEMORY;
		case 14: return BAD_SCHEMA;
		default: return INVALID_ARGUMENT;
	}
}

macro void? check(CInt status) @local
{
	if (status != 0) return status_fault(status)~;
}

fn ZString status_name(CInt status) => fx_data_status_name(status);
fn uint abi_version() => fx_data_abi_version();

// ---------------------------------------------- checksums and fingerprints

fn uint crc32(char[] bytes) => fx_data_crc32(bytes.ptr, bytes.len);
fn uint crc32_update(uint crc, char[] more) => fx_data_crc32_update(crc, more.ptr, more.len);
fn ulong xxh64(char[] bytes, ulong seed = 0) => fx_data_xxh64(bytes.ptr, bytes.len, seed);

<*
 The number a schema description is known by: what the Zig module's
 `fingerprintOf` gives for the type the description describes.
*>
fn ulong fingerprint(String description) => fx_data_fingerprint(description.ptr, description.len);

fn SchemaInfo? inspect(String description)
{
	SchemaInfo info;
	check(fx_data_schema_inspect(description.ptr, description.len, &info))!;
	return info;
}

<*
 Walk a payload as the description says, believing nothing; the bytes the
 value took.
*>
fn usz? skip(String description, char[] payload, bool enums_are_dense = true)
{
	usz consumed;
	check(fx_data_schema_skip(description.ptr, description.len, payload.ptr, payload.len, enums_are_dense ? 1 : 0, &consumed))!;
	return consumed;
}

// -------------------------------------------------------------- integers

fn ulong zigzag(long value, uint bits = 64) => fx_data_zigzag(value, bits);
fn long unzigzag(ulong value, uint bits = 64) => fx_data_unzigzag(value, bits);
fn usz varint_size(ulong value) => fx_data_varint_size(value);

<*
 An integer of `bits` as the format writes it, into `output` (which needs
 MAX_INT_SIZE bytes): the bytes written.
*>
fn usz? encode_int(char[] output, int128 value, uint bits, bool is_signed)
{
	char[MAX_INT_SIZE] tmp;
	uint128 raw = (uint128)value;
	usz n = fx_data_encode_int128(&tmp, (ulong)raw, (ulong)(raw >> 64), bits, is_signed ? 1 : 0);
	if (n == 0) return INVALID_ARGUMENT~;
	if (n > output.len) return NO_SPACE~;
	output[:n] = tmp[:n];
	return n;
}

fn int128? decode_int(char[] bytes, uint bits, bool is_signed, usz* consumed = null)
{
	ulong lo;
	ulong hi;
	usz used;
	check(fx_data_decode_int128(bytes.ptr, bytes.len, bits, is_signed ? 1 : 0, &lo, &hi, &used))!;
	if (consumed) *consumed = used;
	return (int128)(((uint128)hi << 64) | (uint128)lo);
}

// ------------------------------------------------------------------ frame

<*
 Which schema a file holds, without decoding any of it.
*>
fn ulong? schema_of(char[] file)
{
	ulong fp;
	check(fx_data_header_read(file.ptr, file.len, &fp, null))!;
	return fp;
}

<*
 A file's header, schema and checksum checked: its payload.
*>
fn char[]? open(char[] file, ulong expected)
{
	char* payload;
	usz length;
	check(fx_data_frame_open(file.ptr, file.len, expected, 1, &payload, &length, null))!;
	return payload[:length];
}

// ----------------------------------------------------------------- writer

fn void* heap_realloc(void* context, void* ptr, usz old_size, usz new_size) @local
{
	if (new_size == 0)
	{
		libc::free(ptr);
		return null;
	}
	return libc::realloc(ptr, new_size);
}

<*
 Bytes being written. `init` grows on the C heap; `init_fixed` writes into
 a buffer of the caller's and fails with NO_SPACE at its end.
*>
struct Writer
{
	CWriter c;
	usz frame_start;
}

fn void Writer.init(&self)
{
	fx_data_writer_init_alloc(&self.c, &heap_realloc, null);
	self.frame_start = 0;
}

fn void Writer.init_fixed(&self, char[] buffer)
{
	fx_data_writer_init_fixed(&self.c, buffer.ptr, buffer.len);
	self.frame_start = 0;
}

fn void Writer.free(&self) => fx_data_writer_release(&self.c);

fn char[] Writer.written(&self) => self.c.bytes[:self.c.length];
fn usz Writer.len(&self) => self.c.length;

<*
 Forget what was written, keeping the memory.
*>
fn void Writer.clear(&self)
{
	self.c.length = 0;
	self.c.status = 0;
}

fn void? Writer.write_bool(&self, bool value) => check(fx_data_write_bool(&self.c, value ? 1 : 0));
fn void? Writer.write_optional(&self, bool present) => check(fx_data_write_optional(&self.c, present ? 1 : 0));
fn void? Writer.write_uint(&self, ulong value, uint bits) => check(fx_data_write_uint(&self.c, value, bits));
fn void? Writer.write_int(&self, long value, uint bits) => check(fx_data_write_int(&self.c, value, bits));

fn void? Writer.write_uint128(&self, uint128 value, uint bits = 128)
{
	return check(fx_data_write_int128(&self.c, (ulong)value, (ulong)(value >> 64), bits, 0));
}

fn void? Writer.write_int128(&self, int128 value, uint bits = 128)
{
	uint128 raw = (uint128)value;
	return check(fx_data_write_int128(&self.c, (ulong)raw, (ulong)(raw >> 64), bits, 1));
}

fn void? Writer.write_f16(&self, ushort bits) => check(fx_data_write_f16(&self.c, bits));
fn void? Writer.write_f32(&self, float value) => check(fx_data_write_f32(&self.c, value));
fn void? Writer.write_f64(&self, double value) => check(fx_data_write_f64(&self.c, value));

<*
 A slice's length, or a union's arm.
*>
fn void? Writer.write_length(&self, ulong length) => check(fx_data_write_length(&self.c, length));
fn void? Writer.write_arm(&self, ulong arm) => check(fx_data_write_length(&self.c, arm));

<*
 Bytes with no length before them: an array's.
*>
fn void? Writer.write_raw(&self, char[] bytes) => check(fx_data_write_raw(&self.c, bytes.ptr, bytes.len));

<*
 A []u8: its length, then the bytes.
*>
fn void? Writer.write_bytes(&self, char[] bytes) => check(fx_data_write_bytes(&self.c, bytes.ptr, bytes.len));
fn void? Writer.write_string(&self, String text) => check(fx_data_write_bytes(&self.c, text.ptr, text.len));

<*
 A run of integers, each `stride` bytes apart in memory and `bits` wide, as
 the format writes integers of that width. No length is written.
*>
fn void? Writer.write_ints(&self, void* values, usz count, usz stride, uint bits, bool is_signed)
{
	return check(fx_data_write_ints(&self.c, values, count, stride, bits, is_signed ? 1 : 0));
}

fn void? Writer.write_u32s(&self, uint[] values) => self.write_ints(values.ptr, values.len, 4, 32, false);
fn void? Writer.write_i32s(&self, int[] values) => self.write_ints(values.ptr, values.len, 4, 32, true);
fn void? Writer.write_u16s(&self, ushort[] values) => self.write_ints(values.ptr, values.len, 2, 16, false);
fn void? Writer.write_i16s(&self, short[] values) => self.write_ints(values.ptr, values.len, 2, 16, true);
fn void? Writer.write_u64s(&self, ulong[] values) => self.write_ints(values.ptr, values.len, 8, 64, false);
fn void? Writer.write_i64s(&self, long[] values) => self.write_ints(values.ptr, values.len, 8, 64, true);
fn void? Writer.write_f32s(&self, float[] values) => check(fx_data_write_f32s(&self.c, values.ptr, values.len));
fn void? Writer.write_f64s(&self, double[] values) => check(fx_data_write_f64s(&self.c, values.ptr, values.len));

<*
 Start a whole file: room for the header.
*>
fn void? Writer.begin_frame(&self) => check(fx_data_write_frame_begin(&self.c, &self.frame_start));

<*
 End it: the header written, and the CRC-32 after the payload.
*>
fn void? Writer.end_frame(&self, ulong fingerprint, bool checksum = true)
{
	return check(fx_data_write_frame_end(&self.c, self.frame_start, fingerprint, checksum ? 1 : 0));
}

// ----------------------------------------------------------------- reader

<*
 Bytes being read, believing none of them. A failed read leaves the
 position where it was.
*>
struct Reader
{
	CReader c;
}

fn Reader reader(char[] payload)
{
	Reader r;
	fx_data_reader_init(&r.c, payload.ptr, payload.len);
	return r;
}

<*
 A whole file: header, schema and checksum checked, and the reader on its
 payload.
*>
fn Reader? open_reader(char[] file, ulong expected)
{
	return reader(open(file, expected)!);
}

fn usz Reader.position(&self) => self.c.at;
fn usz Reader.remaining(&self) => self.c.length - self.c.at;
fn bool Reader.at_end(&self) => self.c.at == self.c.length;

fn bool? Reader.read_bool(&self)
{
	char v;
	check(fx_data_read_bool(&self.c, &v))!;
	return v != 0;
}

fn bool? Reader.read_optional(&self)
{
	char v;
	check(fx_data_read_optional(&self.c, &v))!;
	return v != 0;
}

fn ulong? Reader.read_uint(&self, uint bits)
{
	ulong v;
	check(fx_data_read_uint(&self.c, bits, &v))!;
	return v;
}

fn long? Reader.read_int(&self, uint bits)
{
	long v;
	check(fx_data_read_int(&self.c, bits, &v))!;
	return v;
}

fn uint128? Reader.read_uint128(&self, uint bits = 128)
{
	ulong lo;
	ulong hi;
	check(fx_data_read_int128(&self.c, bits, 0, &lo, &hi))!;
	return ((uint128)hi << 64) | (uint128)lo;
}

fn int128? Reader.read_int128(&self, uint bits = 128)
{
	ulong lo;
	ulong hi;
	check(fx_data_read_int128(&self.c, bits, 1, &lo, &hi))!;
	return (int128)(((uint128)hi << 64) | (uint128)lo);
}

fn ushort? Reader.read_f16(&self)
{
	ushort v;
	check(fx_data_read_f16(&self.c, &v))!;
	return v;
}

fn float? Reader.read_f32(&self)
{
	float v;
	check(fx_data_read_f32(&self.c, &v))!;
	return v;
}

fn double? Reader.read_f64(&self)
{
	double v;
	check(fx_data_read_f64(&self.c, &v))!;
	return v;
}

<*
 A raw length, unchecked.
*>
fn ulong? Reader.read_length(&self)
{
	ulong v;
	check(fx_data_read_length(&self.c, &v))!;
	return v;
}

<*
 A slice's length, checked against what is left: each element at least
 `min_element_size` bytes.
*>
fn usz? Reader.read_count(&self, usz min_element_size = 1)
{
	usz v;
	check(fx_data_read_count(&self.c, min_element_size, &v))!;
	return v;
}

<*
 Which arm of a union of `arm_count` arms.
*>
fn ulong? Reader.read_arm(&self, ulong arm_count)
{
	ulong v;
	check(fx_data_read_arm(&self.c, arm_count, &v))!;
	return v;
}

<*
 An enum with a tag of `bits`: the index in `members` (the member values) of
 the one the file holds.
*>
fn usz? Reader.read_enum(&self, uint bits, bool is_signed, long[] members)
{
	usz v;
	check(fx_data_read_enum(&self.c, bits, is_signed ? 1 : 0, members.ptr, members.len, &v))!;
	return v;
}

<*
 Bytes with no length before them, borrowed from the input.
*>
fn char[]? Reader.read_raw(&self, usz length)
{
	char* p;
	check(fx_data_read_raw(&self.c, length, &p))!;
	return p[:length];
}

<*
 A []u8, borrowed from the input.
*>
fn char[]? Reader.read_bytes(&self)
{
	char* p;
	usz n;
	check(fx_data_read_bytes(&self.c, &p, &n))!;
	return p[:n];
}

fn String? Reader.read_string(&self) => (String)self.read_bytes();

fn void? Reader.read_ints(&self, void* values, usz count, usz stride, uint bits, bool is_signed)
{
	return check(fx_data_read_ints(&self.c, values, count, stride, bits, is_signed ? 1 : 0));
}

fn void? Reader.read_u32s(&self, uint[] values) => self.read_ints(values.ptr, values.len, 4, 32, false);
fn void? Reader.read_i32s(&self, int[] values) => self.read_ints(values.ptr, values.len, 4, 32, true);
fn void? Reader.read_u16s(&self, ushort[] values) => self.read_ints(values.ptr, values.len, 2, 16, false);
fn void? Reader.read_i16s(&self, short[] values) => self.read_ints(values.ptr, values.len, 2, 16, true);
fn void? Reader.read_u64s(&self, ulong[] values) => self.read_ints(values.ptr, values.len, 8, 64, false);
fn void? Reader.read_i64s(&self, long[] values) => self.read_ints(values.ptr, values.len, 8, 64, true);
fn void? Reader.read_f32s(&self, float[] values) => check(fx_data_read_f32s(&self.c, values.ptr, values.len));
fn void? Reader.read_f64s(&self, double[] values) => check(fx_data_read_f64s(&self.c, values.ptr, values.len));
