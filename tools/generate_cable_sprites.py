#!/usr/bin/env python3
"""
Generate smooth 2:1 isometric 1993 retro-industrial Smart Cable sprites, LED masks,
64x64 item icon, and multi-device connection preview sheet for StorageNetwork2:
  - assets/sprites/sn2_cable_{0..15}_base.png (16 files, 128x256 RGBA)
  - assets/sprites/sn2_cable_{0..15}_led.png  (16 files, 128x256 RGBA)
  - mod/StorageNetwork2/42/media/textures/Item_SN2_Cable.png (64x64 RGBA)

All edges strictly follow exact integer 2:1 isometric diagonals (no jagged wobble,
no seam notches at tile borders, and zero non-black semi-transparent halo pixels).

Usage:
  python tools/generate_cable_sprites.py
"""

from __future__ import annotations

from pathlib import Path
from PIL import Image

from process_device_sprites import TILE_H, TILE_W, assert_no_halo_pixels, dilate_rgb_into_transparent

BRAIN_DIR = Path(r"C:\Users\Astla\.gemini\antigravity\brain\092e528b-149c-4eae-8a03-7f69ca87b3c1")

# Bitmask directions matching NetworkTopology.DIRS_NESW:
#   N = 1 (-Y, up-right   : u in [-64, 0],  v ~ 0)
#   E = 2 (+X, down-right : v in [0, +64],  u ~ 0)
#   S = 4 (+Y, down-left  : u in [0, +64],  v ~ 0)
#   W = 8 (-X, up-left    : v in [-64, 0],  u ~ 0)
BIT_N = 1
BIT_E = 2
BIT_S = 4
BIT_W = 8

# Geometry dimensions in 128*(wx-0.5), 128*(wy-0.5) screen-aligned diagonal units
ARM_HALF_BASE = 14     # base armor footprint half-width (~7px perp)
ARM_HALF_MID = 12      # beveled shoulder half-width
ARM_HALF_TOP = 10      # flat armor top deck half-width
ARM_GROOVE_HALF = 3    # dark recessed channel around LED fiber
ARM_CAP_EXT = 20       # dead-end / isolated cap reach when arm not connected

HUB_HALF_BASE = 18     # junction box footprint half-width
HUB_HALF_MID = 16
HUB_HALF_TOP = 14
HUB_LED_HALF = 5       # center indicator square radius on junction/isolated masks

SHADOW_PAD = 6         # contact shadow feather width (2-3px perpendicular)
SHADOW_MAX_ALPHA = 72

# 1993 Retro-Industrial Olive-Gunmetal Palette (matching Terminal / Crate / Workbench)
COL_TOP_MAIN = (82, 88, 78)
COL_TOP_HI = (106, 113, 100)       # top-left lit armor rim
COL_TOP_MID_SHADE = (70, 76, 67)   # subtle shadow side of armor top
COL_CLAMP_TOP = (98, 104, 95)      # steel retaining collar top
COL_CLAMP_HI = (120, 127, 116)     # collar highlight
COL_HUB_TOP = (76, 82, 73)         # junction plate top
COL_HUB_EDGE_HI = (112, 119, 106)
COL_GROOVE = (26, 29, 28)          # dark recessed LED trough (unlit state)
COL_RIVET = (34, 37, 35)

COL_BEVEL_SW = (64, 69, 61)        # bottom-left sunlit bevel
COL_BEVEL_SE = (48, 52, 46)        # bottom-right shaded bevel
COL_BEVEL_NW = (94, 100, 89)       # upper highlight bevel
COL_WALL_SW = (49, 53, 47)         # vertical face facing down-left (+Y)
COL_WALL_SE = (35, 38, 34)         # vertical face facing down-right (+X)
COL_RIM_DARK = (24, 26, 24)        # crisp bottom contact edge


def iso_uv(x: int, y: int, z_px: int = 0) -> tuple[int, int]:
    """
    Exact integer 2:1 isometric diagonal coordinates relative to tile center (64, 224 - z_px):
      u = 128 * (wy - 0.5)  [-64 at N border .. +64 at S border]
      v = 128 * (wx - 0.5)  [-64 at W border .. +64 at E border]
    Constant-u lines step strictly 2px right, 1px down; constant-v lines step 2px left, 1px down.
    """
    yc = y + z_px
    u = 2 * (yc - 192) - (x - 64) - 64
    v = 2 * (yc - 192) + (x - 64) - 64
    return u, v


