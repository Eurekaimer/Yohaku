"""Run with fontTools and the original LXGW WenKai GB Screen 1.530 TTF."""

import hashlib
import sys
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont

root = Path(__file__).resolve().parents[1]
source = Path(sys.argv[1])
if hashlib.sha256(source.read_bytes()).hexdigest() != '0df4009ac9dce6eb3b8cb4c4e90de67bb9745e8992a255c03a58dd5fe3f1e503':
    sys.exit('Expected the original LXGW WenKai GB Screen 1.530 TTF')

# Keep GB 2312, traditional forms of its characters, UI text, kana and punctuation.
chars = {bytes((a, b)).decode('gb2312', 'ignore')
         for a in range(0xa1, 0xf8) for b in range(0xa1, 0xff)}
chars.discard('')
for path in (root / 'lib').rglob('*.dart'):
    chars.update(path.read_text(encoding='utf8'))
for dictionary in ('STCharacters', 'TWVariants', 'HKVariants'):
    path = root / f'assets/opencc/{dictionary}.txt'
    for line in path.read_text(encoding='utf8').splitlines():
        key, _, forms = line.partition('\t')
        if key in chars:
            chars.update(forms)
points = set(map(ord, chars)) | set(range(0x250)) | set(range(0x2000, 0x2070))
points.update(range(0x3000, 0x3100))
points.update(range(0xff01, 0xfff0))
font = TTFont(source, recalcTimestamp=False)
options = subset.Options()
options.name_IDs = ['*']
options.name_languages = ['*']
subsetter = subset.Subsetter(options)
subsetter.populate(unicodes=points)
subsetter.subset(font)
# OFL reserved family names cannot identify this installable derivative.
for record in font['name'].names:
    name = {1: 'Yohaku WenKai', 3: 'Yohaku WenKai:1.530',
            4: 'Yohaku WenKai Regular', 6: 'YohakuWenKai-Regular'}.get(record.nameID)
    if name:
        record.string = name.encode(record.getEncoding())
font.save(root / 'assets/fonts/YohakuWenKai.ttf')
