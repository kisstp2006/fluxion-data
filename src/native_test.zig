// SPDX-License-Identifier: BSL-1.0

//! The C core held to the format: files pinned from the Zig-only library
//! that came before it, the run-time schema functions against the
//! compile-time ones, and the C's own pieces - varints, checksums, the
//! writer and the reader a C# or C3 program uses - against the standard
//! library or a plain loop.

const std = @import("std");
const testing = std.testing;

const data = @import("root.zig");
const c = @import("c.zig").api;

fn unhex(comptime text: []const u8) [text.len / 2]u8 {
    var out: [text.len / 2]u8 = undefined;
    _ = std.fmt.hexToBytes(&out, text) catch unreachable;
    return out;
}

// -------------------------------------------------------------------------
// Files written by the library before the C core, byte for byte
// -------------------------------------------------------------------------

const Colour = enum(u8) { red, green, blue };
const Point = struct { x: f32, y: f32 };
const Shape = union(enum) { circle: f32, box: Point, nothing: bool };
const Player = struct { name: []const u8, level: u16, at: Point, tint: Colour, carrying: ?u32, scores: [3]i16, shapes: []const Shape };
const Numbers = struct { a: u64, b: i64, c: u8, d: i8, e: f32, f: f64, g: u1, h: i128, i: u65, j: i9, k: []const i33, l: [2]u24 };

const player_value: Player = .{
    .name = "Ada",
    .level = 4096,
    .at = .{ .x = 1.5, .y = -2.25 },
    .tint = .green,
    .carrying = 7,
    .scores = .{ -1, 0, 32000 },
    .shapes = &.{ .{ .circle = 2.5 }, .{ .box = .{ .x = 3, .y = 4 } }, .{ .nothing = true } },
};
const player_file = unhex("46584454010119b69f97fa50f26b0341646180200000c03f000010c0010107010080f4030300000020400100004040000080400201c239ead4");

const numbers_value: Numbers = .{
    .a = std.math.maxInt(u64),
    .b = std.math.minInt(i64),
    .c = 255,
    .d = -128,
    .e = -0.0,
    .f = 1.0e300,
    .g = 1,
    .h = std.math.minInt(i128),
    .i = std.math.maxInt(u65),
    .j = -256,
    .k = &.{ -4294967296, 4294967295, 0, -1 },
    .l = .{ 16777215, 300 },
};
const numbers_file = unhex("465844540100091d423f125fbb54ffffffffffffffffff01ffffffffffffffffff01ff80000000809c7500883ce4377e01ffffffffffffffffffffffffffffffffffff03ffffffffffffffffff03ff0304ffffffff1ffeffffff1f0001ffffff07ac02");

test "a file the library wrote before the C core is written the same, and reads back" {
    const player = try data.encodeAlloc(testing.allocator, Player, player_value, .{});
    defer testing.allocator.free(player);
    try testing.expectEqualSlices(u8, &player_file, player);

    var read = try data.decode(testing.allocator, Player, &player_file);
    defer read.deinit(testing.allocator);
    try testing.expectEqualStrings("Ada", read.value.name);
    try testing.expectEqual(@as(i16, 32000), read.value.scores[2]);

    const numbers = try data.encodeAlloc(testing.allocator, Numbers, numbers_value, .{ .checksum = false });
    defer testing.allocator.free(numbers);
    try testing.expectEqualSlices(u8, &numbers_file, numbers);

    var back = try data.decode(testing.allocator, Numbers, &numbers_file);
    defer back.deinit(testing.allocator);
    try testing.expectEqual(std.math.minInt(i128), back.value.h);
    try testing.expectEqual(std.math.maxInt(u65), back.value.i);
    try testing.expectEqual(@as(i9, -256), back.value.j);
    try testing.expectEqualSlices(i33, numbers_value.k, back.value.k);
    try testing.expectEqual(@as(u24, 16777215), back.value.l[0]);
}

