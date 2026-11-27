"""Per-pixel 3D render of a takoyaki (numpy), used for the Takomic icon and the in-app orb.

Sphere geometry with normals, procedural bump (crust), material regions (crust, sauce,
mayonnaise as a raised tube, aonori), Blinn-Phong lighting with a key, fill and rim light,
ambient occlusion and a contact shadow. Katsuobushi flakes are rendered as separate
translucent layers so the app can make them "dance" with the voice.

Usage: python tools/render_takoyaki.py <out_dir>
Outputs (transparent PNG unless noted):
  takoyaki_cooked.png   the ball with sauce, mayo, aonori          (app orb, mic ON)
  takoyaki_raw.png      plain batter ball                            (app orb, mic OFF)
  flake_1..4.png        katsuobushi flakes                          (app, animated)
  icon.png              opaque 1024 icon on indigo 青海波
"""

import math
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

N = 2048                     # render size (downsampled at the end)
rng = np.random.default_rng(42)


def noise2d(res, octaves=5, persistence=0.55, seed=0):
    """Fractal value noise in [0,1] at N x N."""
    g = np.random.default_rng(seed)
    total = np.zeros((N, N), np.float32)
    amp, norm = 1.0, 0.0
    for o in range(octaves):
        cells = res * (2 ** o)
        grid = (g.random((cells, cells)) * 255).astype(np.uint8)
        layer = np.array(Image.fromarray(grid).resize((N, N), Image.BICUBIC), np.float32) / 255
        total += layer * amp
        norm += amp
        amp *= persistence
    return total / norm


def normalize(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-6)


def topping_texture(T=2048, seed=5):
    """Top-view texture of the toppings: a thin mayonnaise lattice and aonori flecks.

    Returns (alpha, mayo_height, colour) as float arrays; the disk of radius T/2 maps to
    the ball as seen from above.
    """
    rnd = random.Random(seed)
    alpha = Image.new("L", (T, T), 0)
    height = Image.new("L", (T, T), 0)
    col = Image.new("RGB", (T, T), (255, 250, 235))
    da, dh = ImageDraw.Draw(alpha), ImageDraw.Draw(height)
    c = T / 2

    # Mayonnaise: two crossing families of thin, slightly wobbly lines (the 網目 pattern),
    # with uneven thickness like a squeeze bottle.
    for angle, count in ((math.radians(32), 5), (math.radians(-38), 4)):
        dx, dy = math.cos(angle), math.sin(angle)
        px, py = -dy, dx
        spacing = T * 0.155
        for k in range(count):
            off = (k - (count - 1) / 2) * spacing + rnd.uniform(-0.03, 0.03) * T
            phase = rnd.uniform(0, 6.28)
            for i in range(900):
                s = (i / 899 - 0.5) * T * 0.95
                wob = T * 0.008 * math.sin(s / T * 18 + phase)
                x = c + dx * s + px * (off + wob)
                y = c + dy * s + py * (off + wob)
                if (x - c) ** 2 + (y - c) ** 2 > (T * 0.42) ** 2:
                    continue
                r = T * 0.0135 * (0.78 + 0.44 * (0.5 + 0.5 * math.sin(s / T * 7 + phase * 1.7)))
                da.ellipse([x - r, y - r, x + r, y + r], fill=255)
                dh.ellipse([x - r * 0.75, y - r * 0.75, x + r * 0.75, y + r * 0.75], fill=255)

    # Aonori: irregular little flakes in several greens, on top of everything.
    dc = ImageDraw.Draw(col)
    for _ in range(380):
        rr = math.sqrt(rnd.random()) * T * 0.44
        a = rnd.uniform(0, 6.283)
        x, y = c + rr * math.cos(a), c + rr * math.sin(a)
        size = T * rnd.uniform(0.009, 0.018)   # clearly visible flakes
        pts = [(x + size * rnd.uniform(0.5, 1.2) * math.cos(t), y + size * rnd.uniform(0.5, 1.2) * math.sin(t))
               for t in sorted(rnd.uniform(0, 6.283) for _ in range(rnd.randint(4, 7)))]
        g = rnd.choice([(34, 84, 22), (48, 104, 30), (24, 66, 18), (62, 122, 40)])
        dc.polygon(pts, fill=g)
        da.polygon(pts, fill=255)
        dh.polygon(pts, fill=0)  # aonori sits on top of the mayo

    height = height.filter(ImageFilter.GaussianBlur(T * 0.004))
    alpha = alpha.filter(ImageFilter.GaussianBlur(1.0))
    return (np.array(alpha, np.float32) / 255, np.array(height, np.float32) / 255,
            np.array(col, np.float32) / 255)


