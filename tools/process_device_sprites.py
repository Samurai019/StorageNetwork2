#!/usr/bin/env python3
"""
Process high-res generated 1993 retro-industrial artwork into B42-ready assets
for StorageNetwork2:
  - assets/sprites/sn2_crate_base.png, sn2_crate_led.png
  - assets/sprites/sn2_fridge_{s,w,n,e}_base.png, sn2_fridge_{s,w,n,e}_led.png
  - assets/sprites/sn2_incin_{s,w,n,e}_base.png, sn2_incin_{s,w,n,e}_led.png
  - mod/StorageNetwork2/42/media/textures/Item_SN2_{Crate,Fridge,Incinerator}.png

Strictly outputs zero non-black semi-transparent pixels (any pixel with 0 < a < 255
must have r == g == b == 0) so B42 fboRenderChunk never renders white halos.

Usage:
  python tools/process_device_sprites.py
"""

from __future__ import annotations

from collections import deque
import math
from pathlib import Path
from PIL import Image, ImageDraw

TILE_W = 128
TILE_H = 256
BRAIN_DIR = Path(r"C:\Users\Astla\.gemini\antigravity\brain\092e528b-149c-4eae-8a03-7f69ca87b3c1")

RAW_CRATE = BRAIN_DIR / "sn2_crate_raw_1796530519837.jpg"
RAW_FRIDGE_FRONT = BRAIN_DIR / "sn2_fridge_front_wide_raw_1796532535569.jpg"
RAW_FRIDGE_BACK = BRAIN_DIR / "sn2_fridge_back_raw_v2_1796530544437.jpg"
RAW_INCIN_FRONT = BRAIN_DIR / "sn2_incin_front_raw_1796530604958.jpg"
RAW_INCIN_BACK = BRAIN_DIR / "sn2_incin_back_raw_1796530518702.jpg"


def remove_white_bg_floodfill(img: Image.Image, thresh: int = 216) -> Image.Image:
    """Flood-fill near-white background from all 4 edges, preserving interior highlights."""
    rgba = img.convert("RGBA")
    w, h = rgba.size
    px = rgba.load()
    visited = [[False] * w for _ in range(h)]
    q: deque[tuple[int, int]] = deque()

    def is_bg(r: int, g: int, b: int) -> bool:
        return r >= thresh and g >= thresh and b >= thresh and (max(r, g, b) - min(r, g, b)) <= 26

    for x in range(w):
        for y in (0, h - 1):
            r, g, b, _ = px[x, y]
            if is_bg(r, g, b):
                visited[y][x] = True
                q.append((x, y))
    for y in range(h):
        for x in (0, w - 1):
            if not visited[y][x]:
                r, g, b, _ = px[x, y]
                if is_bg(r, g, b):
                    visited[y][x] = True
                    q.append((x, y))

    while q:
        cx, cy = q.popleft()
        px[cx, cy] = (0, 0, 0, 0)
        for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
            if 0 <= nx < w and 0 <= ny < h and not visited[ny][nx]:
                r, g, b, _ = px[nx, ny]
                if is_bg(r, g, b):
                    visited[ny][nx] = True
                    q.append((nx, ny))

    # Defringe 1px near-white boundary pixels touching transparent pixels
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

    return rgba