test "fingerprints are the numbers the library has always given" {
    // From the library before the C core: a change here is every file ever
    // written becoming unreadable.
    try testing.expectEqual(@as(u64, 0x31a09f12f6815cbd), data.fingerprintOf(bool));
    try testing.expectEqual(@as(u64, 0x3616ccc192931c57), data.fingerprintOf(Point));
    try testing.expectEqual(@as(u64, 0x19385606cffe776c), data.fingerprintOf(i128));
    try testing.expectEqual(@as(u64, 0xf706bd6075061a73), data.fingerprintOf(packed struct(u64) { index: u32, generation: u32 }));
    try testing.expectEqual(@as(u64, 0x900335fdf3d3a40a), data.fingerprintOf(union(enum) {
        coin: u32,
        key: []const u8,
        potion: struct { kind: enum(u8) { health, mana, speed }, count: u8 },
        nothing: bool,
    }));
}

// -------------------------------------------------------------------------
// The run-time schema against the compile-time one
// -------------------------------------------------------------------------

const Item = union(enum) {
    coin: u32,
    key: []const u8,
    potion: struct { kind: enum(u8) { health, mana, speed }, count: u8 },
    nothing: bool,
};
const Nested = struct { grid: [2][3]u16, opt: ?Point, opts: [2]?i64, lists: []const []const i32, deep: []const []const []const u8, sh: ?Shape, flags: packed struct(u13) { a: u5, b: i8 } };
const Empty = struct {};
const schema_types = .{ bool, u1, i1, u7, i8, u9, i13, u64, i64, u65, i128, u128, f16, f32, f64, Colour, Point, Shape, Player, Numbers, Item, Nested, []const u8, [][]u8, ?u32, [4]u8, [0]u32, [3]Empty, []const Item, [2][3]?Point };

test "the C core reads a description as the compiler wrote it" {
    inline for (schema_types) |T| {
        const text = data.describe(T);
        var info: c.fx_data_schema_info = undefined;
        try testing.expectEqual(@as(c_int, c.FX_DATA_OK), c.fx_data_schema_inspect(text.ptr, text.len, &info));
        try testing.expectEqual(data.fingerprintOf(T), info.fingerprint);
        try testing.expectEqual(@as(u64, data.schema.minimumSize(T)), info.minimum_size);
        try testing.expectEqual(data.schema.allocates(T), info.allocates != 0);
        try testing.expectEqual(data.fingerprintOf(T), c.fx_data_fingerprint(text.ptr, text.len));
    }
}

test "the C core refuses what the format refuses" {
    const bad = [_][]const u8{
        "",               "u0",               "u129",                  "f80",                "f",          "??u8",
        "?[]u8",          "struct{",          "struct{x}",             "struct{x:}",         "union{}",    "enum(f32){a}",
        "enum(u8){a,}",   "[3",               "[x]u8",                 "packed(u8){a:u4}",   "u8 ",        "struct{x:u8}}",
        "packed(u8){a:u4,b:u5}", "bool2",
    };
    for (bad) |text| {
        var info: c.fx_data_schema_info = undefined;
        testing.expectEqual(@as(c_int, c.FX_DATA_BAD_SCHEMA), c.fx_data_schema_inspect(text.ptr, text.len, &info)) catch |err| {
            std.debug.print("accepted: \"{s}\"\n", .{text});
            return err;
        };
    }
    // And what Zig leaves alone inside a packed struct, it leaves alone too.
    const fine = "packed(u96){a:f80,b:u16}";
    var info: c.fx_data_schema_info = undefined;
    try testing.expectEqual(@as(c_int, c.FX_DATA_OK), c.fx_data_schema_inspect(fine.ptr, fine.len, &info));
}

fn errorOf(status: c_int) anyerror {
    return switch (status) {
        c.FX_DATA_TRUNCATED => error.Truncated,
        c.FX_DATA_OVERFLOW => error.Overflow,
        c.FX_DATA_BAD_BOOL => error.BadBool,
        c.FX_DATA_BAD_ENUM => error.BadEnum,
        c.FX_DATA_BAD_UNION => error.BadUnion,
        c.FX_DATA_TOO_MANY_ELEMENTS => error.TooManyElements,
        else => error.Unexpected,
    };
}

