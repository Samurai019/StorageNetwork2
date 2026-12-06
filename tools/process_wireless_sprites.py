#!/usr/bin/env python3
"""
Process high-res generated realistic 1993 retro-industrial images into B42-ready
assets for StorageNetwork2:
  - assets/sprites/sn2_wireless_base.png  (128x256 RGBA, binary body alpha + pure black shadow)
  - assets/sprites/sn2_wireless_led.png   (128x256 RGBA, hard-edged white LED mask)
  - mod/StorageNetwork2/42/media/textures/Item_SN2_WirelessStation.png   (64x64 RGBA)
  - mod/StorageNetwork2/42/media/textures/Item_SN2_WirelessTerminal.png  (64x64 RGBA)

Usage:
  python tools/process_wireless_sprites.py
"""

from __future__ import annotations

from collections import deque
import os
from pathlib import Path
from PIL import Image, ImageDraw

TILE_W = 128
TILE_H = 256
ART_DIR = Path(os.environ.get("SN2_ART_DIR", Path(__file__).resolve().parent.parent / "scratch"))


def remove_white_bg_floodfill(img: Image.Image, thresh: int = 212) -> Image.Image:
    """Flood-fill near-white background from all 4 edges, preserving interior highlights."""
    rgba = img.convert("RGBA")
    w, h = rgba.size
    px = rgba.load()
    visited = [[False] * w for _ in range(h)]
    q: deque[tuple[int, int]] = deque()

    def is_bg(r: int, g: int, b: int) -> bool:
        return r >= thresh and g >= thresh and b >= thresh and (max(r, g, b) - min(r, g, b)) <= 28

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

    # 2-pass high-res outer-fringe cleanup: strip pale anti-aliased fringe adjacent to transparent background
    for _pass in range(2):
        to_clear: list[tuple[int, int]] = []
        for y in range(1, h - 1):
            for x in range(1, w - 1):
                r, g, b, a = px[x, y]
                if a == 0:
                    continue
                adj_bg = (
                    px[x - 1, y][3] == 0
                    or px[x + 1, y][3] == 0
                    or px[x, y - 1][3] == 0
                    or px[x, y + 1][3] == 0
                )
                if adj_bg and (r + g + b) >= 420 and (max(r, g, b) - min(r, g, b)) <= 36:
                    to_clear.append((x, y))
        for x, y in to_clear:
            px[x, y] = (0, 0, 0, 0)

    return rgba


def binarize_and_decontaminate(img: Image.Image, alpha_cut: int = 175) -> Image.Image:
    """Strictly binarize alpha (0 or 255) and strip white-blended silhouette fringes."""
    out = img.copy().convert("RGBA")
    w, h = out.size
    px = out.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a < alpha_cut:
                px[x, y] = (0, 0, 0, 0)
            else:
                px[x, y] = (r, g, b, 255)

    # Identify silhouette edge pixels (opaque adjacent to transparent) and decontaminate white bleed
    is_edge = [[False] * w for _ in range(h)]
    for y in range(h):
        for x in range(w):
            if px[x, y][3] == 0:
                continue
            for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                if not (0 <= nx < w and 0 <= ny < h) or px[nx, ny][3] == 0:
                    is_edge[y][x] = True
                    break

    updates: list[tuple[int, int, tuple[int, int, int, int]]] = []
    for y in range(h):
        for x in range(w):
            if not is_edge[y][x]:
                continue
            r, g, b, _ = px[x, y]
            lum = (r + g + b) / 3.0
            inward_rgb: list[tuple[int, int, int]] = []
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if dx == 0 and dy == 0:
                        continue
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h and px[nx, ny][3] == 255 and not is_edge[ny][nx]:
                        nr, ng, nb, _ = px[nx, ny]
                        inward_rgb.append((nr, ng, nb))
            if inward_rgb:
                ar = sum(c[0] for c in inward_rgb) // len(inward_rgb)
                ag = sum(c[1] for c in inward_rgb) // len(inward_rgb)
                ab = sum(c[2] for c in inward_rgb) // len(inward_rgb)
                alum = (ar + ag + ab) / 3.0
                if lum > alum + 10:
                    updates.append((x, y, (ar, ag, ab, 255)))
            elif lum > 135:
                # Isolated thin-edge pixel brighter than dark steel -> darken slightly to prevent bright rim
                f = 0.72
                updates.append((x, y, (int(r * f), int(g * f), int(b * f), 255)))

    for x, y, col in updates:
        px[x, y] = col
    return out


def assert_no_halo_pixels(img: Image.Image, label: str) -> None:
    bad = 0
    for r, g, b, a in img.get_flattened_data():
        if 0 < a < 255 and (r > 0 or g > 0 or b > 0):
            bad += 1
    if bad > 0:
        raise ValueError(f"{label}: detected {bad} non-black semi-transparent pixels!")


