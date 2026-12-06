// SPDX-License-Identifier: BSL-1.0

//! A value, read back.
//!
//! The mirror of `write`, with one thing the writer does not have to do:
//! decide what to believe. Every length is checked against the bytes that are
//! left before a single one is allocated, every enum value against the members
//! the enum has, and every union tag against the arms it has. A file this
//! program did not write is a file that may say anything.
//!
//! The bytes are picked up by the C core (`fluxion_data.h`): every
//! integer and its width check, every length and its plausibility check,
//! every union arm, and a run of integers in one call.

const std = @import("std");
const builtin = @import("builtin");
const fx_meta = @import("fx_meta.zig");
const Allocator = std.mem.Allocator;

const native = @import("c.zig");
const c = native.api;
const schema = @import("schema.zig");

const little = builtin.cpu.arch.endian() == .little;

pub const Error = error{
    /// The bytes ran out in the middle of a value.
    Truncated,
    /// A varint carrying more bits than its type holds.
    Overflow,
    /// A byte that is neither zero nor one where a `bool` was written.
    BadBool,
    /// A number no member of that enum has.
    BadEnum,
    /// An arm number the union has not got.
    BadUnion,
    /// A slice claiming more elements than the rest of the file could hold.
    TooManyElements,
} || Allocator.Error;

/// Where the reading has got to.
pub const Cursor = struct {
    bytes: []const u8,
    at: usize = 0,

    pub fn remaining(self: Cursor) usize {
        return self.bytes.len - self.at;
    }

    pub fn take(self: *Cursor, n: usize) Error![]const u8 {
        if (self.remaining() < n) return error.Truncated;
        defer self.at += n;
        return self.bytes[self.at..][0..n];
    }

    pub fn byte(self: *Cursor) Error!u8 {
        return (try self.take(1))[0];
    }

    /// A varint of `T`, zigzagged if `T` is signed, whatever its width.
    pub fn number(self: *Cursor, comptime T: type) Error!T {
        const info = @typeInfo(T).int;
        // Wider than a byte, a field and a varint are the same thing.
        if (info.bits > 8) return self.field(T);
        var raw: u64 = undefined;
        var used: usize = undefined;
        try native.readStatus(c.fx_data_varint_get(self.rest(), self.remaining(), info.bits, &raw, &used));
        self.at += used;
        return switch (info.signedness) {
            .unsigned => @intCast(raw),
            .signed => @intCast(c.fx_data_unzigzag(raw, info.bits)),
        };
    }

    /// An integer field of `T`, by the format's rule for its width: one
    /// byte up to eight bits, a varint past that.
    fn field(self: *Cursor, comptime T: type) Error!T {
        const info = @typeInfo(T).int;
        var used: usize = undefined;
        if (info.bits <= 64) {
            switch (info.signedness) {
                .unsigned => {
                    var v: u64 = undefined;
                    try native.readStatus(c.fx_data_decode_uint(self.rest(), self.remaining(), info.bits, &v, &used));
                    self.at += used;
                    return @intCast(v);
                },
                .signed => {
                    var v: i64 = undefined;
                    try native.readStatus(c.fx_data_decode_int(self.rest(), self.remaining(), info.bits, &v, &used));
                    self.at += used;
                    return @intCast(v);
                },
            }
        }
        var lo: u64 = undefined;
        var hi: u64 = undefined;
        try native.readStatus(c.fx_data_decode_int128(self.rest(), self.remaining(), info.bits, @intFromBool(info.signedness == .signed), &lo, &hi, &used));
        self.at += used;
        const wide: u128 = @as(u128, hi) << 64 | lo;
        return @intCast(@as(@Int(info.signedness, 128), @bitCast(wide)));
    }

    fn rest(self: Cursor) [*c]const u8 {
        return self.bytes.ptr + self.at;
    }
};

