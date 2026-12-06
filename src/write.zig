// SPDX-License-Identifier: BSL-1.0

//! A value, written down.
//!
//! One walk over the type at compile time, one pass over the value at run
//! time, and nothing between them: there is no intermediate tree, no map of
//! field names, and no allocation. What comes out is the shortest thing that
//! can be read back.
//!
//! The rules are in the README. The walk is here; the bytes are the C
//! core's (`fluxion_data.h`): every integer, length and union arm is
//! put down by it, straight into the writer's buffer when there is room, and
//! a run of integers - a tile map's, a mesh's indices - in one call.

const std = @import("std");
const builtin = @import("builtin");
const fx_meta = @import("fx_meta.zig");
const Io = std.Io;

const c = @import("c.zig").api;
const schema = @import("schema.zig");

/// The most bytes one integer can take: a 128-bit varint.
const max_int_size = c.FX_DATA_MAX_INT_SIZE;
const little = builtin.cpu.arch.endian() == .little;

/// Write the value of a `T`, with no header. `root.encode` puts one in front.
pub fn value(w: *Io.Writer, comptime T: type, from: T) Io.Writer.Error!void {
    comptime schema.check(T);

    switch (@typeInfo(T)) {
        .bool => try w.writeByte(@intFromBool(from)),

        // A byte is a byte. Anything wider is a varint, because the
        // numbers a program actually stores are small far more often
        // than they are not.
        .int => try int(w, T, from),

        .float => |info| {
            const Bits = @Int(.unsigned, info.bits);
            try w.writeInt(Bits, @bitCast(from), .little);
        },

        .@"enum" => |info| try value(w, info.tag_type, @backingInt(from)),

        .optional => |info| {
            if (from) |present| {
                try w.writeByte(1);
                try value(w, info.child, present);
            } else {
                try w.writeByte(0);
            }
        },

        // No length: the schema already said how many.
        .array => |info| try items(w, info.child, &from),

        .pointer => |info| {
            try length(w, from.len);
            try items(w, info.child, from);
        },

        .@"struct" => |info| {
            // A packed struct is a number wearing a hat, and the number is
            // what gets written: Zig fixes the bit layout, so it is the same
            // number on every machine.
            if (info.layout == .@"packed") {
                return value(w, info.backing_integer.?, @bitCast(from));
            }
            inline for (fx_meta.structFields(info)) |field| {
                try value(w, field.type, @field(from, field.name));
            }
        },

        // The arm's position, not its tag value: what the file says is
        // "the third one", and the schema says which that is.
        .@"union" => |info| switch (from) {
            inline else => |payload, tag| {
                const index = comptime indexOf(info, @tagName(tag));
                try length(w, index);
                try value(w, @TypeOf(payload), payload);
            },
        },

        else => unreachable,
    }
}

/// A count: how long a slice is, or which arm a union is holding. Always a
/// varint, so a short string costs one byte to say so.
pub fn length(w: *Io.Writer, n: usize) Io.Writer.Error!void {
    if (w.buffer.len - w.end >= c.FX_DATA_MAX_VARINT64_SIZE) {
        w.end += c.fx_data_varint_put(w.buffer.ptr + w.end, @intCast(n));
        return;
    }
    var buffer: [c.FX_DATA_MAX_VARINT64_SIZE]u8 = undefined;
    const written = c.fx_data_varint_put(&buffer, @intCast(n));
    try w.writeAll(buffer[0..written]);
}

/// One integer, by the format's rule for its width.
fn int(w: *Io.Writer, comptime T: type, from: T) Io.Writer.Error!void {
    const info = @typeInfo(T).int;
    if (info.bits <= 8) {
        return w.writeByte(@bitCast(@as(@Int(info.signedness, 8), from)));
    }
    // Straight into the writer's buffer when the widest this could be fits;
    // through a scratch buffer and `writeAll` when it does not, so a fixed
    // writer with exactly enough room left still takes it.
    var scratch: [max_int_size]u8 = undefined;
    const room = w.buffer.len - w.end >= max_int_size;
    const out: [*]u8 = if (room) w.buffer.ptr + w.end else &scratch;
    const n = encodeInt(out, T, from);
    if (room) {
        w.end += n;
    } else {
        try w.writeAll(scratch[0..n]);
    }
}

fn encodeInt(out: [*]u8, comptime T: type, from: T) usize {
    const info = @typeInfo(T).int;
    const n = if (info.bits <= 64) switch (info.signedness) {
        .unsigned => c.fx_data_encode_uint(out, from, info.bits),
        .signed => c.fx_data_encode_int(out, from, info.bits),
    } else blk: {
        const Wide = @Int(info.signedness, 128);
        const raw: u128 = @bitCast(@as(Wide, from));
        break :blk c.fx_data_encode_int128(out, @truncate(raw), @truncate(raw >> 64), info.bits, @intFromBool(info.signedness == .signed));
    };
    // Every value of a `T` fits in a `T`: zero would be a width this
    // module asked for wrongly.
    std.debug.assert(n != 0);
    return n;
}

/// The elements of an array or a slice, with no length.
fn items(w: *Io.Writer, comptime Child: type, from: []const Child) Io.Writer.Error!void {
    switch (@typeInfo(Child)) {
        .int => |info| {
            // A byte is a byte, so a run of them is the run.
            if (info.bits == 8) return w.writeAll(@ptrCast(from));
            if (info.bits <= 64) return ints(w, Child, from);
        },
        .float => if (little) return w.writeAll(std.mem.sliceAsBytes(from)),
        else => {},
    }
    for (from) |item| try value(w, Child, item);
}

/// A run of integers in as few C calls as the buffer allows: each one fills
/// what room the writer has, and the writer makes more.
fn ints(w: *Io.Writer, comptime Child: type, from: []const Child) Io.Writer.Error!void {
    const info = @typeInfo(Child).int;
    // A writer too small to hold the widest element cannot be asked for
    // room for it; one at a time through `writeAll` is what it takes.
    if (w.buffer.len < c.FX_DATA_MAX_VARINT64_SIZE) {
        for (from) |item| try int(w, Child, item);
        return;
    }
    var rest = from;
    while (rest.len > 0) {
        var done: usize = 0;
        var written: usize = 0;
        const room = w.buffer[w.end..];
        _ = c.fx_data_encode_ints(room.ptr, room.len, rest.ptr, rest.len, @sizeOf(Child), info.bits, @intFromBool(info.signedness == .signed), &done, &written);
        w.end += written;
        rest = rest[done..];
        // Not one more fitted: the next needs more room than is left.
        if (done == 0 and rest.len > 0) _ = try w.writableSliceGreedy(c.FX_DATA_MAX_VARINT64_SIZE);
    }
}

fn indexOf(comptime info: std.lang.Type.Union, comptime name: []const u8) usize {
    comptime {
        for (fx_meta.unionFields(info), 0..) |field, i| {
            if (std.mem.eql(u8, field.name, name)) return i;
        }
        unreachable;
    }
}
