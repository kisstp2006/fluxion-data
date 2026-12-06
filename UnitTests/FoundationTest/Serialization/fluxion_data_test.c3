// SPDX-License-Identifier: BSL-1.0
// The C3 module against bytes the Zig module writes, and every way a file
// can be wrong. Run with `zig build test-c3 -Dc3c=<path to c3c>`.
module fluxion::foundation::data::tests;
import fluxion::foundation::data;
import std::core::test;

const String PLAYER_SCHEMA = "struct{name:[]u8,level:u16,at:struct{x:f32,y:f32},tint:enum(u8){red,green,blue},carrying:?u32,scores:[3]i16,shapes:[]union{circle:f32,box:struct{x:f32,y:f32},nothing:bool}}";

// What the Zig module writes for
//   .{ "Ada", 4096, .{1.5, -2.25}, .green, 7, .{-1, 0, 32000}, &.{ circle 2.5, box {3, 4}, nothing true } }
const char[*] PLAYER_FILE = x"46584454010119b69f97fa50f26b0341646180200000c03f000010c0010107010080f4030300000020400100004040000080400201c239ead4";

fn void? write_player(data::Writer* w, ulong fp)
{
	w.begin_frame()!;
	w.write_string("Ada")!;
	w.write_uint(4096, 16)!;
	w.write_f32(1.5)!;
	w.write_f32(-2.25)!;
	w.write_uint(1, 8)!;
	w.write_optional(true)!;
	w.write_uint(7, 32)!;
	short[3] scores = { -1, 0, 32000 };
	w.write_i16s(&scores)!;
	w.write_length(3)!;
	w.write_arm(0)!;
	w.write_f32(2.5)!;
	w.write_arm(1)!;
	float[2] box = { 3, 4 };
	w.write_f32s(&box)!;
	w.write_arm(2)!;
	w.write_bool(true)!;
	w.end_frame(fp)!;
}

fn void schema_is_read_at_run_time() @test
{
	data::SchemaInfo info = data::inspect(PLAYER_SCHEMA)!!;
	assert((info.fingerprint) == (0x6bf250fa979fb619), "info.fingerprint == 0x6bf250fa979fb619");
	assert((info.fingerprint) == (data::fingerprint(PLAYER_SCHEMA)), "info.fingerprint == data::fingerprint(PLAYER_SCHEMA)");
	assert((info.minimum_size) == (16), "info.minimum_size == 16");
	assert((info.allocates) == (1), "info.allocates == 1");
	test::@error(data::inspect("??u8"), data::BAD_SCHEMA);
	test::@error(data::inspect("u129"), data::BAD_SCHEMA);
}

fn void writes_the_bytes_zig_writes() @test
{
	ulong fp = data::fingerprint(PLAYER_SCHEMA);
	data::Writer w;
	w.init();
	defer w.free();
	write_player(&w, fp)!!;
	assert((w.len()) == (PLAYER_FILE.len), "w.len() == PLAYER_FILE.len");
	test::@check(w.written() == PLAYER_FILE[..], "C3 writes the bytes Zig writes");

	// A fixed buffer of exactly the size takes it; one byte short does not.
	char[PLAYER_FILE.len] exact;
	data::Writer f;
	f.init_fixed(&exact);
	write_player(&f, fp)!!;
	test::@check(exact[..] == PLAYER_FILE[..], "fixed buffer");
	char[PLAYER_FILE.len - 1] short_buffer;
	data::Writer s;
	s.init_fixed(&short_buffer);
	test::@error(write_player(&s, fp), data::NO_SPACE);
}

fn void reads_back_field_by_field() @test
{
	ulong fp = data::fingerprint(PLAYER_SCHEMA);
	data::Reader r = data::open_reader(&PLAYER_FILE, fp)!!;
	test::@check(r.read_string()!! == "Ada", "name");
	assert((r.read_uint(16)!!) == (4096), "r.read_uint(16)!! == 4096");
	assert((r.read_f32()!!) == (1.5), "r.read_f32()!! == 1.5");
	assert((r.read_f32()!!) == (-2.25), "r.read_f32()!! == -2.25");
	long[3] colours = { 0, 1, 2 };
	assert((r.read_enum(8, false, &colours)!!) == (1), "r.read_enum(8, false, &colours)!! == 1");
	assert((r.read_optional()!!) == (true), "r.read_optional()!! == true");
	assert((r.read_uint(32)!!) == (7), "r.read_uint(32)!! == 7");
	short[3] scores;
	r.read_i16s(&scores)!!;
	assert((scores[0]) == (-1), "scores[0] == -1");
	assert((scores[2]) == (32000), "scores[2] == 32000");
	assert((r.read_count(2)!!) == (3), "r.read_count(2)!! == 3");
	assert((r.read_arm(3)!!) == (0), "r.read_arm(3)!! == 0");
	assert((r.read_f32()!!) == (2.5), "r.read_f32()!! == 2.5");
	assert((r.read_arm(3)!!) == (1), "r.read_arm(3)!! == 1");
	float[2] box;
	r.read_f32s(&box)!!;
	assert((box[1]) == (4.0), "box[1] == 4.0");
	assert((r.read_arm(3)!!) == (2), "r.read_arm(3)!! == 2");
	assert((r.read_bool()!!) == (true), "r.read_bool()!! == true");
	test::@check(r.at_end(), "all of it");

	char[] payload = data::open(&PLAYER_FILE, fp)!!;
	assert((data::skip(PLAYER_SCHEMA, payload)!!) == (payload.len), "data::skip(PLAYER_SCHEMA, payload)!! == payload.len");
	assert((data::schema_of(&PLAYER_FILE)!!) == (fp), "data::schema_of(&PLAYER_FILE)!! == fp");
}