/// Read one value. `gpa` is only ever asked for memory when the type has a
/// slice in it somewhere - see `schema.allocates`.
pub fn value(comptime T: type, cursor: *Cursor, gpa: Allocator) Error!T {
    comptime schema.check(T);

    switch (@typeInfo(T)) {
        .bool => return switch (try cursor.byte()) {
            0 => false,
            1 => true,
            // Anything else is a file that was not written by this, and
            // guessing which way it meant would be worse than saying so.
            else => error.BadBool,
        },

        .int => |info| {
            if (info.bits == 8) return @bitCast(try cursor.byte());
            return cursor.field(T);
        },

        .float => |info| {
            const Bits = @Int(.unsigned, info.bits);
            const bytes = try cursor.take(@sizeOf(Bits));
            return @bitCast(std.mem.readInt(Bits, bytes[0..@sizeOf(Bits)], .little));
        },

        .@"enum" => |info| {
            const tag = try value(info.tag_type, cursor, gpa);
            return std.enums.fromInt(T, tag) orelse error.BadEnum;
        },

        .optional => |info| return switch (try cursor.byte()) {
            0 => null,
            1 => try value(info.child, cursor, gpa),
            else => error.BadBool,
        },

        .array => |info| {
            var out: T = undefined;
            if (comptime bulk(info.child)) {
                try ints(info.child, cursor, &out);
                return out;
            }
            var built: usize = 0;
            errdefer for (out[0..built]) |item| free(gpa, info.child, item);
            while (built < info.len) : (built += 1) {
                out[built] = try value(info.child, cursor, gpa);
            }
            return out;
        },

        .pointer => |info| return slice(info.child, cursor, gpa),

        .@"struct" => |info| {
            if (info.layout == .@"packed") {
                return @bitCast(try value(info.backing_integer.?, cursor, gpa));
            }
            var out: T = undefined;
            // How many fields have been filled, so that failing part of the
            // way through frees what was allocated and no more. Counted as it
            // runs, not unrolled at each field: a struct of many fields would
            // be as many squared.
            var built: usize = 0;
            errdefer freeFirst(gpa, T, &out, built);
            inline for (fx_meta.structFields(info)) |field| {
                @field(out, field.name) = try value(field.type, cursor, gpa);
                built += 1;
            }
            return out;
        },

        .@"union" => |info| {
            const arms = fx_meta.unionFields(info);
            var index: u64 = undefined;
            var used: usize = undefined;
            try native.readStatus(c.fx_data_decode_arm(cursor.rest(), cursor.remaining(), arms.len, &index, &used));
            cursor.at += used;
            inline for (arms, 0..) |field, i| {
                if (index == i) {
                    return @unionInit(T, field.name, try value(field.type, cursor, gpa));
                }
            }
            unreachable;
        },

        else => unreachable,
    }
}

/// Integers the C core reads as a run: any width up to 64 bits but eight,
/// which is a byte and is copied.
fn bulk(comptime Child: type) bool {
    return switch (@typeInfo(Child)) {
        .int => |info| info.bits != 8 and info.bits <= 64,
        else => false,
    };
}

fn ints(comptime Child: type, cursor: *Cursor, out: []Child) Error!void {
    const info = @typeInfo(Child).int;
    var done: usize = undefined;
    var used: usize = undefined;
    try native.readStatus(c.fx_data_decode_ints(cursor.rest(), cursor.remaining(), out.ptr, out.len, @sizeOf(Child), info.bits, @intFromBool(info.signedness == .signed), &done, &used));
    cursor.at += used;
}

fn slice(comptime Child: type, cursor: *Cursor, gpa: Allocator) Error![]Child {
    // A length is only believable if the bytes to fill it are still there.
    // Every element costs at least one byte except for a type with nothing
    // in it at all, and there is no such type here.
    const smallest = comptime @max(1, schema.minimumSize(Child));
    var claimed: u64 = undefined;
    var used: usize = undefined;
    try native.readStatus(c.fx_data_decode_count(cursor.rest(), cursor.remaining(), smallest, &claimed, &used));
    cursor.at += used;
    const length: usize = @intCast(claimed);

    switch (@typeInfo(Child)) {
        .int => |info| if (info.bits == 8) {
            const bytes = try cursor.take(length);
            return @ptrCast(try gpa.dupe(u8, bytes));
        },
        .float => if (little) {
            // The count was checked against whole floats, so they are there.
            const bytes = try cursor.take(length * @sizeOf(Child));
            const out = try gpa.alloc(Child, length);
            @memcpy(std.mem.sliceAsBytes(out), bytes);
            return out;
        },
        else => {},
    }

    const out = try gpa.alloc(Child, length);
    errdefer gpa.free(out);

    if (comptime bulk(Child)) {
        try ints(Child, cursor, out);
        return out;
    }

    var built: usize = 0;
    errdefer for (out[0..built]) |item| free(gpa, Child, item);
    while (built < length) : (built += 1) {
        out[built] = try value(Child, cursor, gpa);
    }
    return out;
}

/// The first `count` fields of a struct, freed: what a read that failed
/// part of the way through it had filled.
fn freeFirst(gpa: Allocator, comptime T: type, from: *const T, count: usize) void {
    if (comptime !schema.allocates(T)) return;
    inline for (fx_meta.structFields(@typeInfo(T).@"struct"), 0..) |field, i| {
        if (i < count) free(gpa, field.type, @field(from, field.name));
    }
}

/// Give back everything reading a `T` allocated.
///
/// A no-op for a type with no slice in it, which the compiler removes
/// entirely. A caller who decoded into an arena has nothing to call.
pub fn free(gpa: Allocator, comptime T: type, from: T) void {
    if (comptime !schema.allocates(T)) return;

    switch (@typeInfo(T)) {
        .pointer => |info| {
            for (from) |item| free(gpa, info.child, item);
            gpa.free(from);
        },
        .optional => |info| if (from) |present| free(gpa, info.child, present),
        .array => |info| for (from) |item| free(gpa, info.child, item),
        // A packed struct owns nothing: it is a number.
        .@"struct" => |info| if (info.layout != .@"packed") inline for (fx_meta.structFields(info)) |field| {
            free(gpa, field.type, @field(from, field.name));
        },
        .@"union" => switch (from) {
            inline else => |payload| free(gpa, @TypeOf(payload), payload),
        },
        else => {},
    }
}
