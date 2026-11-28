/**
 * Idiomatic RAII wrapper (`SoundFile`) around libsndfile's `SNDFILE*` handle.
 *
 * `SoundFile` is a reference-counted value type (similar to `std.stdio.File`
 * and libsndfile's C++ `SndfileHandle`) that deterministically closes the
 * underlying handle when the last reference leaves scope.
 */
module sndfile.file;

import core.time : Duration;
import sndfile.c;
import sndfile.types;
import sndfile.virtualio;
import std.array : Appender;
import std.conv : text;
import std.string : fromStringz, toStringz;
import std.traits : EnumMembers;

version (Windows)
    import std.utf : toUTF16z;

/**
 * Reference-counted RAII handle to an open libsndfile audio stream.
 *
 * Supports reading/writing interleaved PCM/floating-point samples via D slices,
 * lazy frame-chunk iteration (`byFrames`), metadata tags, RIFF/IFF chunks,
 * seeking, `sf_command` helpers, and Virtual I/O.
 */
struct SoundFile
{
    private struct Payload
    {
        SNDFILE* handle;
        SF_INFO info;
        VirtualIO vio;
        SF_VIRTUAL_IO vioTable;
        ubyte[][] pinnedChunks;
        uint refCount = 1;
    }

    private Payload* _p;

    // ------------------------------------------------------------------------
    // Construction & Lifetime
    // ------------------------------------------------------------------------

    /// Opens an audio file at `path` (automatically using Unicode wide-char API on Windows).
    this(string path, OpenMode mode = OpenMode.read)
    {
        this = open(path, mode);
    }

    /// Opens an audio file at `path` with explicit `AudioInfo` (required for `OpenMode.write` or RAW input).
    this(string path, OpenMode mode, AudioInfo info)
    {
        this = open(path, mode, info);
    }

    /// Copy constructor (increments the shared reference count).
    this(ref return scope SoundFile rhs) @safe pure nothrow @nogc
    {
        _p = rhs._p;
        if (_p !is null)
            ++_p.refCount;
    }

    /// Destructor (closes the underlying `SNDFILE*` when the last reference is destroyed).
    ~this() @trusted nothrow @nogc
    {
        release();
    }

    private void release() @trusted nothrow @nogc
    {
        if (_p is null)
            return;

        if (--_p.refCount == 0)
        {
            if (_p.handle !is null)
            {
                sf_close(_p.handle);
                _p.handle = null;
            }
            _p.vio = null;
            _p.pinnedChunks = null;
        }
        _p = null;
    }

    // ------------------------------------------------------------------------
    // Static Factories
    // ------------------------------------------------------------------------

    /// Opens an audio file at `path` for reading (or read/write of an existing file).
    static SoundFile open(string path, OpenMode mode = OpenMode.read)
    {
        AudioInfo emptyInfo;
        return open(path, mode, emptyInfo);
    }

    /// Opens an audio file at `path` with explicit `AudioInfo`.
    static SoundFile open(string path, OpenMode mode, AudioInfo info)
    {
        auto rawInfo = info.toRaw();
        SNDFILE* handle;
        version (Windows)
        {
            handle = sf_wchar_open(path.toUTF16z, cast(int) mode, &rawInfo);
        }
        else
        {
            handle = sf_open(path.toStringz, cast(int) mode, &rawInfo);
        }

        if (handle is null)
            throwLastError(null, "Failed to open '" ~ path ~ "'");

        return fromRaw(handle, rawInfo);
    }

    /// Convenience factory for creating a new audio file for writing.
    static SoundFile create(string path, Format format, int sampleRate, int channels)
    {
        return open(path, OpenMode.write, AudioInfo(format, sampleRate, channels));
    }

    /// Opens an audio file from an existing OS file descriptor.
    static SoundFile openFd(int fd, OpenMode mode = OpenMode.read, bool closeDesc = false)
    {
        AudioInfo emptyInfo;
        return openFd(fd, mode, emptyInfo, closeDesc);
    }

    /// Opens an audio file from an existing OS file descriptor with explicit `AudioInfo`.
    static SoundFile openFd(int fd, OpenMode mode, AudioInfo info, bool closeDesc = false)
    {
        if (fd < 0)
            throw new SoundFileException("Invalid file descriptor", SF_ERR_SYSTEM);

        auto rawInfo = info.toRaw();
        auto handle = sf_open_fd(fd, cast(int) mode, &rawInfo, closeDesc ? SF_TRUE : SF_FALSE);
        if (handle is null)
            throwLastError(null, "Failed to open file descriptor");

        return fromRaw(handle, rawInfo);
    }

    /// Opens an audio stream backed by a `VirtualIO` implementation.
    static SoundFile openVirtual(VirtualIO vio, OpenMode mode = OpenMode.read)
    {
        AudioInfo emptyInfo;
        return openVirtual(vio, mode, emptyInfo);
    }

    /// Opens an audio stream backed by a `VirtualIO` implementation with explicit `AudioInfo`.
    static SoundFile openVirtual(VirtualIO vio, OpenMode mode, AudioInfo info)
    {
        if (vio is null)
            throw new SoundFileException("VirtualIO instance must not be null", SF_ERR_SYSTEM);

        auto p = new Payload;
        p.info = info.toRaw();
        p.vio = vio;
        p.vioTable = makeVirtualIOTable();
        p.refCount = 1;

        p.handle = sf_open_virtual(&p.vioTable, cast(int) mode, &p.info, cast(void*) vio);
        if (p.handle is null)
            throwLastError(null, "Failed to open virtual audio stream");

        SoundFile sf;
        sf._p = p;
        return sf;
    }

