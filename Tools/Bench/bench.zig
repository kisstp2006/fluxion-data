// SPDX-License-Identifier: BSL-1.0

//! Writing values into bytes and reading them back, timed, on what a game
//! keeps in this format: a tile map (integers), a mesh (floats), a list of
//! records (strings, nested structs, unions), small saves read one after
//! another, a fixed-shape settings record, and saves as files on disk.
//!
//!   zig build bench                              timings, printed
//!   zig build bench -- --out data.json           and written as fluxion-bench-v1
//!   zig build bench -- --only decode             the cases whose name has this in it
//!   zig build bench -- --tmp DIR                 where the file cases write (default: TEMP)
//!   zig build bench -- --rounds 15               more rounds (9 by default)
//!
//! Every value is made by this program from a fixed seed, so every run reads
//! the same bytes. Each round repeats the operation until it has taken at
//! least 30 ms; the median and the 95th percentile of the rounds are kept,
//! per operation.

const std = @import("std");
const builtin = @import("builtin");
const data = @import("fluxion_data");

const Allocator = std.mem.Allocator;
const Io = std.Io;

const lib_name = "data";

const TileMap = struct {
    width: u32,
    height: u32,
    layers: []const Layer,

    const Layer = struct { name: []const u8, tiles: []const u32, opacity: f32, visible: bool };
};

const Vertex = struct { position: [3]f32, normal: [3]f32, uv: [2]f32 };

const Mesh = struct {
    name: []const u8,
    vertices: []const Vertex,
    indices: []const u32,
    bounds: struct { min: [3]f32, max: [3]f32 },
};

const Item = union(enum) {
    coin: u32,
    key: []const u8,
    potion: struct { kind: enum(u8) { health, mana, speed }, count: u8 },
    nothing: bool,
};

const Record = struct {
    id: u32,
    name: []const u8,
    email: []const u8,
    tags: []const []const u8,
    active: bool,
    score: f64,
    level: i32,
    address: struct { city: []const u8, zip: []const u8 },
    bag: []const Item,
};

/// What a save slot holds: small, and read one at a time.
const Save = struct {
    name: []const u8,
    level: u16,
    at: struct { x: f32, y: f32, z: f32 },
    health: i32,
    checkpoint: []const u8,
    flags: []const u64,
    bag: []const Item,
};