def dilate_rgb_into_transparent(rgba: Image.Image, radius: int = 4) -> Image.Image:
    """Bleed opaque edge RGB colors outward into transparent pixels (keeping alpha=0)
    so LANCZOS downscaling never mixes black or white into silhouette boundaries."""
    w, h = rgba.size
    out = rgba.copy()
    px = out.load()
    alpha_mask = [[px[x, y][3] > 0 for x in range(w)] for y in range(h)]

    for _ in range(radius):
        updates: list[tuple[int, int, tuple[int, int, int]]] = []
        for y in range(h):
            for x in range(w):
                if alpha_mask[y][x]:
                    continue
                sr = sg = sb = cnt = 0
                for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1)):
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h and alpha_mask[ny][nx]:
                        r, g, b, _ = px[nx, ny]
                        sr += r
                        sg += g
                        sb += b
                        cnt += 1
                if cnt > 0:
                    updates.append((x, y, (sr // cnt, sg // cnt, sb // cnt)))
        if not updates:
            break
        for x, y, rgb in updates:
            px[x, y] = (rgb[0], rgb[1], rgb[2], 0)
            alpha_mask[y][x] = True

    # Restore original alpha channel so dilated pixels stay alpha=0
    orig_px = rgba.load()
    for y in range(h):
        for x in range(w):
            r, g, b, _ = px[x, y]
            px[x, y] = (r, g, b, orig_px[x, y][3])
    return out


def despur_diagonal_edges(rgba: Image.Image) -> Image.Image:
    """Remove isolated 1px protruding nubs while keeping true isometric apexes."""
    w, h = rgba.size
    out = rgba.copy()
    px = out.load()
    to_clear: list[tuple[int, int]] = []
    for y in range(1, h - 1):
        for x in range(1, w - 1):
            if px[x, y][3] == 0:
                continue
            n4 = sum(1 for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1)) if px[x + dx, y + dy][3] == 255)
            n8 = sum(
                1
                for dx in (-1, 0, 1)
                for dy in (-1, 0, 1)
                if (dx != 0 or dy != 0) and px[x + dx, y + dy][3] == 255
            )
            if n4 <= 1 and n8 <= 2:
                to_clear.append((x, y))
    for x, y in to_clear:
        px[x, y] = (0, 0, 0, 0)
    return out


def assert_no_halo_pixels(img: Image.Image, label: str) -> None:
    bad = 0
    for r, g, b, a in img.get_flattened_data():
        if 0 < a < 255 and (r > 0 or g > 0 or b > 0):
            bad += 1
    if bad > 0:
        raise ValueError(f"{label}: detected {bad} non-black semi-transparent pixels!")


def make_body_canvas(
    raw_path: Path,
    target_w: int,
    max_h: int,
    bottom_y: int,
    force_size: tuple[int, int] | None = None,
) -> Image.Image:
    raw = Image.open(raw_path)
    cutout = remove_white_bg_floodfill(raw, thresh=216)
    bbox = cutout.getbbox()
    if not bbox:
        raise RuntimeError(f"Empty cutout for {raw_path.name}!")
    # Pad by 4px so RGB dilation has clean room around tight crops
    pad = 4
    padded = Image.new("RGBA", (bbox[2] - bbox[0] + pad * 2, bbox[3] - bbox[1] + pad * 2), (0, 0, 0, 0))
    padded.paste(cutout.crop(bbox), (pad, pad))

    dilated = dilate_rgb_into_transparent(padded, radius=4)

    inner_w = bbox[2] - bbox[0]
    inner_h = bbox[3] - bbox[1]
    if force_size is not None:
        sx = force_size[0] / inner_w
        sy = force_size[1] / inner_h
        nw = max(1, int(round(padded.width * sx)))
        nh = max(1, int(round(padded.height * sy)))
    else:
        scale = min(target_w / inner_w, max_h / inner_h)
        nw = max(1, int(round(padded.width * scale)))
        nh = max(1, int(round(padded.height * scale)))

    rgb_resized = dilated.convert("RGB").resize((nw, nh), Image.Resampling.LANCZOS)
    alpha_resized = dilated.getchannel("A").resize((nw, nh), Image.Resampling.LANCZOS)

    rp = rgb_resized.load()
    ap = alpha_resized.load()
    body_clean = Image.new("RGBA", (nw, nh), (0, 0, 0, 0))
    bp = body_clean.load()
    for y in range(nh):
        for x in range(nw):
            if ap[x, y] >= 135:
                r, g, b = rp[x, y]
                bp[x, y] = (r, g, b, 255)

    body_clean = despur_diagonal_edges(body_clean)
    cb = body_clean.getbbox()
    if cb:
        body_clean = body_clean.crop(cb)

    paste_x = (TILE_W - body_clean.width) // 2
    paste_y = bottom_y - body_clean.height
    canvas = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    canvas.paste(body_clean, (paste_x, paste_y), body_clean)
    return canvas


def composite_ground_shadow(body_canvas: Image.Image, radius_xy: float = 0.44, max_alpha: int = 110) -> Image.Image:
    shadow = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    sp = shadow.load()
    base_y = 192.0
    for y in range(180, 256):
        for x in range(8, 120):
            dx = (x - 64.0) / 64.0
            dy = (y - base_y) / 32.0
            wx = 0.5 * (dx + dy)
            wy = 0.5 * (dy - dx)
            dist = max(abs(wx - 0.5) / radius_xy, abs(wy - 0.5) / radius_xy)
            if dist <= 1.0:
                alpha = int(max_alpha * (1.0 - dist * dist))
                if alpha > 0:
                    sp[x, y] = (0, 0, 0, alpha)

    final_base = Image.alpha_composite(shadow, body_canvas)
    fp = final_base.load()
    bp = body_canvas.load()
    for y in range(TILE_H):
        for x in range(TILE_W):
            if bp[x, y][3] == 255:
                fp[x, y] = bp[x, y]
    return final_base


def detect_dark_slot_center(
    body_canvas: Image.Image,
    x_range: tuple[int, int],
    y_range: tuple[int, int],
    luma_thresh: int = 28,
) -> tuple[int, int, int] | None:
    """Find the centroid and horizontal span of the darkest recessed LED slot in a search box."""
    bp = body_canvas.load()
    pts: list[tuple[int, int]] = []
    for y in range(max(0, y_range[0]), min(TILE_H, y_range[1])):
        for x in range(max(0, x_range[0]), min(TILE_W, x_range[1])):
            r, g, b, a = bp[x, y]
            if a == 255 and r <= luma_thresh and g <= luma_thresh and b <= luma_thresh:
                pts.append((x, y))
    if not pts:
        return None
    # Keep the largest connected cluster so stray dark rivets don't pull the centroid
    pt_set = set(pts)
    visited: set[tuple[int, int]] = set()
    best_cluster: list[tuple[int, int]] = []
    for p in pts:
        if p in visited:
            continue
        cluster: list[tuple[int, int]] = []
        q: deque[tuple[int, int]] = deque([p])
        visited.add(p)
        while q:
            cx, cy = q.popleft()
            cluster.append((cx, cy))
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    np_ = (cx + dx, cy + dy)
                    if np_ in pt_set and np_ not in visited:
                        visited.add(np_)
                        q.append(np_)
        if len(cluster) > len(best_cluster):
            best_cluster = cluster

    if not best_cluster:
        return None
    xs = [p[0] for p in best_cluster]
    ys = [p[1] for p in best_cluster]
    cx = int(round(sum(xs) / len(xs)))
    cy = int(round(sum(ys) / len(ys)))
    span = max(xs) - min(xs) + 1
    return (cx, cy, span)


def draw_iso_led_bar(
    led: Image.Image,
    body_canvas: Image.Image,
    cx: int,
    cy: int,
    half_len: int,
    slope_dy_per_dx: float,
    thickness: int = 2,
) -> None:
    """Draw a crisp hard-edged white isometric LED bar centered at (cx, cy)."""
    lp = led.load()
    bp = body_canvas.load()
    for dx in range(-half_len, half_len + 1):
        px = cx + dx
        py_base = cy + math.floor(dx * slope_dy_per_dx)
        for t in range(thickness):
            py = py_base + t
            if 0 <= px < TILE_W and 0 <= py < TILE_H and bp[px, py][3] == 255:
                lp[px, py] = (255, 255, 255, 255)


def build_item_icon(body_canvas: Image.Image, led: Image.Image, out_path: Path) -> None:
    tinted_led = Image.new("RGBA", led.size, (0, 0, 0, 0))
    tp = tinted_led.load()
    lp = led.load()
    for y in range(TILE_H):
        for x in range(TILE_W):
            if lp[x, y][3] == 255:
                tp[x, y] = (48, 248, 110, 255)
    icon_src = Image.alpha_composite(body_canvas, tinted_led)
    ib = icon_src.getbbox()
    if ib:
        icon_src = icon_src.crop(ib)
    icon = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    s = min(58.0 / icon_src.width, 58.0 / icon_src.height)
    nw = max(1, int(round(icon_src.width * s)))
    nh = max(1, int(round(icon_src.height * s)))
    ir = icon_src.resize((nw, nh), Image.Resampling.LANCZOS)
    icon.paste(ir, ((64 - nw) // 2, (64 - nh) // 2), ir)
    icon.save(out_path)


def build_crate(sprites_dir: Path, tex_dir: Path) -> tuple[Image.Image, Image.Image]:
    # Crate must match Surface=27 stacking dimensions (~95w x 105h, bottom at y=245, no ground shadow)
    body = make_body_canvas(RAW_CRATE, target_w=94, max_h=107, bottom_y=245)

    # Ensure the bottom 1px contact rim is a clean dark gunmetal seam with zero bright fringe pixels
    bp = body.load()
    for x in range(TILE_W):
        ys = [y for y in range(TILE_H) if bp[x, y][3] == 255]
        if not ys:
            continue
        yb = max(ys)
        r, g, b, _ = bp[x, yb]
        bp[x, yb] = (
            min(46, int(round(r * 0.55))),
            min(46, int(round(g * 0.55))),
            min(46, int(round(b * 0.55))),
            255,
        )
        if yb - 1 >= 0 and bp[x, yb - 1][3] == 255:
            r2, g2, b2, _ = bp[x, yb - 1]
            if (r2 + g2 + b2) / 3.0 > 95.0:
                bp[x, yb - 1] = (
                    int(round(r2 * 0.72)),
                    int(round(g2 * 0.72)),
                    int(round(b2 * 0.72)),
                    255,
                )

    assert_no_halo_pixels(body, "sn2_crate_base.png")
    body.save(sprites_dir / "sn2_crate_base.png")

    led = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    left_slot = detect_dark_slot_center(body, (30, 56), (170, 200), luma_thresh=28)
    right_slot = detect_dark_slot_center(body, (72, 98), (170, 200), luma_thresh=28)
    print(f"[crate] detected LED slots: left={left_slot}, right={right_slot}")
    if left_slot:
        draw_iso_led_bar(led, body, left_slot[0], left_slot[1], half_len=3, slope_dy_per_dx=0.5, thickness=2)
    else:
        draw_iso_led_bar(led, body, 43, 181, half_len=3, slope_dy_per_dx=0.5, thickness=2)
    if right_slot:
        draw_iso_led_bar(led, body, right_slot[0], right_slot[1], half_len=3, slope_dy_per_dx=-0.5, thickness=2)
    else:
        draw_iso_led_bar(led, body, 85, 181, half_len=3, slope_dy_per_dx=-0.5, thickness=2)

    assert_no_halo_pixels(led, "sn2_crate_led.png")
    led.save(sprites_dir / "sn2_crate_led.png")
    build_item_icon(body, led, tex_dir / "Item_SN2_Crate.png")
    return body, led


def build_fridge(sprites_dir: Path, tex_dir: Path) -> dict[str, tuple[Image.Image, Image.Image]]:
    # Wide sturdy fridge (~90px wide x 154px tall, resting at y=246 + shadow)
    front_body = make_body_canvas(RAW_FRIDGE_FRONT, target_w=94, max_h=154, bottom_y=246)
    fb = front_body.getbbox()
    front_wh = (fb[2] - fb[0], fb[3] - fb[1]) if fb else (90, 154)
    back_body = make_body_canvas(RAW_FRIDGE_BACK, target_w=94, max_h=154, bottom_y=246, force_size=front_wh)

    front_led = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    f_slot = detect_dark_slot_center(front_body, (64, 102), (105, 150), luma_thresh=28)
    print(f"[fridge] front LED slot: {f_slot}")
    if f_slot:
        draw_iso_led_bar(front_led, front_body, f_slot[0], f_slot[1], half_len=4, slope_dy_per_dx=-0.5, thickness=2)
    else:
        draw_iso_led_bar(front_led, front_body, 82, 128, half_len=4, slope_dy_per_dx=-0.5, thickness=2)

    back_led = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    b_slot = detect_dark_slot_center(back_body, (64, 96), (112, 155), luma_thresh=28)
    print(f"[fridge] back LED slot: {b_slot}")
    if b_slot:
        draw_iso_led_bar(back_led, back_body, b_slot[0], b_slot[1], half_len=3, slope_dy_per_dx=-0.5, thickness=2)
    else:
        draw_iso_led_bar(back_led, back_body, 74, 134, half_len=3, slope_dy_per_dx=-0.5, thickness=2)

    # Maintain existing SN2 facing layout: s = front SE, w = front SW, n = back SE, e = back SW
    variants = {
        "s": (front_body, front_led),
        "w": (front_body.transpose(Image.Transpose.FLIP_LEFT_RIGHT), front_led.transpose(Image.Transpose.FLIP_LEFT_RIGHT)),
        "n": (back_body, back_led),
        "e": (back_body.transpose(Image.Transpose.FLIP_LEFT_RIGHT), back_led.transpose(Image.Transpose.FLIP_LEFT_RIGHT)),
    }

    out: dict[str, tuple[Image.Image, Image.Image]] = {}
    for d, (b_img, l_img) in variants.items():
        base_with_shadow = composite_ground_shadow(b_img)
        assert_no_halo_pixels(base_with_shadow, f"sn2_fridge_{d}_base.png")
        assert_no_halo_pixels(l_img, f"sn2_fridge_{d}_led.png")
        base_with_shadow.save(sprites_dir / f"sn2_fridge_{d}_base.png")
        l_img.save(sprites_dir / f"sn2_fridge_{d}_led.png")
        out[d] = (base_with_shadow, l_img)

    build_item_icon(front_body, front_led, tex_dir / "Item_SN2_Fridge.png")
    return out


def build_incinerator(sprites_dir: Path, tex_dir: Path) -> dict[str, tuple[Image.Image, Image.Image]]:
    front_body = make_body_canvas(RAW_INCIN_FRONT, target_w=94, max_h=144, bottom_y=246)
    back_body = make_body_canvas(RAW_INCIN_BACK, target_w=94, max_h=144, bottom_y=246)

    front_led = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    f_slot = detect_dark_slot_center(front_body, (68, 102), (160, 198), luma_thresh=28)
    print(f"[incin] front LED slot: {f_slot}")
    if f_slot:
        draw_iso_led_bar(front_led, front_body, f_slot[0], f_slot[1], half_len=4, slope_dy_per_dx=-0.5, thickness=2)
    else:
        draw_iso_led_bar(front_led, front_body, 82, 174, half_len=4, slope_dy_per_dx=-0.5, thickness=2)

    back_led = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    b_slot = detect_dark_slot_center(back_body, (68, 102), (160, 198), luma_thresh=28)
    print(f"[incin] back LED slot: {b_slot}")
    if b_slot:
        draw_iso_led_bar(back_led, back_body, b_slot[0], b_slot[1], half_len=4, slope_dy_per_dx=-0.5, thickness=2)
    else:
        draw_iso_led_bar(back_led, back_body, 82, 174, half_len=4, slope_dy_per_dx=-0.5, thickness=2)

    variants = {
        "s": (front_body, front_led),
        "w": (front_body.transpose(Image.Transpose.FLIP_LEFT_RIGHT), front_led.transpose(Image.Transpose.FLIP_LEFT_RIGHT)),
        "n": (back_body, back_led),
        "e": (back_body.transpose(Image.Transpose.FLIP_LEFT_RIGHT), back_led.transpose(Image.Transpose.FLIP_LEFT_RIGHT)),
    }

    out: dict[str, tuple[Image.Image, Image.Image]] = {}
    for d, (b_img, l_img) in variants.items():
        base_with_shadow = composite_ground_shadow(b_img)
        assert_no_halo_pixels(base_with_shadow, f"sn2_incin_{d}_base.png")
        assert_no_halo_pixels(l_img, f"sn2_incin_{d}_led.png")
        base_with_shadow.save(sprites_dir / f"sn2_incin_{d}_base.png")
        l_img.save(sprites_dir / f"sn2_incin_{d}_led.png")
        out[d] = (base_with_shadow, l_img)

    build_item_icon(front_body, front_led, tex_dir / "Item_SN2_Incinerator.png")
    return out


def make_contact_sheet(
    sprites_dir: Path,
    crate: tuple[Image.Image, Image.Image],
    fridge: dict[str, tuple[Image.Image, Image.Image]],
    incin: dict[str, tuple[Image.Image, Image.Image]],
    out_path: Path,
) -> None:
    term_s = Image.open(sprites_dir / "sn2_term_s_off.png").convert("RGBA")
    term_led = Image.open(sprites_dir / "sn2_term_s_led.png").convert("RGBA")
    wireless = Image.open(sprites_dir / "sn2_wireless_base.png").convert("RGBA")
    wireless_led = Image.open(sprites_dir / "sn2_wireless_led.png").convert("RGBA")

    cells = [
        ("Term S (Ref)", term_s, term_led),
        ("Wireless (Ref)", wireless, wireless_led),
        ("Crate", crate[0], crate[1]),
        ("Fridge S", fridge["s"][0], fridge["s"][1]),
        ("Fridge W", fridge["w"][0], fridge["w"][1]),
        ("Fridge N", fridge["n"][0], fridge["n"][1]),
        ("Fridge E", fridge["e"][0], fridge["e"][1]),
        ("Incin S", incin["s"][0], incin["s"][1]),
        ("Incin W", incin["w"][0], incin["w"][1]),
        ("Incin N", incin["n"][0], incin["n"][1]),
        ("Incin E", incin["e"][0], incin["e"][1]),
    ]

    cols = 6
    rows = 2
    pad = 12
    cw, ch = TILE_W + pad, TILE_H + 28
    sheet = Image.new("RGBA", (cols * cw + pad, rows * ch + pad), (32, 35, 38, 255))
    draw = ImageDraw.Draw(sheet)

    for idx, (label, base_img, led_img) in enumerate(cells):
        c = idx % cols
        r = idx // cols
        x0 = pad + c * cw
        y0 = pad + r * ch
        draw.rectangle([x0, y0, x0 + TILE_W - 1, y0 + TILE_H - 1], outline=(70, 76, 82, 255))

        # Tint LED green to preview active status
        tinted = Image.new("RGBA", led_img.size, (0, 0, 0, 0))
        tp = tinted.load()
        lp = led_img.load()
        for yy in range(TILE_H):
            for xx in range(TILE_W):
                if lp[xx, yy][3] == 255:
                    tp[xx, yy] = (41, 255, 107, 255)
        comp = Image.alpha_composite(base_img, tinted)
        sheet.alpha_composite(comp, (x0, y0))
        draw.text((x0 + 6, y0 + TILE_H + 6), label, fill=(220, 230, 235, 255))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_path)


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent
    sprites_dir = repo_root / "assets" / "sprites"
    tex_dir = repo_root / "mod" / "StorageNetwork2" / "42" / "media" / "textures"

    crate = build_crate(sprites_dir, tex_dir)
    fridge = build_fridge(sprites_dir, tex_dir)
    incin = build_incinerator(sprites_dir, tex_dir)

    contact_path = BRAIN_DIR / "scratch" / "remake_contact_sheet.png"
    make_contact_sheet(sprites_dir, crate, fridge, incin, contact_path)
    print(f"[process_device_sprites] OK: contact sheet saved to {contact_path}")


if __name__ == "__main__":
    main()
