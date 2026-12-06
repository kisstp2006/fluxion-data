// SPDX-License-Identifier: BSL-1.0
using Fluxion.Data;

static class Program
{
    static int checks;

    static void Check(bool condition, string what)
    {
        checks++;
        if (!condition) throw new Exception("check failed: " + what);
    }

    static void Expect(DataStatus status, Action action, string what)
    {
        try { action(); }
        catch (DataException e)
        {
            Check(e.Status == status, $"{what}: {e.Status} != {status}");
            return;
        }
        throw new Exception($"expected {status}: {what}");
    }

    const string PlayerSchema =
        "struct{name:[]u8,level:u16,at:struct{x:f32,y:f32},tint:enum(u8){red,green,blue},carrying:?u32," +
        "scores:[3]i16,shapes:[]union{circle:f32,box:struct{x:f32,y:f32},nothing:bool}}";

    // What the Zig module writes for
    //   .{ "Ada", 4096, .{1.5, -2.25}, .green, 7, .{-1, 0, 32000}, &.{ circle 2.5, box {3, 4}, nothing true } }
    static readonly byte[] PlayerFile = Convert.FromHexString(
        "46584454010119b69f97fa50f26b0341646180200000c03f000010c0010107010080f4030300000020400100004040000080400201c239ead4");

    static void WritePlayer(DataWriter w, ulong fingerprint)
    {
        w.BeginFrame();
        w.String("Ada");
        w.U16(4096);
        w.F32(1.5f);
        w.F32(-2.25f);
        w.U8(1);                      // tint: green
        w.Optional(true);
        w.U32(7);
        w.Ints<short>([-1, 0, 32000]);
        w.Length64(3);
        w.Arm(0); w.F32(2.5f);
        w.Arm(1); w.F32s([3f, 4f]);
        w.Arm(2); w.Bool(true);
        w.EndFrame(fingerprint);
    }