    /// Convenience factory to open an audio file directly from an in-memory byte slice.
    static SoundFile openMemory(const(ubyte)[] data)
    {
        return openVirtual(new MemoryBuffer(data, false), OpenMode.read);
    }

    /// Wraps an already-opened C `SNDFILE*` handle, taking ownership of it.
    static SoundFile fromRaw(SNDFILE* handle, SF_INFO info)
    {
        if (handle is null)
            throw new SoundFileException("Cannot wrap null SNDFILE handle", SF_ERR_SYSTEM);

        auto p = new Payload;
        p.handle = handle;
        p.info = info;
        p.refCount = 1;

        SoundFile sf;
        sf._p = p;
        return sf;
    }

    // ------------------------------------------------------------------------
    // Handle State & Ownership
    // ------------------------------------------------------------------------

    /// Returns `true` if this handle refers to an open libsndfile stream.
    bool isOpen() const @safe pure nothrow @nogc
    {
        return _p !is null && _p.handle !is null;
    }

    /// Boolean conversion; evaluates to `isOpen()`.
    bool opCast(T : bool)() const @safe pure nothrow @nogc
    {
        return isOpen();
    }

    /// Equality compares whether two `SoundFile` instances share the same underlying handle.
    bool opEquals(const ref SoundFile rhs) const @safe pure nothrow @nogc
    {
        return _p is rhs._p;
    }

    /// Current reference count (0 if closed).
    uint refCount() const @safe pure nothrow @nogc
    {
        return _p is null ? 0 : _p.refCount;
    }

    /// Returns the underlying `SNDFILE*` handle without transferring ownership.
    SNDFILE* rawHandle() @safe pure nothrow @nogc
    {
        return _p is null ? null : _p.handle;
    }

    /**
     * Releases ownership of the underlying `SNDFILE*` handle and returns it.
     *
     * Only succeeds when `refCount == 1`; otherwise returns `null` and leaves
     * this `SoundFile` unchanged (matching `SndfileHandle::takeOwnership`).
     */
    SNDFILE* takeOwnership() @safe pure nothrow @nogc
    {
        if (_p is null || _p.refCount != 1)
            return null;

        auto h = _p.handle;
        _p.handle = null;
        _p.refCount = 0;
        _p = null;
        return h;
    }

    /**
     * Detaches this reference and closes the underlying handle if this was the
     * last reference, throwing `SoundFileException` if `sf_close` fails.
     */
    void close()
    {
        if (_p is null)
            return;

        auto p = _p;
        _p = null;

        if (--p.refCount == 0)
        {
            auto h = p.handle;
            p.handle = null;
            p.vio = null;
            p.pinnedChunks = null;

            if (h !is null)
            {
                const int err = sf_close(h);
                if (err != SF_ERR_NO_ERROR)
                {
                    auto msg = sf_error_number(err);
                    throw new SoundFileException(
                        msg ? "sf_close failed: " ~ msg.fromStringz.idup : "sf_close failed",
                        err
                    );
                }
            }
        }
    }

    /// Flushes written audio data to disk (no-op for read-only handles).
    void writeSync()
    {
        enforceOpen();
        sf_write_sync(_p.handle);
    }

    // ------------------------------------------------------------------------
    // Stream Properties
    // ------------------------------------------------------------------------

    /// Cached `AudioInfo` populated when the file was opened.
    AudioInfo info() const @safe pure nothrow @nogc
    {
        return _p is null ? AudioInfo.init : AudioInfo.fromRaw(_p.info);
    }

    /// Refreshes and returns the live `AudioInfo` via `SFC_GET_CURRENT_SF_INFO`.
    AudioInfo currentInfo()
    {
        enforceOpen();
        SF_INFO raw;
        if (sf_command(_p.handle, SFC_GET_CURRENT_SF_INFO, &raw, cast(int) SF_INFO.sizeof) != 0)
            return info();
        return AudioInfo.fromRaw(raw);
    }

    /// Number of multi-channel frames in the file.
    long frames() const @safe pure nothrow @nogc
    {
        return _p is null ? 0 : _p.info.frames;
    }

    /// Sample rate in Hz.
    int sampleRate() const @safe pure nothrow @nogc
    {
        return _p is null ? 0 : _p.info.samplerate;
    }

    /// Number of audio channels.
    int channels() const @safe pure nothrow @nogc
    {
        return _p is null ? 0 : _p.info.channels;
    }

    /// Combined format descriptor.
    Format format() const @safe pure nothrow @nogc
    {
        return _p is null ? Format.init : Format(_p.info.format);
    }

    /// Number of sections in the file.
    int sections() const @safe pure nothrow @nogc
    {
        return _p is null ? 0 : _p.info.sections;
    }

    /// Whether seeking is supported on this stream.
    bool seekable() const @safe pure nothrow @nogc
    {
        return _p !is null && _p.info.seekable != 0;
    }

    /// Duration of the file in seconds.
    double durationSeconds() const @safe pure nothrow @nogc
    {
        return info().durationSeconds();
    }

