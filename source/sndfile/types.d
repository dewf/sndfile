/**
 * Idiomatic D types, strongly typed enums, format descriptors, and exceptions
 * for libsndfile.
 */
module sndfile.types;

import core.time : Duration, hnsecs;
import sndfile.c;
import std.conv : text;
import std.format : fmt = format;
import std.string : fromStringz;

/// Evaluates to `true` for the sample types natively supported by libsndfile I/O.
enum bool isSampleType(T) =
    is(T == short) || is(T == int) || is(T == float) || is(T == double);

/// Exception thrown when a libsndfile operation fails.
class SoundFileException : Exception
{
    /// Raw libsndfile error code (may be a public `ErrorCode` or an internal code).
    int errorCode;

    this(string msg, int errorCode = SF_ERR_NO_ERROR,
         string file = __FILE__, size_t line = __LINE__,
         Throwable next = null) @safe pure nothrow
    {
        super(msg, file, line, next);
        this.errorCode = errorCode;
    }

    /// Returns the public `ErrorCode` if `errorCode` is one of the guaranteed public values.
    ErrorCode publicError() const @safe pure nothrow @nogc
    {
        if (errorCode >= SF_ERR_NO_ERROR && errorCode <= SF_ERR_UNSUPPORTED_ENCODING)
            return cast(ErrorCode) errorCode;
        return ErrorCode.system;
    }
}

/// Major container/file formats supported by libsndfile.
enum MajorFormat : int
{
    none    = 0,
    wav     = SF_FORMAT_WAV,
    aiff    = SF_FORMAT_AIFF,
    au      = SF_FORMAT_AU,
    raw     = SF_FORMAT_RAW,
    paf     = SF_FORMAT_PAF,
    svx     = SF_FORMAT_SVX,
    nist    = SF_FORMAT_NIST,
    voc     = SF_FORMAT_VOC,
    ircam   = SF_FORMAT_IRCAM,
    w64     = SF_FORMAT_W64,
    mat4    = SF_FORMAT_MAT4,
    mat5    = SF_FORMAT_MAT5,
    pvf     = SF_FORMAT_PVF,
    xi      = SF_FORMAT_XI,
    htk     = SF_FORMAT_HTK,
    sds     = SF_FORMAT_SDS,
    avr     = SF_FORMAT_AVR,
    wavex   = SF_FORMAT_WAVEX,
    sd2     = SF_FORMAT_SD2,
    flac    = SF_FORMAT_FLAC,
    caf     = SF_FORMAT_CAF,
    wve     = SF_FORMAT_WVE,
    ogg     = SF_FORMAT_OGG,
    mpc2k   = SF_FORMAT_MPC2K,
    rf64    = SF_FORMAT_RF64,
    mpeg    = SF_FORMAT_MPEG,
}

/// Audio encoding subtypes supported by libsndfile.
enum SubtypeFormat : int
{
    none        = 0,
    pcmS8       = SF_FORMAT_PCM_S8,
    pcm16       = SF_FORMAT_PCM_16,
    pcm24       = SF_FORMAT_PCM_24,
    pcm32       = SF_FORMAT_PCM_32,
    pcmU8       = SF_FORMAT_PCM_U8,
    float32     = SF_FORMAT_FLOAT,
    float64     = SF_FORMAT_DOUBLE,
    ulaw        = SF_FORMAT_ULAW,
    alaw        = SF_FORMAT_ALAW,
    imaAdpcm    = SF_FORMAT_IMA_ADPCM,
    msAdpcm     = SF_FORMAT_MS_ADPCM,
    gsm610      = SF_FORMAT_GSM610,
    voxAdpcm    = SF_FORMAT_VOX_ADPCM,
    nmsAdpcm16  = SF_FORMAT_NMS_ADPCM_16,
    nmsAdpcm24  = SF_FORMAT_NMS_ADPCM_24,
    nmsAdpcm32  = SF_FORMAT_NMS_ADPCM_32,
    g721_32     = SF_FORMAT_G721_32,
    g723_24     = SF_FORMAT_G723_24,
    g723_40     = SF_FORMAT_G723_40,
    dwvw12      = SF_FORMAT_DWVW_12,
    dwvw16      = SF_FORMAT_DWVW_16,
    dwvw24      = SF_FORMAT_DWVW_24,
    dwvwN       = SF_FORMAT_DWVW_N,
    dpcm8       = SF_FORMAT_DPCM_8,
    dpcm16      = SF_FORMAT_DPCM_16,
    vorbis      = SF_FORMAT_VORBIS,
    opus        = SF_FORMAT_OPUS,
    alac16      = SF_FORMAT_ALAC_16,
    alac20      = SF_FORMAT_ALAC_20,
    alac24      = SF_FORMAT_ALAC_24,
    alac32      = SF_FORMAT_ALAC_32,
    mpegLayer1  = SF_FORMAT_MPEG_LAYER_I,
    mpegLayer2  = SF_FORMAT_MPEG_LAYER_II,
    mpegLayer3  = SF_FORMAT_MPEG_LAYER_III,
}

