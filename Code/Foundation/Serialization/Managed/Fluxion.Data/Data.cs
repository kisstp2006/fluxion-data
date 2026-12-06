// SPDX-License-Identifier: BSL-1.0
using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;

namespace Fluxion.Data;

/// <summary>What a call into the C core can answer, as fx_data_status.</summary>
public enum DataStatus
{
    Ok = 0,
    NoSpace = 1,
    Truncated = 2,
    Overflow = 3,
    BadBool = 4,
    BadEnum = 5,
    BadUnion = 6,
    TooManyElements = 7,
    NotFluxionData = 8,
    UnsupportedVersion = 9,
    SchemaMismatch = 10,
    BadChecksum = 11,
    OutOfMemory = 12,
    InvalidArgument = 13,
    BadSchema = 14,
}

public sealed class DataException(DataStatus status) : Exception($"fluxion-data: {FluxionData.StatusName(status)}")
{
    public DataStatus Status { get; } = status;
}

internal static class Status
{
    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    internal static void Check(int status)
    {
        if (status != 0) throw new DataException((DataStatus)status);
    }
}

/// <summary>A schema description, read by the C core.</summary>
public readonly record struct SchemaInfo(ulong Fingerprint, ulong MinimumSize, bool Allocates, uint Depth);

/// <summary>
/// The frame around a value, the checksum and the fingerprint, and a schema
/// description read at run time. The value itself is written with
/// <see cref="DataWriter"/> and read with <see cref="DataReader"/>, field by
/// field in the order the schema gives.
/// </summary>
public static unsafe class FluxionData
{
    public const int HeaderSize = 14;
    public const byte FormatVersion = 1;
    public static ReadOnlySpan<byte> Magic => "FXDT"u8;

    public static uint AbiVersion => Native.fx_data_abi_version();

    public static string StatusName(DataStatus status) => Marshal.PtrToStringUTF8((nint)Native.fx_data_status_name((int)status)) ?? "";

    public static uint Crc32(ReadOnlySpan<byte> bytes)
    {
        fixed (byte* p = bytes) return Native.fx_data_crc32(p, (nuint)bytes.Length);
    }

    public static uint Crc32(uint crc, ReadOnlySpan<byte> more)
    {
        fixed (byte* p = more) return Native.fx_data_crc32_update(crc, p, (nuint)more.Length);
    }

    public static ulong XxHash64(ReadOnlySpan<byte> bytes, ulong seed = 0)
    {
        fixed (byte* p = bytes) return Native.fx_data_xxh64(p, (nuint)bytes.Length, seed);
    }

    /// <summary>The number a schema description is known by, as the Zig
    /// module's <c>fingerprintOf</c> gives it for the type it describes.</summary>
    public static ulong Fingerprint(string description) => Fingerprint(Encoding.UTF8.GetBytes(description));

    public static ulong Fingerprint(ReadOnlySpan<byte> description)
    {
        fixed (byte* p = description) return Native.fx_data_fingerprint(p, (nuint)description.Length);
    }

    /// <summary>Which schema a file holds, without decoding any of it.</summary>
    public static ulong SchemaOf(ReadOnlySpan<byte> file)
    {
        ulong fingerprint;
        fixed (byte* p = file) Status.Check(Native.fx_data_header_read(p, (nuint)file.Length, &fingerprint, null));
        return fingerprint;
    }

    /// <summary>Check a file's header, schema and checksum, and give back
    /// where its payload is.</summary>
    public static Range Open(ReadOnlySpan<byte> file, ulong expected)
    {
        byte* payload;
        nuint length;
        fixed (byte* p = file)
        {
            Status.Check(Native.fx_data_frame_open(p, (nuint)file.Length, expected, 1, &payload, &length, null));
            int start = (int)(payload - p);
            return new Range(start, start + (int)length);
        }
    }

    public static SchemaInfo Inspect(string description)
    {
        byte[] text = Encoding.UTF8.GetBytes(description);
        Native.fx_data_schema_info info;
        fixed (byte* p = text) Status.Check(Native.fx_data_schema_inspect(p, (nuint)text.Length, &info));
        return new SchemaInfo(info.fingerprint, info.minimum_size, info.allocates != 0, info.depth);
    }

    /// <summary>Walk a payload as the description says, believing nothing,
    /// and say how many bytes the value took.</summary>
    public static int Skip(string description, ReadOnlySpan<byte> payload, bool enumsAreDense = true)
    {
        byte[] text = Encoding.UTF8.GetBytes(description);
        nuint consumed;
        fixed (byte* d = text)
        fixed (byte* p = payload)
            Status.Check(Native.fx_data_schema_skip(d, (nuint)text.Length, p, (nuint)payload.Length, enumsAreDense ? 1u : 0u, &consumed));
        return (int)consumed;
    }
}

