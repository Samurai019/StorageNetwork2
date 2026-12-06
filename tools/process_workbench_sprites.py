#!/usr/bin/env python3
"""
Process high-res generated 1993 retro-industrial 2x1 Smart Workbench artwork into
B42-ready tileset sprites, LED masks, working spark animation frames, and 64x64 item icon:
  - assets/sprites/sn2_bench_{s,e,n,w}_{0,1}_f{0,1,2,3}.png (32 files, 128x256)
  - assets/sprites/sn2_bench_{s,e,n,w}_{0,1}_led.png         (8 files,  128x256)
  - mod/StorageNetwork2/42/media/textures/Item_SN2_Workbench.png (64x64)

Strictly outputs zero non-black semi-transparent pixels (any pixel with 0 < a < 255
must have r == g == b == 0) so B42 fboRenderChunk never renders white halos.

Usage:
  python tools/process_workbench_sprites.py
"""

from __future__ import annotations

from collections import deque
import math
from pathlib import Path
from PIL import Image

from process_device_sprites import (
    TILE_H,
    TILE_W,
    assert_no_halo_pixels,
    despur_diagonal_edges,
    dilate_rgb_into_transparent,
    remove_white_bg_floodfill,
)

CANVAS_W = 192
CANVAS_H = 288

BRAIN_DIR = Path(r"C:\Users\Astla\.gemini\antigravity\brain\092e528b-149c-4eae-8a03-7f69ca87b3c1")
RAW_BENCH_FRONT = BRAIN_DIR / "sn2_bench_front_raw_v3_1796555951313.jpg"
RAW_BENCH_BACK = BRAIN_DIR / "sn2_bench_back_raw_v4_1796556163346.jpg"

# Raw bounding box & 2:1 affine transform into 192x288 virtual 2x1 canvas.
# Anchors raw front-most foot (650, 978) to iso point (128.0, 281.5), scaling vertical
# axis by 0.500 / 0.561 so both bench isometric axes match strict 2:1 (0.500) slope.
SCALE_X = 176.0 / 750.0
SCALE_Y = SCALE_X * (0.500 / 0.561)
ANCHOR_RAW_X = 650.0
ANCHOR_RAW_Y = 978.0
ANCHOR_SX = 128.0
ANCHOR_SY = 281.5
TX = ANCHOR_SX - ANCHOR_RAW_X * SCALE_X
TY = ANCHOR_SY - ANCHOR_RAW_Y * SCALE_Y

# Action points in raw 1024x1024 coordinates:
#   front ('s'): welder tip/workpiece + table saw blade slot
#   back  ('n'): table saw blade slot + welder tip/workpiece
RAW_SPARK_POINTS = {
    "front": [
        (344.0, 405.0, "weld"),
        (628.0, 522.0, "saw"),
    ],
    "back": [
        (366.0, 418.0, "saw"),
        (672.0, 468.0, "weld"),
    ],
}

# Verified recessed LED bezel centers & half-lengths in 192x288 coords
LED_SLOTS = {
    "front": [
        (42, 187, 4),
        (97, 214, 4),
    ],
    "back": [
        (42, 187, 4),
        (100, 215, 3),
    ],
}

SPARK_CORE = (255, 252, 218)
SPARK_YELLOW = (255, 214, 58)
SPARK_ORANGE = (255, 122, 28)
SPARK_EMBER = (218, 72, 18)


def raw_to_canvas(rx: float, ry: float) -> tuple[float, float]:
    return TX + rx * SCALE_X, TY + ry * SCALE_Y