/// Endianness override flags for audio sample storage.
enum Endianness : int
{
    file   = SF_ENDIAN_FILE,
    little = SF_ENDIAN_LITTLE,
    big    = SF_ENDIAN_BIG,
    cpu    = SF_ENDIAN_CPU,
}

/// Combined audio format descriptor (major container + encoding subtype + endianness).
struct Format
{
    /// Underlying libsndfile bitmask (`major | subtype | endianness`).
    int raw = 0;

    /// Construct from a raw libsndfile format integer.
    this(int raw) @safe pure nothrow @nogc
    {
        this.raw = raw;
    }

    /// Construct from strongly typed major format, subtype, and optional endianness.
    this(MajorFormat major, SubtypeFormat subtype, Endianness endianness = Endianness.file) @safe pure nothrow @nogc
    {
        this.raw = cast(int) major | cast(int) subtype | cast(int) endianness;
    }

    /// Major container format component.
    MajorFormat major() const @safe pure nothrow @nogc
    {
        return cast(MajorFormat)(raw & SF_FORMAT_TYPEMASK);
    }

    /// Encoding subtype component.
    SubtypeFormat subtype() const @safe pure nothrow @nogc
    {
        return cast(SubtypeFormat)(raw & SF_FORMAT_SUBMASK);
    }

    /// Endianness component.
    Endianness endianness() const @safe pure nothrow @nogc
    {
        return cast(Endianness)(raw & SF_FORMAT_ENDMASK);
    }

    /// Returns `true` if no format bits are set (`raw == 0`).
    bool isEmpty() const @safe pure nothrow @nogc
    {
        return raw == 0;
    }

    /// Checks whether this format is valid with the given sample rate and channel count.
    bool isValid(int sampleRate, int channels) const @trusted nothrow @nogc
    {
        SF_INFO info;
        info.format = raw;
        info.samplerate = sampleRate;
        info.channels = channels;
        return sf_format_check(&info) != 0;
    }

    /// Queries libsndfile for the human-readable name and extension of the major format.
    FormatInfo majorInfo() const @trusted
    {
        return queryFormatInfo(cast(int) major);
    }

    /// Queries libsndfile for the human-readable name of the subtype format.
    FormatInfo subtypeInfo() const @trusted
    {
        return queryFormatInfo(cast(int) subtype);
    }

    /// Returns a human-readable description such as `"WAV (Microsoft) / Signed 16 bit PCM"`.
    string toString() const @trusted
    {
        if (raw == 0)
            return "None";

        auto maj = majorInfo();
        auto sub = subtypeInfo();
        if (maj.name.length && sub.name.length)
            return maj.name ~ " / " ~ sub.name;
        if (maj.name.length)
            return maj.name;
        if (sub.name.length)
            return sub.name;
        return fmt("0x%08X", raw);
    }

    // Common format presets
    enum Format wavPcm16   = Format(MajorFormat.wav, SubtypeFormat.pcm16);
    enum Format wavPcm24   = Format(MajorFormat.wav, SubtypeFormat.pcm24);
    enum Format wavPcm32   = Format(MajorFormat.wav, SubtypeFormat.pcm32);
    enum Format wavFloat32 = Format(MajorFormat.wav, SubtypeFormat.float32);
    enum Format wavFloat64 = Format(MajorFormat.wav, SubtypeFormat.float64);
    enum Format aiffPcm16  = Format(MajorFormat.aiff, SubtypeFormat.pcm16);
    enum Format flacPcm16  = Format(MajorFormat.flac, SubtypeFormat.pcm16);
    enum Format flacPcm24  = Format(MajorFormat.flac, SubtypeFormat.pcm24);
    enum Format oggVorbis  = Format(MajorFormat.ogg, SubtypeFormat.vorbis);
    enum Format oggOpus    = Format(MajorFormat.ogg, SubtypeFormat.opus);
    enum Format mp3        = Format(MajorFormat.mpeg, SubtypeFormat.mpegLayer3);
}