def is_straight(mask: int) -> bool:
    return mask in (BIT_N | BIT_S, BIT_E | BIT_W)


def has_hub(mask: int) -> bool:
    return not is_straight(mask)


def arm_bounds_u_v(mask: int, u: int, v: int, half_w: int, clip_border: bool = True) -> tuple[bool, bool, bool]:
    """
    Return (in_ns_arm, in_ew_arm, in_hub) for a given diagonal cross-section half-width.
    Only axes with at least one connected bit draw an arm; connected directions run flush
    to +/-64 tile boundary while opposite unconnected ends terminate cleanly inside center.
    """
    if clip_border and not (-64 <= u <= 64 and -64 <= v <= 64):
        return False, False, False

    in_ns = False
    if mask & (BIT_N | BIT_S):
        u_min = -64 if (mask & BIT_N) else -half_w
        u_max = 64 if (mask & BIT_S) else half_w
        in_ns = (abs(v) <= half_w) and (u_min <= u <= u_max)

    in_ew = False
    if mask & (BIT_W | BIT_E):
        v_min = -64 if (mask & BIT_W) else -half_w
        v_max = 64 if (mask & BIT_E) else half_w
        in_ew = (abs(u) <= half_w) and (v_min <= v <= v_max)

    return in_ns, in_ew, False


def point_in_solid(mask: int, u: int, v: int, half_arm: int, half_hub: int, hub_active: bool) -> bool:
    if not (-64 <= u <= 64 and -64 <= v <= 64):
        return False
    in_ns, in_ew, _ = arm_bounds_u_v(mask, u, v, half_arm, clip_border=False)
    if in_ns or in_ew:
        return True
    if hub_active and abs(u) <= half_hub and abs(v) <= half_hub:
        return True
    return False


def is_border_cut(mask: int, u: int, v: int) -> bool:
    """True when (u, v) lies right along an open connected tile boundary (+/-64) where no outline should draw."""
    if (mask & BIT_N) and u <= -63 and abs(v) <= ARM_HALF_BASE:
        return True
    if (mask & BIT_S) and u >= 63 and abs(v) <= ARM_HALF_BASE:
        return True
    if (mask & BIT_W) and v <= -63 and abs(u) <= ARM_HALF_BASE:
        return True
    if (mask & BIT_E) and v >= 63 and abs(u) <= ARM_HALF_BASE:
        return True
    return False


def shade_top_arm(u: int, v: int, mask: int) -> tuple[int, int, int]:
    """Color a pixel on the flat z=3 armor top deck of straight/branch arms."""
    in_ns, in_ew, _ = arm_bounds_u_v(mask, u, v, ARM_HALF_TOP)

    # Which lateral offset applies (positive = SW/SE lower edge, negative = NW/NE lit edge)
    on_ns_edge_hi = in_ns and v <= -ARM_HALF_TOP + 2
    on_ew_edge_hi = in_ew and u <= -ARM_HALF_TOP + 2

    # Dark fiber channel center groove
    in_ns_groove = in_ns and abs(v) <= ARM_GROOVE_HALF
    in_ew_groove = in_ew and abs(u) <= ARM_GROOVE_HALF
    if in_ns_groove or in_ew_groove:
        return COL_GROOVE

    # Metallic clamping collars along connected arms (placed away from +/-64 seam and hub)
    collar_ns = in_ns and (
        ((mask & BIT_N) and -44 <= u <= -36) or ((mask & BIT_S) and 36 <= u <= 44)
    )
    collar_ew = in_ew and (
        ((mask & BIT_W) and -44 <= v <= -36) or ((mask & BIT_E) and 36 <= v <= 44)
    )
    if collar_ns or collar_ew:
        if on_ns_edge_hi or on_ew_edge_hi:
            return COL_CLAMP_HI
        return COL_CLAMP_TOP

    if on_ns_edge_hi or on_ew_edge_hi:
        return COL_TOP_HI

    # Slight darker inner edge on lower-facing side of arm
    if (in_ns and v >= ARM_HALF_TOP - 2) or (in_ew and u >= ARM_HALF_TOP - 2):
        return COL_TOP_MID_SHADE

    return COL_TOP_MAIN