def render_ball(cooked=True):
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    cx, cy, R = N * 0.5, N * 0.48, N * 0.31
    X, Y = (xx - cx) / R, (yy - cy) / R
    rr = X * X + Y * Y
    inside = rr < 1.0
    Z = np.sqrt(np.clip(1 - rr, 0, 1))
    n = np.stack([X, Y, Z], -1)

    # --- surface coordinates: tilt so the top of the ball faces the viewer a bit
    tilt = math.radians(28)
    ny_t = n[..., 1] * math.cos(tilt) - n[..., 2] * math.sin(tilt)   # "up" component (negative = top)
    nz_t = n[..., 1] * math.sin(tilt) + n[..., 2] * math.cos(tilt)
    top = -ny_t                                                       # 1 at the crown, -1 underneath

    # --- crust bump and colour
    bump = noise2d(10, 5, 0.55, seed=1)
    fine = noise2d(48, 3, 0.5, seed=2)
    height = bump * 0.7 + fine * 0.3
    gy, gx = np.gradient(height)
    strength = 5.5 if cooked else 3.0
    n_b = normalize(n + np.stack([-gx * strength * N / 400, -gy * strength * N / 400, np.zeros_like(gx)], -1))

    if cooked:
        crust_lo = np.array([0.70, 0.36, 0.10]); crust_hi = np.array([1.0, 0.76, 0.38])
    else:
        crust_lo = np.array([0.86, 0.72, 0.50]); crust_hi = np.array([0.99, 0.92, 0.76])
    burn = noise2d(6, 4, 0.6, seed=3)
    albedo = crust_lo + (crust_hi - crust_lo) * np.clip(0.25 + 0.9 * (1 - burn[..., None]) * 0.8 + 0.15 * top[..., None], 0, 1)
    rough_spec, shin = 0.10, 12.0
    spec_k = np.full((N, N), rough_spec, np.float32)
    shininess = np.full((N, N), shin, np.float32)
    normal = n_b

    if cooked:
        # --- sauce cap with a drippy edge
        edge_noise = noise2d(8, 4, 0.6, seed=4)
        sauce_line = 0.05 + 0.22 * (edge_noise - 0.5) + 0.10 * np.sin(np.arctan2(Y, X) * 5)
        sauce = np.clip((top - sauce_line) * 18, 0, 1)
        sauce_col = np.array([0.24, 0.09, 0.035]) * (0.9 + 0.3 * fine[..., None])
        albedo = albedo * (1 - sauce[..., None]) + sauce_col * sauce[..., None]
        # sauce is smoother: blend toward the plain sphere normal
        normal = normalize(normal * (1 - sauce[..., None] * 0.8) + n * sauce[..., None] * 0.8)
        spec_k = spec_k * (1 - sauce) + 0.85 * sauce
        shininess = shininess * (1 - sauce) + 70 * sauce

        # --- toppings (mayonnaise lattice + aonori) painted on a top-view texture, then
        #     wrapped onto the ball through the tilted "from above" coordinates
        tex_a, tex_mayo_h, tex_col = topping_texture()
        T = tex_a.shape[0]
        tu = np.clip(((n[..., 0] + 1) / 2 * (T - 1)).astype(int), 0, T - 1)
        tv = np.clip(((1 - (nz_t + 1) / 2)) * (T - 1), 0, T - 1).astype(int)
        on_top = np.clip(sauce * 1.4, 0, 1) * (top > 0)
        a_map = tex_a[tv, tu] * on_top
        h_map = tex_mayo_h[tv, tu] * on_top
        c_map = tex_col[tv, tu]
        hy, hx = np.gradient(h_map)
        normal = normalize(normal + np.stack([-hx * 18, -hy * 18, np.zeros_like(hx)], -1))
        albedo = albedo * (1 - a_map[..., None]) + c_map * a_map[..., None]
        mayo_glow = np.clip(h_map * 1.4, 0, 1)
        spec_k = spec_k * (1 - mayo_glow) + 0.35 * mayo_glow
        shininess = shininess * (1 - mayo_glow) + 30 * mayo_glow
    else:
        mayo_glow = np.zeros((N, N), np.float32)

    # --- lighting
    L_key = normalize(np.array([-0.55, -0.75, 0.75]))
    L_fill = normalize(np.array([0.8, -0.2, 0.6]))
    L_rim = normalize(np.array([0.3, 0.9, -0.2]))
    V = np.array([0, 0, 1.0])
    ndl = np.clip((normal * L_key).sum(-1), 0, 1)
    ndf = np.clip((normal * L_fill).sum(-1), 0, 1)
    H = normalize(L_key + V)
    spec = np.clip((normal * H).sum(-1), 0, 1) ** shininess * spec_k
    rim = np.clip(1 - normal[..., 2], 0, 1) ** 3 * np.clip((normal * L_rim).sum(-1) + 0.4, 0, 1)
    ao = 0.55 + 0.45 * np.clip(0.5 - Y * 0.6, 0, 1)                  # darker underneath
    color = albedo * (0.18 + 0.95 * ndl[..., None] + 0.25 * ndf[..., None]) * ao[..., None]
    color = color * (1 - mayo_glow[..., None] * 0.55) + albedo * mayo_glow[..., None] * 0.55 * (0.75 + 0.3 * ndl[..., None])
    warm = np.array([1.0, 0.92, 0.80])
    color = color + spec[..., None] * warm + rim[..., None] * np.array([1.0, 0.70, 0.45]) * 0.25

    alpha = np.clip((1 - np.sqrt(rr)) * R / 1.2, 0, 1)                # anti-aliased silhouette
    rgba = np.zeros((N, N, 4), np.float32)
    rgba[..., :3] = np.clip(color, 0, 1)
    rgba[..., 3] = alpha
    img = Image.fromarray((rgba * 255).astype(np.uint8), "RGBA")

    # contact shadow under the ball
    sh = Image.new("L", (N, N), 0)
    ImageDraw.Draw(sh).ellipse([cx - R * 0.85, cy + R * 0.86, cx + R * 0.85, cy + R * 1.08], fill=170)
    sh = sh.filter(ImageFilter.GaussianBlur(N * 0.025))
    shadow = Image.new("RGBA", (N, N), (10, 4, 2, 0))
    shadow.putalpha(sh)
    return Image.alpha_composite(shadow, img), (cx, cy, R)