/// File open mode.
enum OpenMode : int
{
    read      = SFM_READ,
    write     = SFM_WRITE,
    readWrite = SFM_RDWR,
}

/// Seek origin for `SoundFile.seek`.
enum SeekOrigin : int
{
    set     = SF_SEEK_SET,
    current = SF_SEEK_CUR,
    end     = SF_SEEK_END,
}

/// String metadata tags supported by libsndfile.
enum MetadataTag : int
{
    title       = SF_STR_TITLE,
    copyright   = SF_STR_COPYRIGHT,
    software    = SF_STR_SOFTWARE,
    artist      = SF_STR_ARTIST,
    comment     = SF_STR_COMMENT,
    date        = SF_STR_DATE,
    album       = SF_STR_ALBUM,
    license     = SF_STR_LICENSE,
    trackNumber = SF_STR_TRACKNUMBER,
    genre       = SF_STR_GENRE,
}

/// Guaranteed public error codes returned by libsndfile.
enum ErrorCode : int
{
    noError             = SF_ERR_NO_ERROR,
    unrecognisedFormat  = SF_ERR_UNRECOGNISED_FORMAT,
    system              = SF_ERR_SYSTEM,
    malformedFile       = SF_ERR_MALFORMED_FILE,
    unsupportedEncoding = SF_ERR_UNSUPPORTED_ENCODING,
}

/// Channel layout identifiers.
enum ChannelMap : int
{
    invalid            = SF_CHANNEL_MAP_INVALID,
    mono               = SF_CHANNEL_MAP_MONO,
    left               = SF_CHANNEL_MAP_LEFT,
    right              = SF_CHANNEL_MAP_RIGHT,
    center             = SF_CHANNEL_MAP_CENTER,
    frontLeft          = SF_CHANNEL_MAP_FRONT_LEFT,
    frontRight         = SF_CHANNEL_MAP_FRONT_RIGHT,
    frontCenter        = SF_CHANNEL_MAP_FRONT_CENTER,
    rearCenter         = SF_CHANNEL_MAP_REAR_CENTER,
    rearLeft           = SF_CHANNEL_MAP_REAR_LEFT,
    rearRight          = SF_CHANNEL_MAP_REAR_RIGHT,
    lfe                = SF_CHANNEL_MAP_LFE,
    frontLeftOfCenter  = SF_CHANNEL_MAP_FRONT_LEFT_OF_CENTER,
    frontRightOfCenter = SF_CHANNEL_MAP_FRONT_RIGHT_OF_CENTER,
    sideLeft           = SF_CHANNEL_MAP_SIDE_LEFT,
    sideRight          = SF_CHANNEL_MAP_SIDE_RIGHT,
    topCenter          = SF_CHANNEL_MAP_TOP_CENTER,
    topFrontLeft       = SF_CHANNEL_MAP_TOP_FRONT_LEFT,
    topFrontRight      = SF_CHANNEL_MAP_TOP_FRONT_RIGHT,
    topFrontCenter     = SF_CHANNEL_MAP_TOP_FRONT_CENTER,
    topRearLeft        = SF_CHANNEL_MAP_TOP_REAR_LEFT,
    topRearRight       = SF_CHANNEL_MAP_TOP_REAR_RIGHT,
    topRearCenter      = SF_CHANNEL_MAP_TOP_REAR_CENTER,
    ambisonicBW        = SF_CHANNEL_MAP_AMBISONIC_B_W,
    ambisonicBX        = SF_CHANNEL_MAP_AMBISONIC_B_X,
    ambisonicBY        = SF_CHANNEL_MAP_AMBISONIC_B_Y,
    ambisonicBZ        = SF_CHANNEL_MAP_AMBISONIC_B_Z,
}

/// Bitrate mode for lossy encoders (e.g., MP3/Opus).
enum BitrateMode : int
{
    constant = SF_BITRATE_MODE_CONSTANT,
    average  = SF_BITRATE_MODE_AVERAGE,
    variable = SF_BITRATE_MODE_VARIABLE,
}

/// Ambisonic format flags for WAVEX files.
enum AmbisonicMode : int
{
    none    = SF_AMBISONIC_NONE,
    bFormat = SF_AMBISONIC_B_FORMAT,
}

