// SPDX-License-Identifier: BSL-1.0

//! The C core as Zig sees it: `include/fluxion_data.h`, translated. Every
//! byte the format puts down or picks up - varints, zigzag, integer widths,
//! lengths, union arms, header, checksum - is done there; this side walks
//! the Zig type at compile time and calls it.

pub const api = @import("c_api");

/// The errors a status from the reading half can mean.
pub const ReadError = error{ Truncated, Overflow, BadBool, BadEnum, BadUnion, TooManyElements };

/// A status from the reading half, as the error `read.Error` has always
/// named it. Anything else would be a call this module made wrongly.
pub fn readStatus(status: c_int) ReadError!void {
    return switch (status) {
        api.FXD_OK => {},
        api.FXD_TRUNCATED => error.Truncated,
        api.FXD_OVERFLOW => error.Overflow,
        api.FXD_BAD_BOOL => error.BadBool,
        api.FXD_BAD_ENUM => error.BadEnum,
        api.FXD_BAD_UNION => error.BadUnion,
        api.FXD_TOO_MANY_ELEMENTS => error.TooManyElements,
        else => unreachable,
    };
}

pub const FrameError = error{ NotFluxionData, UnsupportedVersion, SchemaMismatch, BadChecksum, Truncated };

pub fn frameStatus(status: c_int) FrameError!void {
    return switch (status) {
        api.FXD_OK => {},
        api.FXD_NOT_FLUXION_DATA => error.NotFluxionData,
        api.FXD_UNSUPPORTED_VERSION => error.UnsupportedVersion,
        api.FXD_SCHEMA_MISMATCH => error.SchemaMismatch,
        api.FXD_BAD_CHECKSUM => error.BadChecksum,
        api.FXD_TRUNCATED => error.Truncated,
        else => unreachable,
    };
}
