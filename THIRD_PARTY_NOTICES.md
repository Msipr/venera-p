# Third-Party Notices

Venera-P project code is licensed under GPL-3.0 (see [LICENSE](LICENSE)).
The third-party data files listed below are **not** covered by GPL-3.0;
they remain under their original licenses.

## EhTagTranslation Database

- Files: `assets/tags.json`, `assets/tags_tw.json`
  (Chinese tag translation data)
- Source: <https://github.com/EhTagTranslation/Database>
- License: Creative Commons Attribution-NonCommercial-ShareAlike 3.0
  China Mainland （署名-非商业性使用-相同方式共享 3.0 中国大陆，
  CC BY-NC-SA 3.0 CN)
- License text:
  <https://github.com/EhTagTranslation/Database/blob/master/LICENSE.md>

Attribution to EhTagTranslation is required. The data may not be used
for commercial purposes, and derivative works must be shared under the
same license terms.

## OpenCC

- File: `assets/opencc.txt`
  (Simplified/Traditional Chinese conversion data derived from the
  OpenCC dictionaries)
- Source: <https://github.com/BYVoid/OpenCC>
- License: Apache License 2.0 (Apache-2.0)
- License text: <https://github.com/BYVoid/OpenCC/blob/master/LICENSE>

The conversion implementation in `lib/utils/opencc.dart` is Venera-P
project code (GPL-3.0); only the dictionary data in `assets/opencc.txt`
comes from OpenCC.

## Upstream project

- [venera-app/venera](https://github.com/venera-app/venera) — the
  upstream project this fork is based on, licensed under GPL-3.0.