/// Loop modes for instrument/loop metadata.
enum LoopMode : int
{
    none        = SF_LOOP_NONE,
    forward     = SF_LOOP_FORWARD,
    backward    = SF_LOOP_BACKWARD,
    alternating = SF_LOOP_ALTERNATING,
}

/// Typed command identifiers for `SoundFile.command()`.
enum Command : int
{
    getLibVersion            = SFC_GET_LIB_VERSION,
    getLogInfo               = SFC_GET_LOG_INFO,
    getCurrentSfInfo         = SFC_GET_CURRENT_SF_INFO,
    getNormDouble            = SFC_GET_NORM_DOUBLE,
    getNormFloat             = SFC_GET_NORM_FLOAT,
    setNormDouble            = SFC_SET_NORM_DOUBLE,
    setNormFloat             = SFC_SET_NORM_FLOAT,
    setScaleFloatIntRead     = SFC_SET_SCALE_FLOAT_INT_READ,
    setScaleIntFloatWrite    = SFC_SET_SCALE_INT_FLOAT_WRITE,
    getSimpleFormatCount     = SFC_GET_SIMPLE_FORMAT_COUNT,
    getSimpleFormat          = SFC_GET_SIMPLE_FORMAT,
    getFormatInfo            = SFC_GET_FORMAT_INFO,
    getFormatMajorCount      = SFC_GET_FORMAT_MAJOR_COUNT,
    getFormatMajor           = SFC_GET_FORMAT_MAJOR,
    getFormatSubtypeCount    = SFC_GET_FORMAT_SUBTYPE_COUNT,
    getFormatSubtype         = SFC_GET_FORMAT_SUBTYPE,
    calcSignalMax            = SFC_CALC_SIGNAL_MAX,
    calcNormSignalMax        = SFC_CALC_NORM_SIGNAL_MAX,
    calcMaxAllChannels       = SFC_CALC_MAX_ALL_CHANNELS,
    calcNormMaxAllChannels   = SFC_CALC_NORM_MAX_ALL_CHANNELS,
    getSignalMax             = SFC_GET_SIGNAL_MAX,
    getMaxAllChannels        = SFC_GET_MAX_ALL_CHANNELS,
    setAddPeakChunk          = SFC_SET_ADD_PEAK_CHUNK,
    updateHeaderNow          = SFC_UPDATE_HEADER_NOW,
    setUpdateHeaderAuto      = SFC_SET_UPDATE_HEADER_AUTO,
    fileTruncate             = SFC_FILE_TRUNCATE,
    setRawStartOffset        = SFC_SET_RAW_START_OFFSET,
    getEmbedFileInfo         = SFC_GET_EMBED_FILE_INFO,
    setClipping              = SFC_SET_CLIPPING,
    getClipping              = SFC_GET_CLIPPING,
    getCueCount              = SFC_GET_CUE_COUNT,
    getCue                   = SFC_GET_CUE,
    setCue                   = SFC_SET_CUE,
    getInstrument            = SFC_GET_INSTRUMENT,
    setInstrument            = SFC_SET_INSTRUMENT,
    getLoopInfo              = SFC_GET_LOOP_INFO,
    getBroadcastInfo         = SFC_GET_BROADCAST_INFO,
    setBroadcastInfo         = SFC_SET_BROADCAST_INFO,
    getChannelMapInfo        = SFC_GET_CHANNEL_MAP_INFO,
    setChannelMapInfo        = SFC_SET_CHANNEL_MAP_INFO,
    rawDataNeedsEndswap      = SFC_RAW_DATA_NEEDS_ENDSWAP,
    wavexSetAmbisonic        = SFC_WAVEX_SET_AMBISONIC,
    wavexGetAmbisonic        = SFC_WAVEX_GET_AMBISONIC,
    rf64AutoDowngrade        = SFC_RF64_AUTO_DOWNGRADE,
    setVbrEncodingQuality    = SFC_SET_VBR_ENCODING_QUALITY,
    setCompressionLevel      = SFC_SET_COMPRESSION_LEVEL,
    setOggPageLatencyMs      = SFC_SET_OGG_PAGE_LATENCY_MS,
    setOggPageLatency        = SFC_SET_OGG_PAGE_LATENCY,
    getOggStreamSerialNo     = SFC_GET_OGG_STREAM_SERIALNO,
    getBitrateMode           = SFC_GET_BITRATE_MODE,
    setBitrateMode           = SFC_SET_BITRATE_MODE,
    setCartInfo              = SFC_SET_CART_INFO,
    getCartInfo              = SFC_GET_CART_INFO,
    setOriginalSampleRate    = SFC_SET_ORIGINAL_SAMPLERATE,
    getOriginalSampleRate    = SFC_GET_ORIGINAL_SAMPLERATE,
}