def build_station_assets(raw_path: Path, sprites_dir: Path, tex_dir: Path) -> None:
    raw = Image.open(raw_path)
    cutout = remove_white_bg_floodfill(raw, thresh=212)
    bbox = cutout.getbbox()
    if not bbox:
        raise RuntimeError("Empty cutout for wireless station!")
    cropped = cutout.crop(bbox)

    # Scale station so its width matches ~82px (compact 1-tile pedestal matching sn2_term/sn2_crate)
    target_w = 82
    scale = target_w / cropped.width
    target_h = int(round(cropped.height * scale))
    if target_h > 224:
        scale = 224.0 / cropped.height
        target_w = int(round(cropped.width * scale))
        target_h = 224

    resized = cropped.resize((target_w, target_h), Image.Resampling.BOX)
    body_clean = binarize_and_decontaminate(resized, alpha_cut=175)

    # Place centered horizontally at x=64, bottom foot resting at y=246
    paste_x = (TILE_W - target_w) // 2
    paste_y = 246 - target_h

    body_canvas = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    body_canvas.paste(body_clean, (paste_x, paste_y), body_clean)

    # Pure black soft ground contact shadow under pedestal (y around 224 diamond)
    shadow = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    sp = shadow.load()
    base_y = 192.0
    for y in range(180, 256):
        for x in range(10, 118):
            dx = (x - 64.0) / 64.0
            dy = (y - base_y) / 32.0
            wx = 0.5 * (dx + dy)
            wy = 0.5 * (dy - dx)
            dist = max(abs(wx - 0.5) / 0.44, abs(wy - 0.5) / 0.44)
            if dist <= 1.0:
                alpha = int(110 * (1.0 - dist * dist))
                if alpha > 0:
                    sp[x, y] = (0, 0, 0, alpha)

    final_base = Image.alpha_composite(shadow, body_canvas)
    # Ensure binary body on top stays 100% opaque while shadow stays pure black
    fp = final_base.load()
    bp = body_canvas.load()
    for y in range(TILE_H):
        for x in range(TILE_W):
            if bp[x, y][3] == 255:
                fp[x, y] = bp[x, y]

    assert_no_halo_pixels(final_base, "sn2_wireless_base.png")
    final_base.save(sprites_dir / "sn2_wireless_base.png")

    # Save dark-background verification composite in scratch/
    dark_check = Image.new("RGBA", (TILE_W, TILE_H), (28, 30, 32, 255))
    dark_check = Image.alpha_composite(dark_check, final_base)
    scratch_dir = ART_DIR / "scratch"
    scratch_dir.mkdir(parents=True, exist_ok=True)
    dark_check.save(scratch_dir / "wireless_dark_check.png")

    # Build crisp LED mask by detecting the top glass beacon + front recessed panel interior
    led = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    lp = led.load()

    # 1) Top beacon glass: top 14px of the station bounding box where pixel is opaque & near center
    top_y = paste_y
    for y in range(max(0, top_y + 1), min(TILE_H, top_y + 12)):
        for x in range(58, 70):
            r, g, b, a = bp[x, y]
            if a == 255 and (r + g + b) < 420:
                lp[x, y] = (255, 255, 255, 255)

    # 2) Front recessed indicator glass panel on lower-left SW face (sloped at 2:1 isometric +0.5 dy/dx)
    panel_hits: list[tuple[int, int]] = []
    for y in range(208, 240):
        for x in range(30, 60):
            r, g, b, a = bp[x, y]
            if a == 255 and r < 48 and g < 48 and b < 48:
                panel_hits.append((x, y))
    if panel_hits:
        min_px = min(p[0] for p in panel_hits) + 2
        max_px = max(p[0] for p in panel_hits) - 2
        if max_px > min_px + 4:
            # Find y center near left end and right end of the panel
            left_ys = [py for px_, py in panel_hits if px_ <= min_px + 3]
            right_ys = [py for px_, py in panel_hits if px_ >= max_px - 3]
            y_left = sum(left_ys) / len(left_ys) if left_ys else 220.0
            y_right = sum(right_ys) / len(right_ys) if right_ys else (y_left + (max_px - min_px) * 0.5)
            bar_idx = 0
            for bx in range(min_px, max_px - 1, 4):
                t = (bx - min_px) / max(1, max_px - min_px)
                cy = int(round(y_left + (y_right - y_left) * t))
                bar_h = 1 if bar_idx < 2 else (2 if bar_idx < 4 else 3)
                for dx in (0, 1):
                    for dy in range(-bar_h + 1, 2):
                        xx, yy = bx + dx, cy + dy
                        if 0 <= xx < TILE_W and 0 <= yy < TILE_H and bp[xx, yy][3] == 255:
                            lp[xx, yy] = (255, 255, 255, 255)
                bar_idx += 1

    assert_no_halo_pixels(led, "sn2_wireless_led.png")
    led.save(sprites_dir / "sn2_wireless_led.png")

    # 64x64 station icon (tint LED green for icon preview)
    tinted_led = Image.new("RGBA", led.size, (0, 0, 0, 0))
    tp = tinted_led.load()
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
    icon.save(tex_dir / "Item_SN2_WirelessStation.png")


def build_handheld_icon(raw_path: Path, tex_dir: Path) -> None:
    raw = Image.open(raw_path)
    cutout = remove_white_bg_floodfill(raw, thresh=212)
    bbox = cutout.getbbox()
    if not bbox:
        raise RuntimeError("Empty cutout for wireless terminal!")
    cropped = cutout.crop(bbox)
    icon = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    s = min(56.0 / cropped.width, 56.0 / cropped.height)
    nw = max(1, int(round(cropped.width * s)))
    nh = max(1, int(round(cropped.height * s)))
    resized = cropped.resize((nw, nh), Image.Resampling.LANCZOS)
    icon.paste(resized, ((64 - nw) // 2, (64 - nh) // 2), resized)
    icon.save(tex_dir / "Item_SN2_WirelessTerminal.png")


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent
    sprites_dir = repo_root / "assets" / "sprites"
    tex_dir = repo_root / "mod" / "StorageNetwork2" / "42" / "media" / "textures"

    station_raw = ART_DIR / "wireless_station_raw_v3_1796444615118.jpg"
    terminal_raw = ART_DIR / "wireless_terminal_raw_1796444570566.jpg"

    build_station_assets(station_raw, sprites_dir, tex_dir)
    build_handheld_icon(terminal_raw, tex_dir)
    print("[process_wireless_sprites] OK: realistic wireless station + handheld icon processed.")


if __name__ == "__main__":
    main()
