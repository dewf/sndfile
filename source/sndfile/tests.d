/**
 * Unit tests for the `sndfile` D bindings and wrapper.
 */
module sndfile.tests;

version (unittest):

import sndfile;
import sndfile.c;
import std.algorithm : any, equal;
import std.file : exists, remove, tempDir;
import std.math : isClose, PI, sin;
import std.path : buildPath;
import std.string : startsWith;

unittest // Library version & format discovery
{
    const ver = libraryVersion();
    assert(ver.startsWith("libsndfile-"), "Unexpected version: " ~ ver);

    const majors = majorFormats();
    assert(majors.length > 10);
    assert(majors.any!(f => f.format == SF_FORMAT_WAV));

    const subtypes = subtypeFormats();
    assert(subtypes.length > 10);
    assert(subtypes.any!(f => f.format == SF_FORMAT_PCM_16));

    const simples = simpleFormats();
    assert(simples.length > 10);

    assert(isFormatValid(Format.wavPcm16, 44_100, 2));
    assert(isFormatValid(Format.flacPcm24, 48_000, 2));
    assert(!isFormatValid(Format(0), 44_100, 2));

    const wavInfo = formatInfo(MajorFormat.wav);
    assert(wavInfo.extension == "wav");
    assert(Format.wavPcm16.toString().length > 0);
}

unittest // In-memory VirtualIO encode/decode roundtrip, metadata, chunks, seeking & streaming
{
    enum int sampleRate = 44_100;
    enum int channels = 2;
    enum size_t frameCount = 4410; // 0.1s

    // Generate stereo test tone (440 Hz left, 880 Hz right)
    auto original = new float[frameCount * channels];
    foreach (i; 0 .. frameCount)
    {
        const double t = cast(double) i / sampleRate;
        original[i * 2 + 0] = cast(float)(0.5 * sin(2.0 * PI * 440.0 * t));
        original[i * 2 + 1] = cast(float)(0.25 * sin(2.0 * PI * 880.0 * t));
    }

    auto mem = new MemoryBuffer(65_536);
    {
        auto writer = SoundFile.openVirtual(
            mem,
            OpenMode.write,
            AudioInfo(Format.wavFloat32, sampleRate, channels)
        );
        assert(writer.isOpen);
        assert(cast(bool) writer);

        writer[MetadataTag.title] = "Test Tone";
        writer[MetadataTag.artist] = "Dlang Wrapper";
        writer[MetadataTag.comment] = "Generated in memory";
        writer.setChunk("DCHK", cast(const(ubyte)[]) "hello-chunk!");

        const written = writer.writeFrames(original);
        assert(written == frameCount);
        writer.close();
        assert(!writer.isOpen);
    }

    assert(mem.data.length > 44);

    // Re-open read-only from memory slice
    auto reader = SoundFile.openMemory(mem.data);
    assert(reader.sampleRate == sampleRate);
    assert(reader.channels == channels);
    assert(reader.frames == frameCount);
    assert(reader.format == Format.wavFloat32);
    assert(reader.seekable);
    assert(isClose(reader.durationSeconds, 0.1, 1e-6));

    // Verify metadata
    assert(reader[MetadataTag.title] == "Test Tone");
    assert(reader[MetadataTag.artist] == "Dlang Wrapper");
    assert(reader[MetadataTag.comment] == "Generated in memory");
    auto allTags = reader.allStrings();
    assert(allTags[MetadataTag.title] == "Test Tone");
    assert(allTags[MetadataTag.artist] == "Dlang Wrapper");

    // Verify custom chunk roundtrip
    bool foundCustomChunk = false;
    foreach (chunk; reader.chunks("DCHK"))
    {
        if (chunk.idString == "DCHK")
        {
            const s = cast(string) chunk.data;
            foundCustomChunk = (s == "hello-chunk!");
            assert(foundCustomChunk, "Unexpected chunk data: '" ~ s ~ "'");
        }
    }
    assert(foundCustomChunk, "Custom chunk DCHK not found");

    // Verify readAll!float matches original samples
    auto decoded = reader.readAll!float();
    assert(decoded.length == original.length);
    foreach (i; 0 .. original.length)
        assert(isClose(decoded[i], original[i], 1e-6));

    // Verify seek / tell / rewind / byFrames range
    reader.rewind();
    assert(reader.tell() == 0);
    assert(reader.seek(100, SeekOrigin.set) == 100);
    assert(reader.tell() == 100);
    assert(reader.seek(-10, SeekOrigin.end) == frameCount - 10);

    reader.rewind();
    float[] streamed;
    foreach (chunk; reader.byFrames!float(512))
        streamed ~= chunk;
    assert(streamed.length == original.length);
    foreach (i; 0 .. original.length)
        assert(isClose(streamed[i], original[i], 1e-6));

    // Verify peak calculation commands
    const maxPeak = reader.calcNormSignalMax();
    assert(isClose(maxPeak, 0.5, 1e-3));
    const channelPeaks = reader.calcNormMaxAllChannels();
    assert(channelPeaks.length == 2);
    assert(isClose(channelPeaks[0], 0.5, 1e-3));
    assert(isClose(channelPeaks[1], 0.25, 1e-3));

    // Verify reference counting & takeOwnership
    assert(reader.refCount == 1);
    {
        auto copy = reader;
        assert(reader.refCount == 2);
        assert(copy == reader);
        assert(copy.takeOwnership() is null); // refused while shared
    }
    assert(reader.refCount == 1);
    auto raw = reader.takeOwnership();
    assert(raw !is null);
    assert(!reader.isOpen);
    assert(sf_close(raw) == SF_ERR_NO_ERROR);
}

unittest // Disk roundtrip including Unicode path support on Windows
{
    const path = buildPath(tempDir(), "sndfile_d_test_ünicode_音.wav");
    scope (exit)
    {
        if (exists(path))
            remove(path);
    }

    short[8] samples = [0, 1000, -1000, 2000, -2000, 3000, -3000, 4000];
    {
        auto sf = SoundFile.create(path, Format.wavPcm16, 48_000, 2);
        assert(sf.writeFrames(samples[]) == 4);
        sf.writeSync();
        sf.close();
    }

    {
        auto sf = SoundFile(path);
        assert(sf.sampleRate == 48_000);
        assert(sf.channels == 2);
        assert(sf.frames == 4);
        auto readBack = sf.readAll!short();
        assert(equal(readBack, samples[]));
    }
}