def remove_interior_white_holes(cutout: Image.Image, thresh: int = 216, min_area: int = 40) -> Image.Image:
    """Also clear enclosed see-through white holes trapped inside gantry frames or under shelves."""
    out = cutout.copy()
    w, h = out.size
    px = out.load()
    visited = [[False] * w for _ in range(h)]

    def is_bg(r: int, g: int, b: int, a: int) -> bool:
        return a > 0 and r >= thresh and g >= thresh and b >= thresh and (max(r, g, b) - min(r, g, b)) <= 26

    for y in range(h):
        for x in range(w):
            if visited[y][x]:
                continue
            r, g, b, a = px[x, y]
            if not is_bg(r, g, b, a):
                continue
            comp: list[tuple[int, int]] = []
            q: deque[tuple[int, int]] = deque([(x, y)])
            visited[y][x] = True
            while q:
                cx, cy = q.popleft()
                comp.append((cx, cy))
                for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
                    if 0 <= nx < w and 0 <= ny < h and not visited[ny][nx]:
                        nr, ng, nb, na = px[nx, ny]
                        if is_bg(nr, ng, nb, na):
                            visited[ny][nx] = True
                            q.append((nx, ny))
            if len(comp) >= min_area:
                for cx, cy in comp:
                    px[cx, cy] = (0, 0, 0, 0)

    # Defringe 1px near-white boundary pixels bordering newly opened holes
    to_clear: list[tuple[int, int]] = []
    for y in range(1, h - 1):
        for x in range(1, w - 1):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            if r >= 195 and g >= 195 and b >= 195 and (max(r, g, b) - min(r, g, b)) <= 26:
                if (
                    px[x - 1, y][3] == 0
                    or px[x + 1, y][3] == 0
                    or px[x, y - 1][3] == 0
                    or px[x, y + 1][3] == 0
                ):
                    to_clear.append((x, y))
    for x, y in to_clear:
        px[x, y] = (0, 0, 0, 0)
    return out


def build_bench_body_canvas(raw_path: Path) -> Image.Image:
    """Extract bench cutout, clear gantry holes, dilate RGB before resize, and anchor onto 192x288 canvas."""
    raw = Image.open(raw_path)
    cutout = remove_white_bg_floodfill(raw, thresh=216)
    cutout = remove_interior_white_holes(cutout, thresh=216, min_area=40)
    bbox = cutout.getbbox()
    if not bbox:
        raise RuntimeError(f"Empty cutout for {raw_path.name}!")

    pad = 8
    padded = Image.new("RGBA", (bbox[2] - bbox[0] + pad * 2, bbox[3] - bbox[1] + pad * 2), (0, 0, 0, 0))
    padded.paste(cutout.crop(bbox), (pad, pad))

    dilated = dilate_rgb_into_transparent(padded, radius=4)

    nw = max(1, int(round(padded.width * SCALE_X)))
    nh = max(1, int(round(padded.height * SCALE_Y)))
    rgb_resized = dilated.convert("RGB").resize((nw, nh), Image.Resampling.LANCZOS)
    alpha_resized = dilated.getchannel("A").resize((nw, nh), Image.Resampling.LANCZOS)

    rp = rgb_resized.load()
    ap = alpha_resized.load()
    body = Image.new("RGBA", (nw, nh), (0, 0, 0, 0))
    bp = body.load()
    for y in range(nh):
        for x in range(nw):
            if ap[x, y] >= 135:
                r, g, b = rp[x, y]
                bp[x, y] = (r, g, b, 255)

    body = despur_diagonal_edges(body)

    # Exact screen origin of padded.crop((0,0)) top-left pixel (bbox[0] - pad, bbox[1] - pad)
    paste_x = int(round(TX + (bbox[0] - pad) * SCALE_X))
    paste_y = int(round(TY + (bbox[1] - pad) * SCALE_Y))

    canvas = Image.new("RGBA", (CANVAS_W, CANVAS_H), (0, 0, 0, 0))
    canvas.paste(body, (paste_x, paste_y), body)
    return canvas


def add_bench_ground_shadow(body_canvas: Image.Image) -> Image.Image:
    """Composite a subtle pure-black isometric 2x1 ground shadow strictly behind opaque body pixels."""
    shadow = Image.new("RGBA", (CANVAS_W, CANVAS_H), (0, 0, 0, 0))
    sp = shadow.load()
    base_y = 192.0
    max_alpha = 86

    for y in range(186, CANVAS_H):
        for x in range(4, CANVAS_W - 4):
            dx = (x - 64.0) / 64.0
            dy = (y - base_y) / 32.0
            wx = 0.5 * (dx + dy)
            wy = 0.5 * (dy - dx)
            # 2x1 tile footprint spans wx in [0, 2], wy in [0, 1]
            dx_n = abs(wx - 1.0) / 0.96
            dy_n = abs(wy - 0.5) / 0.46
            dist = max(dx_n, dy_n)
            if dist <= 1.0:
                alpha = int(max_alpha * (1.0 - dist * dist))
                if alpha > 0:
                    sp[x, y] = (0, 0, 0, alpha)

    out = Image.alpha_composite(shadow, body_canvas)
    op = out.load()
    bp = body_canvas.load()
    for y in range(CANVAS_H):
        for x in range(CANVAS_W):
            if bp[x, y][3] == 255:
                op[x, y] = bp[x, y]
    return out


