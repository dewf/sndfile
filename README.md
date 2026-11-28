# sndfile (D)

Idiomatic D bindings and high-level RAII wrapper for [libsndfile](https://libsndfile.github.io/libsndfile/) (targeting libsndfile 1.2.2).

`sndfile` provides both:
- A clean, idiomatic D API (`import sndfile;`) featuring deterministic reference-counted RAII, slice-based templated I/O, D InputRanges, strongly typed enums, Virtual I/O, and exception-based error handling.
- Direct 1:1 `extern(C)` bindings (`import sndfile.c;`) covering the entire `sndfile.h` API when you need low-level control.

## Features

- **Deterministic RAII (`SoundFile`)**: Reference-counted value type (like `std.stdio.File` and `SndfileHandle`) that closes the underlying `SNDFILE*` when the last reference leaves scope.
- **Slice-based templated I/O**: Read and write `short`, `int`, `float`, or `double` samples directly with D slices (`read`, `readFrames`, `readAll`, `write`, `writeFrames`, `readRaw`, `writeRaw`).
- **Lazy D InputRanges**: Stream audio chunks with `byFrames!T` and iterate RIFF/IFF chunks with `chunks()`.
- **Virtual I/O & In-Memory Audio**: Decode directly from `const(ubyte)[]` via `SoundFile.openMemory`, encode into RAM with `MemoryBuffer`, or implement `VirtualIO` for custom streams.
- **Windows Unicode paths**: Automatically uses `sf_wchar_open` with UTF-16 paths on Windows so non-ASCII filenames work seamlessly.
- **Zero-hassle Windows x64 linking**: Statically links the D wrapper (`sndfile-d.lib`) into your executable, links against `lib/windows/x86_64/sndfile.lib`, and automatically copies `sndfile.dll` into your executable's output directory via Dub's `copyFiles`.

## Adding to Your Dub Project

Run:
```bash
dub add sndfile
```

Or add it manually in `dub.sdl`:
```sdl
dependency "sndfile" version="~>1.0.0"
```

Or in `dub.json`:
```json
"dependencies": {
    "sndfile": "~>1.0.0"
}
```

> **Platform notes:**
> - **Windows (`x86_64`)**: Uses the bundled `lib/windows/x86_64/sndfile.lib` and automatically copies `sndfile.dll` next to your compiled executable.
> - **Linux / macOS (`posix`)**: Links against the system-installed `libsndfile` (`-lsndfile`). Make sure the development package is installed at build time:
>   - Debian / Ubuntu: `sudo apt install libsndfile1-dev`
>   - Fedora / RHEL: `sudo dnf install libsndfile-devel`
>   - Arch Linux: `sudo pacman -S libsndfile`
>   - macOS (Homebrew): `brew install libsndfile`

---

## Quickstart

```d
import sndfile;
import std.stdio : writefln;

void main()
{
    auto sf = SoundFile.open("sample04.wav");
    writefln("%s | Title: %s", sf.info, sf[MetadataTag.title]);

    foreach (chunk; sf.byFrames!float(4096))
    {
        // `chunk` contains interleaved float samples in [-1.0, 1.0].
        // Number of frames in this chunk = chunk.length / sf.channels.
    }
}
```

---

## Tutorial & Common Tasks

### 1. Opening and Reading Audio

`SoundFile.open` (or `SoundFile("path")`) opens an existing audio file and populates its stream properties:

```d
import sndfile;
import std.stdio : writefln;

auto sf = SoundFile.open("song.ogg");
writefln("Format:      %s", sf.format);          // e.g. "OGG (OGG Container format) / Vorbis"
writefln("Sample rate: %d Hz", sf.sampleRate);
writefln("Channels:    %d", sf.channels);
writefln("Frames:      %d", sf.frames);
writefln("Duration:    %.3f s (%s)", sf.durationSeconds, sf.duration);
writefln("Seekable:    %s", sf.seekable);
```

There are three ways to read samples, all templated on `short`, `int`, `float`, or `double`:

```d
// 1. Read the entire file into memory (interleaved samples)
float[] allSamples = sf.readAll!float();

// 2. Stream lazily in frame chunks (InputRange)
//    Note: like File.byChunk, `chunk` reuses an internal buffer; `.dup` to retain it.
sf.rewind();
foreach (chunk; sf.byFrames!float(2048))
{
    // process up to 2048 frames (2048 * sf.channels samples)
}

// 3. Manual buffer reading
sf.rewind();
short[4096] buf;
while (auto slice = sf.readFrames(buf[])) // whole multi-channel frames
{
    // `slice` is the filled sub-slice of `buf`
}
```

Use `sf.read(buf[])` if you prefer item-based reads instead of frame-aligned reads, or `sf.readRaw(byteBuf[])` for raw encoded/unconverted bytes.

### 2. Creating and Writing Audio Files

Use `SoundFile.create` with a `Format` preset (such as `Format.wavPcm16`, `Format.wavFloat32`, `Format.flacPcm24`, `Format.oggVorbis`, `Format.oggOpus`, `Format.mp3`) or build any combination with `Format(MajorFormat, SubtypeFormat, Endianness)`:

```d
import sndfile;
import std.math : PI, sin;

void writeSineWave(string path)
{
    enum sampleRate = 44_100;
    enum channels = 2;
    enum frames = sampleRate * 2; // 2 seconds

    auto samples = new float[frames * channels];
    foreach (i; 0 .. frames)
    {
        const t = cast(double) i / sampleRate;
        const v = cast(float)(0.5 * sin(2.0 * PI * 440.0 * t));
        samples[i * 2 + 0] = v; // left
        samples[i * 2 + 1] = v; // right
    }

    auto format = Format(MajorFormat.flac, SubtypeFormat.pcm16);
    assert(isFormatValid(format, sampleRate, channels));

    auto sf = SoundFile.create(path, format, sampleRate, channels);
    sf.setCompressionLevel(0.8);
    sf[MetadataTag.title] = "440 Hz Sine";
    sf[MetadataTag.artist] = "sndfile-d";

    sf.writeFrames(samples);
    sf.close(); // Optional: deterministic close on scope exit, or call explicitly to catch close errors
}
```

For raw headerless PCM files, pass an explicit `AudioInfo` when opening for reading:

```d
auto rawInfo = AudioInfo(Format(MajorFormat.raw, SubtypeFormat.pcm16, Endianness.little), 44_100, 1);
auto sf = SoundFile.open("audio.raw", OpenMode.read, rawInfo);
```

### 3. Seeking

All seek offsets are in multi-channel **frames**:

```d
auto sf = SoundFile.open("sample04.wav");

sf.seek(44_100, SeekOrigin.set);     // Jump to 1.0s from start
sf.seek(512, SeekOrigin.current);    // Advance 512 frames
sf.seek(-44_100, SeekOrigin.end);    // Jump to 1.0s before the end
long pos = sf.tell();                // Current frame offset
sf.rewind();                         // Back to frame 0

// On OpenMode.readWrite files, move read and write pointers independently:
// sf.seek(0, SeekOrigin.set, OpenMode.read);
// sf.seek(0, SeekOrigin.end, OpenMode.write);
```

### 4. Metadata Tags & RIFF/IFF Chunks

Read and write string metadata using indexing syntax or `getString` / `setString` / `allStrings`:

```d
auto sf = SoundFile.open("sample04.wav");
string title = sf[MetadataTag.title];       // null if absent
string artist = sf[MetadataTag.artist];

foreach (tag, value; sf.allStrings())
{
    // iterate every present MetadataTag
}
```

Inspect or write container chunks (e.g. WAV/AIFF RIFF chunks):

```d
// Writing a custom chunk (must be called before writing audio frames;
// SoundFile automatically pins the chunk data until the file is closed)
writer.setChunk("DCHK", cast(const(ubyte)[]) "custom-data!");

// Iterating all chunks (or pass a filter ID such as `sf.chunks("LIST")`)
foreach (chunk; sf.chunks())
{
    // chunk.idString, chunk.id, chunk.data
}
```

### 5. In-Memory & Virtual I/O

Decode directly from an in-memory buffer with zero copies:

```d
import std.file : read;

auto bytes = cast(const(ubyte)[]) read("sample04.wav");
auto sf = SoundFile.openMemory(bytes);
float[] samples = sf.readAll!float();
```

Encode directly into memory using `MemoryBuffer`:

```d
auto mem = new MemoryBuffer();
{
    auto writer = SoundFile.openVirtual(
        mem,
        OpenMode.write,
        AudioInfo(Format.wavPcm16, 48_000, 2)
    );
    writer.writeFrames(mySamples);
    writer.close();
}
const(ubyte)[] wavBytes = mem.data;
```

You can also implement the `VirtualIO` interface (`length`, `seek`, `read`, `write`, `tell`) to stream audio from archives, network buffers, or custom VFS layers.

### 6. Commands, Peak Analysis & Format Discovery

Common `sf_command` operations are exposed as typed methods on `SoundFile` and module-level functions:

```d
import sndfile;
import std.stdio : writeln, writefln;

writeln("Version: ", libraryVersion());

// Query supported formats at runtime
foreach (fmt; majorFormats())
    writefln("  %-32s (.%s)", fmt.name, fmt.extension);

// Per-file analysis and settings
auto sf = SoundFile.open("sample04.wav");
double peak = sf.calcNormSignalMax();
double[] channelPeaks = sf.calcNormMaxAllChannels();
sf.normFloat = true;
sf.clipping = true;
string log = sf.logInfo();

// Escape hatch for any raw sf_command:
// int res = sf.command(Command.updateHeaderNow);
```

### 7. Error Handling

Failed operations throw `SoundFileException`, which carries both the raw libsndfile `errorCode` and a mapped `publicError` (`ErrorCode`):

```d
try
{
    auto sf = SoundFile.open("unsupported.m4a");
}
catch (SoundFileException e)
{
    if (e.publicError == ErrorCode.unrecognisedFormat)
    {
        // handle unsupported container/format
    }
}
```

### 8. Raw C API & Interoperability

For direct access to `sndfile.h` symbols, import `sndfile.c`. You can seamlessly move between `SoundFile` and raw `SNDFILE*` handles:

```d
import sndfile;
import sndfile.c;

auto sf = SoundFile.open("sample04.wav");
SNDFILE* borrowed = sf.rawHandle();        // SoundFile retains ownership

// Transfer ownership out (only succeeds when sf.refCount == 1)
SNDFILE* owned = sf.takeOwnership();
scope (exit) sf_close(owned);

// Wrap an existing C handle back into SoundFile:
// auto wrapped = SoundFile.fromRaw(rawPtr, rawSfInfo);
```

---

## Module Overview

| Module | Description |
| :--- | :--- |
| `sndfile` | Top-level entry point (re-exports `file`, `types`, `virtualio`) + global format/version queries. |
| `sndfile.file` | `SoundFile` RAII struct, `FrameRange!T`, and `ChunkRange`. |
| `sndfile.types` | Strongly typed enums (`MajorFormat`, `SubtypeFormat`, `MetadataTag`, etc.), `Format`, `AudioInfo`, `Chunk`, `SoundFileException`. |
| `sndfile.virtualio` | `VirtualIO` interface and `MemoryBuffer` in-memory stream implementation. |
| `sndfile.c` | Direct 1:1 `extern(C)` bindings to `sndfile.h`. |

## Building & Running Tests

From inside the `dlang/` directory:

```bash
dub build
dub test

# Or explicitly specify a compiler:
dub test --compiler=dmd
dub test --compiler=ldc2
```

## License

The D bindings and wrapper (`source/sndfile/`) are licensed under the **MIT License** (see [LICENSE](LICENSE)).

The bundled Windows x86_64 binaries (`lib/windows/x86_64/sndfile.dll` and `sndfile.lib`) are from upstream **libsndfile 1.2.2**, which is licensed under **LGPL-2.1-or-later** and statically includes Xiph BSD and LGPL codec libraries. Because consuming applications dynamically link against `sndfile.dll`, both open-source and proprietary applications can use this library while keeping `sndfile.dll` replaceable. If you redistribute `sndfile.dll` with your application, please include the notices and LGPL license details documented in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