def render_flake(seed, length, width):
    """A katsuobushi shaving: paper-thin and translucent, torn ragged edges, reddish-brown
    grain running along its length, and light/dark bands where it curls (transparent PNG)."""
    g = np.random.default_rng(seed)
    s_w, s_h = int(length * 1.25), int(width * 3.2)
    yy, xx = np.mgrid[0:s_h, 0:s_w].astype(np.float32)
    x0 = (s_w - length) / 2
    u = (xx - x0) / length                                    # 0..1 along the shaving
    centre = s_h / 2 + width * 0.38 * np.sin(u * math.pi * 1.7 + seed) + width * 0.12 * np.sin(u * 9 + seed)

    def edge_noise(cells, amp):
        v = g.random(cells).astype(np.float32)
        return np.interp(np.clip(u[0], 0, 1), np.linspace(0, 1, cells), v)[None, :] * amp

    base = width / 2 * (0.40 + 0.60 * np.clip(np.sin(np.clip(u, 0, 1) * math.pi), 0, 1) ** 0.6)
    top_edge = base * (0.85 + edge_noise(30, 0.35) + edge_noise(90, 0.12))      # torn, ragged
    bot_edge = base * (0.85 + edge_noise(30, 0.35) + edge_noise(90, 0.12))
    dy = yy - centre
    inside = (u > 0) & (u < 1) & (dy > -top_edge) & (dy < bot_edge)
    t = np.where(dy < 0, dy / np.maximum(top_edge, 1), dy / np.maximum(bot_edge, 1))  # -1..1 across

    # The sheet as a rippled, cupped, twisted surface: light it from its height field so the
    # ripples catch highlights and the folds fall into shade, like a real shaving.
    ph = g.uniform(0, 6.28, 4)
    h = (0.55 * np.sin(u * math.pi * 2 * 2.3 + ph[0])           # long waves along the length
         + 0.18 * np.sin(u * math.pi * 2 * 6.0 + ph[1])          # small crinkles
         + 0.45 * t ** 2                                         # cupped across the width
         + 0.35 * t * np.sin(u * math.pi * 2 * 1.2 + ph[2]))     # twist
    h = h * width * 0.9
    hy, hx = np.gradient(h)
    nrm = np.stack([-hx, -hy, np.ones_like(hx)], -1)
    nrm = nrm / np.linalg.norm(nrm, axis=-1, keepdims=True)
    Lf = np.array([-0.45, -0.70, 0.55]); Lf = Lf / np.linalg.norm(Lf)
    Hf = Lf + np.array([0, 0, 1.0]); Hf = Hf / np.linalg.norm(Hf)
    ndl = np.clip((nrm * Lf).sum(-1), 0, 1)
    fold = 0.38 + 0.72 * ndl + 0.30 * np.clip((nrm * Hf).sum(-1), 0, 1) ** 24
    fold = fold + 0.10 * (1 - np.abs(t))                     # light shining through the thin sheet
    # grain: streaks stretched along the length
    streak = Image.fromarray((g.random((max(4, s_h // 3), 10)) * 255).astype(np.uint8)).resize((s_w, s_h), Image.BICUBIC)
    streak = np.array(streak, np.float32) / 255
    fine = Image.fromarray((g.random((max(4, s_h // 2), 70)) * 255).astype(np.uint8)).resize((s_w, s_h), Image.BICUBIC)
    fine = np.array(fine, np.float32) / 255
    grain = np.clip(streak * 0.6 + fine * 0.4, 0, 1)
    light = np.array([0.96, 0.80, 0.70])     # pale pink-beige
    dark = np.array([0.66, 0.32, 0.26])      # reddish-brown grain
    grain = np.clip((grain - 0.35) * 1.8, 0, 1)        # sharper, more visible streaks
    col = light * (1 - grain[..., None] * 0.6) + dark * grain[..., None] * 0.6
    col = col * fold[..., None]
    # translucency: thinner (more see-through) towards the torn edges and the ends
    thin = np.clip(1 - np.abs(t) ** 2.5, 0.25, 1) * np.clip(np.sin(np.clip(u, 0, 1) * math.pi) * 3, 0.3, 1)
    a = inside.astype(np.float32) * (0.70 + 0.27 * thin) * (0.88 + 0.12 * grain)
    a_img = Image.fromarray((a * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.6))
    # a slightly darker rim where the edge is torn
    rim = np.clip((np.abs(t) - 0.82) * 6, 0, 1) * inside
    col = col * (1 - rim[..., None] * 0.25)
    rgba = np.concatenate([np.clip(col, 0, 1), (np.array(a_img, np.float32) / 255)[..., None]], -1)
    out = Image.fromarray((rgba * 255).astype(np.uint8), "RGBA")
    return out.crop(out.getbbox())


def seigaiha_bg(size):
    img = Image.new("RGB", (size, size), (12, 19, 40))
    d = ImageDraw.Draw(img)
    R = size * 0.115
    for row in range(int(size / (R * 0.5)) + 3):
        cy = row * R * 0.5
        off = (R if row % 2 else 0) - R
        for col in range(int(size / (2 * R)) + 3):
            cx = off + col * 2 * R
            d.ellipse([cx - R, cy - R, cx + R, cy + R], fill=(12, 19, 40))
            for f in (1.0, 0.78, 0.56, 0.34):
                rr = R * f
                d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=(26, 40, 74), width=max(2, int(size * 0.003)))
    # warm glow in the centre, calmer pattern around the ball
    arr = np.array(img, np.float32) / 255
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32) / size
    d0 = np.sqrt((xx - 0.5) ** 2 + (yy - 0.5) ** 2)
    arr = arr * (1 - 0.5 * np.clip(1 - d0 / 0.7, 0, 1)[..., None])
    arr += (np.clip(1 - d0 / 0.6, 0, 1) ** 2)[..., None] * np.array([0.50, 0.24, 0.08]) * 0.8
    return Image.fromarray((np.clip(arr, 0, 1) * 255).astype(np.uint8), "RGB")


def main(out_dir):
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    cooked, (cx, cy, R) = render_ball(True)
    raw, _ = render_ball(False)
    cooked.resize((1024, 1024), Image.LANCZOS).save(out / "takoyaki_cooked.png")
    raw.resize((1024, 1024), Image.LANCZOS).save(out / "takoyaki_raw.png")
    k = N / 1100  # render flakes at final resolution (no upscaling blur)
    flakes = [render_flake(i + 1, L * k, Wd * k) for i, (L, Wd) in
              enumerate([(230, 70), (260, 78), (200, 62), (180, 56), (210, 64), (160, 50), (190, 58)])]
    for i, f in enumerate(flakes):
        f.resize((f.width // 2, f.height // 2), Image.LANCZOS).save(out / f"flake_{i + 1}.png")
    # Icon: ball + flakes on 青海波.
    bg = seigaiha_bg(N).convert("RGBA")
    ball = cooked.copy()
    # Piled on the crown, a couple hanging over the shoulders.
    placements = [(-0.34, -0.82, -32), (0.02, -0.96, 6), (0.36, -0.80, 38), (-0.12, -0.70, -14),
                  (0.20, -0.66, 20), (-0.50, -0.64, -55), (0.52, -0.60, 58)]
    for f, (fx, fy, ang) in zip(flakes, placements):
        fl = f.rotate(ang, expand=True, resample=Image.BICUBIC)
        sh = Image.new("RGBA", fl.size, (30, 8, 2, 0))
        sh.putalpha(fl.split()[3].point(lambda v: int(v * 0.45)).filter(ImageFilter.GaussianBlur(8)))
        px, py = int(cx + fx * R - fl.width / 2), int(cy + fy * R - fl.height / 2)
        ball.alpha_composite(sh, (px + 6, py + 12))
        ball.alpha_composite(fl, (px, py))
    icon = Image.alpha_composite(bg, ball).convert("RGB").resize((1024, 1024), Image.LANCZOS)
    icon.save(out / "icon.png")
    print("wrote", out)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "takoyaki")