/// <summary>Integers of one width, as the format writes them: a byte up to
/// eight bits, a varint (zigzagged if signed) past that.</summary>
public static unsafe class Varint
{
    public const int MaxLength = 19;

    public static int Encode(Span<byte> output, ulong value)
    {
        if (output.Length < 10) throw new DataException(DataStatus.NoSpace);
        fixed (byte* p = output) return (int)Native.fx_data_varint_put(p, value);
    }

    public static int Size(ulong value) => (int)Native.fx_data_varint_size(value);

    public static ulong Zigzag(long value, int bits = 64) => Native.fx_data_zigzag(value, (uint)bits);
    public static long Unzigzag(ulong value, int bits = 64) => Native.fx_data_unzigzag(value, (uint)bits);

    /// <summary>An integer field of <paramref name="bits"/>, signed or not.</summary>
    public static int EncodeField(Span<byte> output, Int128 value, int bits, bool signed)
    {
        Span<byte> tmp = stackalloc byte[MaxLength];
        UInt128 raw = (UInt128)value;
        nuint n;
        fixed (byte* p = tmp) n = Native.fx_data_encode_int128(p, (ulong)raw, (ulong)(raw >> 64), (uint)bits, signed ? 1u : 0u);
        if (n == 0) throw new DataException(DataStatus.InvalidArgument);
        if ((int)n > output.Length) throw new DataException(DataStatus.NoSpace);
        tmp[..(int)n].CopyTo(output);
        return (int)n;
    }

    public static (Int128 Value, int Length) DecodeField(ReadOnlySpan<byte> bytes, int bits, bool signed)
    {
        ulong lo, hi;
        nuint used;
        fixed (byte* p = bytes) Status.Check(Native.fx_data_decode_int128(p, (nuint)bytes.Length, (uint)bits, signed ? 1u : 0u, &lo, &hi, &used));
        return ((Int128)(((UInt128)hi << 64) | lo), (int)used);
    }
}

/// <summary>
/// Bytes being written: a growing buffer in native memory, handed to the C
/// core call by call. Every write is one field in the order the schema gives.
/// </summary>
public sealed unsafe class DataWriter : IDisposable
{
    private Native.fx_data_writer* w;
    private nuint frameStart;