test "the schema walker judges a payload as decode does" {
    var prng = std.Random.DefaultPrng.init(0x5c4e3a);
    const random = prng.random();
    inline for (.{ Player, Numbers, Item, Nested, []const Item, [3]Empty, ?u32, Shape }) |T| {
        const text = data.describe(T);
        var buffer: [data.header_size + 64]u8 = undefined;
        @memcpy(buffer[0..4], &data.magic);
        buffer[4] = data.format_version;
        buffer[5] = 0;
        std.mem.writeInt(u64, buffer[6..14], data.fingerprintOf(T), .little);
        for (0..3000) |_| {
            const n = random.uintLessThan(usize, 48);
            for (buffer[data.header_size..][0..n]) |*b| b.* = switch (random.uintLessThan(u8, 5)) {
                0 => random.int(u8) | 0x80,
                1 => 0,
                2 => 1,
                else => random.int(u8),
            };
            const payload = buffer[data.header_size..][0..n];
            var consumed: usize = undefined;
            const status = c.fx_data_schema_skip(text.ptr, text.len, payload.ptr, payload.len, 1, &consumed);

            var arena: std.heap.ArenaAllocator = .init(testing.allocator);
            defer arena.deinit();
            var cursor: data.read.Cursor = .{ .bytes = payload };
            if (data.read.value(T, &cursor, arena.allocator())) |_| {
                try testing.expectEqual(@as(c_int, c.FX_DATA_OK), status);
                try testing.expectEqual(cursor.at, consumed);
            } else |err| {
                try testing.expect(status != c.FX_DATA_OK);
                try testing.expectEqual(err, errorOf(status));
            }
        }
    }
}

// -------------------------------------------------------------------------
// Checksums
// -------------------------------------------------------------------------

test "CRC-32 and XXH64 are the standard ones, at every length and alignment" {
    var bytes: [600]u8 = undefined;
    var prng = std.Random.DefaultPrng.init(42);
    prng.random().bytes(&bytes);
    for (0..8) |offset| {
        var n: usize = 0;
        while (n + offset <= bytes.len) : (n += 1 + n / 16) {
            const part = bytes[offset..][0..n];
            try testing.expectEqual(std.hash.Crc32.hash(part), c.fx_data_crc32(part.ptr, part.len));
            try testing.expectEqual(std.hash.XxHash64.hash(0, part), c.fx_data_xxh64(part.ptr, part.len, 0));
            try testing.expectEqual(std.hash.XxHash64.hash(77, part), c.fx_data_xxh64(part.ptr, part.len, 77));
        }
    }
    // Continued across calls, as a streaming caller does.
    const whole = c.fx_data_crc32(&bytes, bytes.len);
    const first = c.fx_data_crc32(&bytes, 123);
    try testing.expectEqual(whole, c.fx_data_crc32_update(first, bytes[123..].ptr, bytes.len - 123));
    try testing.expectEqual(@as(u32, 0xCBF43926), c.fx_data_crc32("123456789", 9));
}

test "schemaOf and the core's header reader agree on every header" {
    var prng = std.Random.DefaultPrng.init(7);
    const r = prng.random();
    var bytes: [20]u8 = undefined;
    for (0..20000) |_| {
        r.bytes(&bytes);
        // Mostly near a real header, so every branch is reached.
        if (r.boolean()) @memcpy(bytes[0..4], "FXDT");
        if (r.boolean()) bytes[4] = 1;
        if (r.uintLessThan(u8, 8) == 0) bytes[r.uintLessThan(usize, 4)] ^= 1;
        const n = r.uintAtMost(usize, bytes.len);
        var held: u64 = undefined;
        const status = c.fx_data_header_read(&bytes, n, &held, null);
        if (data.schemaOf(bytes[0..n])) |fingerprint| {
            try testing.expectEqual(@as(c_int, c.FX_DATA_OK), status);
            try testing.expectEqual(held, fingerprint);
        } else |err| switch (err) {
            error.NotFluxionData => try testing.expectEqual(@as(c_int, c.FX_DATA_NOT_FLUXION_DATA), status),
            error.UnsupportedVersion => try testing.expectEqual(@as(c_int, c.FX_DATA_UNSUPPORTED_VERSION), status),
            else => return err,
        }
    }
}

