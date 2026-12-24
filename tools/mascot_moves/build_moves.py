#!/usr/bin/env python3
"""Cuts VIMO's own film into one move per activity.

    python3 tools/mascot_moves/build_moves.py

Needs ffmpeg, Pillow and numpy. Reads assets/images/vimo_dance.mp4 and
design/mascot/source/vimo_talk.webp and writes assets/mascot/moves/. Nothing is
drawn anew: every picture is the original art, only sorted, lined up and freed
of the sparks that would hang still in a held pose.

  *.webp       held poses, 520 x 468, the size of the film
  face_*.webp  mouth and eye shapes that lie over calm.webp
  play_*.webp  short moves, 40 pictures a second, played once
  moves.json   sizes, places and lengths for lib/mascot/companion_moves.dart
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'assets/mascot/moves'
W, H, FPS = 520, 468, 40
yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)

frames = Path(tempfile.mkdtemp(prefix='vimo_moves_'))
subprocess.run(['ffmpeg', '-v', 'error', '-i', str(ROOT / 'assets/images/vimo_dance.mp4'),
                '-vf', f'fps={FPS},scale={W}:{H}:flags=lanczos', '-start_number', '0',
                str(frames / 'd%04d.png')], check=True)
talk = Image.open(ROOT / 'design/mascot/source/vimo_talk.webp')


def film(i):
    return np.asarray(Image.open(frames / f'd{i:04d}.png').convert('RGB')).astype(np.float32)


def spoken(i):
    talk.seek(i)
    return np.asarray(talk.convert('RGB').resize((W, H), Image.LANCZOS)).astype(np.float32)


def picture(a):
    return Image.fromarray(np.clip(a + .5, 0, 255).astype(np.uint8))


def mix(a, b, mask):
    return a * (1 - mask[..., None]) + b * mask[..., None]


def oval(cx, cy, rx, ry, degrees, feather):
    a = np.deg2rad(degrees)
    u = (xx - cx) * np.cos(a) + (yy - cy) * np.sin(a)
    v = -(xx - cx) * np.sin(a) + (yy - cy) * np.cos(a)
    t = np.clip((1 - np.sqrt((u / rx) ** 2 + (v / ry) ** 2)) * min(rx, ry) / feather, 0, 1)
    return t * t * (3 - 2 * t)


def beside(left, right, column=268, feather=8):
    """The girl of one picture next to the calf of another."""
    t = np.clip((xx - column + feather) / (2 * feather), 0, 1)
    return mix(left, right, t * t * (3 - 2 * t))


def without_sparks(a, hearts=()):
    """Sparks belong to a moving film. In a held pose they would hang still."""
    im = picture(a)
    sky = np.asarray(im.filter(ImageFilter.MedianFilter(25))).astype(np.float32)
    soft = np.asarray(im.filter(ImageFilter.GaussianBlur(1))).astype(np.float32)
    figure = (sky[..., 2] - sky[..., 0] < 1) | (sky.min(-1) < 196)
    grow = Image.fromarray((figure * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(15))
    free = np.asarray(grow.filter(ImageFilter.GaussianBlur(2))) < 8
    spark = (np.abs(soft - sky).max(-1) > 5) & free & (yy < 400)
    m = Image.fromarray((spark * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(9))
    m = np.asarray(m.filter(ImageFilter.GaussianBlur(2))).astype(np.float32) / 255 * free
    a = mix(a, sky, m)
    for x, y, r in hearts:
        calm_hair = np.asarray(picture(a).filter(ImageFilter.MedianFilter(21))).astype(np.float32)
        a = mix(a, calm_hair, oval(x, y, r, r, 0, 3))
    return a


# --- lining a face up with the calm pose --------------------------------------

def sample(img, x, y):
    x = np.clip(x, 0, W - 1.001)
    y = np.clip(y, 0, H - 1.001)
    x0, y0 = x.astype(int), y.astype(int)
    fx, fy = (x - x0)[..., None], (y - y0)[..., None]
    return (img[y0, x0] * (1 - fx) * (1 - fy) + img[y0, x0 + 1] * fx * (1 - fy)
            + img[y0 + 1, x0] * (1 - fx) * fy + img[y0 + 1, x0 + 1] * fx * fy)


def simplex(f, start, step, rounds):
    points = [np.array(start, float)]
    points += [points[0] + np.eye(len(start))[i] * step[i] for i in range(len(start))]
    values = [f(p) for p in points]
    for _ in range(rounds):
        order = np.argsort(values)
        points = [points[k] for k in order]
        values = [values[k] for k in order]
        centre = np.mean(points[:-1], 0)
        away = centre + (centre - points[-1])
        v = f(away)
        if v < values[0]:
            far = centre + 2 * (centre - points[-1])
            w = f(far)
            points[-1], values[-1] = (far, w) if w < v else (away, v)
        elif v < values[-2]:
            points[-1], values[-1] = away, v
        else:
            near = centre + .5 * (points[-1] - centre)
            v = f(near)
            if v < values[-1]:
                points[-1], values[-1] = near, v
            else:
                points = [points[0]] + [points[0] + .5 * (p - points[0]) for p in points[1:]]
                values = [f(p) for p in points]
    k = int(np.argmin(values))
    return points[k], values[k]


def line_up(source, onto, ring, shift):
    """Moves, turns and scales [source] until it covers [onto] inside [ring]."""
    px, py, target = xx[ring], yy[ring], onto[ring]
    cx, cy = px.mean(), py.mean()

    def at(p, x, y):
        c, s = np.cos(p[3] / 100) * p[2], np.sin(p[3] / 100) * p[2]
        return sample(source, cx + c * (x - cx) - s * (y - cy) + p[0],
                      cy + s * (x - cx) + c * (y - cy) + p[1])

    def cost(p):
        return np.minimum(np.abs(at(p, px, py) - target).mean(-1), 40).mean()

    tries = [simplex(cost, [shift[0] + dx, shift[1] + dy, 1, 0], [2, 2, .02, 1], 70)
             for dx in (-3, 0, 3) for dy in (-3, 0, 3)]
    best, value = simplex(cost, min(tries, key=lambda t: t[1])[0], [.5, .5, .005, .3], 80)
    if value > 13:
        sys.exit(f'a face does not fit the calm pose: {value:.1f}')
    return at(best, xx.ravel(), yy.ravel()).reshape(H, W, 3)


# --- held poses ---------------------------------------------------------------

film_calm = np.median(np.stack([film(i) for i in (56, 57, 58, 59)]), 0)
calm = without_sparks(film_calm)
poses = {
    'calm': calm,
    'calm_smile': beside(calm, without_sparks(film(61))),
    'hear': beside(without_sparks(film(238)), calm),
    'hear_smile': without_sparks(film(238)),
    'hear_hoof': without_sparks(film(233)),
    'ask': without_sparks(film(245)),
    'ask_near': without_sparks(film(251), hearts=[(101, 153, 11)]),
    # Shown for a moment where moving pictures are switched off.
    'wave': without_sparks(film(17)),
    'joy': film(72),
    'hug': film(383),
}

# --- mouth and eyes over the calm pose ----------------------------------------

mouth = oval(206, 182, 27, 18, -20, 6)
lids = np.maximum(oval(179, 157, 19, 17, -10, 4), oval(212, 147, 13, 17, -10, 4))
shut = np.maximum(oval(178, 149, 25, 25, -12, 5), oval(211, 140, 15, 24, -6, 5))
shut *= 1 - oval(195.4, 134, 7, 10, 0, 3)  # the bindi stays where it is
face = (xx > 150) & (xx < 232) & (yy > 128) & (yy < 172) & (mouth == 0)
head = (xx > 120) & (xx < 235) & (yy > 95) & (yy < 200) & (shut == 0) & (mouth == 0)
closed = np.median(np.stack([film(i) for i in (64, 65, 66)]), 0)
shapes = {
    'round': (line_up(spoken(5), film_calm, face, (13, -1)), mouth),
    'open': (line_up(spoken(7), film_calm, face, (13, -1)), mouth),
    'wide': (line_up(spoken(22), film_calm, face, (13, -1)), mouth),
    'half': (line_up(film(62), film_calm, head, (0, 0)), lids),
    'shut': (line_up(closed, film_calm, head, (0, 0)), shut),
}

# --- short moves ----------------------------------------------------------------

plays = {
    'wave': range(13, 56),
    'joy': range(70, 122),
    'hug': range(324, 384),
}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.glob('*'):
        old.unlink()
    told = {'width': W, 'height': H, 'fps': FPS, 'poses': sorted(poses), 'faces': {}, 'plays': {}}
    for name, a in poses.items():
        picture(a).save(OUT / f'{name}.webp', quality=92, method=6)
    for name, (a, mask) in shapes.items():
        ys, xs = np.where(mask > 0)
        x0, y0, x1, y1 = (int(v) for v in (xs.min(), ys.min(), xs.max() + 1, ys.max() + 1))
        rgba = np.dstack([np.clip(a + .5, 0, 255), mask * 255])[y0:y1, x0:x1].astype(np.uint8)
        Image.fromarray(rgba, 'RGBA').save(OUT / f'face_{name}.webp', quality=95, method=6, exact=True)
        told['faces'][name] = [x0, y0, x1 - x0, y1 - y0]
    for name, picked in plays.items():
        first, *rest = [picture(film(i)) for i in picked]
        first.save(OUT / f'play_{name}.webp', save_all=True, append_images=rest,
                   duration=1000 // FPS, loop=1, quality=84, method=6)
        told['plays'][name] = len(picked)
    (OUT / 'moves.json').write_text(json.dumps(told, indent=1) + '\n')
    for f in sorted(OUT.iterdir()):
        print(f'{f.stat().st_size / 1024:7.1f} KB  {f.name}')


main()