    /// Duration of the file as a `core.time.Duration`.
    Duration duration() const @safe pure nothrow @nogc
    {
        return info().duration();
    }

    /// Current byterate in bytes/second, or `-1` if unknown.
    int currentByterate()
    {
        enforceOpen();
        return sf_current_byterate(_p.handle);
    }

    /// Current libsndfile error code for this handle.
    int errorCode() @trusted nothrow @nogc
    {
        return sf_error(_p is null ? null : _p.handle);
    }

    /// Human-readable libsndfile error message for this handle.
    string errorString() @trusted
    {
        auto s = sf_strerror(_p is null ? null : _p.handle);
        return s ? s.fromStringz.idup : null;
    }

    // ------------------------------------------------------------------------
    // Reading & Writing Samples
    // ------------------------------------------------------------------------

    /**
     * Reads up to `buffer.length` individual samples (items) into `buffer`.
     *
     * Returns the filled sub-slice `buffer[0 .. itemsRead]`. An empty slice
     * indicates end-of-file.
     */
    T[] read(T)(T[] buffer) if (isSampleType!T)
    {
        enforceOpen();
        if (buffer.length == 0)
            return buffer[0 .. 0];

        const long n = sfReadItems(_p.handle, buffer.ptr, cast(sf_count_t) buffer.length);
        if (n < 0)
            throwLastError(_p.handle, "Failed to read audio samples");

        return buffer[0 .. cast(size_t) n];
    }

    /**
     * Reads whole multi-channel frames into `buffer` (up to `buffer.length / channels` frames).
     *
     * Returns the filled sub-slice `buffer[0 .. framesRead * channels]`.
     */
    T[] readFrames(T)(T[] buffer) if (isSampleType!T)
    {
        enforceOpen();
        const int ch = _p.info.channels;
        if (buffer.length == 0 || ch <= 0)
            return buffer[0 .. 0];

        const sf_count_t maxFrames = cast(sf_count_t)(buffer.length / cast(size_t) ch);
        if (maxFrames == 0)
            return buffer[0 .. 0];

        const long framesRead = sfReadFrames(_p.handle, buffer.ptr, maxFrames);
        if (framesRead < 0)
            throwLastError(_p.handle, "Failed to read audio frames");

        return buffer[0 .. cast(size_t) framesRead * cast(size_t) ch];
    }

    /**
     * Reads all remaining frames from the current stream position to EOF into
     * a newly allocated slice of interleaved samples.
     */
    T[] readAll(T)() if (isSampleType!T)
    {
        enforceOpen();
        const int ch = _p.info.channels;
        if (ch <= 0)
            return null;

        Appender!(T[]) result;

        // Pre-reserve when we know the remaining frame count.
        if (_p.info.seekable && _p.info.frames > 0)
        {
            const long pos = sf_seek(_p.handle, 0, SF_SEEK_CUR);
            if (pos >= 0 && pos < _p.info.frames)
                result.reserve(cast(size_t)(_p.info.frames - pos) * cast(size_t) ch);
        }

        enum size_t chunkFrames = 4096;
        auto buf = new T[chunkFrames * cast(size_t) ch];
        while (true)
        {
            auto slice = readFrames(buf);
            if (slice.length == 0)
                break;
            result.put(slice);
        }

        return result.data;
    }

    /**
     * Writes individual interleaved samples (items) to the file.
     *
     * Returns the number of items written.
     */
    long write(T)(const(T)[] samples) if (isSampleType!T)
    {
        enforceOpen();
        if (samples.length == 0)
            return 0;

        const long n = sfWriteItems(_p.handle, samples.ptr, cast(sf_count_t) samples.length);
        if (n < 0)
            throwLastError(_p.handle, "Failed to write audio samples");
        return n;
    }

    /**
     * Writes whole multi-channel frames to the file.
     *
     * `samples.length` must be a multiple of `channels`. Returns the number of
     * frames written.
     */
    long writeFrames(T)(const(T)[] samples) if (isSampleType!T)
    {
        enforceOpen();
        const int ch = _p.info.channels;
        if (ch <= 0)
            throw new SoundFileException("Invalid channel count", SF_ERR_SYSTEM);
        if (samples.length % cast(size_t) ch != 0)
            throw new SoundFileException(
                text("Sample slice length (", samples.length, ") is not a multiple of channel count (", ch, ")"),
                SF_ERR_SYSTEM
            );
        if (samples.length == 0)
            return 0;

        const sf_count_t frameCount = cast(sf_count_t)(samples.length / cast(size_t) ch);
        const long n = sfWriteFrames(_p.handle, samples.ptr, frameCount);
        if (n < 0)
            throwLastError(_p.handle, "Failed to write audio frames");
        return n;
    }

    /// Reads up to `buffer.length` raw bytes, returning the filled sub-slice.
    ubyte[] readRaw(ubyte[] buffer)
    {
        enforceOpen();
        if (buffer.length == 0)
            return buffer[0 .. 0];

        const long n = sf_read_raw(_p.handle, buffer.ptr, cast(sf_count_t) buffer.length);
        if (n < 0)
            throwLastError(_p.handle, "Failed to read raw bytes");

        return buffer[0 .. cast(size_t) n];
    }

