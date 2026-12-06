// SPDX-License-Identifier: BSL-1.0

const std = @import("std");

const c_flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror" };
const c_shared_flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror", "-DFX_DATA_SHARED", "-DFX_DATA_BUILD" };

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // The C core, always optimised: it is the format's hot loop, and a Debug
    // build of a program that loads a save should not pay -O0 for every
    // varint in it. Small stays small.
    const core_optimize: std.lang.Optimize = if (optimize == .small) .small else .fast;
    const core = coreLibrary(b, target, core_optimize, "fluxion_data_static", .static);

    // The importable module. Consumers do:
    //   const data = @import("fluxion_data");
    const mod = b.addModule("fluxion_data", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = target.result.os.tag != .freestanding,
        .imports = &.{.{ .name = "c_api", .module = cApi(b, target, optimize) }},
    });
    mod.linkLibrary(core);

    // zig build test
    const tests = b.addTest(.{
        .name = "fluxion-data-tests",
        .root_module = mod,
    });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run the library test suite");
    test_step.dependOn(&run_tests.step);

    // zig build example
    const example_mod = b.createModule(.{
        .root_source_file = b.path("Data/Samples/demo.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "fluxion_data", .module = mod }},
    });
    const example = b.addExecutable(.{
        .name = "fluxion-data-demo",
        .root_module = example_mod,
    });
    b.installArtifact(example);

    const run_example = b.addRunArtifact(example);
    run_example.step.dependOn(b.getInstallStep());
    run_example.addPassthruArgs();
    const example_step = b.step("example", "Build and run the demo program");
    example_step.dependOn(&run_example.step);

    const example_tests = b.addTest(.{
        .name = "fluxion-data-demo-tests",
        .root_module = example_mod,
    });
    test_step.dependOn(&b.addRunArtifact(example_tests).step);

    // zig build bench [-- --out data.json]: encoding and decoding timed on
    // values made from a fixed seed, written as fluxion-bench-v1 when asked.
    // Always optimised: an imported module keeps its own mode, so the
    // library is built again the bench's way (the C core already is).
    const bench_optimize: std.lang.Optimize = if (optimize == .debug) .fast else optimize;
    const bench_lib = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = bench_optimize,
        .link_libc = target.result.os.tag != .freestanding,
        .imports = &.{.{ .name = "c_api", .module = cApi(b, target, bench_optimize) }},
    });
    bench_lib.linkLibrary(core);
    const bench_mod = b.createModule(.{
        .root_source_file = b.path("Tools/Bench/bench.zig"),
        .target = target,
        .optimize = bench_optimize,
        .imports = &.{.{ .name = "fluxion_data", .module = bench_lib }},
    });
    const bench = b.addExecutable(.{ .name = "fluxion-data-bench", .root_module = bench_mod });
    const run_bench = b.addRunArtifact(bench);
    run_bench.addPassthruArgs();
    b.step("bench", "Time encoding and decoding").dependOn(&run_bench.step);
    b.step("bench-exe", "Build the bench program into zig-out/bin").dependOn(&b.addInstallArtifact(bench, .{}).step);

    // zig build docs -> zig-out/docs
    const docs_lib = b.addLibrary(.{
        .name = "fluxion-data",
        .root_module = mod,
    });
    const install_docs = b.addInstallDirectory(.{
        .source_dir = docs_lib.getEmittedDocs(),
        .install_dir = .prefix,
        .install_subdir = "docs",
    });
    const docs_step = b.step("docs", "Generate API documentation into zig-out/docs");
    docs_step.dependOn(&install_docs.step);

    addNative(b, target, optimize, core_optimize, core, test_step);
}

/// The C core as a library of its own, so it keeps its optimisation
/// whatever the module that links it is built as.
fn coreLibrary(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    name: []const u8,
    linkage: std.builtin.LinkMode,
) *std.Build.Step.Compile {
    // The static core needs nothing from the C library but memcpy, memset
    // and memcmp, which the program it is linked into supplies. So it is
    // built without one: a consumer's C library settings (the Android NDK's
    // libc file) do not reach a dependency's own library, and with no C
    // library to find there is nothing for them to miss.
    const static = linkage == .static;
    const m = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = !static and target.result.os.tag != .freestanding,
        .pic = true,
    });
    const dir = "Code/Foundation/Serialization/";
    m.addIncludePath(b.path(dir));
    useFoundation(b, m);
    m.addIncludePath(b.path(dir ++ "Implementation"));
    // What the C takes from the C library where it has none.
    if (static or target.result.os.tag == .freestanding) m.addIncludePath(b.dependency("fluxion_foundation", .{}).path("Code/Foundation/Basics/freestanding"));
    m.addCSourceFile(.{ .file = b.path(dir ++ "Implementation/fluxion_data.c"), .flags = if (linkage == .dynamic) c_shared_flags else c_flags });
    const lib = b.addLibrary(.{ .name = name, .linkage = linkage, .root_module = m });
    lib.installHeader(b.path(dir ++ "fluxion_data.h"), "fluxion_data.h");
    lib.installHeader(b.dependency("fluxion_foundation", .{}).path("Code/Foundation/Basics/fluxion_basics.h"), "fluxion_basics.h");
    return lib;
}