/// No slice in it, so it reads without an allocator.
const Settings = struct {
    volume: f32,
    music: f32,
    fullscreen: bool,
    width: u32,
    height: u32,
    vsync: bool,
    difficulty: enum(u8) { easy, normal, hard },
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var out_path: ?[]const u8 = null;
    var tmp_root: []const u8 = init.environ_map.get("TEMP") orelse init.environ_map.get("TMPDIR") orelse "/tmp";
    var rounds: usize = 9;
    var only: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        const value = if (i + 1 < args.len) args[i + 1] else "";
        if (std.mem.eql(u8, a, "--out")) {
            out_path = value;
            i += 1;
        } else if (std.mem.eql(u8, a, "--tmp")) {
            tmp_root = value;
            i += 1;
        } else if (std.mem.eql(u8, a, "--only")) {
            only = value;
            i += 1;
        } else if (std.mem.eql(u8, a, "--rounds")) {
            rounds = try std.fmt.parseInt(usize, value, 10);
            i += 1;
        } else if (std.mem.eql(u8, a, "--quick")) {
            rounds = 5;
        } else {
            std.debug.print("unknown argument: {s}\n", .{a});
            return error.BadArgument;
        }
    }

    var stdout_buffer: [4096]u8 = undefined;
    var stdout: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const out = &stdout.interface;
    defer out.flush() catch {};

    var prng = std.Random.DefaultPrng.init(0x5eed_da7a);
    const random = prng.random();

    const map = try makeTileMap(arena, random);
    const mesh = try makeMesh(arena, random);
    const records = try makeRecords(arena, random);
    const saves = try makeSaves(arena, random, 1000);
    const settings: Settings = .{ .volume = 0.8, .music = 0.5, .fullscreen = true, .width = 2560, .height = 1440, .vsync = true, .difficulty = .hard };

    const map_bytes = try data.encodeAlloc(arena, TileMap, map, .{});
    const mesh_bytes = try data.encodeAlloc(arena, Mesh, mesh, .{});
    const records_bytes = try data.encodeAlloc(arena, []const Record, records, .{});
    const records_bare = try data.encodeAlloc(arena, []const Record, records, .{ .checksum = false });
    const settings_bytes = try data.encodeAlloc(arena, Settings, settings, .{});
    const save_bytes = try arena.alloc([]const u8, saves.len);
    var saves_total: u64 = 0;
    for (saves, save_bytes) |s, *b| {
        b.* = try data.encodeAlloc(arena, Save, s, .{});
        saves_total += b.len;
    }

    var h: Harness = .{ .gpa = gpa, .io = io, .arena = arena, .out = out, .rounds = rounds, .only = only };
    try h.header();

    try h.run("tilemap-encode", map_bytes.len, 0, encode, .{ gpa, TileMap, map, data.Options{} });
    try h.run("tilemap-decode", map_bytes.len, 0, decode, .{ gpa, TileMap, map_bytes });
    try h.run("mesh-64k-encode", mesh_bytes.len, mesh.vertices.len, encode, .{ gpa, Mesh, mesh, data.Options{} });
    try h.run("mesh-64k-decode", mesh_bytes.len, mesh.vertices.len, decode, .{ gpa, Mesh, mesh_bytes });
    try h.run("records-encode", records_bytes.len, records.len, encode, .{ gpa, []const Record, records, data.Options{} });
    try h.run("records-decode", records_bytes.len, records.len, decode, .{ gpa, []const Record, records_bytes });
    try h.run("records-encode-no-checksum", records_bare.len, records.len, encode, .{ gpa, []const Record, records, data.Options{ .checksum = false } });
    try h.run("records-decode-no-checksum", records_bare.len, records.len, decode, .{ gpa, []const Record, records_bare });
    try h.run("saves-1000-encode", saves_total, saves.len, encodeEach, .{ gpa, Save, saves });
    try h.run("saves-1000-decode", saves_total, saves.len, decodeEach, .{ gpa, Save, save_bytes });
    try h.run("settings-decode-fixed", settings_bytes.len, 1, decodeFixed, .{ Settings, settings_bytes });
    try h.run("schema-of", data.header_size, 1, schemaOf, .{map_bytes});

    // The same saves as files: written, then read back, two hundred at a time.
    {
        const dir_path = try std.fmt.allocPrint(arena, "{s}/fluxion-data-bench", .{tmp_root});
        Io.Dir.cwd().deleteTree(io, dir_path) catch {};
        try Io.Dir.cwd().createDirPath(io, dir_path);
        defer Io.Dir.cwd().deleteTree(io, dir_path) catch {};
        const n = 200;
        const paths = try arena.alloc([]const u8, n);
        var bytes: u64 = 0;
        for (paths, 0..) |*p, k| {
            p.* = try std.fmt.allocPrint(arena, "{s}/slot{d}.fxdt", .{ dir_path, k });
            bytes += save_bytes[k].len;
        }
        try h.run("save-files-200-write", bytes, n, writeFiles, .{ gpa, io, paths, saves[0..n] });
        try h.run("save-files-200-read", bytes, n, readFiles, .{ gpa, io, paths });
    }

    try out.print("\nsizes: tile map {d} bytes, mesh {d}, records {d}, 1000 saves {d}, settings {d}\n", .{
        map_bytes.len, mesh_bytes.len, records_bytes.len, saves_total, settings_bytes.len,
    });

    if (out_path) |path| try h.writeJson(path);
}

// -------------------------------------------------------------------------
// The operations
// -------------------------------------------------------------------------

fn encode(gpa: Allocator, comptime T: type, value: T, options: data.Options) !void {
    const bytes = try data.encodeAlloc(gpa, T, value, options);
    std.mem.doNotOptimizeAway(bytes.ptr);
    gpa.free(bytes);
}

fn decode(gpa: Allocator, comptime T: type, bytes: []const u8) !void {
    var decoded = try data.decode(gpa, T, bytes);
    std.mem.doNotOptimizeAway(&decoded.value);
    decoded.deinit(gpa);
}

fn encodeEach(gpa: Allocator, comptime T: type, values: []const T) !void {
    for (values) |v| try encode(gpa, T, v, .{});
}

