# Third-Party Licenses & Notices

The D bindings and wrapper source code in `source/sndfile/` are licensed under
the MIT License (see [LICENSE](LICENSE)).

This package also bundles precompiled Windows x86_64 binaries
(`lib/windows/x86_64/sndfile.dll` and `lib/windows/x86_64/sndfile.lib`) from the
official upstream `libsndfile-1.2.2-win64` release. Those binaries are **not**
covered by the MIT License and are subject to the licenses listed below.

If you redistribute `sndfile.dll` with your application, you are responsible for
complying with the LGPL and third-party notice requirements below (including
shipping the LGPL license text and notices alongside your distribution).

---

## libsndfile (1.2.2)

- **Files**: `lib/windows/x86_64/sndfile.dll`, `lib/windows/x86_64/sndfile.lib`
- **Copyright**: Copyright (C) 1999-2023 Erik de Castro Lopo and libsndfile contributors
- **License**: GNU Lesser General Public License, version 2.1 or version 3
  (`LGPL-2.1-or-later`)
- **License Text**: https://www.gnu.org/licenses/old-licenses/lgpl-2.1.txt
- **Homepage**: https://libsndfile.github.io/libsndfile/
- **Corresponding Source**: https://github.com/libsndfile/libsndfile/releases/tag/1.2.2

`sndfile.dll` is dynamically linked by applications using this D wrapper. Under
the LGPL, users must remain able to replace `sndfile.dll` with a compatible
modified version, and binary redistributions must include the LGPL license text
and make the corresponding source code available.

---

## Statically Bundled Codecs in `sndfile.dll`

The official `libsndfile-1.2.2-win64` build statically embeds the following
codec libraries inside `sndfile.dll`:

### Xiph.Org Libraries (`libogg`, `libvorbis`, `libopus`, `libFLAC`)

- **License**: 3-Clause BSD License (Xiph.Org Foundation)
- **Copyright**:
  - `libogg`: Copyright (c) 2002, Xiph.Org Foundation
  - `libvorbis`: Copyright (c) 2002-2020, Xiph.Org Foundation
  - `libopus`: Copyright (c) 2001-2023, Xiph.Org, Skype Limited, Octasic, Jean-Marc Valin, Timothy B. Terriberry, CSIRO, Gregory Maxwell, Mark Borgerding, Erik de Castro Lopo
  - `libFLAC`: Copyright (C) 2000-2009 Josh Coalson; Copyright (C) 2011-2023 Xiph.Org Foundation
- **Source**: https://xiph.org/ / https://github.com/xiph/

> Redistribution and use in source and binary forms, with or without
> modification, are permitted provided that the following conditions are met:
>
> - Redistributions of source code must retain the above copyright notice, this
>   list of conditions and the following disclaimer.
> - Redistributions in binary form must reproduce the above copyright notice,
>   this list of conditions and the following disclaimer in the documentation
>   and/or other materials provided with the distribution.
> - Neither the name of the Xiph.org Foundation nor the names of its
>   contributors may be used to endorse or promote products derived from this
>   software without specific prior written permission.
>
> THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
> AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
> IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
> ARE DISCLAIMED. IN NO EVENT SHALL THE FOUNDATION OR CONTRIBUTORS BE LIABLE
> FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
> DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
> SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
> CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
> OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
> OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

### `libmpg123` (MPEG decoding)

- **Copyright**: Copyright (c) 1995-2023 Michael Hipp, Thomas Orgis, and the mpg123 project
- **License**: GNU Lesser General Public License, version 2.1 (`LGPL-2.1`)
- **Homepage & Source**: https://www.mpg123.de/

### `libmp3lame` (LAME MPEG Layer III encoding)

- **Copyright**: Copyright (c) 1999-2023 The LAME Project
- **License**: GNU Lesser General Public License, version 2.0 or later (`LGPL-2.0-or-later`)
- **Homepage & Source**: https://lame.sourceforge.io/