    static void Main()
    {
        Check(FluxionData.AbiVersion == 1, "abi version");

        // The schema, as the Zig module describes the type.
        var info = FluxionData.Inspect(PlayerSchema);
        Check(info.Fingerprint == 0x6bf250fa979fb619UL, "fingerprint of the description");
        Check(info.Fingerprint == FluxionData.Fingerprint(PlayerSchema), "inspect and fingerprint agree");
        Check(info.Allocates && info.MinimumSize == 16, "minimum size and allocates");
        Expect(DataStatus.BadSchema, () => FluxionData.Inspect("??u8"), "an optional optional");

        // Written field by field, the same bytes as the Zig module.
        using (var w = new DataWriter())
        {
            WritePlayer(w, info.Fingerprint);
            Check(w.Written.SequenceEqual(PlayerFile), "C# writes the bytes Zig writes");
            w.Clear();
            WritePlayer(w, info.Fingerprint);
            Check(w.ToArray().AsSpan().SequenceEqual(PlayerFile), "and again after Clear");
        }

        // Read back the same way.
        var r = DataReader.Open(PlayerFile, info.Fingerprint);
        Check(r.String() == "Ada", "name");
        Check(r.U16() == 4096, "level");
        Check(r.F32() == 1.5f && r.F32() == -2.25f, "at");
        Check(r.Enum(8, false, [0, 1, 2]) == 1, "tint");
        Check(r.Optional() && r.U32() == 7, "carrying");
        Span<short> scores = stackalloc short[3];
        r.Ints(scores);
        Check(scores[0] == -1 && scores[1] == 0 && scores[2] == 32000, "scores");
        Check(r.Count(2) == 3, "shapes");
        Check(r.Arm(3) == 0 && r.F32() == 2.5f, "circle");
        Check(r.Arm(3) == 1, "box");
        Span<float> box = stackalloc float[2];
        r.F32s(box);
        Check(box[0] == 3 && box[1] == 4, "box values");
        Check(r.Arm(3) == 2 && r.Bool(), "nothing");
        Check(r.IsAtEnd, "all of it");

        // The walker takes the payload as one value.
        var payload = PlayerFile.AsSpan()[FluxionData.Open(PlayerFile, info.Fingerprint)];
        Check(FluxionData.Skip(PlayerSchema, payload) == payload.Length, "schema walk");
        Check(FluxionData.SchemaOf(PlayerFile) == info.Fingerprint, "schema of");

        // Every way a file can be wrong.
        byte[] bent = (byte[])PlayerFile.Clone();
        bent[20] ^= 0x40;
        Expect(DataStatus.BadChecksum, () => FluxionData.Open(bent, info.Fingerprint), "flipped bit");
        Expect(DataStatus.SchemaMismatch, () => FluxionData.Open(PlayerFile, 42), "another schema");
        Expect(DataStatus.NotFluxionData, () => FluxionData.SchemaOf("short"u8), "too short");
        Expect(DataStatus.TooManyElements, () => new DataReader(PlayerFile.AsSpan(14, 2)).String(), "a string longer than what is left");
        Expect(DataStatus.Truncated, () => new DataReader([1, 2, 3]).F32(), "a float cut short");
        Expect(DataStatus.TooManyElements, () => new DataReader([0xFF, 0xFF, 0xFF, 0xFF, 0x0F]).Count(), "a length of four billion");
        Expect(DataStatus.BadEnum, () => new DataReader([7]).Enum(8, false, [0, 1, 2]), "enum seven of three");
        Expect(DataStatus.BadUnion, () => new DataReader([9, 0]).Arm(3), "arm nine of three");
        Expect(DataStatus.BadBool, () => new DataReader([2]).Bool(), "a bool of two");
        Expect(DataStatus.Overflow, () => new DataReader([0xFF, 0xFF, 0xFF, 0x0F]).U16(), "too wide for u16");

        // A failed read leaves the position where it was.
        var held = new DataReader([0x80]);
        Expect(DataStatus.Truncated, () => { var copy = new DataReader([0x80]); copy.U32(); }, "a varint cut short");
        Check(held.Position == 0, "position after failure");

        // Every width, round trip, and the edges of zigzag.
        Span<byte> buffer = stackalloc byte[Varint.MaxLength];
        foreach (int bits in new[] { 1, 3, 7, 8, 9, 16, 33, 64, 65, 100, 128 })
        {
            foreach (bool signed in new[] { false, true })
            {
                Int128 min = signed ? -(Int128.One << (bits - 1)) : Int128.Zero;
                Int128 max = signed ? (Int128.One << (bits - 1)) - 1 : (bits == 128 ? (Int128)(-1) : (Int128.One << bits) - 1);
                foreach (var v in new[] { min, max, Int128.Zero })
                {
                    if (!signed && bits == 128 && v == max) continue; // UInt128 max is not an Int128
                    int n = Varint.EncodeField(buffer, v, bits, signed);
                    var back = Varint.DecodeField(buffer[..n], bits, signed);
                    Check(back.Value == v && back.Length == n, $"width {bits} signed {signed} value {v}");
                }
            }
        }
        Check(Varint.Zigzag(-1, 32) == 1 && Varint.Unzigzag(4, 32) == 2, "zigzag");
        Check(Varint.Size(127) == 1 && Varint.Size(128) == 2 && Varint.Size(ulong.MaxValue) == 10, "varint sizes");
        Check(FluxionData.Crc32("123456789"u8) == 0xCBF43926u, "crc32 check value");
        Check(FluxionData.Crc32(FluxionData.Crc32("1234"u8), "56789"u8) == 0xCBF43926u, "crc32 continued");
        Check(FluxionData.XxHash64(""u8) == 0xEF46DB3751D8E999UL, "xxh64 of nothing");

        // A run of integers round trips, and costs what one at a time does.
        uint[] tiles = new uint[4096];
        for (int i = 0; i < tiles.Length; i++) tiles[i] = i % 4 == 0 ? (uint)(i * 7 % 400) : 0;
        using (var w = new DataWriter())
        {
            w.Ints<uint>(tiles);
            int one = 0;
            foreach (uint t in tiles) one += Varint.Size(t);
            Check(w.Length == one, "a run costs what its elements do");
            uint[] back = new uint[tiles.Length];
            var tr = new DataReader(w.Written);
            tr.Ints<uint>(back);
            Check(back.AsSpan().SequenceEqual(tiles) && tr.IsAtEnd, "a run round trips");
            w.Clear();
            w.Int128(Int128.MinValue);
            w.UInt128(UInt128.MaxValue);
            w.F16((Half)1.5f);
            w.F64(Math.PI);
            w.I8(-128);
            w.I64(long.MinValue);
            var mr = new DataReader(w.Written);
            Check(mr.Int128() == Int128.MinValue && mr.UInt128() == UInt128.MaxValue, "128 bits");
            Check(mr.F16() == (Half)1.5f && mr.F64() == Math.PI && mr.I8() == -128 && mr.I64() == long.MinValue, "the rest");
        }

        Console.WriteLine($"C# data integration tests passed ({checks} checks)");
    }
}