fn void refuses_what_is_wrong() @test
{
	ulong fp = data::fingerprint(PLAYER_SCHEMA);
	char[PLAYER_FILE.len] bent = PLAYER_FILE;
	bent[20] ^= 0x40;
	test::@error(data::open(&bent, fp), data::BAD_CHECKSUM);
	test::@error(data::open(&PLAYER_FILE, 42), data::SCHEMA_MISMATCH);
	test::@error(data::schema_of("short"), data::NOT_FLUXION_DATA);
	bent = PLAYER_FILE;
	bent[4] = 2;
	test::@error(data::open(&bent, fp), data::UNSUPPORTED_VERSION);

	char[5] claim = { 0xFF, 0xFF, 0xFF, 0xFF, 0x0F };
	data::Reader r = data::reader(&claim);
	test::@error(r.read_count(), data::TOO_MANY_ELEMENTS);
	assert((r.position()) == (0), "r.position() == 0");
	char[1] seven = { 7 };
	long[3] colours = { 0, 1, 2 };
	r = data::reader(&seven);
	test::@error(r.read_enum(8, false, &colours), data::BAD_ENUM);
	char[2] nine = { 9, 0 };
	r = data::reader(&nine);
	test::@error(r.read_arm(3), data::BAD_UNION);
	char[1] two = { 2 };
	r = data::reader(&two);
	test::@error(r.read_bool(), data::BAD_BOOL);
	char[4] wide = { 0xFF, 0xFF, 0xFF, 0x0F };
	r = data::reader(&wide);
	test::@error(r.read_uint(16), data::OVERFLOW);
	char[1] cut = { 0x80 };
	r = data::reader(&cut);
	test::@error(r.read_uint(32), data::TRUNCATED);
	assert((r.position()) == (0), "r.position() == 0");
}

fn void every_width_both_ways() @test
{
	char[data::MAX_INT_SIZE] buffer;
	uint[11] widths = { 1, 3, 7, 8, 9, 16, 33, 64, 65, 100, 128 };
	foreach (bits : widths)
	{
		// The signed edges, and the unsigned top below 128 bits.
		int128 min = -((int128)1 << (bits - 1));
		int128 max = ((int128)1 << (bits - 1)) - 1;
		foreach (v : (int128[3]){ min, max, 0 })
		{
			usz n = data::encode_int(&buffer, v, bits, true)!!;
			usz used;
			assert((data::decode_int(buffer[:n], bits, true, &used)!!) == (v), "data::decode_int(buffer[:n], bits, true, &used)!! == v");
			assert((used) == (n), "used == n");
		}
		if (bits < 128)
		{
			int128 top = ((int128)1 << bits) - 1;
			usz n = data::encode_int(&buffer, top, bits, false)!!;
			assert((data::decode_int(buffer[:n], bits, false)!!) == (top), "data::decode_int(buffer[:n], bits, false)!! == top");
		}
	}
	test::@error(data::encode_int(&buffer, 256, 8, false), data::INVALID_ARGUMENT);
	assert((data::zigzag(-1, 32)) == (1), "data::zigzag(-1, 32) == 1");
	assert((data::unzigzag(4, 32)) == (2), "data::unzigzag(4, 32) == 2");
	assert((data::varint_size(127)) == (1), "data::varint_size(127) == 1");
	assert((data::varint_size(128)) == (2), "data::varint_size(128) == 2");
	assert((data::crc32("123456789")) == (0xCBF43926), "data::crc32('123456789') == 0xCBF43926");
	assert((data::crc32_update(data::crc32("1234"), "56789")) == (0xCBF43926), "data::crc32_update(data::crc32('1234'), '56789') == 0xCBF43926");
	assert((data::xxh64("")) == (0xEF46DB3751D8E999), "data::xxh64('') == 0xEF46DB3751D8E999");
	assert((data::abi_version()) == (data::ABI_VERSION), "data::abi_version() == data::ABI_VERSION");
}

fn void a_run_of_integers() @test
{
	uint[4096] tiles;
	for (usz i = 0; i < tiles.len; i++) tiles[i] = i % 4 == 0 ? (uint)(i * 7 % 400) : 0;
	data::Writer w;
	w.init();
	defer w.free();
	w.write_u32s(&tiles)!!;
	usz one_by_one;
	foreach (t : tiles) one_by_one += data::varint_size(t);
	assert((w.len()) == (one_by_one), "w.len() == one_by_one");
	uint[4096] back;
	data::Reader r = data::reader(w.written());
	r.read_u32s(&back)!!;
	test::@check(back[..] == tiles[..], "a run round trips");
	test::@check(r.at_end(), "all of it");

	w.clear();
	w.write_int128(int128::min)!!;
	w.write_uint128(uint128::max)!!;
	w.write_f64(3.25)!!;
	w.write_int(long::min, 64)!!;
	r = data::reader(w.written());
	assert((r.read_int128()!!) == (int128::min), "r.read_int128()!! == int128::min");
	assert((r.read_uint128()!!) == (uint128::max), "r.read_uint128()!! == uint128::max");
	assert((r.read_f64()!!) == (3.25), "r.read_f64()!! == 3.25");
	assert((r.read_int(64)!!) == (long::min), "r.read_int(64)!! == long::min");
}