    /// Writes raw bytes to the file, returning the number of bytes written.
    long writeRaw(const(ubyte)[] data)
    {
        enforceOpen();
        if (data.length == 0)
            return 0;

        const long n = sf_write_raw(_p.handle, data.ptr, cast(sf_count_t) data.length);
        if (n < 0)
            throwLastError(_p.handle, "Failed to write raw bytes");

        return n;
    }

    /**
     * Returns an InputRange that lazily reads the audio stream in chunks of up
     * to `chunkFrames` multi-channel frames.
     *
     * Note: Like `std.stdio.File.byChunk`, the yielded slice reuses an internal
     * buffer across iterations. Duplicate it (`.dup`) if you need to keep it.
     */
    FrameRange!T byFrames(T)(size_t chunkFrames = 4096) if (isSampleType!T)
    {
        enforceOpen();
        return FrameRange!T(this, chunkFrames);
    }

    // ------------------------------------------------------------------------
    // Seeking
    // ------------------------------------------------------------------------

    /// Seeks to `frames` relative to `origin`, returning the new frame offset from start.
    long seek(long frames, SeekOrigin origin = SeekOrigin.set)
    {
        enforceOpen();
        const long pos = sf_seek(_p.handle, frames, cast(int) origin);
        if (pos < 0)
            throwLastError(_p.handle, "Seek failed");
        return pos;
    }

    /**
     * Seeks the read or write pointer independently on a file opened with
     * `OpenMode.readWrite`.
     */
    long seek(long frames, SeekOrigin origin, OpenMode pointer)
    {
        enforceOpen();
        const long pos = sf_seek(_p.handle, frames, cast(int) origin | cast(int) pointer);
        if (pos < 0)
            throwLastError(_p.handle, "Seek failed");
        return pos;
    }

    /// Returns the current frame position from the start of the audio data.
    long tell()
    {
        enforceOpen();
        const long pos = sf_seek(_p.handle, 0, SF_SEEK_CUR);
        if (pos < 0)
            throwLastError(_p.handle, "Tell failed");
        return pos;
    }

    /// Seeks back to the first frame (`seek(0, SeekOrigin.set)`).
    void rewind()
    {
        seek(0, SeekOrigin.set);
    }

    // ------------------------------------------------------------------------
    // String Metadata
    // ------------------------------------------------------------------------

    /// Retrieves a string metadata tag, or `null` if not present.
    string getString(MetadataTag tag)
    {
        enforceOpen();
        auto s = sf_get_string(_p.handle, cast(int) tag);
        return s ? s.fromStringz.idup : null;
    }

    /// Sets a string metadata tag on a writable file.
    void setString(MetadataTag tag, string value)
    {
        enforceOpen();
        const int err = sf_set_string(_p.handle, cast(int) tag, value.toStringz);
        if (err != SF_ERR_NO_ERROR)
            throwLastError(_p.handle, "Failed to set string metadata");
    }

    /// Returns all present metadata tags as an associative array.
    string[MetadataTag] allStrings()
    {
        enforceOpen();
        string[MetadataTag] result;
        static foreach (tag; EnumMembers!MetadataTag)
        {
            if (auto val = getString(tag))
                result[tag] = val;
        }
        return result;
    }

    /// Convenience indexing for reading metadata tags: `sf[MetadataTag.title]`.
    string opIndex(MetadataTag tag)
    {
        return getString(tag);
    }

    /// Convenience indexing for writing metadata tags: `sf[MetadataTag.title] = "Song"`.
    void opIndexAssign(string value, MetadataTag tag)
    {
        setString(tag, value);
    }

    // ------------------------------------------------------------------------
    // Typed `sf_command` Helpers
    // ------------------------------------------------------------------------

    /// Low-level escape hatch to invoke any `sf_command` directly.
    int command(Command cmd, void* data = null, int dataSize = 0)
    {
        enforceOpen();
        return sf_command(_p.handle, cast(int) cmd, data, dataSize);
    }

    /// Retrieves libsndfile's internal diagnostic log for this file.
    string logInfo()
    {
        enforceOpen();
        char[4096] buf = 0;
        const int len = sf_command(_p.handle, SFC_GET_LOG_INFO, buf.ptr, cast(int) buf.length);
        if (len <= 0)
            return null;
        return buf.ptr.fromStringz.idup;
    }

    /// Gets or sets float normalization (`SFC_GET_NORM_FLOAT` / `SFC_SET_NORM_FLOAT`).
    bool normFloat()
    {
        enforceOpen();
        return sf_command(_p.handle, SFC_GET_NORM_FLOAT, null, 0) != SF_FALSE;
    }

    /// Ditto.
    void normFloat(bool enable)
    {
        enforceOpen();
        sf_command(_p.handle, SFC_SET_NORM_FLOAT, null, enable ? SF_TRUE : SF_FALSE);
    }

    /// Gets or sets double normalization (`SFC_GET_NORM_DOUBLE` / `SFC_SET_NORM_DOUBLE`).
    bool normDouble()
    {
        enforceOpen();
        return sf_command(_p.handle, SFC_GET_NORM_DOUBLE, null, 0) != SF_FALSE;
    }

    /// Ditto.
    void normDouble(bool enable)
    {
        enforceOpen();
        sf_command(_p.handle, SFC_SET_NORM_DOUBLE, null, enable ? SF_TRUE : SF_FALSE);
    }