/// The library's C API as Zig sees it: its header translated.
fn cApi(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) *std.Build.Module {
    const translate = b.addTranslateC(.{
        .root_source_file = b.path("Code/Foundation/Serialization/fluxion_data.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = target.result.os.tag != .freestanding,
    });
    translate.addIncludePath(b.path("Code/Foundation/Serialization"));
    useFoundation(b, translate);
    return translate.createModule();
}

/// The C core for everything that is not Zig: a shared library (C#, C3,
/// anything with a C ABI), a static one, and the tests that use them.
fn addNative(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    core_optimize: std.lang.Optimize,
    static: *std.Build.Step.Compile,
    test_step: *std.Build.Step,
) void {
    const shared = coreLibrary(b, target, core_optimize, "fluxion_data", .dynamic);
    const install_static = b.addInstallArtifact(static, .{});
    const install_shared = b.addInstallArtifact(shared, .{});
    const native = b.step("native", "Build the C core as a shared and a static library, with its header");
    native.dependOn(&install_static.step);
    native.dependOn(&install_shared.step);
    b.getInstallStep().dependOn(native);

    // zig build test-native: the C API from C.
    const c_test_mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    c_test_mod.addIncludePath(b.path("Code/Foundation/Serialization"));
    useFoundation(b, c_test_mod);
    c_test_mod.addCSourceFile(.{ .file = b.path("UnitTests/FoundationTest/Serialization/native_c.c"), .flags = c_flags });
    c_test_mod.linkLibrary(static);
    const c_test = b.addExecutable(.{ .name = "fluxion-data-c-tests", .root_module = c_test_mod });
    const run_c_test = b.addRunArtifact(c_test);
    run_c_test.expectExitCode(0);
    const native_tests = b.step("test-native", "Run the C API tests");
    native_tests.dependOn(&run_c_test.step);
    test_step.dependOn(native_tests);

    // zig build test-managed: the C# binding against the shared library.
    const dotnet = b.option([]const u8, "dotnet", "Path to the .NET SDK's dotnet") orelse "dotnet";
    const managed = b.addSystemCommand(&.{ dotnet, "run", "--project" });
    managed.addFileArg(b.path("UnitTests/FoundationTest/Serialization/Fluxion.Data.Tests/Fluxion.Data.Tests.csproj"));
    managed.addArgs(&.{ "--configuration", "Release" });
    // The directory the shared library was built into, wherever that is.
    managed.addDirectoryArg2(shared.getEmittedBin().dirname(), .{ .prefix = "--property:FluxionDataNativeDir=", .make_absolute = true });
    b.step("test-managed", "Run the C# binding's tests (.NET 10)").dependOn(&managed.step);

    // zig build test-c3: the C3 module's tests, linked against the static
    // library. c3c is looked for on PATH unless -Dc3c says where.
    const c3c = b.option([]const u8, "c3c", "Path to the C3 compiler (c3c)") orelse "c3c";
    const c3 = b.addSystemCommand(&.{ c3c, "compile-test", "--test-quiet" });
    c3.addFileArg2(b.path("Code/Foundation/Serialization/C3/fluxion_data.c3"), .{ .make_absolute = true });
    c3.addFileArg2(b.path("UnitTests/FoundationTest/Serialization/fluxion_data_test.c3"), .{ .make_absolute = true });
    c3.addArg("-l");
    c3.addFileArg2(static.getEmittedBin(), .{ .make_absolute = true });
    c3.addArg("--obj-out");
    _ = c3.addOutputDirectoryArg2("c3-obj", .{ .make_absolute = true });
    c3.addArg("-o");
    _ = c3.addOutputFileArg2("fluxion-data-c3-tests", .{ .make_absolute = true });
    // c3c leaves a build/ directory wherever it runs; somewhere that is not
    // the source tree.
    const c3_scratch = b.addWriteFiles();
    _ = c3_scratch.add("README", "c3c working directory");
    c3.setCwd(c3_scratch.getDirectory());
    b.step("test-c3", "Run the C3 module's tests").dependOn(&c3.step);
}

/// The Fluxion Foundation's headers: fluxion_basics.h, which the C header
/// includes, and fluxion_test.h, which the C tests do.
fn useFoundation(b: *std.Build, m: anytype) void {
    const foundation = b.dependency("fluxion_foundation", .{});
    m.addIncludePath(foundation.path("Code/Foundation/Basics"));
    m.addIncludePath(foundation.path("Code/Foundation/Testing"));
}