def draw_iso_led_bar_192(
    led: Image.Image,
    body_canvas: Image.Image,
    cx: int,
    cy: int,
    half_len: int = 4,
    slope: float = 0.5,
    thickness: int = 2,
) -> None:
    """Draw a crisp 2:1 isometric white LED mask bar centered at (cx, cy)."""
    lp = led.load()
    bp = body_canvas.load()
    for dx in range(-half_len, half_len + 1):
        px = cx + dx
        py_base = cy + math.floor(dx * slope)
        for t in range(thickness):
            py = py_base + t
            if 0 <= px < CANVAS_W and 0 <= py < CANVAS_H and bp[px, py][3] == 255:
                lp[px, py] = (255, 255, 255, 255)


def build_led_canvas(body_canvas: Image.Image, kind: str) -> Image.Image:
    led = Image.new("RGBA", (CANVAS_W, CANVAS_H), (0, 0, 0, 0))
    for cx, cy, half_len in LED_SLOTS[kind]:
        draw_iso_led_bar_192(led, body_canvas, cx, cy, half_len=half_len, slope=0.5, thickness=2)
    return led


def render_work_frame(base_with_shadow: Image.Image, body_only: Image.Image, kind: str, frame: int) -> Image.Image:
    """Add opaque crisp welding/saw sparks and subtle warm surface bounce for frames 1..3."""
    if frame == 0:
        return base_with_shadow.copy()

    out = base_with_shadow.copy()
    op = out.load()
    bp = body_only.load()

    # Deterministic per-frame particle patterns relative to (cx, cy)
    weld_patterns = {
        1: [
            (0, 0, SPARK_CORE), (1, 0, SPARK_CORE), (0, -1, SPARK_CORE), (-1, 0, SPARK_YELLOW),
            (-2, -2, SPARK_YELLOW), (-4, -5, SPARK_ORANGE), (2, -2, SPARK_YELLOW), (5, -4, SPARK_ORANGE),
            (-6, -1, SPARK_EMBER), (6, 1, SPARK_EMBER), (-3, 2, SPARK_YELLOW), (3, 3, SPARK_ORANGE),
            (1, -6, SPARK_YELLOW), (-1, -8, SPARK_EMBER),
        ],
        2: [
            (0, 0, SPARK_CORE), (-1, 0, SPARK_CORE), (1, 1, SPARK_YELLOW), (0, -1, SPARK_YELLOW),
            (-3, -4, SPARK_CORE), (-5, -7, SPARK_ORANGE), (3, -3, SPARK_YELLOW), (6, -6, SPARK_EMBER),
            (-7, 0, SPARK_ORANGE), (4, 2, SPARK_YELLOW), (8, 3, SPARK_EMBER), (-2, 3, SPARK_ORANGE),
            (-5, 4, SPARK_EMBER), (2, -5, SPARK_YELLOW),
        ],
        3: [
            (0, 0, SPARK_CORE), (0, 1, SPARK_CORE), (1, -1, SPARK_YELLOW), (-1, -1, SPARK_YELLOW),
            (-4, -2, SPARK_YELLOW), (-7, -4, SPARK_EMBER), (2, -4, SPARK_CORE), (4, -7, SPARK_ORANGE),
            (7, -2, SPARK_ORANGE), (-2, -6, SPARK_ORANGE), (-5, 1, SPARK_EMBER), (5, 4, SPARK_EMBER),
            (-1, 4, SPARK_YELLOW), (3, -1, SPARK_YELLOW),
        ],
    }
    saw_patterns = {
        1: [
            (0, 0, SPARK_CORE), (1, -1, SPARK_YELLOW), (-2, -3, SPARK_YELLOW), (-5, -5, SPARK_ORANGE),
            (-7, -7, SPARK_EMBER), (3, -3, SPARK_ORANGE), (-4, 1, SPARK_ORANGE), (4, 0, SPARK_EMBER),
        ],
        2: [
            (0, 0, SPARK_CORE), (-1, -1, SPARK_CORE), (-3, -4, SPARK_YELLOW), (-6, -7, SPARK_ORANGE),
            (2, -4, SPARK_YELLOW), (5, -6, SPARK_EMBER), (-5, -1, SPARK_EMBER), (2, 1, SPARK_ORANGE),
        ],
        3: [
            (0, 0, SPARK_YELLOW), (1, 0, SPARK_CORE), (-1, -3, SPARK_YELLOW), (-4, -6, SPARK_ORANGE),
            (-8, -8, SPARK_EMBER), (4, -2, SPARK_YELLOW), (6, -4, SPARK_EMBER), (-3, 0, SPARK_ORANGE),
        ],
    }

    # 1) Subtle warm opaque illumination on surrounding tabletop metal (only on alpha=255 body pixels)
    for rx, ry, mode in RAW_SPARK_POINTS[kind]:
        cx, cy = raw_to_canvas(rx, ry)
        icx, icy = int(round(cx)), int(round(cy))
        radius = 8 if mode == "weld" else 6
        strength = 0.28 if mode == "weld" else 0.18
        for y in range(max(0, icy - radius), min(CANVAS_H, icy + radius + 1)):
            for x in range(max(0, icx - radius), min(CANVAS_W, icx + radius + 1)):
                if bp[x, y][3] != 255:
                    continue
                d = math.hypot(x - icx, y - icy)
                if d <= radius:
                    w = strength * (1.0 - d / radius) ** 2
                    r, g, b, _ = op[x, y]
                    nr = min(255, int(round(r * (1.0 - w) + 255 * w)))
                    ng = min(255, int(round(g * (1.0 - w) + 175 * w)))
                    nb = min(255, int(round(b * (1.0 - w) + 60 * w)))
                    op[x, y] = (nr, ng, nb, 255)

    # 2) Crisp 100%-opaque spark particles
    for rx, ry, mode in RAW_SPARK_POINTS[kind]:
        cx, cy = raw_to_canvas(rx, ry)
        icx, icy = int(round(cx)), int(round(cy))
        pts = weld_patterns[frame] if mode == "weld" else saw_patterns[frame]
        for dx, dy, col in pts:
            px, py = icx + dx, icy + dy
            if 2 <= px < CANVAS_W - 2 and 2 <= py < CANVAS_H - 2:
                op[px, py] = (col[0], col[1], col[2], 255)

    return out