    /// Controls automatic clipping when converting float/double to integer formats.
    bool clipping()
    {
        enforceOpen();
        return sf_command(_p.handle, SFC_GET_CLIPPING, null, 0) != SF_FALSE;
    }

    /// Ditto.
    void clipping(bool enable)
    {
        enforceOpen();
        sf_command(_p.handle, SFC_SET_CLIPPING, null, enable ? SF_TRUE : SF_FALSE);
    }

    /// Sets scaling behavior when reading floating-point files as integers.
    void setScaleFloatIntRead(bool enable)
    {
        enforceOpen();
        sf_command(_p.handle, SFC_SET_SCALE_FLOAT_INT_READ, null, enable ? SF_TRUE : SF_FALSE);
    }

    /// Sets scaling behavior when writing integer samples to floating-point files.
    void setScaleIntFloatWrite(bool enable)
    {
        enforceOpen();
        sf_command(_p.handle, SFC_SET_SCALE_INT_FLOAT_WRITE, null, enable ? SF_TRUE : SF_FALSE);
    }

    /// Calculates the maximum absolute sample value across the entire file.
    double calcSignalMax()
    {
        enforceOpen();
        double peak = 0;
        if (sf_command(_p.handle, SFC_CALC_SIGNAL_MAX, &peak, cast(int) double.sizeof) != 0)
            throwLastError(_p.handle, "Failed to calculate signal max");
        return peak;
    }

    /// Calculates the normalized maximum absolute sample value (`0.0 .. 1.0+`) across the file.
    double calcNormSignalMax()
    {
        enforceOpen();
        double peak = 0;
        if (sf_command(_p.handle, SFC_CALC_NORM_SIGNAL_MAX, &peak, cast(int) double.sizeof) != 0)
            throwLastError(_p.handle, "Failed to calculate normalized signal max");
        return peak;
    }

    /// Calculates the peak value for every channel.
    double[] calcMaxAllChannels()
    {
        enforceOpen();
        auto peaks = new double[_p.info.channels];
        if (sf_command(_p.handle, SFC_CALC_MAX_ALL_CHANNELS, peaks.ptr, cast(int)(peaks.length * double.sizeof)) != 0)
            throwLastError(_p.handle, "Failed to calculate per-channel signal max");
        return peaks;
    }

    /// Calculates the normalized peak value for every channel.
    double[] calcNormMaxAllChannels()
    {
        enforceOpen();
        auto peaks = new double[_p.info.channels];
        if (sf_command(_p.handle, SFC_CALC_NORM_MAX_ALL_CHANNELS, peaks.ptr, cast(int)(peaks.length * double.sizeof)) != 0)
            throwLastError(_p.handle, "Failed to calculate per-channel normalized signal max");
        return peaks;
    }

    /// Reads the stored PEAK chunk value from the header, returning `true` if present.
    bool getSignalMax(out double peak)
    {
        enforceOpen();
        return sf_command(_p.handle, SFC_GET_SIGNAL_MAX, &peak, cast(int) double.sizeof) == SF_TRUE;
    }

    /// Reads stored per-channel PEAK chunk values from the header, returning `true` if present.
    bool getMaxAllChannels(double[] peaks)
    {
        enforceOpen();
        if (peaks.length < cast(size_t) _p.info.channels)
            throw new SoundFileException("Peaks buffer is smaller than channel count", SF_ERR_SYSTEM);
        return sf_command(_p.handle, SFC_GET_MAX_ALL_CHANNELS, peaks.ptr, cast(int)(_p.info.channels * double.sizeof)) == SF_TRUE;
    }

    /// Enables or disables writing a PEAK chunk on WAV/AIFF files.
    void setAddPeakChunk(bool enable)
    {
        enforceOpen();
        sf_command(_p.handle, SFC_SET_ADD_PEAK_CHUNK, null, enable ? SF_TRUE : SF_FALSE);
    }

    /// Forces an immediate header update on a writable file.
    void updateHeaderNow()
    {
        enforceOpen();
        sf_command(_p.handle, SFC_UPDATE_HEADER_NOW, null, 0);
    }

    /// Enables or disables automatic header updates after every write call.
    void setUpdateHeaderAuto(bool enable)
    {
        enforceOpen();
        sf_command(_p.handle, SFC_SET_UPDATE_HEADER_AUTO, null, enable ? SF_TRUE : SF_FALSE);
    }

    /// Truncates a writable file to `frames` multi-channel frames.
    void truncate(long frames)
    {
        enforceOpen();
        sf_count_t count = frames;
        if (sf_command(_p.handle, SFC_FILE_TRUNCATE, &count, cast(int) sf_count_t.sizeof) != 0)
            throwLastError(_p.handle, "Failed to truncate file");
    }

    /// Changes the byte offset where raw audio data starts (RAW format only).
    void setRawStartOffset(long offset)
    {
        enforceOpen();
        sf_count_t off = offset;
        if (sf_command(_p.handle, SFC_SET_RAW_START_OFFSET, &off, cast(int) sf_count_t.sizeof) != 0)
            throwLastError(_p.handle, "Failed to set raw start offset");
    }