fn decodeEach(gpa: Allocator, comptime T: type, all: []const []const u8) !void {
    for (all) |bytes| try decode(gpa, T, bytes);
}

fn decodeFixed(comptime T: type, bytes: []const u8) !void {
    const value = try data.decodeFixed(T, bytes);
    std.mem.doNotOptimizeAway(&value);
}

fn schemaOf(bytes: []const u8) !void {
    std.mem.doNotOptimizeAway(try data.schemaOf(bytes));
}

fn writeFiles(gpa: Allocator, io: Io, paths: []const []const u8, saves: []const Save) !void {
    for (paths, saves) |p, s| try data.writeFile(gpa, io, p, Save, s, .{});
}

fn readFiles(gpa: Allocator, io: Io, paths: []const []const u8) !void {
    for (paths) |p| {
        var loaded = try data.readFile(gpa, io, p, Save, .limited64(1 << 20));
        std.mem.doNotOptimizeAway(&loaded.value);
        loaded.deinit(gpa);
    }
}

// -------------------------------------------------------------------------
// The values
// -------------------------------------------------------------------------

fn makeTileMap(arena: Allocator, random: std.Random) !TileMap {
    const size = 256;
    const layers = try arena.alloc(TileMap.Layer, 4);
    for (layers, 0..) |*layer, k| {
        const tiles = try arena.alloc(u32, size * size);
        for (tiles) |*t| t.* = if (random.uintLessThan(u8, 4) == 0) random.uintLessThan(u32, 400) else 0;
        layer.* = .{ .name = try arena.print("layer {d}", .{k}), .tiles = tiles, .opacity = 1, .visible = k != 3 };
    }
    return .{ .width = size, .height = size, .layers = layers };
}

fn makeMesh(arena: Allocator, random: std.Random) !Mesh {
    const side = 256; // a 256 by 256 grid of vertices: 65536
    const vertices = try arena.alloc(Vertex, side * side);
    for (vertices, 0..) |*v, k| {
        const x: f32 = @floatFromInt(k % side);
        const z: f32 = @floatFromInt(k / side);
        const y = @sin(x * 0.1) * @cos(z * 0.13) * 4 + random.float(f32) * 0.05;
        v.* = .{ .position = .{ x, y, z }, .normal = .{ 0, 1, 0 }, .uv = .{ x / side, z / side } };
    }
    const quads = (side - 1) * (side - 1);
    const indices = try arena.alloc(u32, quads * 6);
    var at: usize = 0;
    for (0..side - 1) |zz| for (0..side - 1) |xx| {
        const a: u32 = @intCast(zz * side + xx);
        const b = a + 1;
        const c = a + side;
        const d = c + 1;
        indices[at..][0..6].* = .{ a, c, b, b, c, d };
        at += 6;
    };
    return .{ .name = "terrain_chunk_0_0", .vertices = vertices, .indices = indices, .bounds = .{ .min = .{ 0, -4, 0 }, .max = .{ side, 4, side } } };
}

fn makeItem(arena: Allocator, random: std.Random) !Item {
    return switch (random.uintLessThan(u8, 4)) {
        0 => .{ .coin = random.uintLessThan(u32, 1000) },
        1 => .{ .key = try arena.print("key_{d}", .{random.uintLessThan(u32, 100)}) },
        2 => .{ .potion = .{ .kind = random.enumValue(@FieldType(@FieldType(Item, "potion"), "kind")), .count = random.uintLessThan(u8, 9) } },
        else => .{ .nothing = true },
    };
}

fn makeRecords(arena: Allocator, random: std.Random) ![]const Record {
    const cities = [_][]const u8{ "Budapest", "Szeged", "Debrecen", "Zürich", "東京", "São Paulo" };
    const records = try arena.alloc(Record, 20_000);
    for (records, 0..) |*record, k| {
        const bag = try arena.alloc(Item, random.uintLessThan(usize, 6));
        for (bag) |*item| item.* = try makeItem(arena, random);
        record.* = .{
            .id = @intCast(k),
            .name = try arena.print("Player {d}", .{k}),
            .email = try arena.print("player{d}@example.com", .{k}),
            .tags = if (random.boolean()) &.{ "mage", "healer" } else &.{"rogue"},
            .active = random.boolean(),
            .score = @round(random.float(f64) * 100_000) / 100,
            .level = random.intRangeAtMost(i32, -5, 80),
            .address = .{ .city = cities[random.uintLessThan(usize, cities.len)], .zip = try arena.print("{d:0>5}", .{random.uintLessThan(u32, 99999)}) },
            .bag = bag,
        };
    }
    return records;
}