def split_x_at_y(y: int) -> int:
    """
    Seam boundary in 192x288 for facing 's' and 'n':
    Follows physical tabletop divider from back seam (~110 at y<=169) to front seam (~68 at y>=192),
    and tapers to <=64 near y>=254 so every pixel with y>=256 falls strictly inside half 1 [64..192, 32..288].
    """
    if y <= 169:
        return 112
    if y < 192:
        t = (y - 169) / (192 - 169)
        return int(round(112 * (1.0 - t) + 68 * t))
    if y <= 246:
        return 68
    return max(64, 68 - (y - 246) // 2)


def slice_192_to_halves(canvas: Image.Image, mirrored: bool, label: str) -> tuple[Image.Image, Image.Image]:
    """
    Losslessly slice a 192x288 canvas into half 0 (128x256) and half 1 (128x256).
    For 's'/'n' (mirrored=False): half 0 is at (0,0,128,256), half 1 is at (64,32,192,288).
    For 'w'/'e' (mirrored=True):  half 0 is at (64,0,192,256), half 1 is at (0,32,128,288).
    """
    h0 = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    h1 = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    cp = canvas.load()
    p0 = h0.load()
    p1 = h1.load()

    for y in range(CANVAS_H):
        sx = split_x_at_y(y)
        sx_mirror = CANVAS_W - sx
        for x in range(CANVAS_W):
            rgba = cp[x, y]
            if rgba[3] == 0:
                continue
            if not mirrored:
                go_h0 = (x < sx) and (y < TILE_H)
            else:
                go_h0 = (x >= sx_mirror) and (y < TILE_H)

            if go_h0:
                tx = x if not mirrored else (x - 64)
                ty = y
                if not (0 <= tx < TILE_W and 0 <= ty < TILE_H):
                    raise RuntimeError(f"{label} half0 clip at ({x},{y}) -> ({tx},{ty})")
                p0[tx, ty] = rgba
            else:
                tx = (x - 64) if not mirrored else x
                ty = y - 32
                if not (0 <= tx < TILE_W and 0 <= ty < TILE_H):
                    raise RuntimeError(f"{label} half1 clip at ({x},{y}) -> ({tx},{ty})")
                p1[tx, ty] = rgba

    assert_no_halo_pixels(h0, f"{label}_0")
    assert_no_halo_pixels(h1, f"{label}_1")
    return h0, h1


def build_workbench_icon(front_body: Image.Image, front_led: Image.Image, out_path: Path) -> None:
    """Render crisp 64x64 Item_SN2_Workbench.png from full 2x1 front body + green LEDs."""
    tinted_led = Image.new("RGBA", front_led.size, (0, 0, 0, 0))
    tp = tinted_led.load()
    lp = front_led.load()
    for y in range(CANVAS_H):
        for x in range(CANVAS_W):
            if lp[x, y][3] == 255:
                tp[x, y] = (48, 248, 110, 255)
    src = Image.alpha_composite(front_body, tinted_led)
    ib = src.getbbox()
    if ib:
        src = src.crop(ib)

    # Dilate RGB before resizing so 64x64 edges have zero dark/white halo
    pad = 4
    padded = Image.new("RGBA", (src.width + pad * 2, src.height + pad * 2), (0, 0, 0, 0))
    padded.paste(src, (pad, pad))
    dilated = dilate_rgb_into_transparent(padded, radius=3)

    s = min(58.0 / src.width, 58.0 / src.height)
    nw = max(1, int(round(padded.width * s)))
    nh = max(1, int(round(padded.height * s)))
    rgb_r = dilated.convert("RGB").resize((nw, nh), Image.Resampling.LANCZOS)
    alp_r = dilated.getchannel("A").resize((nw, nh), Image.Resampling.LANCZOS)
    icon_crop = Image.new("RGBA", (nw, nh), (0, 0, 0, 0))
    ip, rp, ap = icon_crop.load(), rgb_r.load(), alp_r.load()
    for y in range(nh):
        for x in range(nw):
            a = ap[x, y]
            if a >= 90:
                r, g, b = rp[x, y]
                ip[x, y] = (r, g, b, a)
    cb = icon_crop.getbbox()
    if cb:
        icon_crop = icon_crop.crop(cb)
    icon = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    icon.paste(icon_crop, ((64 - icon_crop.width) // 2, (64 - icon_crop.height) // 2), icon_crop)
    icon.save(out_path)


def save_contact_sheet(
    sprites_dir: Path,
    icon_path: Path,
    out_path: Path,
) -> None:
    """Assemble sliced half 0 + half 1 sprites back into 2x1 views on neutral floor to verify seams."""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    cell_w, cell_h = 220, 300
    cols, rows = 4, 2
    sheet = Image.new("RGBA", (cell_w * cols, cell_h * rows + 80), (148, 148, 148, 255))

    def tint_led(led_img: Image.Image, rgb: tuple[int, int, int]) -> Image.Image:
        t = Image.new("RGBA", led_img.size, (0, 0, 0, 0))
        tp, lp = t.load(), led_img.load()
        for y in range(TILE_H):
            for x in range(TILE_W):
                if lp[x, y][3] == 255:
                    tp[x, y] = (*rgb, 255)
        return t

    # Row 0: s, e, n, w idle f0 + green LED (assembled from half 0 + half 1!)
    # Row 1: s_f1, s_f2, s_f3, w_f1 + blue LED (assembled from half 0 + half 1!)
    tests = [
        (0, 0, "s", 0, (48, 248, 110)),
        (1, 0, "e", 0, (48, 248, 110)),
        (2, 0, "n", 0, (48, 248, 110)),
        (3, 0, "w", 0, (48, 248, 110)),
        (0, 1, "s", 1, (70, 210, 255)),
        (1, 1, "s", 2, (70, 210, 255)),
        (2, 1, "s", 3, (70, 210, 255)),
        (3, 1, "w", 1, (70, 210, 255)),
    ]

    for col, row, d, frame, led_rgb in tests:
        ox = col * cell_w + 14
        oy = row * cell_h + 6
        h0 = Image.open(sprites_dir / f"sn2_bench_{d}_0_f{frame}.png").convert("RGBA")
        h1 = Image.open(sprites_dir / f"sn2_bench_{d}_1_f{frame}.png").convert("RGBA")
        l0 = Image.open(sprites_dir / f"sn2_bench_{d}_0_led.png").convert("RGBA")
        l1 = Image.open(sprites_dir / f"sn2_bench_{d}_1_led.png").convert("RGBA")

        if d in ("s", "n"):
            p0, p1 = (0, 0), (64, 32)
        else:
            p0, p1 = (64, 0), (0, 32)

        sheet.paste(h0, (ox + p0[0], oy + p0[1]), h0)
        sheet.paste(tint_led(l0, led_rgb), (ox + p0[0], oy + p0[1]), tint_led(l0, led_rgb))
        sheet.paste(h1, (ox + p1[0], oy + p1[1]), h1)
        sheet.paste(tint_led(l1, led_rgb), (ox + p1[0], oy + p1[1]), tint_led(l1, led_rgb))

    icon = Image.open(icon_path).convert("RGBA")
    sheet.paste(icon, (20, rows * cell_h + 8), icon)
    sheet.save(out_path)


def main() -> None:
    repo = Path(__file__).resolve().parent.parent
    sprites_dir = repo / "assets" / "sprites"
    tex_dir = repo / "mod" / "StorageNetwork2" / "42" / "media" / "textures"
    sprites_dir.mkdir(parents=True, exist_ok=True)
    tex_dir.mkdir(parents=True, exist_ok=True)

    front_body = build_bench_body_canvas(RAW_BENCH_FRONT)
    front_shadow = add_bench_ground_shadow(front_body)
    front_led = build_led_canvas(front_body, "front")

    back_body = build_bench_body_canvas(RAW_BENCH_BACK)
    back_shadow = add_bench_ground_shadow(back_body)
    back_led = build_led_canvas(back_body, "back")

    for frame in (0, 1, 2, 3):
        # s (front) and w (mirror of s)
        s_full = render_work_frame(front_shadow, front_body, "front", frame)
        s0, s1 = slice_192_to_halves(s_full, mirrored=False, label=f"sn2_bench_s_f{frame}")
        s0.save(sprites_dir / f"sn2_bench_s_0_f{frame}.png")
        s1.save(sprites_dir / f"sn2_bench_s_1_f{frame}.png")

        w_full = s_full.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        w0, w1 = slice_192_to_halves(w_full, mirrored=True, label=f"sn2_bench_w_f{frame}")
        w0.save(sprites_dir / f"sn2_bench_w_0_f{frame}.png")
        w1.save(sprites_dir / f"sn2_bench_w_1_f{frame}.png")

        # n (back) and e (mirror of n)
        n_full = render_work_frame(back_shadow, back_body, "back", frame)
        n0, n1 = slice_192_to_halves(n_full, mirrored=False, label=f"sn2_bench_n_f{frame}")
        n0.save(sprites_dir / f"sn2_bench_n_0_f{frame}.png")
        n1.save(sprites_dir / f"sn2_bench_n_1_f{frame}.png")

        e_full = n_full.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        e0, e1 = slice_192_to_halves(e_full, mirrored=True, label=f"sn2_bench_e_f{frame}")
        e0.save(sprites_dir / f"sn2_bench_e_0_f{frame}.png")
        e1.save(sprites_dir / f"sn2_bench_e_1_f{frame}.png")

    # Slice LED masks
    sl0, sl1 = slice_192_to_halves(front_led, mirrored=False, label="sn2_bench_s_led")
    sl0.save(sprites_dir / "sn2_bench_s_0_led.png")
    sl1.save(sprites_dir / "sn2_bench_s_1_led.png")

    wl0, wl1 = slice_192_to_halves(front_led.transpose(Image.Transpose.FLIP_LEFT_RIGHT), mirrored=True, label="sn2_bench_w_led")
    wl0.save(sprites_dir / "sn2_bench_w_0_led.png")
    wl1.save(sprites_dir / "sn2_bench_w_1_led.png")

    nl0, nl1 = slice_192_to_halves(back_led, mirrored=False, label="sn2_bench_n_led")
    nl0.save(sprites_dir / "sn2_bench_n_0_led.png")
    nl1.save(sprites_dir / "sn2_bench_n_1_led.png")

    el0, el1 = slice_192_to_halves(back_led.transpose(Image.Transpose.FLIP_LEFT_RIGHT), mirrored=True, label="sn2_bench_e_led")
    el0.save(sprites_dir / "sn2_bench_e_0_led.png")
    el1.save(sprites_dir / "sn2_bench_e_1_led.png")

    icon_path = tex_dir / "Item_SN2_Workbench.png"
    build_workbench_icon(front_body, front_led, icon_path)

    sheet_path = BRAIN_DIR / "scratch" / "workbench_remake_check.png"
    save_contact_sheet(sprites_dir, icon_path, sheet_path)

    # Verify LED pixel counts on every mask
    for d in ("s", "e", "n", "w"):
        for h in (0, 1):
            m = Image.open(sprites_dir / f"sn2_bench_{d}_{h}_led.png")
            cnt = sum(1 for _, _, _, a in m.get_flattened_data() if a == 255)
            print(f"sn2_bench_{d}_{h}_led.png: {cnt} white px")
    print(f"OK: generated 40 workbench sprites + 64x64 icon + contact sheet ({sheet_path})")


if __name__ == "__main__":
    main()
