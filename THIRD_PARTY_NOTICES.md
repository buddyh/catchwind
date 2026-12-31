# Third-party notices

Catchwind’s own source code is licensed under the Mozilla Public License 2.0
(see `LICENSE`). Find the matching source under the app’s version on the
[releases page](https://github.com/buddyh/catchwind/releases). Catchwind uses the
software and model files listed below. Each keeps its own license.

Contents:

1. transcribe.cpp (MIT)
2. ggml (MIT)
3. Other code inside the transcribe.cpp native build (miniz, Silero VAD)
4. Models: Cohere Transcribe 2 and Cohere Transcribe 2 Nano (Apache-2.0)
5. Models: Parakeet TDT 0.6B v3 and Parakeet Ultra (CC-BY-4.0)
6. Full license texts: MIT (transcribe.cpp), MIT (ggml), Apache License 2.0
7. Sparkle (MIT) and the components it bundles
8. Phonon Core ML (Apache-2.0) and Phonon 2.5 models (CC-BY-4.0)
9. sherpa-onnx, ONNX Runtime, SpeedASR and Rumble 2 Flash
10. MLX and Qwen3 ASR models

The model files are not part of this repository or of the app bundle. The app
downloads them from Hugging Face when you choose them. The pinned revisions and
SHA-256 values are in `data/runtime-catalog.json`.

## 1. transcribe.cpp

- Project: https://github.com/handy-computer/transcribe.cpp
- Version used: v0.6.0 (prebuilt `TranscribeCpp.xcframework`, fetched and
  checksum-verified by `scripts/fetch-engine.sh`)
- License: MIT. Copyright (c) 2026 The transcribe.cpp authors
- The Swift wrapper in `Sources/TranscribeCpp/` is copied from
  `bindings/swift` in that repository (commit
  `fcdf11ce393741db1bf7a84c9d3b6d74c6684866`, v0.6.0), with its own
  `LICENSE` and `THIRD-PARTY-LICENSES.md` kept next to the source. See
  `Sources/TranscribeCpp/VENDORED.md`.

The full text is in section 6.

The local speed tests use audio from the [JFK sample](https://github.com/handy-computer/transcribe.cpp/blob/fcdf11ce393741db1bf7a84c9d3b6d74c6684866/samples/jfk.wav)
and a shorter excerpt of its first 3.3 seconds.

## 2. ggml

- Project: https://github.com/ggml-org/ggml
- Used as: the copy vendored in transcribe.cpp (`ggml/LICENSE` at v0.6.0), which
  is statically linked into the xcframework.
- License: MIT. Copyright (c) 2023-2026 The ggml authors

The full text is in section 6. It matches the `LICENSE.ggml` file shipped inside
the v0.6.0 xcframework.

## 3. Other code inside the transcribe.cpp native build

The transcribe.cpp xcframework also statically links the two components below.
Their license texts are reproduced in
`Sources/TranscribeCpp/THIRD-PARTY-LICENSES.md` and ship inside the xcframework
as `LICENSE.miniz` and `LICENSE.silero_vad`.

- miniz: Copyright 2013-2014 RAD Game Tools and Valve Software, Copyright
  2010-2014 Rich Geldreich and Tenacious Software LLC (MIT-style license).
- Silero VAD (speech-segment policy translated from `utils_vad.py`): Copyright
  (c) 2020-present Silero Team (MIT).

## 4. Models under Apache-2.0

Both models are published by Cohere and Cohere Labs under the Apache License,
Version 2.0 (full text in section 6). The app downloads GGUF conversions made by
handy-computer for transcribe.cpp. The conversion repackages the weights as GGUF
and stores them at Q8_0 quantization, so the files are modified from the
original release. The weights were not retrained or fine-tuned by this project.

Checked on 2026-12-16: neither the Cohere model repositories nor the
handy-computer GGUF repositories below contain a `NOTICE` or `LICENSE` file
(`/raw/main/NOTICE` and `/raw/main/LICENSE` return 404). The GGUF repository
model cards state: "Inherited from the base model: Apache-2.0". All four
repositories were readable without a login (not gated).

### Cohere Transcribe 2 (`cohere-transcribe-2.0`)

- Original: https://huggingface.co/CohereLabs/cohere-transcribe-2.0
- Creator: Cohere and Cohere Labs
- License: Apache-2.0
- Files the app downloads: `cohere-transcribe-2.0-Q8_0.gguf`
- Converted by: handy-computer,
  https://huggingface.co/handy-computer/cohere-transcribe-2.0-gguf
  at revision `c5ee570b152bafdede71a08da15a10526d889209`
- Changes: converted to GGUF and quantized to Q8_0.

### Cohere Transcribe 2 Nano (`cohere-transcribe-2.0-nano`)

- Original: https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano
- Creator: Cohere and Cohere Labs
- License: Apache-2.0
- Files the app downloads: `cohere-transcribe-2.0-nano-Q8_0.gguf`
- Converted by: handy-computer,
  https://huggingface.co/handy-computer/cohere-transcribe-2.0-nano-gguf
  at revision `e964315c3683c5c767418452ccce0819f455ac11`
- Changes: converted to GGUF and quantized to Q8_0.

## 5. Models under CC-BY-4.0

Both models are licensed under Creative Commons Attribution 4.0 International
(https://creativecommons.org/licenses/by/4.0/legalcode). The app downloads GGUF
conversions made by handy-computer for transcribe.cpp. The files are modified
from the originals. The handy-computer repositories include the license text and
a `NOTICE` file, quoted below. No endorsement by the original creators is
implied.

### Parakeet TDT 0.6B v3 (`parakeet-tdt-0.6b-v3`)

- Title: parakeet-tdt-0.6b-v3
- Creator: NVIDIA
- Source: https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3
- License: CC-BY-4.0, https://creativecommons.org/licenses/by/4.0/legalcode
- Files the app downloads: `parakeet-tdt-0.6b-v3-Q8_0.gguf`
- Converted by: handy-computer,
  https://huggingface.co/handy-computer/parakeet-tdt-0.6b-v3-gguf
  at revision `d8d8c32cb2017c57e5307767343e97870f8a7f53`
- Changes: the original weights were converted to GGUF (tensors renamed and
  re-laid-out) and stored at Q8_0, which is reduced numeric precision. They were
  not retrained or fine-tuned.

NOTICE from the conversion repository, at the pinned revision:

```
Modifications: handy-computer converted
https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3 at commit 6d590f7 to GGUF
for transcribe.cpp (https://github.com/handy-computer/transcribe.cpp).
Conversion repackages the weights, renaming and re-laying-out tensors; the
quantized files (Q8_0, Q6_K, Q5_K_M, Q4_K_M) also store them at reduced
numeric precision. The weights were not retrained or fine-tuned.
```

### Parakeet Ultra (`parakeet-ultra`)

- Title: parakeet-ultra
- Creator: Moondream. It is a post-trained version of NVIDIA's
  parakeet-tdt-0.6b-v3, according to the Moondream model card.
- Source: https://huggingface.co/moondream/parakeet-ultra
- License: CC-BY-4.0, https://creativecommons.org/licenses/by/4.0/legalcode
- Files the app downloads: `parakeet-ultra-Q8_0.gguf`
- Converted by: handy-computer,
  https://huggingface.co/handy-computer/parakeet-ultra-gguf
  at revision `a1539be1b849ea7463b88343e5277b373d0c4ea9`
- Changes: the original weights were converted to GGUF (tensors renamed and
  re-laid-out) and stored at Q8_0, which is reduced numeric precision. They were
  not retrained or fine-tuned by the converter.

NOTICE from the conversion repository, at the pinned revision:

```
Modifications: handy-computer converted
https://huggingface.co/moondream/parakeet-ultra at commit 73175eb to GGUF for
transcribe.cpp (https://github.com/handy-computer/transcribe.cpp). Conversion
repackages the weights, renaming and re-laying-out tensors; the quantized
files (Q8_0, Q6_K, Q5_K_M, Q4_K_M) also store them at reduced numeric
precision. The weights were not retrained or fine-tuned.
```

The full CC-BY-4.0 legal code is in the `LICENSE` file of each conversion
repository and at https://creativecommons.org/licenses/by/4.0/legalcode.

## 6. Full license texts

### MIT License: transcribe.cpp

Source: `LICENSE` at tag v0.6.0 of https://github.com/handy-computer/transcribe.cpp

```
MIT License

Copyright (c) 2026 The transcribe.cpp authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### MIT License: ggml

Source: `ggml/LICENSE` at tag v0.6.0 of https://github.com/handy-computer/transcribe.cpp

```
MIT License

Copyright (c) 2023-2026 The ggml authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### Apache License, Version 2.0

Source: https://www.apache.org/licenses/LICENSE-2.0.txt

```

                                 Apache License
                           Version 2.0, January 2004
                        http://www.apache.org/licenses/

   TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

   1. Definitions.

      "License" shall mean the terms and conditions for use, reproduction,
      and distribution as defined by Sections 1 through 9 of this document.

      "Licensor" shall mean the copyright owner or entity authorized by
      the copyright owner that is granting the License.

      "Legal Entity" shall mean the union of the acting entity and all
      other entities that control, are controlled by, or are under common
      control with that entity. For the purposes of this definition,
      "control" means (i) the power, direct or indirect, to cause the
      direction or management of such entity, whether by contract or
      otherwise, or (ii) ownership of fifty percent (50%) or more of the
      outstanding shares, or (iii) beneficial ownership of such entity.

      "You" (or "Your") shall mean an individual or Legal Entity
      exercising permissions granted by this License.

      "Source" form shall mean the preferred form for making modifications,
      including but not limited to software source code, documentation
      source, and configuration files.

      "Object" form shall mean any form resulting from mechanical
      transformation or translation of a Source form, including but
      not limited to compiled object code, generated documentation,
      and conversions to other media types.

      "Work" shall mean the work of authorship, whether in Source or
      Object form, made available under the License, as indicated by a
      copyright notice that is included in or attached to the work
      (an example is provided in the Appendix below).

      "Derivative Works" shall mean any work, whether in Source or Object
      form, that is based on (or derived from) the Work and for which the
      editorial revisions, annotations, elaborations, or other modifications
      represent, as a whole, an original work of authorship. For the purposes
      of this License, Derivative Works shall not include works that remain
      separable from, or merely link (or bind by name) to the interfaces of,
      the Work and Derivative Works thereof.

      "Contribution" shall mean any work of authorship, including
      the original version of the Work and any modifications or additions
      to that Work or Derivative Works thereof, that is intentionally
      submitted to Licensor for inclusion in the Work by the copyright owner
      or by an individual or Legal Entity authorized to submit on behalf of
      the copyright owner. For the purposes of this definition, "submitted"
      means any form of electronic, verbal, or written communication sent
      to the Licensor or its representatives, including but not limited to
      communication on electronic mailing lists, source code control systems,
      and issue tracking systems that are managed by, or on behalf of, the
      Licensor for the purpose of discussing and improving the Work, but
      excluding communication that is conspicuously marked or otherwise
      designated in writing by the copyright owner as "Not a Contribution."

      "Contributor" shall mean Licensor and any individual or Legal Entity
      on behalf of whom a Contribution has been received by Licensor and
      subsequently incorporated within the Work.

   2. Grant of Copyright License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      copyright license to reproduce, prepare Derivative Works of,
      publicly display, publicly perform, sublicense, and distribute the
      Work and such Derivative Works in Source or Object form.

   3. Grant of Patent License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      (except as stated in this section) patent license to make, have made,
      use, offer to sell, sell, import, and otherwise transfer the Work,
      where such license applies only to those patent claims licensable
      by such Contributor that are necessarily infringed by their
      Contribution(s) alone or by combination of their Contribution(s)
      with the Work to which such Contribution(s) was submitted. If You
      institute patent litigation against any entity (including a
      cross-claim or counterclaim in a lawsuit) alleging that the Work
      or a Contribution incorporated within the Work constitutes direct
      or contributory patent infringement, then any patent licenses
      granted to You under this License for that Work shall terminate
      as of the date such litigation is filed.

   4. Redistribution. You may reproduce and distribute copies of the
      Work or Derivative Works thereof in any medium, with or without
      modifications, and in Source or Object form, provided that You
      meet the following conditions:

      (a) You must give any other recipients of the Work or
          Derivative Works a copy of this License; and

      (b) You must cause any modified files to carry prominent notices
          stating that You changed the files; and

      (c) You must retain, in the Source form of any Derivative Works
          that You distribute, all copyright, patent, trademark, and
          attribution notices from the Source form of the Work,
          excluding those notices that do not pertain to any part of
          the Derivative Works; and

      (d) If the Work includes a "NOTICE" text file as part of its
          distribution, then any Derivative Works that You distribute must
          include a readable copy of the attribution notices contained
          within such NOTICE file, excluding those notices that do not
          pertain to any part of the Derivative Works, in at least one
          of the following places: within a NOTICE text file distributed
          as part of the Derivative Works; within the Source form or
          documentation, if provided along with the Derivative Works; or,
          within a display generated by the Derivative Works, if and
          wherever such third-party notices normally appear. The contents
          of the NOTICE file are for informational purposes only and
          do not modify the License. You may add Your own attribution
          notices within Derivative Works that You distribute, alongside
          or as an addendum to the NOTICE text from the Work, provided
          that such additional attribution notices cannot be construed
          as modifying the License.

      You may add Your own copyright statement to Your modifications and
      may provide additional or different license terms and conditions
      for use, reproduction, or distribution of Your modifications, or
      for any such Derivative Works as a whole, provided Your use,
      reproduction, and distribution of the Work otherwise complies with
      the conditions stated in this License.

   5. Submission of Contributions. Unless You explicitly state otherwise,
      any Contribution intentionally submitted for inclusion in the Work
      by You to the Licensor shall be under the terms and conditions of
      this License, without any additional terms or conditions.
      Notwithstanding the above, nothing herein shall supersede or modify
      the terms of any separate license agreement you may have executed
      with Licensor regarding such Contributions.

   6. Trademarks. This License does not grant permission to use the trade
      names, trademarks, service marks, or product names of the Licensor,
      except as required for reasonable and customary use in describing the
      origin of the Work and reproducing the content of the NOTICE file.

   7. Disclaimer of Warranty. Unless required by applicable law or
      agreed to in writing, Licensor provides the Work (and each
      Contributor provides its Contributions) on an "AS IS" BASIS,
      WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
      implied, including, without limitation, any warranties or conditions
      of TITLE, NON-INFRINGEMENT, MERCHANTABILITY, or FITNESS FOR A
      PARTICULAR PURPOSE. You are solely responsible for determining the
      appropriateness of using or redistributing the Work and assume any
      risks associated with Your exercise of permissions under this License.

   8. Limitation of Liability. In no event and under no legal theory,
      whether in tort (including negligence), contract, or otherwise,
      unless required by applicable law (such as deliberate and grossly
      negligent acts) or agreed to in writing, shall any Contributor be
      liable to You for damages, including any direct, indirect, special,
      incidental, or consequential damages of any character arising as a
      result of this License or out of the use or inability to use the
      Work (including but not limited to damages for loss of goodwill,
      work stoppage, computer failure or malfunction, or any and all
      other commercial damages or losses), even if such Contributor
      has been advised of the possibility of such damages.

   9. Accepting Warranty or Additional Liability. While redistributing
      the Work or Derivative Works thereof, You may choose to offer,
      and charge a fee for, acceptance of support, warranty, indemnity,
      or other liability obligations and/or rights consistent with this
      License. However, in accepting such obligations, You may act only
      on Your own behalf and on Your sole responsibility, not on behalf
      of any other Contributor, and only if You agree to indemnify,
      defend, and hold each Contributor harmless for any liability
      incurred by, or claims asserted against, such Contributor by reason
      of your accepting any such warranty or additional liability.

   END OF TERMS AND CONDITIONS

   APPENDIX: How to apply the Apache License to your work.

      To apply the Apache License to your work, attach the following
      boilerplate notice, with the fields enclosed by brackets "[]"
      replaced with your own identifying information. (Don't include
      the brackets!)  The text should be enclosed in the appropriate
      comment syntax for the file format. We also recommend that a
      file or class name and description of purpose be included on the
      same "printed page" as the copyright notice for easier
      identification within third-party archives.

   Copyright [yyyy] [name of copyright owner]

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
```

## 7. Sparkle

- Project: https://github.com/sparkle-project/Sparkle
- Version used: 2.11.0 (prebuilt `Sparkle.framework`, fetched by Swift Package
  Manager, which checks it against the checksum in Sparkle's package manifest)
- Used for: checking for and installing app updates. The framework is embedded
  in the app with its helpers (`Autoupdate`, `Updater.app`, `Installer.xpc` and
  `Downloader.xpc`). They are not modified, only signed again.
- License: MIT. The copyright holders are listed in the text below.

Sparkle bundles these components, each under its own license:

- bsdiff 4.3 (`bspatch.c`, `bsdiff.c`): Copyright 2003-2005 Colin Percival (BSD
  2-clause).
- sais-lite (`sais.c`, `sais.h`): Copyright (c) 2008-2010 Yuta Mori (MIT).
- Ed25519 in portable C: Copyright (c) 2015 Orson Peters (zlib license). Sparkle
  uses an altered version.
- `SUSignatureVerifier.m`: Copyright (c) 2011 Mark Hamlin (BSD 2-clause).

Full text, from `LICENSE` in the Sparkle 2.11.0 release:

```
Copyright (c) 2006-2013 Andy Matuschak.
Copyright (c) 2009-2013 Elgato Systems GmbH.
Copyright (c) 2011-2014 Kornel Lesiński.
Copyright (c) 2015-2017 Mayur Pawashe.
Copyright (c) 2014 C.W. Betts.
Copyright (c) 2014 Petroules Corporation.
Copyright (c) 2014 Big Nerd Ranch.
All rights reserved.

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software is furnished to do so,
subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

=================
EXTERNAL LICENSES
=================

bspatch.c and bsdiff.c, from bsdiff 4.3 <http://www.daemonology.net/bsdiff/>:

Copyright 2003-2005 Colin Percival
All rights reserved

Redistribution and use in source and binary forms, with or without
modification, are permitted providing that the following conditions
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING
IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.

--

sais.c and sais.h, from sais-lite (2010/08/07) <https://sites.google.com/site/yuta256/sais>:

The sais-lite copyright is as follows:

Copyright (c) 2008-2010 Yuta Mori All Rights Reserved.

Permission is hereby granted, free of charge, to any person
obtaining a copy of this software and associated documentation
files (the "Software"), to deal in the Software without
restriction, including without limitation the rights to use,
copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES
OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
OTHER DEALINGS IN THE SOFTWARE.

--

Portable C implementation of Ed25519, from https://github.com/orlp/ed25519

Copyright (c) 2015 Orson Peters <orsonpeters@gmail.com>

This software is provided 'as-is', without any express or implied warranty. In no event will the
authors be held liable for any damages arising from the use of this software.

Permission is granted to anyone to use this software for any purpose, including commercial
applications, and to alter it and redistribute it freely, subject to the following restrictions:

1. The origin of this software must not be misrepresented; you must not claim that you wrote the
   original software. If you use this software in a product, an acknowledgment in the product
   documentation would be appreciated but is not required.

2. Altered source versions must be plainly marked as such, and must not be misrepresented as
   being the original software.

3. This notice may not be removed or altered from any source distribution.

--

SUSignatureVerifier.m:

Copyright (c) 2011 Mark Hamlin.

All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted providing that the following conditions
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING
IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.
```

## 8. Phonon Core ML and Phonon 2.5

Copyright 2026 Fermion Research. Catchwind includes Fermion's [Core ML runtime](https://huggingface.co/FermionResearch/Phonon-2.5-English-CoreML/tree/68a18492c2a59b7cb33d3ca5dc06d8be453579e4/bin)
under Apache 2.0 (Section 6). See the [runtime notice](Resources/Licenses/Phonon-Runtime-NOTICE.txt).
The optional English and multilingual models are Fermion's derivatives of
[NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3).
Catchwind uses the published model files without modifying them. See the
[English notice](Resources/Licenses/Phonon-NOTICE.txt),
[multilingual notice](Resources/Licenses/Phonon-Multilingual-NOTICE.txt) and
[CC BY 4.0 license](Resources/Licenses/CC-BY-4.0.txt).

## 9. sherpa-onnx, ONNX Runtime, SpeedASR and Rumble 2 Flash

Catchwind includes [sherpa-onnx 2.0.4](https://github.com/k2-fsa/sherpa-onnx/tree/v2.0.4)
and offers [SpeedASR v1 65M](https://huggingface.co/SpeedAudio261119/SpeedASR-v1-65M/tree/276f8857aecf2667740567c73c83d681501eb534)
from SpeedAudio as an optional download. Both use Apache 2.0 (Section 6).
The app uses the unmodified ONNX export with its English token list.
The optional [Rumble 2 Flash model](https://huggingface.co/Reson8/Rumble-2-Flash)
by Reson8 uses the [8-bit ONNX conversion](https://huggingface.co/csukuangfj/sherpa-onnx-rumble-2-flash-int8-2026-12-04/tree/aab9cec2de7fd216fe9e1ff3320b3ad6456cf345)
published by the sherpa-onnx maintainer under Apache 2.0.

The [ONNX Runtime 1.28.2 build](https://github.com/csukuangfj/onnxruntime-libs/releases/tag/v1.28.2)
includes software from Microsoft and other contributors. See the
[MIT license](Resources/Licenses/ONNX-Runtime-LICENSE.txt) and
[third-party notices](Resources/Licenses/ONNX-Runtime-ThirdPartyNotices.txt).
The MPL 2.0 portions of Eigen are available as
[source](https://github.com/eigen-mirror/eigen/tree/1d8b82b0740839c0de7f1242a3585e3390ff5f33)
with Microsoft's [build instructions and patches](https://github.com/microsoft/onnxruntime/blob/v1.28.2/cmake/external/eigen.cmake).
Catchwind makes no changes to those sources.

## 10. MLX and Qwen3 ASR models

The full source build includes [MLX Swift 0.33.0](https://github.com/ml-explore/mlx-swift/releases/tag/0.33.0)
and the Qwen3-ASR implementation from [MLX Audio Swift](https://github.com/Neywa-Labs/mlx-audio-swift/tree/ea001a1087a813abd1d73d7267fb9f807bddb319).
The [MLX notices](Engines/CatchwindMLX/THIRD_PARTY_NOTICES.txt) list the included
libraries, license texts and source changes. The app includes that file as
`Contents/Resources/CatchwindMLX-Licenses.txt`.

The optional [Qwen3 ASR 0.6B 4-bit package](https://huggingface.co/mlx-community/Qwen3-ASR-0.6B-4bit/tree/313d850181767edf09f00a9c289becca70e58cd0)
uses the MLX Community conversion of [Qwen3 ASR](https://huggingface.co/Qwen/Qwen3-ASR-0.6B).
The optional [Q8 GGUF](https://huggingface.co/handy-computer/Qwen3-ASR-0.6B-gguf/tree/7e7c69a577fa2725dfedbe34b5e999336e30a19b)
is handy-computer’s conversion of the same model for transcribe.cpp (Apache 2.0).
[AISpeech ASR 1206](https://huggingface.co/AISpeech/aispeech-ASR-1206-hf/tree/39b01beffffe49f1c86a214d0d05341d6fbb903a),
[Odesa 1 Mini](https://huggingface.co/SperoAI/odesa-1-mini/tree/7762cbf1880bb1a9a6279ec888d5dbbeeacd2349) and
[Musci ASR Qwen 1019](https://huggingface.co/Musci-research/Musci-ASR-qwen-1019-hf/tree/0f690ed084edb037f18ba097bb9d58bc7639e7ed)
use the publishers’ BF16 weights. Catchwind maps tensor names in memory. All five
packages are available under Apache 2.0 (Section 6).