    /// Sets VBR encoding quality in `[0.0, 1.0]` (e.g. for Ogg Vorbis / MP3).
    void setVbrEncodingQuality(double quality)
    {
        enforceOpen();
        double q = quality;
        if (sf_command(_p.handle, SFC_SET_VBR_ENCODING_QUALITY, &q, cast(int) double.sizeof) != SF_TRUE)
            throwLastError(_p.handle, "Failed to set VBR encoding quality");
    }

    /// Sets compression level in `[0.0, 1.0]` (e.g. for FLAC / Vorbis / MP3).
    void setCompressionLevel(double level)
    {
        enforceOpen();
        double lvl = level;
        if (sf_command(_p.handle, SFC_SET_COMPRESSION_LEVEL, &lvl, cast(int) double.sizeof) != SF_TRUE)
            throwLastError(_p.handle, "Failed to set compression level");
    }

    /// Gets or sets the bitrate mode (e.g. for MP3/Opus).
    BitrateMode bitrateMode()
    {
        enforceOpen();
        const int mode = sf_command(_p.handle, SFC_GET_BITRATE_MODE, null, 0);
        if (mode < 0)
            throwLastError(_p.handle, "Failed to get bitrate mode");
        return cast(BitrateMode) mode;
    }

    /// Ditto.
    void bitrateMode(BitrateMode mode)
    {
        enforceOpen();
        int m = cast(int) mode;
        if (sf_command(_p.handle, SFC_SET_BITRATE_MODE, &m, cast(int) int.sizeof) != 0)
            throwLastError(_p.handle, "Failed to set bitrate mode");
    }

    /// Gets or sets the original sample rate metadata (e.g. for Opus).
    int originalSampleRate()
    {
        enforceOpen();
        int rate = 0;
        if (sf_command(_p.handle, SFC_GET_ORIGINAL_SAMPLERATE, &rate, cast(int) int.sizeof) != SF_TRUE)
            throwLastError(_p.handle, "Failed to get original sample rate");
        return rate;
    }

    /// Ditto.
    void originalSampleRate(int rate)
    {
        enforceOpen();
        int r = rate;
        if (sf_command(_p.handle, SFC_SET_ORIGINAL_SAMPLERATE, &r, cast(int) int.sizeof) != SF_TRUE)
            throwLastError(_p.handle, "Failed to set original sample rate");
    }

    /// Gets the channel layout map, or `null` if unavailable for this file.
    ChannelMap[] channelMap()
    {
        enforceOpen();
        auto map = new ChannelMap[_p.info.channels];
        if (sf_command(_p.handle, SFC_GET_CHANNEL_MAP_INFO, map.ptr, cast(int)(map.length * int.sizeof)) != SF_TRUE)
            return null;
        return map;
    }

    /// Sets the channel layout map (must have length equal to `channels`).
    void channelMap(const(ChannelMap)[] map)
    {
        enforceOpen();
        if (map.length != cast(size_t) _p.info.channels)
            throw new SoundFileException("Channel map length must match channel count", SF_ERR_SYSTEM);
        if (sf_command(_p.handle, SFC_SET_CHANNEL_MAP_INFO, cast(void*) map.ptr, cast(int)(map.length * int.sizeof)) != SF_TRUE)
            throwLastError(_p.handle, "Failed to set channel map");
    }

    /// Gets or sets WAVEX ambisonic mode.
    AmbisonicMode ambisonic()
    {
        enforceOpen();
        return cast(AmbisonicMode) sf_command(_p.handle, SFC_WAVEX_GET_AMBISONIC, null, 0);
    }

    /// Ditto.
    void ambisonic(AmbisonicMode mode)
    {
        enforceOpen();
        if (sf_command(_p.handle, SFC_WAVEX_SET_AMBISONIC, null, cast(int) mode) == 0)
            throwLastError(_p.handle, "Failed to set ambisonic mode");
    }

    /// Controls automatic RF64-to-WAV downgrade on close for files < 4 GB.
    void setRf64AutoDowngrade(bool enable)
    {
        enforceOpen();
        sf_command(_p.handle, SFC_RF64_AUTO_DOWNGRADE, null, enable ? SF_TRUE : SF_FALSE);
    }

    /// Returns `true` if raw data requires endianness byte-swapping.
    bool rawDataNeedsEndswap()
    {
        enforceOpen();
        return sf_command(_p.handle, SFC_RAW_DATA_NEEDS_ENDSWAP, null, 0) != SF_FALSE;
    }

    /// Returns the Ogg stream serial number.
    uint oggStreamSerialNo()
    {
        enforceOpen();
        uint serial = 0;
        if (sf_command(_p.handle, SFC_GET_OGG_STREAM_SERIALNO, &serial, cast(int) uint.sizeof) != SF_TRUE)
            throwLastError(_p.handle, "Failed to get Ogg stream serial number");
        return serial;
    }

    /// Sets the Ogg page latency in milliseconds (for Ogg Opus encoding).
    void setOggPageLatencyMs(double latencyMs)
    {
        enforceOpen();
        double val = latencyMs;
        if (sf_command(_p.handle, SFC_SET_OGG_PAGE_LATENCY_MS, &val, cast(int) double.sizeof) != 0)
            throwLastError(_p.handle, "Failed to set Ogg page latency");
    }