// -------------------------------------------------------------------------
// Varints and integers
// -------------------------------------------------------------------------

test "varints at their edges" {
    var buffer: [c.FX_DATA_MAX_INT_SIZE]u8 = undefined;
    const cases = [_]struct { value: u64, wire: []const u8 }{
        .{ .value = 0, .wire = &.{0x00} },
        .{ .value = 127, .wire = &.{0x7F} },
        .{ .value = 128, .wire = &.{ 0x80, 0x01 } },
        .{ .value = 300, .wire = &.{ 0xAC, 0x02 } },
        .{ .value = 16384, .wire = &.{ 0x80, 0x80, 0x01 } },
        .{ .value = std.math.maxInt(u32), .wire = &.{ 0xFF, 0xFF, 0xFF, 0xFF, 0x0F } },
        .{ .value = std.math.maxInt(u64), .wire = &.{ 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01 } },
    };
    for (cases) |case| {
        const n = c.fx_data_varint_put(&buffer, case.value);
        try testing.expectEqualSlices(u8, case.wire, buffer[0..n]);
        try testing.expectEqual(case.wire.len, c.fx_data_varint_size(case.value));
        var back: u64 = undefined;
        var used: usize = undefined;
        try testing.expectEqual(@as(c_int, c.FX_DATA_OK), c.fx_data_varint_get(case.wire.ptr, case.wire.len, 64, &back, &used));
        try testing.expectEqual(case.value, back);
        try testing.expectEqual(case.wire.len, used);
    }

    var v: u64 = undefined;
    var used: usize = undefined;
    // Padding that adds nothing is read; a bit past the type is not.
    try testing.expectEqual(@as(c_int, c.FX_DATA_OK), c.fx_data_varint_get(&[_]u8{ 0x81, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x00 }, 12, 16, &v, &used));
    try testing.expectEqual(@as(u64, 1), v);
    try testing.expectEqual(@as(c_int, c.FX_DATA_OVERFLOW), c.fx_data_varint_get(&[_]u8{ 0xFF, 0xFF, 0x04 }, 3, 16, &v, &used));
    try testing.expectEqual(@as(c_int, c.FX_DATA_OVERFLOW), c.fx_data_varint_get(&[_]u8{ 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x02 }, 10, 64, &v, &used));
    try testing.expectEqual(@as(c_int, c.FX_DATA_TRUNCATED), c.fx_data_varint_get(&[_]u8{ 0x80, 0x80 }, 2, 64, &v, &used));
    try testing.expectEqual(@as(c_int, c.FX_DATA_TRUNCATED), c.fx_data_varint_get(&[_]u8{}, 0, 64, &v, &used));
    try testing.expectEqual(@as(c_int, c.FX_DATA_OVERFLOW), c.fx_data_varint_get(&[_]u8{0x08}, 1, 3, &v, &used));

    // A width out of range, or a value wider than its width, is the caller's.
    try testing.expectEqual(@as(usize, 0), c.fx_data_encode_uint(&buffer, 256, 8));
    try testing.expectEqual(@as(usize, 0), c.fx_data_encode_int(&buffer, 64, 7));
    try testing.expectEqual(@as(usize, 0), c.fx_data_encode_uint(&buffer, 1, 0));
    try testing.expectEqual(@as(usize, 0), c.fx_data_encode_int128(&buffer, 0, 1, 64, 0));
    try testing.expectEqual(@as(usize, 0), c.fx_data_encode_int128(&buffer, 0, 0, 129, 0));
}