    public DataWriter()
    {
        w = (Native.fx_data_writer*)NativeMemory.AllocZeroed((nuint)sizeof(Native.fx_data_writer));
        Native.fx_data_writer_init_alloc(w, &Grow, null);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void* Grow(void* context, void* ptr, nuint oldSize, nuint newSize)
    {
        if (newSize == 0)
        {
            NativeMemory.Free(ptr);
            return null;
        }
        return NativeMemory.Realloc(ptr, newSize);
    }

    private Native.fx_data_writer* W => w != null ? w : throw new ObjectDisposedException(nameof(DataWriter));

    public int Length => (int)W->length;
    public ReadOnlySpan<byte> Written => new(W->bytes, (int)W->length);
    public byte[] ToArray() => Written.ToArray();

    /// <summary>Forget what was written, keeping the memory.</summary>
    public void Clear()
    {
        W->length = 0;
        W->status = 0;
    }

    public void Dispose()
    {
        if (w == null) return;
        Native.fx_data_writer_release(w);
        NativeMemory.Free(w);
        w = null;
    }

    public void Bool(bool value) => Status.Check(Native.fx_data_write_bool(W, value ? 1u : 0u));
    public void Optional(bool present) => Status.Check(Native.fx_data_write_optional(W, present ? 1u : 0u));
    public void UInt(ulong value, int bits) => Status.Check(Native.fx_data_write_uint(W, value, (uint)bits));
    public void Int(long value, int bits) => Status.Check(Native.fx_data_write_int(W, value, (uint)bits));
    public void UInt128(UInt128 value, int bits = 128) => Status.Check(Native.fx_data_write_int128(W, (ulong)value, (ulong)(value >> 64), (uint)bits, 0));

    public void Int128(Int128 value, int bits = 128)
    {
        UInt128 raw = (UInt128)value;
        Status.Check(Native.fx_data_write_int128(W, (ulong)raw, (ulong)(raw >> 64), (uint)bits, 1));
    }

    public void U8(byte value) => UInt(value, 8);
    public void U16(ushort value) => UInt(value, 16);
    public void U32(uint value) => UInt(value, 32);
    public void U64(ulong value) => UInt(value, 64);
    public void I8(sbyte value) => Int(value, 8);
    public void I16(short value) => Int(value, 16);
    public void I32(int value) => Int(value, 32);
    public void I64(long value) => Int(value, 64);
    public void F16(Half value) => Status.Check(Native.fx_data_write_f16(W, BitConverter.HalfToUInt16Bits(value)));
    public void F32(float value) => Status.Check(Native.fx_data_write_f32(W, value));
    public void F64(double value) => Status.Check(Native.fx_data_write_f64(W, value));

    /// <summary>A slice's length, or a union's arm.</summary>
    public void Length64(ulong length) => Status.Check(Native.fx_data_write_length(W, length));
    public void Arm(int index) => Length64((ulong)index);

    /// <summary>Bytes with nothing before them: an array's, whose length the schema says.</summary>
    public void Raw(ReadOnlySpan<byte> bytes)
    {
        fixed (byte* p = bytes) Status.Check(Native.fx_data_write_raw(W, p, (nuint)bytes.Length));
    }

    /// <summary>A []u8: its length, then the bytes.</summary>
    public void Bytes(ReadOnlySpan<byte> bytes)
    {
        fixed (byte* p = bytes) Status.Check(Native.fx_data_write_bytes(W, p, (nuint)bytes.Length));
    }

    public void String(string text) => Bytes(Encoding.UTF8.GetBytes(text));

    /// <summary>A run of integers of one C# type (no length), each as the
    /// format writes an integer of that type's width.</summary>
    public void Ints<T>(ReadOnlySpan<T> values) where T : unmanaged, IBinaryInteger<T>
    {
        var (bits, signed) = IntWidth<T>();
        fixed (T* p = values) Status.Check(Native.fx_data_write_ints(W, p, (nuint)values.Length, (nuint)sizeof(T), bits, signed));
    }

    public void F32s(ReadOnlySpan<float> values)
    {
        fixed (float* p = values) Status.Check(Native.fx_data_write_f32s(W, p, (nuint)values.Length));
    }

    public void F64s(ReadOnlySpan<double> values)
    {
        fixed (double* p = values) Status.Check(Native.fx_data_write_f64s(W, p, (nuint)values.Length));
    }

    /// <summary>Start a whole file: room for the header.</summary>
    public void BeginFrame()
    {
        nuint start;
        Status.Check(Native.fx_data_write_frame_begin(W, &start));
        frameStart = start;
    }

    /// <summary>End it: the header written, and the CRC-32 after the payload.</summary>
    public void EndFrame(ulong fingerprint, bool checksum = true) => Status.Check(Native.fx_data_write_frame_end(W, frameStart, fingerprint, checksum ? 1u : 0u));

    internal static (uint Bits, uint Signed) IntWidth<T>() where T : unmanaged
    {
        uint bits = (uint)sizeof(T) * 8;
        bool signed = typeof(T) == typeof(sbyte) || typeof(T) == typeof(short) || typeof(T) == typeof(int) || typeof(T) == typeof(long) || typeof(T) == typeof(nint);
        bool unsigned = typeof(T) == typeof(byte) || typeof(T) == typeof(ushort) || typeof(T) == typeof(uint) || typeof(T) == typeof(ulong) || typeof(T) == typeof(nuint);
        if (!signed && !unsigned) throw new NotSupportedException($"{typeof(T)} is not an integer of 8, 16, 32 or 64 bits");
        return (bits, signed ? 1u : 0u);
    }
}

/// <summary>
/// Bytes being read, believing none of them: every call checks what it reads
/// and leaves the position alone when it fails.
/// </summary>
public unsafe ref struct DataReader
{
    private readonly ReadOnlySpan<byte> bytes;
    private int at;

    public DataReader(ReadOnlySpan<byte> payload)
    {
        bytes = payload;
        at = 0;
    }

    /// <summary>A whole file: header, schema and checksum checked, and the
    /// reader left on the payload.</summary>
    public static DataReader Open(ReadOnlySpan<byte> file, ulong expected) => new(file[FluxionData.Open(file, expected)]);

    public readonly int Position => at;
    public readonly int Remaining => bytes.Length - at;
    public readonly bool IsAtEnd => at == bytes.Length;

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private Native.fx_data_reader Begin(byte* p) => new() { bytes = p, length = (nuint)bytes.Length, at = (nuint)at };

    public bool Bool()
    {
        byte v;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_bool(&r, &v)); at = (int)r.at; }
        return v != 0;
    }

    public bool Optional()
    {
        byte v;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_optional(&r, &v)); at = (int)r.at; }
        return v != 0;
    }

    public ulong UInt(int bits)
    {
        ulong v;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_uint(&r, (uint)bits, &v)); at = (int)r.at; }
        return v;
    }

    public long Int(int bits)
    {
        long v;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_int(&r, (uint)bits, &v)); at = (int)r.at; }
        return v;
    }

    public UInt128 UInt128(int bits = 128)
    {
        ulong lo, hi;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_int128(&r, (uint)bits, 0, &lo, &hi)); at = (int)r.at; }
        return new UInt128(hi, lo);
    }

    public Int128 Int128(int bits = 128)
    {
        ulong lo, hi;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_int128(&r, (uint)bits, 1, &lo, &hi)); at = (int)r.at; }
        return new Int128(hi, lo);
    }

    public byte U8() => (byte)UInt(8);
    public ushort U16() => (ushort)UInt(16);
    public uint U32() => (uint)UInt(32);
    public ulong U64() => UInt(64);
    public sbyte I8() => (sbyte)Int(8);
    public short I16() => (short)Int(16);
    public int I32() => (int)Int(32);
    public long I64() => Int(64);

    public Half F16()
    {
        ushort v;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_f16(&r, &v)); at = (int)r.at; }
        return BitConverter.UInt16BitsToHalf(v);
    }

    public float F32()
    {
        float v;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_f32(&r, &v)); at = (int)r.at; }
        return v;
    }

    public double F64()
    {
        double v;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_f64(&r, &v)); at = (int)r.at; }
        return v;
    }

    /// <summary>A raw length, unchecked.</summary>
    public ulong Length64()
    {
        ulong v;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_length(&r, &v)); at = (int)r.at; }
        return v;
    }

    /// <summary>A slice's length, checked against what is left: each element
    /// is at least <paramref name="minElementSize"/> bytes.</summary>
    public int Count(int minElementSize = 1)
    {
        nuint v;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_count(&r, (nuint)minElementSize, &v)); at = (int)r.at; }
        return checked((int)v);
    }

    /// <summary>Which arm of a union of <paramref name="armCount"/> arms.</summary>
    public int Arm(int armCount)
    {
        ulong v;
        fixed (byte* p = bytes) { var r = Begin(p); Status.Check(Native.fx_data_read_arm(&r, (ulong)armCount, &v)); at = (int)r.at; }
        return (int)v;
    }

    /// <summary>An enum with a tag of <paramref name="bits"/>: which of
    /// <paramref name="members"/> (their values) the file holds.</summary>
    public int Enum(int bits, bool signed, scoped ReadOnlySpan<long> members)
    {
        nuint v;
        fixed (byte* p = bytes)
        fixed (long* m = members)
        {
            var r = Begin(p);
            Status.Check(Native.fx_data_read_enum(&r, (uint)bits, signed ? 1u : 0u, m, (nuint)members.Length, &v));
            at = (int)r.at;
        }
        return (int)v;
    }

    /// <summary>Bytes with no length before them, borrowed from the input.</summary>
    public ReadOnlySpan<byte> Raw(int length)
    {
        if (length < 0 || length > Remaining) throw new DataException(DataStatus.Truncated);
        var span = bytes.Slice(at, length);
        at += length;
        return span;
    }

    /// <summary>A []u8, borrowed from the input.</summary>
    public ReadOnlySpan<byte> Bytes()
    {
        byte* data;
        nuint length;
        fixed (byte* p = bytes)
        {
            var r = Begin(p);
            Status.Check(Native.fx_data_read_bytes(&r, &data, &length));
            int start = (int)(data - p);
            at = (int)r.at;
            return bytes.Slice(start, (int)length);
        }
    }

    public string String() => Encoding.UTF8.GetString(Bytes());

    public void Ints<T>(scoped Span<T> values) where T : unmanaged, IBinaryInteger<T>
    {
        var (bits, signed) = DataWriter.IntWidth<T>();
        fixed (byte* p = bytes)
        fixed (T* v = values)
        {
            var r = Begin(p);
            Status.Check(Native.fx_data_read_ints(&r, v, (nuint)values.Length, (nuint)sizeof(T), bits, signed));
            at = (int)r.at;
        }
    }

    public void F32s(scoped Span<float> values)
    {
        fixed (byte* p = bytes)
        fixed (float* v = values) { var r = Begin(p); Status.Check(Native.fx_data_read_f32s(&r, v, (nuint)values.Length)); at = (int)r.at; }
    }

    public void F64s(scoped Span<double> values)
    {
        fixed (byte* p = bytes)
        fixed (double* v = values) { var r = Begin(p); Status.Check(Native.fx_data_read_f64s(&r, v, (nuint)values.Length)); at = (int)r.at; }
    }
}