    /// Retrieves embedded file offset/length if present.
    bool getEmbedFileInfo(out EmbedFileInfo result)
    {
        enforceOpen();
        SF_EMBED_FILE_INFO raw;
        if (sf_command(_p.handle, SFC_GET_EMBED_FILE_INFO, &raw, cast(int) SF_EMBED_FILE_INFO.sizeof) != 0)
            return false;
        result = EmbedFileInfo(raw.offset, raw.length);
        return true;
    }

    /// Retrieves EBU Broadcast WAVE (`bext`) chunk info if present.
    bool getBroadcastInfo(out SF_BROADCAST_INFO binfo)
    {
        enforceOpen();
        return sf_command(_p.handle, SFC_GET_BROADCAST_INFO, &binfo, cast(int) SF_BROADCAST_INFO.sizeof) == SF_TRUE;
    }

    /// Sets EBU Broadcast WAVE (`bext`) chunk info on a writable file.
    void setBroadcastInfo(const ref SF_BROADCAST_INFO binfo)
    {
        enforceOpen();
        if (sf_command(_p.handle, SFC_SET_BROADCAST_INFO, cast(void*) &binfo, cast(int) SF_BROADCAST_INFO.sizeof) != SF_TRUE)
            throwLastError(_p.handle, "Failed to set broadcast info");
    }

    /// Retrieves Cart chunk info if present.
    bool getCartInfo(out SF_CART_INFO cinfo)
    {
        enforceOpen();
        return sf_command(_p.handle, SFC_GET_CART_INFO, &cinfo, cast(int) SF_CART_INFO.sizeof) == SF_TRUE;
    }

    /// Sets Cart chunk info on a writable file.
    void setCartInfo(const ref SF_CART_INFO cinfo)
    {
        enforceOpen();
        if (sf_command(_p.handle, SFC_SET_CART_INFO, cast(void*) &cinfo, cast(int) SF_CART_INFO.sizeof) != SF_TRUE)
            throwLastError(_p.handle, "Failed to set cart info");
    }

    /// Retrieves instrument metadata if present.
    bool getInstrument(out SF_INSTRUMENT inst)
    {
        enforceOpen();
        return sf_command(_p.handle, SFC_GET_INSTRUMENT, &inst, cast(int) SF_INSTRUMENT.sizeof) == SF_TRUE;
    }

    /// Sets instrument metadata on a writable file.
    void setInstrument(const ref SF_INSTRUMENT inst)
    {
        enforceOpen();
        if (sf_command(_p.handle, SFC_SET_INSTRUMENT, cast(void*) &inst, cast(int) SF_INSTRUMENT.sizeof) != SF_TRUE)
            throwLastError(_p.handle, "Failed to set instrument info");
    }

    /// Retrieves loop metadata if present.
    bool getLoopInfo(out SF_LOOP_INFO linfo)
    {
        enforceOpen();
        return sf_command(_p.handle, SFC_GET_LOOP_INFO, &linfo, cast(int) SF_LOOP_INFO.sizeof) == SF_TRUE;
    }

    /// Returns the number of cue markers in the file.
    uint cueCount()
    {
        enforceOpen();
        uint count = 0;
        if (sf_command(_p.handle, SFC_GET_CUE_COUNT, &count, cast(int) uint.sizeof) != SF_TRUE)
            return 0;
        return count;
    }

    /// Retrieves cue markers if present.
    bool getCues(out SF_CUES cues)
    {
        enforceOpen();
        return sf_command(_p.handle, SFC_GET_CUE, &cues, cast(int) SF_CUES.sizeof) == SF_TRUE;
    }

    /// Sets cue markers on a writable file.
    void setCues(const ref SF_CUES cues)
    {
        enforceOpen();
        if (sf_command(_p.handle, SFC_SET_CUE, cast(void*) &cues, cast(int) SF_CUES.sizeof) != SF_TRUE)
            throwLastError(_p.handle, "Failed to set cues");
    }

    // ------------------------------------------------------------------------
    // RIFF/IFF Chunk API
    // ------------------------------------------------------------------------

    /**
     * Adds a custom chunk before any audio data is written.
     *
     * `SoundFile` automatically duplicates and retains `data` until the file is
     * closed, satisfying libsndfile's lifetime requirement for `sf_set_chunk`.
     */
    void setChunk(string id, const(ubyte)[] data)
    {
        enforceOpen();
        if (id.length == 0 || id.length > 64)
            throw new SoundFileException("Chunk id length must be between 1 and 64 bytes", SF_ERR_SYSTEM);

        auto copy = data.dup;
        _p.pinnedChunks ~= copy;

        SF_CHUNK_INFO cinfo;
        cinfo.id[0 .. id.length] = id[];
        cinfo.id_size = cast(uint) id.length;
        cinfo.datalen = cast(uint) copy.length;
        cinfo.data = copy.length ? copy.ptr : null;

        const int err = sf_set_chunk(_p.handle, &cinfo);
        if (err != SF_ERR_NO_ERROR)
            throwLastError(_p.handle, "Failed to set chunk '" ~ id ~ "'");
    }

    /**
     * Returns an InputRange iterating over all chunks in the file (or only
     * chunks whose identifier prefix matches `filterId`).
     */
    ChunkRange chunks(string filterId = null)
    {
        enforceOpen();
        return ChunkRange(this, filterId);
    }

    // ------------------------------------------------------------------------
    // Internal Helpers
    // ------------------------------------------------------------------------