/// Idiomatic D representation of `SF_INFO`.
struct AudioInfo
{
    /// Number of multi-channel frames in the audio file.
    long frames = 0;
    /// Sample rate in Hz.
    int sampleRate = 0;
    /// Number of interleaved audio channels.
    int channels = 0;
    /// Container and sample encoding format.
    Format format;
    /// Number of sections in the file.
    int sections = 0;
    /// Whether the file supports seeking.
    bool seekable = false;

    /// Construct an `AudioInfo` suitable for opening a file for writing (or reading RAW audio).
    this(Format format, int sampleRate, int channels) @safe pure nothrow @nogc
    {
        this.format = format;
        this.sampleRate = sampleRate;
        this.channels = channels;
    }

    /// Total number of individual samples across all channels (`frames * channels`).
    long totalSamples() const @safe pure nothrow @nogc
    {
        return frames * channels;
    }

    /// Total duration in seconds, or `0.0` if `sampleRate <= 0`.
    double durationSeconds() const @safe pure nothrow @nogc
    {
        if (sampleRate <= 0 || frames <= 0)
            return 0.0;
        return cast(double) frames / cast(double) sampleRate;
    }

    /// Total duration as a `core.time.Duration`.
    Duration duration() const @safe pure nothrow @nogc
    {
        if (sampleRate <= 0 || frames <= 0)
            return Duration.zero;
        // 1 second = 10_000_000 hnsecs (100-nanosecond ticks)
        const double ticks = (cast(double) frames * 10_000_000.0) / cast(double) sampleRate;
        return hnsecs(cast(long)(ticks + 0.5));
    }

    /// Validates that `format`, `sampleRate`, and `channels` form a valid libsndfile configuration.
    bool isValid() const @trusted nothrow @nogc
    {
        auto raw = toRaw();
        return sf_format_check(&raw) != 0;
    }

    /// Converts to the C `SF_INFO` struct.
    SF_INFO toRaw() const @safe pure nothrow @nogc
    {
        SF_INFO raw;
        raw.frames = frames;
        raw.samplerate = sampleRate;
        raw.channels = channels;
        raw.format = format.raw;
        raw.sections = sections;
        raw.seekable = seekable ? SF_TRUE : SF_FALSE;
        return raw;
    }

    /// Converts from a C `SF_INFO` struct.
    static AudioInfo fromRaw(const ref SF_INFO raw) @safe pure nothrow @nogc
    {
        AudioInfo info;
        info.frames = raw.frames;
        info.sampleRate = raw.samplerate;
        info.channels = raw.channels;
        info.format = Format(raw.format);
        info.sections = raw.sections;
        info.seekable = raw.seekable != 0;
        return info;
    }

    /// Human-readable summary of this audio stream's parameters.
    string toString() const @trusted
    {
        return fmt(
            "AudioInfo(%s, %d Hz, %d ch, %d frames, %.3fs, seekable=%s)",
            format.toString(), sampleRate, channels, frames, durationSeconds(), seekable
        );
    }
}

/// Format description returned by libsndfile format-query commands.
struct FormatInfo
{
    int format;
    string name;
    string extension;
}

/// Embedded audio file location inside a larger container.
struct EmbedFileInfo
{
    long offset;
    long length;
}

/// A RIFF/IFF metadata chunk retrieved from or written to a sound file.
struct Chunk
{
    ubyte[] id;
    ubyte[] data;

    /// Interprets `id` as a UTF-8/ASCII string (e.g. `"INFO"`, `"LIST"`, `"bext"`).
    string idString() const @trusted pure nothrow
    {
        return cast(string) id;
    }
}

package FormatInfo queryFormatInfo(int formatCode) @trusted
{
    SF_FORMAT_INFO info;
    info.format = formatCode;
    if (sf_command(null, SFC_GET_FORMAT_INFO, &info, cast(int) SF_FORMAT_INFO.sizeof) != 0)
        return FormatInfo(formatCode, null, null);

    return FormatInfo(
        info.format,
        info.name ? info.name.fromStringz.idup : null,
        info.extension ? info.extension.fromStringz.idup : null
    );
}