fn makeSaves(arena: Allocator, random: std.Random, n: usize) ![]const Save {
    const saves = try arena.alloc(Save, n);
    for (saves, 0..) |*s, k| {
        const bag = try arena.alloc(Item, 4 + random.uintLessThan(usize, 12));
        for (bag) |*item| item.* = try makeItem(arena, random);
        const flags = try arena.alloc(u64, 8);
        for (flags) |*f| f.* = random.int(u64);
        s.* = .{
            .name = try arena.print("Slot {d}", .{k}),
            .level = random.uintLessThan(u16, 60),
            .at = .{ .x = random.float(f32) * 1000, .y = random.float(f32) * 50, .z = random.float(f32) * 1000 },
            .health = random.intRangeAtMost(i32, 1, 100),
            .checkpoint = "the long bridge",
            .flags = flags,
            .bag = bag,
        };
    }
    return saves;
}

// -------------------------------------------------------------------------
// Timing, and fluxion-bench-v1
// -------------------------------------------------------------------------

fn millis(ns: u64) f64 {
    return @as(f64, @floatFromInt(ns)) / std.time.ns_per_ms;
}

/// A duration in the unit that suits it, twelve columns wide.
const Duration = struct {
    ns: u64,

    pub fn format(d: Duration, w: *Io.Writer) Io.Writer.Error!void {
        const ns: f64 = @floatFromInt(d.ns);
        if (d.ns < 10_000) {
            try w.print("{d:>9} ns", .{d.ns});
        } else if (d.ns < 10 * std.time.ns_per_ms) {
            try w.print("{d:>9.2} us", .{ns / std.time.ns_per_us});
        } else {
            try w.print("{d:>9.2} ms", .{ns / std.time.ns_per_ms});
        }
    }
};

fn ratio(a: u64, b: u64) f64 {
    return @as(f64, @floatFromInt(a)) / @as(f64, @floatFromInt(@max(b, 1)));
}

const Extra = struct { key: []const u8, value: f64 };

const Result = struct {
    name: []const u8,
    ns_median: u64,
    ns_p95: u64,
    iters: u64,
    /// Bytes read or written per operation, for MB/s; 0 where that means nothing.
    bytes: u64,
    /// Things handled per operation (records, keys, files), for a rate of those.
    items: u64,
    extras: [4]Extra = undefined,
    extra_count: usize = 0,

    fn addExtra(r: *Result, key: []const u8, value: f64) void {
        r.extras[r.extra_count] = .{ .key = key, .value = value };
        r.extra_count += 1;
    }

    fn spreadPercent(r: Result) f64 {
        return 100 * @as(f64, @floatFromInt(r.ns_p95 - r.ns_median)) / @as(f64, @floatFromInt(@max(r.ns_median, 1)));
    }

    fn mbPerSecond(r: Result) f64 {
        return @as(f64, @floatFromInt(r.bytes)) / (1024 * 1024) / (@as(f64, @floatFromInt(@max(r.ns_median, 1))) / std.time.ns_per_s);
    }

    fn perSecond(r: Result, count: u64) f64 {
        return @as(f64, @floatFromInt(count)) / (@as(f64, @floatFromInt(@max(r.ns_median, 1))) / std.time.ns_per_s);
    }
};