def shade_hub_top(u: int, v: int, mask: int) -> tuple[int, int, int]:
    """Color the elevated z=4 junction plate (or z=3 flush top for straight runs)."""
    # Center recessed dark indicator square
    if abs(u) <= HUB_LED_HALF + 2 and abs(v) <= HUB_LED_HALF + 2:
        return COL_GROOVE

    # Open arms passing cleanly into the center groove stay grooved
    if (mask & BIT_N) and u < 0 and abs(v) <= ARM_GROOVE_HALF:
        return COL_GROOVE
    if (mask & BIT_S) and u > 0 and abs(v) <= ARM_GROOVE_HALF:
        return COL_GROOVE
    if (mask & BIT_W) and v < 0 and abs(u) <= ARM_GROOVE_HALF:
        return COL_GROOVE
    if (mask & BIT_E) and v > 0 and abs(u) <= ARM_GROOVE_HALF:
        return COL_GROOVE

    # 4 corner mounting rivets on the junction plate
    if abs(abs(u) - 10) <= 1 and abs(abs(v) - 10) <= 1:
        return COL_RIVET

    # Highlighted upper-left edges of the junction plate (only if not crossed by a straight channel)
    if u <= -HUB_HALF_TOP + 2 or v <= -HUB_HALF_TOP + 2:
        return COL_HUB_EDGE_HI
    if u >= HUB_HALF_TOP - 2 or v >= HUB_HALF_TOP - 2:
        return COL_TOP_MID_SHADE

    return COL_HUB_TOP


def render_cable_pair(mask: int) -> tuple[Image.Image, Image.Image]:
    """Render (base_rgba, led_mask_rgba) for a single 4-bit NESW cable mask."""
    base = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    led = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    bp = base.load()
    lp = led.load()

    hub = has_hub(mask)

    for y in range(190, 256):
        for x in range(18, 110):
            # 1) Check raised junction cap (z=4) on non-straight masks
            drawn = False
            if hub:
                u4, v4 = iso_uv(x, y, z_px=4)
                if -64 <= u4 <= 64 and -64 <= v4 <= 64 and abs(u4) <= HUB_HALF_TOP and abs(v4) <= HUB_HALF_TOP:
                    bp[x, y] = (*shade_hub_top(u4, v4, mask), 255)
                    drawn = True

            # 2) Check elevated arm top deck (z=3) and hub bevel (z=3)
            if not drawn:
                u3, v3 = iso_uv(x, y, z_px=3)
                in_ns3, in_ew3, _ = arm_bounds_u_v(mask, u3, v3, ARM_HALF_TOP)
                if hub and -64 <= u3 <= 64 and -64 <= v3 <= 64 and abs(u3) <= HUB_HALF_MID and abs(v3) <= HUB_HALF_MID:
                    # Junction plate bevel step
                    bp[x, y] = (*(COL_BEVEL_SW if u3 > v3 else COL_BEVEL_SE), 255)
                    drawn = True
                elif in_ns3 or in_ew3:
                    bp[x, y] = (*shade_top_arm(u3, v3, mask), 255)
                    drawn = True

            # 3) Check beveled shoulder (z=2)
            if not drawn:
                u2, v2 = iso_uv(x, y, z_px=2)
                if point_in_solid(mask, u2, v2, ARM_HALF_MID, HUB_HALF_MID, hub):
                    if u2 < -ARM_HALF_TOP or v2 < -ARM_HALF_TOP:
                        col = COL_BEVEL_NW
                    elif v2 > u2:
                        col = COL_BEVEL_SE
                    else:
                        col = COL_BEVEL_SW
                    bp[x, y] = (*col, 255)
                    drawn = True

            # 4) Check outer lower vertical armor skirt (z=1 and z=0)
            if not drawn:
                for z_layer in (1, 0):
                    uz, vz = iso_uv(x, y, z_px=z_layer)
                    if point_in_solid(mask, uz, vz, ARM_HALF_BASE, HUB_HALF_BASE, hub):
                        # Crisp bottom contact rim along z=0 facing front sides (unless flush border cut)
                        is_bottom_rim = (
                            z_layer == 0
                            and not is_border_cut(mask, uz, vz)
                            and (
                                not point_in_solid(mask, uz + 2, vz + 2, ARM_HALF_BASE, HUB_HALF_BASE, hub)
                            )
                        )
                        if is_bottom_rim:
                            col = COL_RIM_DARK
                        elif vz > uz:
                            col = COL_WALL_SE
                        else:
                            col = COL_WALL_SW
                        bp[x, y] = (*col, 255)
                        drawn = True
                        break

            # 5) Soft pure-black contact shadow on ground strictly inside (-64, 64) to avoid double-dark seams
            if not drawn:
                u0, v0 = iso_uv(x, y, z_px=0)
                if -63 <= u0 <= 63 and -63 <= v0 <= 63:
                    # Compute Chebyshev-like isometric distance from solid base footprint
                    min_d = SHADOW_PAD + 1
                    for pad in range(1, SHADOW_PAD + 1):
                        if point_in_solid(
                            mask, u0, v0, ARM_HALF_BASE + pad, HUB_HALF_BASE + pad, hub
                        ):
                            min_d = pad
                            break
                    if min_d <= SHADOW_PAD:
                        t = 1.0 - (min_d - 1) / float(SHADOW_PAD)
                        alpha = int(round(SHADOW_MAX_ALPHA * (t * t)))
                        if alpha > 0:
                            bp[x, y] = (0, 0, 0, alpha)

            # 6) Render crisp white LED strip strictly aligned to z=3 arm groove / z=4 hub jewel
            if hub:
                u4, v4 = iso_uv(x, y, z_px=4)
                if -64 <= u4 <= 64 and -64 <= v4 <= 64 and abs(u4) <= HUB_LED_HALF and abs(v4) <= HUB_LED_HALF:
                    lp[x, y] = (255, 255, 255, 255)
                    continue

            u3, v3 = iso_uv(x, y, z_px=3)
            if -64 <= u3 <= 64 and -64 <= v3 <= 64:
                # LED strips on each connected arm (stop 2 units shy of hub edge or join flush at center)
                arm_led = False
                if (mask & BIT_N) and -64 <= u3 <= 0 and abs(v3) <= 1:
                    arm_led = True
                if (mask & BIT_S) and 0 <= u3 <= 64 and abs(v3) <= 1:
                    arm_led = True
                if (mask & BIT_W) and -64 <= v3 <= 0 and abs(u3) <= 1:
                    arm_led = True
                if (mask & BIT_E) and 0 <= v3 <= 64 and abs(u3) <= 1:
                    arm_led = True
                if arm_led and bp[x, y][3] == 255:
                    lp[x, y] = (255, 255, 255, 255)

    assert_no_halo_pixels(base, f"sn2_cable_{mask}_base")
    assert_no_halo_pixels(led, f"sn2_cable_{mask}_led")
    return base, led


