/**
 * Idiomatic D wrapper for libsndfile.
 *
 * Example:
 * ---
 * import sndfile;
 *
 * auto sf = SoundFile.open("sample.wav");
 * auto samples = sf.readAll!float();
 * ---
 *
 * For direct access to the raw C API (`sndfile.h`), import `sndfile.c`.
 */
module sndfile;

public import sndfile.file;
public import sndfile.types;
public import sndfile.virtualio;

import sndfile.c;
import std.string : fromStringz;

/// Returns the libsndfile library version string (e.g. `"libsndfile-1.2.2"`).
string libraryVersion() @trusted
{
    auto v = sf_version_string();
    return v ? v.fromStringz.idup : null;
}

/// Translates a libsndfile error number into its human-readable error message.
string errorNumberString(int errnum) @trusted
{
    auto s = sf_error_number(errnum);
    return s ? s.fromStringz.idup : null;
}

/// Checks whether a `(format, sampleRate, channels)` combination is valid for libsndfile.
bool isFormatValid(Format format, int sampleRate, int channels) @safe nothrow @nogc
{
    return format.isValid(sampleRate, channels);
}

/// Checks whether an `AudioInfo` struct specifies a valid format combination.
bool isFormatValid(const ref AudioInfo info) @safe nothrow @nogc
{
    return info.isValid();
}

/// Queries human-readable information for a major format or subtype format code.
FormatInfo formatInfo(int formatCode) @safe
{
    return queryFormatInfo(formatCode);
}

/// Ditto, for a `MajorFormat`.
FormatInfo formatInfo(MajorFormat major) @safe
{
    return queryFormatInfo(cast(int) major);
}

/// Ditto, for a `SubtypeFormat`.
FormatInfo formatInfo(SubtypeFormat subtype) @safe
{
    return queryFormatInfo(cast(int) subtype);
}

/// Lists all major container formats supported by this build of libsndfile.
FormatInfo[] majorFormats() @trusted
{
    return enumerateFormats(SFC_GET_FORMAT_MAJOR_COUNT, SFC_GET_FORMAT_MAJOR);
}

/// Lists all encoding subtypes supported by this build of libsndfile.
FormatInfo[] subtypeFormats() @trusted
{
    return enumerateFormats(SFC_GET_FORMAT_SUBTYPE_COUNT, SFC_GET_FORMAT_SUBTYPE);
}

/// Lists all common simple (major + subtype) formats supported by libsndfile.
FormatInfo[] simpleFormats() @trusted
{
    return enumerateFormats(SFC_GET_SIMPLE_FORMAT_COUNT, SFC_GET_SIMPLE_FORMAT);
}

private FormatInfo[] enumerateFormats(int countCmd, int itemCmd) @trusted
{
    int count = 0;
    if (sf_command(null, countCmd, &count, cast(int) int.sizeof) != 0 || count <= 0)
        return null;

    FormatInfo[] result;
    result.reserve(cast(size_t) count);

    foreach (i; 0 .. count)
    {
        SF_FORMAT_INFO raw;
        raw.format = i;
        if (sf_command(null, itemCmd, &raw, cast(int) SF_FORMAT_INFO.sizeof) == 0)
        {
            result ~= FormatInfo(
                raw.format,
                raw.name ? raw.name.fromStringz.idup : null,
                raw.extension ? raw.extension.fromStringz.idup : null
            );
        }
    }

    return result;
}
