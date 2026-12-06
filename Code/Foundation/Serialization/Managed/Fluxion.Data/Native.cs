// SPDX-License-Identifier: BSL-1.0
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace Fluxion.Data;

/// <summary>Code/Foundation/Serialization/fluxion_data.h, one for one.</summary>
internal static unsafe partial class Native
{
    private const string Lib = "fluxion_data";

    [StructLayout(LayoutKind.Sequential)]
    internal struct fxd_writer
    {
        internal byte* bytes;
        internal nuint length;
        internal nuint capacity;
        internal delegate* unmanaged[Cdecl]<void*, void*, nuint, nuint, void*> realloc_fn;
        internal void* context;
        internal int status;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct fxd_reader
    {
        internal byte* bytes;
        internal nuint length;
        internal nuint at;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct fxd_schema_info
    {
        internal ulong fingerprint;
        internal ulong minimum_size;
        internal uint allocates;
        internal uint depth;
    }

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial uint fxd_abi_version();
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial byte* fxd_status_name(int status);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial uint fxd_crc32(byte* bytes, nuint length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial uint fxd_crc32_update(uint crc, byte* bytes, nuint length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial ulong fxd_xxh64(byte* bytes, nuint length, ulong seed);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial ulong fxd_fingerprint(byte* description, nuint length);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial ulong fxd_zigzag(long value, uint bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial long fxd_unzigzag(ulong value, uint bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial nuint fxd_varint_put(byte* output, ulong value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial nuint fxd_varint_size(ulong value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_varint_get(byte* bytes, nuint length, uint bits, ulong* value, nuint* consumed);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial nuint fxd_encode_int128(byte* output, ulong lo, ulong hi, uint bits, uint isSigned);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial nuint fxd_int_size(ulong lo, ulong hi, uint bits, uint isSigned);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_decode_int128(byte* bytes, nuint length, uint bits, uint isSigned, ulong* lo, ulong* hi, nuint* consumed);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_header_read(byte* bytes, nuint length, ulong* fingerprint, uint* flags);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_frame_open(byte* file, nuint length, ulong expected, uint checkSchema, byte** payload, nuint* payloadLength, ulong* fingerprint);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial void fxd_writer_init_alloc(fxd_writer* w, delegate* unmanaged[Cdecl]<void*, void*, nuint, nuint, void*> realloc, void* context);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial void fxd_writer_release(fxd_writer* w);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_raw(fxd_writer* w, byte* bytes, nuint length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_bool(fxd_writer* w, uint value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_optional(fxd_writer* w, uint present);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_uint(fxd_writer* w, ulong value, uint bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_int(fxd_writer* w, long value, uint bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_int128(fxd_writer* w, ulong lo, ulong hi, uint bits, uint isSigned);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_f16(fxd_writer* w, ushort bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_f32(fxd_writer* w, float value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_f64(fxd_writer* w, double value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_length(fxd_writer* w, ulong length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_bytes(fxd_writer* w, byte* bytes, nuint length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_ints(fxd_writer* w, void* values, nuint count, nuint stride, uint bits, uint isSigned);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_f32s(fxd_writer* w, float* values, nuint count);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_f64s(fxd_writer* w, double* values, nuint count);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_frame_begin(fxd_writer* w, nuint* frameStart);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_write_frame_end(fxd_writer* w, nuint frameStart, ulong fingerprint, uint checksum);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_raw(fxd_reader* r, nuint length, byte** bytes);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_bool(fxd_reader* r, byte* value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_optional(fxd_reader* r, byte* present);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_uint(fxd_reader* r, uint bits, ulong* value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_int(fxd_reader* r, uint bits, long* value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_int128(fxd_reader* r, uint bits, uint isSigned, ulong* lo, ulong* hi);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_f16(fxd_reader* r, ushort* bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_f32(fxd_reader* r, float* value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_f64(fxd_reader* r, double* value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_length(fxd_reader* r, ulong* length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_count(fxd_reader* r, nuint minElementSize, nuint* count);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_arm(fxd_reader* r, ulong armCount, ulong* arm);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_enum(fxd_reader* r, uint bits, uint isSigned, long* members, nuint memberCount, nuint* index);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_bytes(fxd_reader* r, byte** bytes, nuint* length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_ints(fxd_reader* r, void* values, nuint count, nuint stride, uint bits, uint isSigned);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_f32s(fxd_reader* r, float* values, nuint count);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_read_f64s(fxd_reader* r, double* values, nuint count);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_schema_inspect(byte* description, nuint length, fxd_schema_info* info);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fxd_schema_skip(byte* description, nuint length, byte* payload, nuint payloadLength, uint enumsAreDense, nuint* consumed);
}