/// The format's rule for an integer of `T`, written out the slow way: a
/// byte, or zigzag then seven bits at a time.
fn reference(comptime T: type, value: T, out: []u8) usize {
    const info = @typeInfo(T).int;
    if (info.bits <= 8) {
        out[0] = @bitCast(@as(@Int(info.signedness, 8), value));
        return 1;
    }
    const U = @Int(.unsigned, info.bits);
    var rest: U = switch (info.signedness) {
        .unsigned => value,
        .signed => blk: {
            const raw: U = @bitCast(value);
            break :blk (raw << 1) ^ @as(U, @bitCast(value >> (info.bits - 1)));
        },
    };
    var n: usize = 0;
    while (true) {
        const septet: u8 = @truncate(rest & 0x7F);
        rest >>= 7;
        if (rest == 0) {
            out[n] = septet;
            return n + 1;
        }
        out[n] = septet | 0x80;
        n += 1;
    }
}

fn randomInt(comptime T: type, random: std.Random) T {
    const info = @typeInfo(T).int;
    const U = @Int(.unsigned, info.bits);
    const keep = random.uintAtMost(u16, info.bits);
    const raw: U = @truncate(random.int(u128));
    const shift: std.math.Log2IntCeil(U) = @intCast(info.bits - keep);
    const narrowed: U = if (keep == 0) 0 else if (shift >= info.bits) 0 else raw >> @intCast(shift);
    const flip = random.boolean() and info.signedness == .signed;
    return if (flip) @bitCast(~narrowed) else @bitCast(narrowed);
}

test "every integer width, both ways, against the slow way" {
    var prng = std.Random.DefaultPrng.init(7);
    const random = prng.random();
    inline for (.{ u1, i1, u3, i3, u7, i7, u8, i8, u9, i9, u15, i16, u24, i31, u32, i32, u33, i48, u63, i63, u64, i64, u65, i65, u100, i127, u128, i128 }) |T| {
        const info = @typeInfo(T).int;
        for (0..3000) |k| {
            const value: T = switch (k) {
                0 => std.math.minInt(T),
                1 => std.math.maxInt(T),
                2 => 0,
                else => randomInt(T, random),
            };
            var want: [c.FX_DATA_MAX_INT_SIZE]u8 = undefined;
            const want_n = reference(T, value, &want);
            var got: [c.FX_DATA_MAX_INT_SIZE]u8 = undefined;
            const wide: u128 = @bitCast(@as(@Int(info.signedness, 128), value));
            const got_n = c.fx_data_encode_int128(&got, @truncate(wide), @truncate(wide >> 64), info.bits, @intFromBool(info.signedness == .signed));
            try testing.expectEqualSlices(u8, want[0..want_n], got[0..got_n]);
            try testing.expectEqual(want_n, c.fx_data_int_size(@truncate(wide), @truncate(wide >> 64), info.bits, @intFromBool(info.signedness == .signed)));
            if (info.bits <= 64) {
                const n64 = switch (info.signedness) {
                    .unsigned => c.fx_data_encode_uint(&got, value, info.bits),
                    .signed => c.fx_data_encode_int(&got, value, info.bits),
                };
                try testing.expectEqualSlices(u8, want[0..want_n], got[0..n64]);
            }

            var lo: u64 = undefined;
            var hi: u64 = undefined;
            var used: usize = undefined;
            try testing.expectEqual(@as(c_int, c.FX_DATA_OK), c.fx_data_decode_int128(&want, want_n, info.bits, @intFromBool(info.signedness == .signed), &lo, &hi, &used));
            try testing.expectEqual(want_n, used);
            try testing.expectEqual(wide, @as(u128, hi) << 64 | lo);

            // And through the Zig walk, which is what a file does.
            var cursor: data.read.Cursor = .{ .bytes = want[0..want_n] };
            try testing.expectEqual(value, try data.read.value(T, &cursor, testing.allocator));
        }
    }
}