def bake_colored_cable_stub(base: Image.Image, led: Image.Image, rgb: tuple[int, int, int], label: str) -> Image.Image:
    """Composite solid LED tint color directly onto base cable sprite with zero halo pixels."""
    tinted = Image.new("RGBA", led.size, (0, 0, 0, 0))
    tp, lp = tinted.load(), led.load()
    for y in range(TILE_H):
        for x in range(TILE_W):
            if lp[x, y][3] == 255:
                tp[x, y] = (*rgb, 255)
    out = Image.alpha_composite(base, tinted)
    assert_no_halo_pixels(out, label)
    return out


def build_cable_icon(base15: Image.Image, led15: Image.Image, out_path: Path) -> None:
    """Create crisp 64x64 Item_SN2_Cable.png from mask 15 + active green LED."""
    # Strip ground shadow so inventory icon stays razor-clean on dark UI slots
    opaque = Image.new("RGBA", base15.size, (0, 0, 0, 0))
    op, bp = opaque.load(), base15.load()
    for y in range(TILE_H):
        for x in range(TILE_W):
            if bp[x, y][3] == 255:
                op[x, y] = bp[x, y]

    green_led = Image.new("RGBA", led15.size, (0, 0, 0, 0))
    gp, lp = green_led.load(), led15.load()
    for y in range(TILE_H):
        for x in range(TILE_W):
            if lp[x, y][3] == 255:
                gp[x, y] = (48, 248, 110, 255)

    src = Image.alpha_composite(opaque, green_led)
    ib = src.getbbox()
    if ib:
        src = src.crop(ib)

    pad = 4
    padded = Image.new("RGBA", (src.width + pad * 2, src.height + pad * 2), (0, 0, 0, 0))
    padded.paste(src, (pad, pad))
    dilated = dilate_rgb_into_transparent(padded, radius=3)

    scale = min(56.0 / src.width, 56.0 / src.height)
    nw = max(1, int(round(padded.width * scale)))
    nh = max(1, int(round(padded.height * scale)))
    rgb_r = dilated.convert("RGB").resize((nw, nh), Image.Resampling.LANCZOS)
    alp_r = dilated.getchannel("A").resize((nw, nh), Image.Resampling.LANCZOS)

    resized = Image.new("RGBA", (nw, nh), (0, 0, 0, 0))
    rp, ar, rr = resized.load(), alp_r.load(), rgb_r.load()
    for y in range(nh):
        for x in range(nw):
            a = ar[x, y]
            if a >= 95:
                r, g, b = rr[x, y]
                rp[x, y] = (r, g, b, a)
    rb = resized.getbbox()
    if rb:
        resized = resized.crop(rb)

    icon = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    icon.paste(resized, ((64 - resized.width) // 2, (64 - resized.height) // 2), resized)
    icon.save(out_path)


def save_contact_sheet(sprites_dir: Path, icon_path: Path, out_path: Path) -> None:
    """Render all 16 masks + a multi-tile cable-to-device floor stub connection mockup."""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    w, h = 920, 740
    sheet = Image.new("RGBA", (w, h), (148, 148, 148, 255))

    def tint_led(led_img: Image.Image, rgb: tuple[int, int, int]) -> Image.Image:
        t = Image.new("RGBA", led_img.size, (0, 0, 0, 0))
        tp, lp = t.load(), led_img.load()
        for y in range(TILE_H):
            for x in range(TILE_W):
                if lp[x, y][3] == 255:
                    tp[x, y] = (*rgb, 255)
        return t

    def composite_cable(dst: Image.Image, px: int, py: int, mask: int, led_rgb: tuple[int, int, int]) -> None:
        base = Image.open(sprites_dir / f"sn2_cable_{mask}_base.png").convert("RGBA")
        led = tint_led(Image.open(sprites_dir / f"sn2_cable_{mask}_led.png").convert("RGBA"), led_rgb)
        dst.alpha_composite(base, (px, py))
        dst.alpha_composite(led, (px, py))

    # Top half: 16 individual masks in 8x2 grid
    for mask in range(16):
        col = mask % 8
        row = mask // 8
        ox = 20 + col * 110
        oy = -150 + row * 95
        composite_cable(sheet, ox, oy, mask, (42, 250, 110))

    # Bottom half: Isometric multi-tile mockup showing floor-layer stubs under Crate, Terminal, Incinerator, Workbench
    # Isometric tile screen helper (tile origin (wx, wy))
    base_ox, base_oy = 420, 260

    def tile_xy(wx: int, wy: int) -> tuple[int, int]:
        return base_ox + (wx - wy) * 64, base_oy + (wx + wy) * 32

    # Layout in painter's back-to-front order (increasing wx + wy):
    # (0,0): Crate (connected S+E stubs)
    # (1,0): Cable W+E -> (2,0): Terminal (connected W+S stubs)
    # (0,1): Cable N+S -> (0,2): Incinerator (connected N+E stubs)
    # (1,2): Cable W+E+N -> (1,1): Cable S+W (Wait: T-junctions!)
    # Plus (2,1): Cable N+S -> (2,2): Cable N+E -> (3,2) & (3,3)? Workbench? Let's do a super clear cross:
    # Draw devices back-to-front:
    # 1. Crate at (0,0) with stub S|E = 6
    # 2. Terminal at (2,0) with stub W|S = 12
    # 3. Incinerator at (0,2) with stub N|E = 3
    # 4. Smart Workbench (2x1 facing s) at (2,2)-(3,2) with stubs under BOTH halves: (2,2) N|W = 9, (3,2) W? No separate cable at (2,1) and (1,2)!
    scene_tiles = [
        # (wx+wy order)
        (0, 0, "crate", BIT_S | BIT_E),
        (1, 0, "cable", BIT_W | BIT_E),
        (0, 1, "cable", BIT_N | BIT_S),
        (2, 0, "term", BIT_W | BIT_S),
        (1, 1, "cable", BIT_S),  # dead-end check or 4-way center: let's connect 4-way center at (1,1)!
        (0, 2, "incin", BIT_N | BIT_E),
        (2, 1, "cable", BIT_N | BIT_S | BIT_W),
        (1, 2, "cable", BIT_N | BIT_E | BIT_W),
        (2, 2, "bench0", BIT_N | BIT_W),
        (3, 2, "bench1", 0),
    ]
    # Make (1,1) also receive N/E/S/W? Wait: to match exact neighbor masks:
    #   (0,0) Crate touches E(1,0) & S(0,1) -> stub = E|S = 6
    #   (1,0) Cable connects W(0,0), E(2,0), S(1,1) -> mask = W|E|S = 14
    #   (2,0) Term touches W(1,0), S(2,1) -> stub = W|S = 12
    #   (0,1) Cable connects N(0,0), E(1,1), S(0,2) -> mask = N|E|S = 7
    #   (1,1) Cable connects N(1,0), W(0,1), E(2,1), S(1,2) -> mask = 15
    #   (2,1) Cable connects N(2,0), W(1,1), S(2,2) -> mask = N|W|S = 13
    #   (0,2) Incin touches N(0,1), E(1,2) -> stub = N|E = 3
    #   (1,2) Cable connects N(1,1), W(0,2), E(2,2) -> mask = N|W|E = 11
    #   (2,2) Bench0 touches N(2,1), W(1,2) -> stub = N|W = 9
    scene_tiles = [
        (0, 0, "crate", BIT_E | BIT_S),
        (1, 0, "cable", BIT_W | BIT_E | BIT_S),
        (0, 1, "cable", BIT_N | BIT_E | BIT_S),
        (2, 0, "term", BIT_W | BIT_S),
        (1, 1, "cable", 15),
        (0, 2, "incin", BIT_N | BIT_E),
        (2, 1, "cable", BIT_N | BIT_W | BIT_S),
        (1, 2, "cable", BIT_N | BIT_W | BIT_E),
        (2, 2, "bench0", BIT_N | BIT_W),
        (3, 2, "bench1", 0),
    ]
    scene_tiles.sort(key=lambda item: (item[0] + item[1], item[0]))

    sprite_map = {
        "crate": ("sn2_crate_base.png", "sn2_crate_led.png"),
        "term": ("sn2_term_s_off.png", "sn2_term_s_led.png"),
        "incin": ("sn2_incin_s_base.png", "sn2_incin_s_led.png"),
        "bench0": ("sn2_bench_s_0_f0.png", "sn2_bench_s_0_led.png"),
        "bench1": ("sn2_bench_s_1_f0.png", "sn2_bench_s_1_led.png"),
    }

    green = (42, 250, 110)
    for wx, wy, kind, mask in scene_tiles:
        px, py = tile_xy(wx, wy)
        if kind == "cable":
            composite_cable(sheet, px, py, mask, green)
        else:
            # 1) Floor-attached cable stub renders BEFORE the device on the same square
            if mask > 0:
                composite_cable(sheet, px, py, mask, green)
            # 2) Device body + device LED overlay renders ON TOP of the floor stub
            bname, lname = sprite_map[kind]
            bimg = Image.open(sprites_dir / bname).convert("RGBA")
            limg = tint_led(Image.open(sprites_dir / lname).convert("RGBA"), green)
            sheet.alpha_composite(bimg, (px, py))
            sheet.alpha_composite(limg, (px, py))

    icon = Image.open(icon_path).convert("RGBA")
    sheet.alpha_composite(icon, (24, h - 84))
    sheet.save(out_path)


def main() -> None:
    repo = Path(__file__).resolve().parent.parent
    sprites_dir = repo / "assets" / "sprites"
    tex_dir = repo / "mod" / "StorageNetwork2" / "42" / "media" / "textures"
    sprites_dir.mkdir(parents=True, exist_ok=True)
    tex_dir.mkdir(parents=True, exist_ok=True)

    base15 = None
    led15 = None
    for mask in range(16):
        base, led = render_cable_pair(mask)
        base.save(sprites_dir / f"sn2_cable_{mask}_base.png")
        led.save(sprites_dir / f"sn2_cable_{mask}_led.png")
        # Pre-baked colored cable stubs for floor-attached under-device connections
        bake_colored_cable_stub(base, led, (41, 255, 107), f"sn2_cable_{mask}_green").save(
            sprites_dir / f"sn2_cable_{mask}_green.png"
        )
        bake_colored_cable_stub(base, led, (255, 41, 41), f"sn2_cable_{mask}_red").save(
            sprites_dir / f"sn2_cable_{mask}_red.png"
        )
        if mask == 15:
            base15, led15 = base, led

    assert base15 is not None and led15 is not None
    icon_path = tex_dir / "Item_SN2_Cable.png"
    build_cable_icon(base15, led15, icon_path)

    sheet_path = BRAIN_DIR / "scratch" / "cable_remake_check.png"
    save_contact_sheet(sprites_dir, icon_path, sheet_path)
    print(f"OK: generated 32 smooth 2:1 cable sprites + 64x64 icon + contact sheet ({sheet_path})")


if __name__ == "__main__":
    main()
