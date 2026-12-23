"""Ordinary documents through the translated-PDF eraser: pixels of rules, shaded boxes, header bars and
figures changed outside the text, and share of dark text pixels left.

usage: document_erase_check.py make OUT_DIR
       document_erase_check.py run OUT_DIR REPO     (run once per checkout to compare)
"""
import json, sys, tempfile, types
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFont
sys.path.insert(0, str(Path(__file__).resolve().parent))
import manga_bench as mb
S = Path(sys.argv[2]) if len(sys.argv) > 2 else Path('.')
F = '/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc'
FE = '/System/Library/Fonts/Supplemental/Arial.ttf'

def make_pages():
    rng = np.random.default_rng(3)
    for k in range(3):
        W, H = 1240, 1754
        im = Image.new('RGB', (W, H), 'white'); d = ImageDraw.Draw(im)
        text = np.zeros((H, W), bool)
        def put(xy, s, size, fill='black', font=FE):
            f = ImageFont.truetype(font, size)
            d.text(xy, s, font=f, fill=fill)
            bb = d.textbbox(xy, s, font=f)
            text[bb[1]:bb[3], bb[0]:bb[2]] = True
        # header bar
        d.rectangle([0, 0, W, 110], fill=(30, 70, 140))
        put((80, 35), 'Quarterly Report %d' % (k + 1), 40, fill='white')
        y = 170
        for p in range(4):
            for l in range(5):
                put((90, y), 'The committee reviewed the results and agreed on the next steps line %d.' % l, 22)
                y += 34
            y += 20
        # shaded box
        d.rectangle([80, y, W - 80, y + 160], fill=(235, 235, 235), outline=(120, 120, 120), width=2)
        put((110, y + 30), 'Note: figures are preliminary and may change.', 24)
        put((110, y + 80), '注意：数字は暫定値です。', 26, font=F)
        y += 200
        # table
        x0, cols, rows = 90, [0, 330, 660, 1000], 4
        for r in range(rows + 1):
            d.line([x0, y + r * 50, x0 + 1000, y + r * 50], fill='black', width=2)
        for c in cols:
            d.line([x0 + c, y, x0 + c, y + rows * 50], fill='black', width=2)
        for r in range(rows):
            for ci in range(3):
                put((x0 + cols[ci] + 12, y + r * 50 + 12), ['Region', 'Sales', 'Change'][ci] if r == 0 else '%d,%03d' % (rng.integers(1, 99), rng.integers(0, 999)), 22)
        y += rows * 50 + 40
        # figure: bars + caption
        for b in range(6):
            h = int(rng.integers(60, 220))
            d.rectangle([150 + b * 120, y + 240 - h, 220 + b * 120, y + 240], fill=(200, 90, 60))
        d.line([130, y + 240, 900, y + 240], fill='black', width=2)
        put((150, y + 260), 'Figure 1. Sales by month', 22)
        pd = S / f'd{k}'; pd.mkdir(exist_ok=True)
        im.save(pd / 'page.png'); im.save(pd / 'page.pdf', resolution=150.0)
        np.save(pd / 'text.npy', text)

def run(repo):
    import importlib
    sys.path.insert(0, str(repo))
    for m in ('pdf_translator', 'comic_translator'):
        sys.modules.pop(m, None)
    import comic_translator as ct, pdf_translator as pt
    ct.translate_batch = lambda texts, *a, **k: (['\u2060'] * len(texts), None)
    if hasattr(pt, 'translate_batch'):
        pt.translate_batch = ct.translate_batch
    res = []
    for pd in sorted(p for p in S.glob('d*') if p.is_dir()):
        text = np.load(pd / 'text.npy')
        with tempfile.TemporaryDirectory() as t:
            t = Path(t)
            ev = mb.vision_page(repo, pd / 'page.pdf')
            page = types.SimpleNamespace(lines=ev.get('lines') or [], blocks=ev.get('blocks') or [], regions=[], is_vertical=False)
            doc = types.SimpleNamespace(file=str(pd / 'page.pdf'), pages=[page])
            pt.export_translated_pdf(doc, t / 'o.pdf', target_lang='zh-Hans', engine='google', persona='general',
                                     export_cbz_path=t / 'o.cbz', text_regions_model=None, inpaint_model=None, compress_jpeg=False)
            out = mb.read_cbz_page(t / 'o.cbz')
            plain = mb.render_plain(repo, pd / 'page.pdf', t)
        sz = out.size
        tm = np.asarray(Image.fromarray(text.astype(np.uint8) * 255).resize(sz, Image.Resampling.NEAREST)) > 0
        o = np.asarray(out).astype(int); p = np.asarray(plain.resize(sz)).astype(int)
        ch = np.abs(o - p).max(2) > 48
        art = ch & ~mb.dilate(tm, 8)
        dark_text = tm & (p.mean(2) < 100)
        left = dark_text & (o.mean(2) < 150)
        res.append((pd.name, int(art.sum()), round(100 * left.sum() / max(1, dark_text.sum()), 2)))
        out.save(S / f'{pd.name}_{Path(repo).name}.png')
    return res

if __name__ == '__main__':
    S.mkdir(parents=True, exist_ok=True)
    if sys.argv[1] == 'make':
        make_pages()
    else:
        print(run(Path(sys.argv[3])))