test "a run of integers is the same bytes as one at a time, whatever room there is" {
    var prng = std.Random.DefaultPrng.init(99);
    const random = prng.random();
    inline for (.{ u3, i5, u9, i12, u16, i16, u24, u32, i32, u33, i40, u64, i64 }) |T| {
        const info = @typeInfo(T).int;
        var values: [200]T = undefined;
        for (&values) |*v| v.* = randomInt(T, random);
        var want: [200 * 10]u8 = undefined;
        var want_n: usize = 0;
        for (values) |v| want_n += reference(T, v, want[want_n..]);

        // In pieces, the way a writer with little room does it.
        for ([_]usize{ 1, 3, 10, 17, 4096 }) |room| {
            var got: [200 * 10]u8 = undefined;
            var got_n: usize = 0;
            var rest: []const T = &values;
            while (rest.len > 0) {
                var done: usize = undefined;
                var written: usize = undefined;
                const cap = @min(room, got.len - got_n);
                const status = c.fx_data_encode_ints(got[got_n..].ptr, cap, rest.ptr, rest.len, @sizeOf(T), info.bits, @intFromBool(info.signedness == .signed), &done, &written);
                try testing.expect(status == c.FX_DATA_OK or status == c.FX_DATA_NO_SPACE);
                got_n += written;
                rest = rest[done..];
                if (done == 0) try testing.expect(room < 10);
                if (done == 0) break;
            }
            if (rest.len == 0) try testing.expectEqualSlices(u8, want[0..want_n], got[0..got_n]);
        }

        var back: [200]T = undefined;
        var done: usize = undefined;
        var used: usize = undefined;
        try testing.expectEqual(@as(c_int, c.FX_DATA_OK), c.fx_data_decode_ints(&want, want_n, &back, back.len, @sizeOf(T), info.bits, @intFromBool(info.signedness == .signed), &done, &used));
        try testing.expectEqual(want_n, used);
        try testing.expectEqualSlices(T, &values, &back);

        // Cut short, it says so.
        try testing.expectEqual(@as(c_int, c.FX_DATA_TRUNCATED), c.fx_data_decode_ints(&want, want_n - 1, &back, back.len, @sizeOf(T), info.bits, @intFromBool(info.signedness == .signed), &done, &used));
    }
}

// -------------------------------------------------------------------------
// The writer and the reader a C, C# or C3 program uses
// -------------------------------------------------------------------------

fn reallocZig(context: ?*anyopaque, ptr: ?*anyopaque, old: usize, new: usize) callconv(.c) ?*anyopaque {
    const gpa: *const std.mem.Allocator = @ptrCast(@alignCast(context.?));
    const old_slice: []u8 = if (ptr) |p| @as([*]u8, @ptrCast(p))[0..old] else &.{};
    if (new == 0) {
        if (ptr != null) gpa.free(old_slice);
        return null;
    }
    const fresh = gpa.alloc(u8, new) catch return null;
    @memcpy(fresh[0..@min(old, new)], old_slice[0..@min(old, new)]);
    if (ptr != null) gpa.free(old_slice);
    return fresh.ptr;
}