const Harness = struct {
    gpa: Allocator,
    io: Io,
    arena: Allocator,
    out: *Io.Writer,
    rounds: usize,
    only: ?[]const u8,
    results: std.ArrayList(Result) = .empty,

    const min_round_ns = 30 * std.time.ns_per_ms;
    const max_rounds = 64;

    fn header(h: *Harness) !void {
        try h.out.print("{s:<40}{s:>12}{s:>12}{s:>10}{s:>8}\n", .{ "case", "median", "p95", "MB/s", "spread" });
        try h.out.flush();
    }

    fn find(h: *Harness, name: []const u8) ?Result {
        for (h.results.items) |r| if (std.mem.eql(u8, r.name, name)) return r;
        return null;
    }

    /// Times `f(args...)`, which is one operation. Each round repeats it
    /// until the round has taken at least 30 ms.
    fn run(h: *Harness, name: []const u8, bytes: u64, items: u64, comptime f: anytype, args: anytype) !void {
        if (h.only) |o| if (std.mem.indexOf(u8, name, o) == null) return;
        const rounds = @min(h.rounds, max_rounds);

        // Warm up, then find how many operations fill a round.
        try @call(.auto, f, args);
        var reps: u64 = 1;
        while (true) {
            const t = Io.Timestamp.now(h.io, .awake);
            for (0..reps) |_| try @call(.auto, f, args);
            const took = nanosSince(h.io, t);
            if (took >= min_round_ns) break;
            reps = if (took == 0) reps * 16 else @max(reps + 1, reps * min_round_ns / took + reps / 8);
        }

        var samples: [max_rounds]u64 = undefined;
        for (samples[0..rounds]) |*s| {
            const t = Io.Timestamp.now(h.io, .awake);
            for (0..reps) |_| try @call(.auto, f, args);
            s.* = nanosSince(h.io, t) / reps;
        }
        const sorted = samples[0..rounds];
        std.mem.sort(u64, sorted, {}, std.sort.asc(u64));
        const p95_index = @min(sorted.len - 1, (sorted.len * 95 + 99) / 100 - 1);
        const r: Result = .{
            .name = name,
            .ns_median = sorted[sorted.len / 2],
            .ns_p95 = sorted[p95_index],
            .iters = reps * rounds,
            .bytes = bytes,
            .items = items,
        };
        try h.results.append(h.arena, r);
        try h.out.print("{s:<40}{f}{f}{d:>10.1}{d:>7.1}%\n", .{ name, Duration{ .ns = r.ns_median }, Duration{ .ns = r.ns_p95 }, r.mbPerSecond(), r.spreadPercent() });
        try h.out.flush();
    }

    fn writeJson(h: *Harness, path: []const u8) !void {
        var j: Io.Writer.Allocating = .init(h.gpa);
        defer j.deinit();
        const w = &j.writer;
        try w.print("{{\"schema\": \"fluxion-bench-v1\", \"lib\": \"{s}\", \"machine\": {{\"cpu\": \"{s}\", \"arch\": \"{s}\", \"os\": \"{s}\"}}, \"optimize\": \"{s}\", \"rounds\": {d},\n \"results\": [\n", .{
            lib_name, builtin.cpu.model.name, @tagName(builtin.cpu.arch), @tagName(builtin.os.tag), @tagName(builtin.mode), @min(h.rounds, max_rounds),
        });
        for (h.results.items, 0..) |r, k| {
            try w.print("  {{\"lib\": \"{s}\", \"case\": \"{s}\", \"better\": \"lower\", \"ns_median\": {d}, \"ns_p95\": {d}, \"bytes\": {d}, \"iters\": {d}, \"extra\": {{\"spread_pct\": {d:.2}, \"ops_s\": {d:.2}", .{
                lib_name, r.name, r.ns_median, r.ns_p95, r.bytes, r.iters, r.spreadPercent(), r.perSecond(1),
            });
            if (r.bytes > 0) try w.print(", \"mb_s\": {d:.2}", .{r.mbPerSecond()});
            if (r.items > 0) try w.print(", \"items\": {d}, \"items_s\": {d:.2}", .{ r.items, r.perSecond(r.items) });
            for (r.extras[0..r.extra_count]) |e| try w.print(", \"{s}\": {d:.3}", .{ e.key, e.value });
            try w.print("}}}}{s}\n", .{if (k + 1 < h.results.items.len) "," else ""});
        }
        try w.writeAll(" ]}\n");
        try Io.Dir.cwd().writeFile(h.io, .{ .sub_path = path, .data = j.written() });
        try h.out.print("wrote {s}\n", .{path});
    }
};

fn nanosSince(io: Io, start: Io.Timestamp) u64 {
    const elapsed = start.durationTo(Io.Timestamp.now(io, .awake));
    return @intCast(elapsed.nanoseconds);
}
