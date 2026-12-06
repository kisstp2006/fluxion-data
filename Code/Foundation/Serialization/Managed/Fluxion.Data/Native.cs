// SPDX-License-Identifier: BSL-1.0
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace Fluxion.Data;

/// <summary>Code/Foundation/Serialization/fluxion_data.h, one for one.</summary>
internal static unsafe partial class Native
{
    private const string Lib = "fluxion_data";

    [StructLayout(LayoutKind.Sequential)]
    internal struct fx_data_writer
    {
        internal byte* bytes;
        internal nuint length;
        internal nuint capacity;
        internal delegate* unmanaged[Cdecl]<void*, void*, nuint, nuint, void*> realloc_fn;
        internal void* context;
        internal int status;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct fx_data_reader
    {
        internal byte* bytes;
        internal nuint length;
        internal nuint at;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct fx_data_schema_info
    {
        internal ulong fingerprint;
        internal ulong minimum_size;
        internal uint allocates;
        internal uint depth;
    }

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial uint fx_data_abi_version();
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial byte* fx_data_status_name(int status);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial uint fx_data_crc32(byte* bytes, nuint length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial uint fx_data_crc32_update(uint crc, byte* bytes, nuint length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial ulong fx_data_xxh64(byte* bytes, nuint length, ulong seed);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial ulong fx_data_fingerprint(byte* description, nuint length);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial ulong fx_data_zigzag(long value, uint bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial long fx_data_unzigzag(ulong value, uint bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial nuint fx_data_varint_put(byte* output, ulong value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial nuint fx_data_varint_size(ulong value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_varint_get(byte* bytes, nuint length, uint bits, ulong* value, nuint* consumed);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial nuint fx_data_encode_int128(byte* output, ulong lo, ulong hi, uint bits, uint isSigned);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial nuint fx_data_int_size(ulong lo, ulong hi, uint bits, uint isSigned);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_decode_int128(byte* bytes, nuint length, uint bits, uint isSigned, ulong* lo, ulong* hi, nuint* consumed);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_header_read(byte* bytes, nuint length, ulong* fingerprint, uint* flags);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_frame_open(byte* file, nuint length, ulong expected, uint checkSchema, byte** payload, nuint* payloadLength, ulong* fingerprint);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial void fx_data_writer_init_alloc(fx_data_writer* w, delegate* unmanaged[Cdecl]<void*, void*, nuint, nuint, void*> realloc, void* context);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial void fx_data_writer_release(fx_data_writer* w);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_raw(fx_data_writer* w, byte* bytes, nuint length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_bool(fx_data_writer* w, uint value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_optional(fx_data_writer* w, uint present);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_uint(fx_data_writer* w, ulong value, uint bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_int(fx_data_writer* w, long value, uint bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_int128(fx_data_writer* w, ulong lo, ulong hi, uint bits, uint isSigned);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_f16(fx_data_writer* w, ushort bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_f32(fx_data_writer* w, float value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_f64(fx_data_writer* w, double value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_length(fx_data_writer* w, ulong length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_bytes(fx_data_writer* w, byte* bytes, nuint length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_ints(fx_data_writer* w, void* values, nuint count, nuint stride, uint bits, uint isSigned);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_f32s(fx_data_writer* w, float* values, nuint count);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_f64s(fx_data_writer* w, double* values, nuint count);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_frame_begin(fx_data_writer* w, nuint* frameStart);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_write_frame_end(fx_data_writer* w, nuint frameStart, ulong fingerprint, uint checksum);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_raw(fx_data_reader* r, nuint length, byte** bytes);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_bool(fx_data_reader* r, byte* value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_optional(fx_data_reader* r, byte* present);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_uint(fx_data_reader* r, uint bits, ulong* value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_int(fx_data_reader* r, uint bits, long* value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_int128(fx_data_reader* r, uint bits, uint isSigned, ulong* lo, ulong* hi);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_f16(fx_data_reader* r, ushort* bits);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_f32(fx_data_reader* r, float* value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_f64(fx_data_reader* r, double* value);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_length(fx_data_reader* r, ulong* length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_count(fx_data_reader* r, nuint minElementSize, nuint* count);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_arm(fx_data_reader* r, ulong armCount, ulong* arm);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_enum(fx_data_reader* r, uint bits, uint isSigned, long* members, nuint memberCount, nuint* index);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_bytes(fx_data_reader* r, byte** bytes, nuint* length);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_ints(fx_data_reader* r, void* values, nuint count, nuint stride, uint bits, uint isSigned);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_f32s(fx_data_reader* r, float* values, nuint count);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_read_f64s(fx_data_reader* r, double* values, nuint count);

    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_schema_inspect(byte* description, nuint length, fx_data_schema_info* info);
    [LibraryImport(Lib)][UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])] internal static partial int fx_data_schema_skip(byte* description, nuint length, byte* payload, nuint payloadLength, uint enumsAreDense, nuint* consumed);
}