    private void enforceOpen() const
    {
        if (!isOpen())
            throw new SoundFileException("SoundFile handle is not open", SF_ERR_SYSTEM);
    }
}

/// Lazy InputRange returned by `SoundFile.byFrames!T`.
struct FrameRange(T) if (isSampleType!T)
{
    private SoundFile _sf;
    private T[] _buffer;
    private T[] _current;

    private this(SoundFile sf, size_t chunkFrames)
    {
        _sf = sf;
        const size_t ch = sf.channels > 0 ? cast(size_t) sf.channels : 1;
        const size_t nFrames = chunkFrames > 0 ? chunkFrames : 4096;
        _buffer = new T[nFrames * ch];
        popFront();
    }

    bool empty() const @safe pure nothrow @nogc
    {
        return _current.length == 0;
    }

    T[] front() @safe pure nothrow @nogc
    {
        return _current;
    }

    void popFront()
    {
        _current = _sf.readFrames(_buffer);
    }
}

/// InputRange iterating over RIFF/IFF chunks via `sf_get_chunk_iterator`.
struct ChunkRange
{
    private SoundFile _sf;
    private SF_CHUNK_ITERATOR* _it;
    private Chunk _current;
    private bool _hasCurrent;

    private this(SoundFile sf, string filterId)
    {
        _sf = sf;
        if (filterId.length > 0)
        {
            if (filterId.length > 64)
                throw new SoundFileException("Chunk filter id exceeds 64 bytes", SF_ERR_SYSTEM);
            SF_CHUNK_INFO filter;
            filter.id[0 .. filterId.length] = filterId[];
            filter.id_size = cast(uint) filterId.length;
            _it = sf_get_chunk_iterator(_sf.rawHandle(), &filter);
        }
        else
        {
            _it = sf_get_chunk_iterator(_sf.rawHandle(), null);
        }
        loadCurrent();
    }

    bool empty() const @safe pure nothrow @nogc
    {
        return !_hasCurrent;
    }

    Chunk front() @safe pure nothrow @nogc
    {
        return _current;
    }

    void popFront()
    {
        if (_it is null)
        {
            _hasCurrent = false;
            return;
        }
        _it = sf_next_chunk_iterator(_it);
        loadCurrent();
    }

    private void loadCurrent()
    {
        if (_it is null)
        {
            _hasCurrent = false;
            return;
        }

        SF_CHUNK_INFO info;
        if (sf_get_chunk_size(_it, &info) != SF_ERR_NO_ERROR)
        {
            _hasCurrent = false;
            return;
        }

        auto data = new ubyte[info.datalen];
        info.data = data.length ? data.ptr : null;

        if (sf_get_chunk_data(_it, &info) != SF_ERR_NO_ERROR)
        {
            _hasCurrent = false;
            return;
        }

        const size_t idLen = info.id_size <= info.id.length ? info.id_size : info.id.length;
        auto idCopy = (cast(const(ubyte)[]) info.id[0 .. idLen]).dup;
        _current = Chunk(idCopy, data[0 .. info.datalen]);
        _hasCurrent = true;
    }
}

private void throwLastError(SNDFILE* handle, string context)
{
    const int err = sf_error(handle);
    auto rawMsg = sf_strerror(handle);
    const string detail = rawMsg ? rawMsg.fromStringz.idup : "Unknown libsndfile error";
    throw new SoundFileException(context ~ ": " ~ detail, err);
}

private sf_count_t sfReadItems(T)(SNDFILE* h, T* ptr, sf_count_t count) @nogc nothrow
{
    static if (is(T == short))
        return sf_read_short(h, ptr, count);
    else static if (is(T == int))
        return sf_read_int(h, ptr, count);
    else static if (is(T == float))
        return sf_read_float(h, ptr, count);
    else static if (is(T == double))
        return sf_read_double(h, ptr, count);
    else
        static assert(false);
}

private sf_count_t sfReadFrames(T)(SNDFILE* h, T* ptr, sf_count_t frames) @nogc nothrow
{
    static if (is(T == short))
        return sf_readf_short(h, ptr, frames);
    else static if (is(T == int))
        return sf_readf_int(h, ptr, frames);
    else static if (is(T == float))
        return sf_readf_float(h, ptr, frames);
    else static if (is(T == double))
        return sf_readf_double(h, ptr, frames);
    else
        static assert(false);
}

private sf_count_t sfWriteItems(T)(SNDFILE* h, const(T)* ptr, sf_count_t count) @nogc nothrow
{
    static if (is(T == short))
        return sf_write_short(h, ptr, count);
    else static if (is(T == int))
        return sf_write_int(h, ptr, count);
    else static if (is(T == float))
        return sf_write_float(h, ptr, count);
    else static if (is(T == double))
        return sf_write_double(h, ptr, count);
    else
        static assert(false);
}

private sf_count_t sfWriteFrames(T)(SNDFILE* h, const(T)* ptr, sf_count_t frames) @nogc nothrow
{
    static if (is(T == short))
        return sf_writef_short(h, ptr, frames);
    else static if (is(T == int))
        return sf_writef_int(h, ptr, frames);
    else static if (is(T == float))
        return sf_writef_float(h, ptr, frames);
    else static if (is(T == double))
        return sf_writef_double(h, ptr, frames);
    else
        static assert(false);
}
