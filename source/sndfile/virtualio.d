/**
 * Idiomatic Virtual I/O support for libsndfile.
 *
 * Allows decoding audio from or encoding audio into memory buffers or any
 * custom D stream implementing `VirtualIO`, without dealing with raw C
 * function pointers or `void*` user-data plumbing.
 */
module sndfile.virtualio;

import sndfile.c;
import sndfile.types : SeekOrigin;

/// Interface for custom libsndfile virtual I/O backends.
interface VirtualIO
{
    /// Returns the total length of the virtual stream in bytes.
    long length();

    /// Moves the stream cursor according to `offset` and `origin`, returning the new byte offset (or `-1` on error).
    long seek(long offset, SeekOrigin origin);

    /// Reads up to `buffer.length` bytes into `buffer`, returning the number of bytes actually read.
    long read(ubyte[] buffer);

    /// Writes `buffer` to the stream at the current position, returning the number of bytes actually written.
    long write(const(ubyte)[] buffer);

    /// Returns the current byte offset in the stream.
    long tell();
}

/**
 * In-memory `VirtualIO` implementation supporting both zero-copy read-only
 * buffers and dynamically growable read/write buffers.
 */
final class MemoryBuffer : VirtualIO
{
    private const(ubyte)[] _readOnlyData;
    private ubyte[] _mutableData;
    private bool _writable;
    private size_t _pos;

    /// Creates an empty, writable in-memory buffer.
    this(size_t initialCapacity = 0) @safe
    {
        _writable = true;
        if (initialCapacity > 0)
            _mutableData.reserve(initialCapacity);
    }

    /**
     * Wraps existing bytes.
     *
     * When `writable` is `false` (default), no copy is made and `write()` returns `0`.
     * When `writable` is `true`, the input slice is duplicated into a growable buffer.
     */
    this(const(ubyte)[] initialData, bool writable = false) @safe
    {
        _writable = writable;
        if (writable)
            _mutableData = initialData.dup;
        else
            _readOnlyData = initialData;
    }

    /// Returns the current contents of the buffer.
    const(ubyte)[] data() const @safe pure nothrow @nogc
    {
        return _writable ? _mutableData : _readOnlyData;
    }

    /// Returns whether this buffer accepts writes.
    bool writable() const @safe pure nothrow @nogc
    {
        return _writable;
    }

    override long length() @safe pure nothrow @nogc
    {
        return cast(long) data().length;
    }

    override long seek(long offset, SeekOrigin origin) @safe pure nothrow @nogc
    {
        long target;
        final switch (origin)
        {
            case SeekOrigin.set:
                target = offset;
                break;
            case SeekOrigin.current:
                target = cast(long) _pos + offset;
                break;
            case SeekOrigin.end:
                target = cast(long) data().length + offset;
                break;
        }

        if (target < 0)
            return -1;

        if (!_writable && target > cast(long) _readOnlyData.length)
            target = cast(long) _readOnlyData.length;

        _pos = cast(size_t) target;
        return cast(long) _pos;
    }

    override long read(ubyte[] buffer) @safe pure nothrow @nogc
    {
        auto src = data();
        if (_pos >= src.length || buffer.length == 0)
            return 0;

        const size_t avail = src.length - _pos;
        const size_t toRead = buffer.length < avail ? buffer.length : avail;
        buffer[0 .. toRead] = src[_pos .. _pos + toRead];
        _pos += toRead;
        return cast(long) toRead;
    }

    override long write(const(ubyte)[] buffer) @safe
    {
        if (!_writable)
            return 0;
        if (buffer.length == 0)
            return 0;

        const size_t endPos = _pos + buffer.length;
        if (endPos > _mutableData.length)
            _mutableData.length = endPos;

        _mutableData[_pos .. endPos] = buffer[];
        _pos = endPos;
        return cast(long) buffer.length;
    }

    override long tell() @safe pure nothrow @nogc
    {
        return cast(long) _pos;
    }
}

package SF_VIRTUAL_IO makeVirtualIOTable() @safe pure nothrow @nogc
{
    SF_VIRTUAL_IO tbl;
    tbl.get_filelen = &vioGetFilelen;
    tbl.seek = &vioSeek;
    tbl.read = &vioRead;
    tbl.write = &vioWrite;
    tbl.tell = &vioTell;
    return tbl;
}

private extern (C) nothrow
{
    sf_count_t vioGetFilelen(void* userData)
    {
        if (userData is null)
            return 0;
        try
        {
            auto vio = cast(VirtualIO) userData;
            return vio.length();
        }
        catch (Throwable)
        {
            return -1;
        }
    }

    sf_count_t vioSeek(sf_count_t offset, int whence, void* userData)
    {
        if (userData is null)
            return -1;
        try
        {
            auto vio = cast(VirtualIO) userData;
            SeekOrigin origin;
            switch (whence)
            {
                case SF_SEEK_SET: origin = SeekOrigin.set; break;
                case SF_SEEK_CUR: origin = SeekOrigin.current; break;
                case SF_SEEK_END: origin = SeekOrigin.end; break;
                default: return -1;
            }
            return vio.seek(offset, origin);
        }
        catch (Throwable)
        {
            return -1;
        }
    }

    sf_count_t vioRead(void* ptr, sf_count_t count, void* userData)
    {
        if (userData is null || ptr is null || count <= 0)
            return 0;
        try
        {
            auto vio = cast(VirtualIO) userData;
            auto slice = (cast(ubyte*) ptr)[0 .. cast(size_t) count];
            return vio.read(slice);
        }
        catch (Throwable)
        {
            return 0;
        }
    }

    sf_count_t vioWrite(const(void)* ptr, sf_count_t count, void* userData)
    {
        if (userData is null || ptr is null || count <= 0)
            return 0;
        try
        {
            auto vio = cast(VirtualIO) userData;
            auto slice = (cast(const(ubyte)*) ptr)[0 .. cast(size_t) count];
            return vio.write(slice);
        }
        catch (Throwable)
        {
            return 0;
        }
    }

    sf_count_t vioTell(void* userData)
    {
        if (userData is null)
            return -1;
        try
        {
            auto vio = cast(VirtualIO) userData;
            return vio.tell();
        }
        catch (Throwable)
        {
            return -1;
        }
    }
}