test "a C writer and reader make and read the same file as the Zig walk" {
    const gpa = testing.allocator;
    var w: c.fx_data_writer = undefined;
    c.fx_data_writer_init_alloc(&w, reallocZig, @ptrCast(@constCast(&gpa)));
    defer c.fx_data_writer_release(&w);

    // Player, field by field, in the order the schema gives.
    var start: usize = undefined;
    try testing.expectEqual(@as(c_int, 0), c.fx_data_write_frame_begin(&w, &start));
    _ = c.fx_data_write_bytes(&w, "Ada", 3);
    _ = c.fx_data_write_uint(&w, 4096, 16);
    _ = c.fx_data_write_f32(&w, 1.5);
    _ = c.fx_data_write_f32(&w, -2.25);
    _ = c.fx_data_write_uint(&w, 1, 8);
    _ = c.fx_data_write_optional(&w, 1);
    _ = c.fx_data_write_uint(&w, 7, 32);
    const scores = [_]i16{ -1, 0, 32000 };
    _ = c.fx_data_write_ints(&w, &scores, 3, 2, 16, 1);
    _ = c.fx_data_write_length(&w, 3);
    _ = c.fx_data_write_length(&w, 0);
    _ = c.fx_data_write_f32(&w, 2.5);
    _ = c.fx_data_write_length(&w, 1);
    const box = [_]f32{ 3, 4 };
    _ = c.fx_data_write_f32s(&w, &box, 2);
    _ = c.fx_data_write_length(&w, 2);
    _ = c.fx_data_write_bool(&w, 1);
    try testing.expectEqual(@as(c_int, 0), c.fx_data_write_frame_end(&w, start, data.fingerprintOf(Player), 1));
    try testing.expectEqualSlices(u8, &player_file, w.bytes[0..w.length]);

    // And read back the same way.
    var r: c.fx_data_reader = undefined;
    try testing.expectEqual(@as(c_int, 0), c.fx_data_reader_open(&r, &player_file, player_file.len, data.fingerprintOf(Player), 1));
    var name: [*c]const u8 = undefined;
    var name_len: usize = undefined;
    try testing.expectEqual(@as(c_int, 0), c.fx_data_read_bytes(&r, &name, &name_len));
    try testing.expectEqualStrings("Ada", name[0..name_len]);
    var level: u64 = undefined;
    _ = c.fx_data_read_uint(&r, 16, &level);
    try testing.expectEqual(@as(u64, 4096), level);
    var x: f32 = undefined;
    var y: f32 = undefined;
    _ = c.fx_data_read_f32(&r, &x);
    _ = c.fx_data_read_f32(&r, &y);
    try testing.expectEqual(@as(f32, -2.25), y);
    const members = [_]i64{ 0, 1, 2 };
    var tint: usize = undefined;
    try testing.expectEqual(@as(c_int, 0), c.fx_data_read_enum(&r, 8, 0, &members, 3, &tint));
    try testing.expectEqual(@as(usize, 1), tint);
    var present: u8 = undefined;
    _ = c.fx_data_read_optional(&r, &present);
    var carrying: u64 = undefined;
    _ = c.fx_data_read_uint(&r, 32, &carrying);
    try testing.expectEqual(@as(u64, 7), carrying);
    var back: [3]i16 = undefined;
    try testing.expectEqual(@as(c_int, 0), c.fx_data_read_ints(&r, &back, 3, 2, 16, 1));
    try testing.expectEqualSlices(i16, &scores, &back);
    var count: usize = undefined;
    try testing.expectEqual(@as(c_int, 0), c.fx_data_read_count(&r, 2, &count));
    try testing.expectEqual(@as(usize, 3), count);
    var arm: u64 = undefined;
    _ = c.fx_data_read_arm(&r, 3, &arm);
    try testing.expectEqual(@as(u64, 0), arm);
    // A failed read leaves the reader where it was.
    const at = r.at;
    try testing.expectEqual(@as(c_int, c.FX_DATA_BAD_ENUM), c.fx_data_read_enum(&r, 8, 0, &members, 0, &tint));
    try testing.expectEqual(at, r.at);
}

test "a fixed C writer stops at its end, and says so until it is reset" {
    var buffer: [6]u8 = undefined;
    var w: c.fx_data_writer = undefined;
    c.fx_data_writer_init_fixed(&w, &buffer, buffer.len);
    try testing.expectEqual(@as(c_int, 0), c.fx_data_write_uint(&w, 300, 32));
    try testing.expectEqual(@as(c_int, 0), c.fx_data_write_length(&w, 3));
    try testing.expectEqual(@as(c_int, 0), c.fx_data_write_raw(&w, "abc", 3));
    try testing.expectEqual(@as(usize, 6), w.length);
    try testing.expectEqual(@as(c_int, c.FX_DATA_NO_SPACE), c.fx_data_write_bool(&w, 1));
    try testing.expectEqual(@as(c_int, c.FX_DATA_NO_SPACE), c.fx_data_write_raw(&w, "", 0));
    try testing.expectEqual(@as(usize, 6), w.length);
}
