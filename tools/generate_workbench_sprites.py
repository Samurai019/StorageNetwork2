#!/usr/bin/env python3
"""
Procedurally generate crisp isometric 2x1 Smart Workbench sprites (4 facings x 2 halves
x 4 animation frames + 8 LED masks + 64x64 item icon + visual contact sheet) for
StorageNetwork2 (Project Zomboid Build 42).

Strictly outputs zero non-black semi-transparent pixels (every pixel with 0 < a < 255
must have r == g == b == 0) so B42 fboRenderChunk never renders white halos.

Usage:
  python tools/generate_workbench_sprites.py
"""

from __future__ import annotations

import math
from pathlib import Path
from PIL import Image

TILE_W = 128
TILE_H = 256
BASE_Y = 192.0  # y of tile world origin (0, 0, 0) in 128x256 tile canvas

DIRS = ("s", "e", "n", "w")
FRAMES = (0, 1, 2, 3)

# ============================================================================
# Retro-Industrial Palette (sampled from SN2_Terminal / SN2_Crate / SN2_Incinerator)
# ============================================================================
COL_FRAME_DARK = (26, 28, 27)
COL_FRAME_MID = (38, 41, 38)
COL_OLIVE_TOP = (78, 84, 73)
COL_OLIVE_EDGE = (98, 105, 89)
COL_OLIVE_LEFT = (59, 63, 52)
COL_OLIVE_RIGHT = (47, 50, 42)
COL_STEEL_TOP = (104, 110, 106)
COL_STEEL_TOP_HI = (128, 134, 129)
COL_STEEL_LEFT = (78, 84, 81)
COL_STEEL_RIGHT = (58, 63, 61)
COL_STEEL_DARK = (44, 48, 47)
COL_BLADE_SILVER = (176, 184, 190)
COL_BLADE_DARK = (118, 126, 132)
COL_HAZARD_YELLOW = (182, 138, 28)
COL_HAZARD_YELLOW_SHADE = (138, 102, 20)
COL_HAZARD_BLACK = (22, 23, 22)
COL_ARM_ORANGE = (178, 116, 36)
COL_ARM_ORANGE_SHADE = (132, 84, 24)
COL_ARM_ORANGE_HI = (206, 144, 54)
COL_BUTTON_RED = (172, 40, 38)
COL_WORKPIECE_WOOD = (128, 92, 54)
COL_WORKPIECE_METAL = (116, 128, 138)
COL_LAMP_BAR = (232, 226, 196)
COL_CABLE_BLACK = (20, 21, 22)

# Solid opaque spark colors
SPARK_CORE = (255, 250, 214)
SPARK_MID = (255, 204, 48)
SPARK_HOT = (255, 112, 26)
SPARK_DIM = (214, 72, 18)


def clamp_u8(v: float) -> int:
    if v < 0:
        return 0
    if v > 255:
        return 255
    return int(round(v))


def shade_color(rgb: tuple[int, int, int], factor: float) -> tuple[int, int, int]:
    return (
        clamp_u8(rgb[0] * factor),
        clamp_u8(rgb[1] * factor),
        clamp_u8(rgb[2] * factor),
    )


def world_to_screen(wx: float, wy: float, hp: float) -> tuple[float, float]:
    """Convert global workbench coords (origin at tile (0,0) back corner) to canvas px."""
    sx = 64.0 + (wx - wy) * 64.0
    sy = BASE_Y + (wx + wy) * 32.0 - hp
    return sx, sy


def transform_local_to_world(lx: float, ly: float, dir_name: str) -> tuple[float, float]:
    """
    Map canonical facing='s' coordinates:
      lx in [0, 2] (length left->right), ly in [0, 1] (depth back=0 -> front=1)
    to global grid coords (wx, wy):
      s: front=+Y, spans wx in [0,2], wy in [0,1]
      n: front=-Y, rotated 180 deg around [0,2]x[0,1]
      e: front=+X, spans wx in [0,1], wy in [0,2]
      w: front=-X, rotated 180 deg around [0,1]x[0,2]
    """
    if dir_name == "s":
        return lx, ly
    if dir_name == "n":
        return 2.0 - lx, 1.0 - ly
    if dir_name == "e":
        return 1.0 - ly, lx
    if dir_name == "w":
        return ly, 2.0 - lx
    raise ValueError(f"Unsupported dir: {dir_name}")


def face_shading_world(nx: float, ny: float, nz: float) -> float:
    """Directional studio/PZ lighting from top-front-left (+Y, +Z, slight -X)."""
    if nz > 0.6:
        return 1.04
    if ny > 0.6:
        return 0.88  # SW/left-front visible face (slightly brighter)
    if nx > 0.6:
        return 0.72  # SE/right-front visible face (darker)
    if ny < -0.6:
        return 0.66
    if nx < -0.6:
        return 0.78
    return 0.82


class ZScene:
    """
    Pixel-exact isometric 3D rasterizer storing depth & world coordinates per pixel
    so a 2x1 entity can be cleanly split across Tile 0 and Tile 1 with zero seams.
    """

    def __init__(self, canvas_w: int = 320, canvas_h: int = 320, ox: float = 96.0, oy: float = 0.0):
        self.w = canvas_w
        self.h = canvas_h
        self.ox = ox  # extra x offset so E/W (leftward) and S/N (rightward) never clip
        self.oy = oy
        # depth key: higher = closer to camera
        self.depth: list[float] = [-1e9] * (canvas_w * canvas_h)
        self.rgb: list[tuple[int, int, int] | None] = [None] * (canvas_w * canvas_h)
        self.wpos: list[tuple[float, float, float] | None] = [None] * (canvas_w * canvas_h)
        # LED overlay buffer stored on same canvas with its own depth test
        self.led_depth: list[float] = [-1e9] * (canvas_w * canvas_h)
        self.led_rgb: list[tuple[int, int, int] | None] = [None] * (canvas_w * canvas_h)
        self.led_wpos: list[tuple[float, float, float] | None] = [None] * (canvas_w * canvas_h)
        # Pure black floor drop-shadow alpha map (0..120)
        self.shadow_alpha: list[int] = [0] * (canvas_w * canvas_h)
        self.shadow_wpos: list[tuple[float, float] | None] = [None] * (canvas_w * canvas_h)

    @staticmethod
    def _calc_depth(wx: float, wy: float, hp: float) -> float:
        # Isometric camera looks from (+X, +Y, +Z) toward origin.
        return wx + wy + hp * 0.0085

    def plot(
        self,
        wx: float,
        wy: float,
        hp: float,
        col: tuple[int, int, int],
        depth_bias: float = 0.0,
        led_col: tuple[int, int, int] | None = None,
    ) -> None:
        sx, sy = world_to_screen(wx, wy, hp)
        ix = int(round(sx + self.ox))
        iy = int(round(sy + self.oy))
        if ix < 0 or ix >= self.w or iy < 0 or iy >= self.h:
            return
        idx = iy * self.w + ix
        d = self._calc_depth(wx, wy, hp) + depth_bias
        if d >= self.depth[idx]:
            self.depth[idx] = d
            self.rgb[idx] = col
            self.wpos[idx] = (wx, wy, hp)
            if led_col is not None:
                self.led_rgb[idx] = led_col
                self.led_wpos[idx] = (wx, wy, hp)
            else:
                self.led_rgb[idx] = None
                self.led_wpos[idx] = None

    def plot_shadow(self, wx: float, wy: float, alpha: int) -> None:
        if alpha <= 0:
            return
        sx, sy = world_to_screen(wx, wy, 0.0)
        ix = int(round(sx + self.ox))
        iy = int(round(sy + self.oy))
        if ix < 0 or ix >= self.w or iy < 0 or iy >= self.h:
            return
        idx = iy * self.w + ix
        if alpha > self.shadow_alpha[idx]:
            self.shadow_alpha[idx] = min(135, alpha)
            self.shadow_wpos[idx] = (wx, wy)

    def draw_local_box(
        self,
        dir_name: str,
        x0: float,
        x1: float,
        y0: float,
        y1: float,
        hp0: float,
        hp1: float,
        top_col: tuple[int, int, int] | None = None,
        front_col: tuple[int, int, int] | None = None,
        side_col: tuple[int, int, int] | None = None,
        base_col: tuple[int, int, int] | None = None,
        edge_highlight: bool = True,
        hazard_band: tuple[float, float] | None = None,
        depth_bias: float = 0.0,
        step_xy: float = 0.0085,
        step_z: float = 0.5,
    ) -> None:
        """Rasterize a 3D axis-aligned box in local workbench coords."""
        if base_col is None:
            base_col = COL_OLIVE_TOP
        if top_col is None:
            top_col = base_col
        if front_col is None:
            front_col = base_col
        if side_col is None:
            side_col = base_col

        # Compute world normals of local +X, -X, +Y, -Y, +Z faces
        w_o = transform_local_to_world(0.0, 0.0, dir_name)
        w_dx = transform_local_to_world(1.0, 0.0, dir_name)
        w_dy = transform_local_to_world(0.0, 1.0, dir_name)
        ux = (w_dx[0] - w_o[0], w_dx[1] - w_o[1])
        vy = (w_dy[0] - w_o[0], w_dy[1] - w_o[1])

        nx_steps = max(4, int(math.ceil(abs(x1 - x0) / step_xy)))
        ny_steps = max(4, int(math.ceil(abs(y1 - y0) / step_xy)))
        nz_steps = max(2, int(math.ceil(abs(hp1 - hp0) / step_z)))

        def sample_face_color(col_base: tuple[int, int, int], factor: float, is_border: bool,
                              is_top_edge: bool, lx: float, ly: float, hp: float) -> tuple[int, int, int]:
            c = shade_color(col_base, factor)
            if hazard_band is not None and hazard_band[0] <= hp <= hazard_band[1]:
                stripe = int(math.floor((lx + ly) * 10.0 + hp * 0.12)) & 1
                hc = COL_HAZARD_YELLOW if stripe == 0 else COL_HAZARD_BLACK
                return shade_color(hc, max(0.70, factor * 1.05))
            if is_top_edge and edge_highlight:
                return shade_color(c, 1.16)
            if is_border and edge_highlight:
                return shade_color(c, 0.78)
            return c

        # 1) Top face (hp = hp1)
        top_fac = face_shading_world(0.0, 0.0, 1.0)
        for ix in range(nx_steps + 1):
            tx = ix / nx_steps
            lx = x0 + (x1 - x0) * tx
            bx = (ix == 0 or ix == nx_steps)
            for iy in range(ny_steps + 1):
                ty = iy / ny_steps
                ly = y0 + (y1 - y0) * ty
                by = (iy == 0 or iy == ny_steps)
                wx, wy = transform_local_to_world(lx, ly, dir_name)
                c = shade_color(top_col, top_fac * (1.10 if (bx or by) and edge_highlight else 1.0))
                self.plot(wx, wy, hp1, c, depth_bias)

        # 2) All 4 vertical faces (z-buffer ensures only camera-facing ones win)
        # +Y front face (local normal = +vy)
        f_plus_y = face_shading_world(vy[0], vy[1], 0.0)
        f_minus_y = face_shading_world(-vy[0], -vy[1], 0.0)
        f_plus_x = face_shading_world(ux[0], ux[1], 0.0)
        f_minus_x = face_shading_world(-ux[0], -ux[1], 0.0)

        for ix in range(nx_steps + 1):
            tx = ix / nx_steps
            lx = x0 + (x1 - x0) * tx
            bx = (ix == 0 or ix == nx_steps)
            for iz in range(nz_steps + 1):
                tz = iz / nz_steps
                hp = hp0 + (hp1 - hp0) * tz
                bz = (iz == 0)
                top_e = (iz == nz_steps)
                # y = y1 (front)
                wx1, wy1 = transform_local_to_world(lx, y1, dir_name)
                c1 = sample_face_color(front_col, f_plus_y, bx or bz, top_e, lx, y1, hp)
                self.plot(wx1, wy1, hp, c1, depth_bias)
                # y = y0 (back)
                wx0, wy0 = transform_local_to_world(lx, y0, dir_name)
                c0 = sample_face_color(front_col, f_minus_y, bx or bz, top_e, lx, y0, hp)
                self.plot(wx0, wy0, hp, c0, depth_bias)

        for iy in range(ny_steps + 1):
            ty = iy / ny_steps
            ly = y0 + (y1 - y0) * ty
            by = (iy == 0 or iy == ny_steps)
            for iz in range(nz_steps + 1):
                tz = iz / nz_steps
                hp = hp0 + (hp1 - hp0) * tz
                bz = (iz == 0)
                top_e = (iz == nz_steps)
                # x = x1 (right)
                wx1, wy1 = transform_local_to_world(x1, ly, dir_name)
                c1 = sample_face_color(side_col, f_plus_x, by or bz, top_e, x1, ly, hp)
                self.plot(wx1, wy1, hp, c1, depth_bias)
                # x = x0 (left)
                wx0, wy0 = transform_local_to_world(x0, ly, dir_name)
                c0 = sample_face_color(side_col, f_minus_x, by or bz, top_e, x0, ly, hp)
                self.plot(wx0, wy0, hp, c0, depth_bias)

    def draw_local_segment(
        self,
        dir_name: str,
        p0: tuple[float, float, float],
        p1: tuple[float, float, float],
        radius_xy: float,
        radius_hp: float,
        col: tuple[int, int, int],
        depth_bias: float = 0.0,
        steps: int = 36,
    ) -> None:
        """Rasterize a thick 3D mechanical arm / strut segment."""
        for i in range(steps + 1):
            t = i / steps
            cx = p0[0] + (p1[0] - p0[0]) * t
            cy = p0[1] + (p1[1] - p0[1]) * t
            chp = p0[2] + (p1[2] - p0[2]) * t
            self.draw_local_box(
                dir_name,
                cx - radius_xy,
                cx + radius_xy,
                cy - radius_xy,
                cy + radius_xy,
                chp - radius_hp,
                chp + radius_hp,
                top_col=shade_color(col, 1.06),
                front_col=col,
                side_col=shade_color(col, 0.85),
                edge_highlight=False,
                depth_bias=depth_bias,
                step_xy=0.008,
                step_z=0.5,
            )

    def draw_local_led_rect(
        self,
        dir_name: str,
        x0: float,
        x1: float,
        y_face: float,
        hp0: float,
        hp1: float,
        brightness: int = 235,
        normal_sign: float = 1.0,
    ) -> None:
        """Draw crisp monochrome LED pixels both dimly into base sprite and brightly into LED mask."""
        steps_x = max(4, int(math.ceil(abs(x1 - x0) / 0.006)))
        steps_z = max(3, int(math.ceil(abs(hp1 - hp0) / 0.45)))
        dark_pip = (42, 46, 44)
        led_rgb = (brightness, brightness, brightness)
        for ix in range(steps_x + 1):
            lx = x0 + (x1 - x0) * (ix / steps_x)
            for iz in range(steps_z + 1):
                hp = hp0 + (hp1 - hp0) * (iz / steps_z)
                wx, wy = transform_local_to_world(lx, y_face + 0.004 * normal_sign, dir_name)
                self.plot(wx, wy, hp, dark_pip, depth_bias=0.04, led_col=led_rgb)

    def draw_spark_burst(
        self,
        dir_name: str,
        origin_local: tuple[float, float, float],
        frame_idx: int,
        seed: int = 0,
    ) -> None:
        """Emit opaque bright flying sparks for working animation frames f1..f3."""
        if frame_idx <= 0:
            return
        # Deterministic spark arcs per frame so each frame f1..f3 shows clear motion
        ang_base = (frame_idx * 1.85 + seed * 1.1)
        rays = [
            (-0.18, -0.10, 14.0, SPARK_CORE),
            (0.16, 0.14, 11.0, SPARK_CORE),
            (-0.24, 0.08, 9.0, SPARK_MID),
            (0.22, -0.12, 16.0, SPARK_MID),
            (-0.12, 0.19, 18.0, SPARK_HOT),
            (0.10, -0.18, 21.0, SPARK_HOT),
            (0.27, 0.04, 7.0, SPARK_MID),
            (-0.28, -0.02, 12.0, SPARK_DIM),
            (0.04, 0.22, 13.0, SPARK_HOT),
            (-0.06, -0.22, 16.0, SPARK_DIM),
        ]
        ox, oy, ohp = origin_local
        # Bright plasma flash at contact tip
        for dx, dy, dhp in [(0, 0, 0), (0.012, 0, 1), (-0.012, 0, 1), (0, 0.012, 2), (0, 0, -1)]:
            wx, wy = transform_local_to_world(ox + dx, oy + dy, dir_name)
            self.plot(wx, wy, ohp + dhp, SPARK_CORE, depth_bias=0.45)

        for idx, (vx, vy, vz, col) in enumerate(rays):
            rot = ang_base + idx * 0.72
            rx = vx * math.cos(rot * 0.45) - vy * math.sin(rot * 0.45)
            ry = vx * math.sin(rot * 0.45) + vy * math.cos(rot * 0.45)
            phase = 0.45 + 0.28 * ((frame_idx + idx) % 3)
            px = ox + rx * phase
            py = oy + ry * phase
            php = ohp + vz * phase
            # Draw crisp 1-2px spark head + trailing ember
            wx, wy = transform_local_to_world(px, py, dir_name)
            self.plot(wx, wy, php, col, depth_bias=0.45)
            self.plot(wx, wy, php + 1.0, col, depth_bias=0.45)
            wx2, wy2 = transform_local_to_world(px * 0.42 + ox * 0.58, py * 0.42 + oy * 0.58, dir_name)
            self.plot(wx2, wy2, ohp + (php - ohp) * 0.48, SPARK_MID if col != SPARK_DIM else SPARK_HOT, depth_bias=0.44)


def render_workbench(dir_name: str, frame_idx: int) -> tuple[Image.Image, Image.Image, Image.Image, Image.Image]:
    """
    Render both tile halves (half0, half1) + LED masks (led0, led1) for a direction & frame.
    Returns (tile0_rgba, tile1_rgba, led0_rgba, led1_rgba).
    """
    scene = ZScene(canvas_w=320, canvas_h=320, ox=96.0, oy=0.0)

    # 1) Soft pure-black floor shadow underneath the 2x1 table footprint (dense sampling = smooth gradient)
    for i in range(0, 240):
        lx = 0.05 + (1.90 * i / 239.0)
        for j in range(0, 120):
            ly = 0.07 + (0.86 * j / 119.0)
            ex = min(lx - 0.05, 1.95 - lx)
            ey = min(ly - 0.07, 0.93 - ly)
            edge = min(ex * 5.0, ey * 7.0)
            a = int(min(96, max(0, edge * 96)))
            wx, wy = transform_local_to_world(lx, ly, dir_name)
            scene.plot_shadow(wx, wy, a)

    # 2) Heavy 4 corner legs + middle support legs + lower industrial shelf
    leg_locs = [
        (0.11, 0.14), (1.82, 0.14),
        (0.11, 0.80), (1.82, 0.80),
        (0.96, 0.14), (0.96, 0.80),
    ]
    for lx, ly in leg_locs:
        scene.draw_local_box(
            dir_name, lx - 0.045, lx + 0.045, ly - 0.045, ly + 0.045,
            0.0, 56.0,
            top_col=COL_FRAME_MID, front_col=COL_FRAME_DARK, side_col=COL_FRAME_DARK,
        )
        # rubberized foot pad
        scene.draw_local_box(
            dir_name, lx - 0.055, lx + 0.055, ly - 0.055, ly + 0.055,
            0.0, 4.0,
            top_col=COL_CABLE_BLACK, front_col=COL_CABLE_BLACK, side_col=COL_CABLE_BLACK,
        )

    # Lower equipment shelf + power conduit unit
    scene.draw_local_box(
        dir_name, 0.12, 1.84, 0.15, 0.82, 14.0, 20.0,
        top_col=COL_OLIVE_LEFT, front_col=COL_OLIVE_RIGHT, side_col=COL_OLIVE_RIGHT,
    )
    # Power distribution & hydraulic box under left side of table
    scene.draw_local_box(
        dir_name, 0.22, 0.72, 0.20, 0.74, 20.0, 44.0,
        top_col=COL_OLIVE_TOP, front_col=COL_OLIVE_LEFT, side_col=COL_OLIVE_RIGHT,
    )
    # Coiled power conduit / saw dust extractor chute under right side
    scene.draw_local_box(
        dir_name, 1.26, 1.66, 0.26, 0.72, 20.0, 46.0,
        top_col=COL_STEEL_DARK, front_col=COL_FRAME_MID, side_col=COL_FRAME_DARK,
    )

    # 3) Main Bench Apron (with yellow/black hazard safety band) & Brushed Steel Tabletop
    # Tabletop at hp = 66 matches B42 Surface = 33 (33 * 2px = 66px)
    scene.draw_local_box(
        dir_name, 0.08, 1.92, 0.10, 0.90, 52.0, 62.0,
        top_col=COL_OLIVE_TOP,
        front_col=COL_OLIVE_LEFT,
        side_col=COL_OLIVE_RIGHT,
        hazard_band=(53.0, 57.5),
    )
    # Tabletop work deck
    scene.draw_local_box(
        dir_name, 0.06, 1.94, 0.08, 0.92, 62.0, 66.0,
        top_col=COL_STEEL_TOP,
        front_col=COL_OLIVE_EDGE,
        side_col=COL_STEEL_RIGHT,
    )
    # Recessed machining plate + cutting mat lines on left half (0.18..0.94)
    scene.draw_local_box(
        dir_name, 0.20, 0.92, 0.22, 0.78, 66.0, 67.2,
        top_col=COL_OLIVE_LEFT, front_col=COL_FRAME_DARK, side_col=COL_FRAME_DARK,
        edge_highlight=False, depth_bias=0.01,
    )

    # 4) Front Control Modules & Signature SN2 Green/Red/Blue Status LEDs (on both halves!)
    # Left control bezel + 3-bar status LEDs
    scene.draw_local_box(
        dir_name, 0.34, 0.64, 0.87, 0.93, 53.0, 61.5,
        top_col=COL_FRAME_MID, front_col=COL_FRAME_DARK, side_col=COL_FRAME_DARK, depth_bias=0.02,
    )
    scene.draw_local_led_rect(dir_name, 0.37, 0.53, 0.93, 55.0, 58.5, brightness=245, normal_sign=1.0)
    scene.draw_local_led_rect(dir_name, 0.37, 0.53, 0.10, 55.0, 58.5, brightness=235, normal_sign=-1.0)
    # Right saw power/control bezel + emergency stop + LEDs
    scene.draw_local_box(
        dir_name, 1.30, 1.66, 0.87, 0.93, 53.0, 61.5,
        top_col=COL_FRAME_MID, front_col=COL_FRAME_DARK, side_col=COL_FRAME_DARK, depth_bias=0.02,
    )
    scene.draw_local_led_rect(dir_name, 1.33, 1.49, 0.93, 55.0, 58.5, brightness=245, normal_sign=1.0)
    scene.draw_local_led_rect(dir_name, 1.33, 1.49, 0.10, 55.0, 58.5, brightness=235, normal_sign=-1.0)
    # Red emergency stop button next to right LED strip
    scene.draw_local_box(
        dir_name, 1.54, 1.62, 0.89, 0.945, 55.0, 59.0,
        top_col=COL_BUTTON_RED, front_col=COL_BUTTON_RED, side_col=shade_color(COL_BUTTON_RED, 0.78),
        edge_highlight=False, depth_bias=0.03,
    )

    # 5) Metal Circular Table Saw on right side (lx in [1.14, 1.78])
    # Saw deck insert plate
    scene.draw_local_box(
        dir_name, 1.12, 1.76, 0.24, 0.80, 66.0, 67.5,
        top_col=COL_STEEL_DARK, front_col=COL_FRAME_DARK, side_col=COL_FRAME_DARK, depth_bias=0.02,
    )
    # Aluminum rip fence
    scene.draw_local_box(
        dir_name, 1.60, 1.68, 0.22, 0.82, 67.5, 73.5,
        top_col=COL_STEEL_TOP_HI, front_col=COL_STEEL_LEFT, side_col=COL_STEEL_RIGHT, depth_bias=0.04,
    )
    # Circular steel saw blade sticking up out of table slot (spins subtly across f0..f3)
    blade_slot_x = 1.40
    for iy in range(28):
        ty = iy / 27.0
        ly = 0.36 + 0.30 * ty
        # semi-circular arc height above tabletop
        arc = math.sin(ty * math.pi)
        blade_h = 66.0 + arc * 15.0
        # saw tooth shimmer by frame
        tooth = ((iy + frame_idx * 2) % 3 == 0)
        b_col = COL_STEEL_TOP_HI if tooth else COL_BLADE_SILVER
        if frame_idx > 0 and iy % 4 == (frame_idx % 4):
            b_col = (210, 218, 224)
        wx, wy = transform_local_to_world(blade_slot_x, ly, dir_name)
        for h_step in range(int(blade_h - 66)):
            scene.plot(wx, wy, 66.5 + h_step, b_col if h_step >= arc * 11 else COL_BLADE_DARK, depth_bias=0.06)
    # Yellow/black overhead saw safety riving arm & guard hovering over back of blade
    scene.draw_local_box(
        dir_name, 1.37, 1.43, 0.24, 0.56, 77.0, 81.5,
        top_col=COL_HAZARD_YELLOW, front_col=COL_HAZARD_YELLOW_SHADE, side_col=COL_HAZARD_BLACK,
        depth_bias=0.08,
    )
    scene.draw_local_box(
        dir_name, 1.37, 1.43, 0.24, 0.30, 67.0, 77.0,
        top_col=COL_FRAME_MID, front_col=COL_FRAME_DARK, side_col=COL_FRAME_DARK, depth_bias=0.07,
    )

    # 6) Overhead Twin-Post Gantry + Built-in Worklamp Bar (Visualizes Lighting!)
    # Rear twin upright posts spanning across the 2-tile length
    for px in (0.14, 1.82):
        scene.draw_local_box(
            dir_name, px - 0.04, px + 0.04, 0.11, 0.20, 66.0, 128.0,
            top_col=COL_OLIVE_EDGE, front_col=COL_OLIVE_LEFT, side_col=COL_OLIVE_RIGHT,
            depth_bias=0.10,
        )
    # Horizontal twin-rail beam (X-axis linear rail) across both tiles
    scene.draw_local_box(
        dir_name, 0.10, 1.86, 0.11, 0.21, 121.0, 130.0,
        top_col=COL_OLIVE_EDGE, front_col=COL_STEEL_DARK, side_col=COL_OLIVE_RIGHT,
        depth_bias=0.12,
    )
    # Steel linear guide rod
    scene.draw_local_box(
        dir_name, 0.16, 1.80, 0.19, 0.23, 123.0, 126.0,
        top_col=COL_STEEL_TOP_HI, front_col=COL_STEEL_SILVER if False else COL_STEEL_LEFT, side_col=COL_STEEL_RIGHT,
        depth_bias=0.13,
    )
    # Integrated overhead work-lamp hood & warm glowing tube under gantry beam
    scene.draw_local_box(
        dir_name, 0.30, 1.66, 0.21, 0.27, 118.0, 121.0,
        top_col=COL_FRAME_MID, front_col=COL_LAMP_BAR, side_col=COL_FRAME_DARK,
        edge_highlight=False, depth_bias=0.12,
    )
    # Top gantry status beacon LEDs (mounted flush on gantry beam at y=0.21 front & y=0.11 rear)
    scene.draw_local_led_rect(dir_name, 0.22, 0.34, 0.21, 126.0, 129.0, brightness=255, normal_sign=1.0)
    scene.draw_local_led_rect(dir_name, 1.62, 1.74, 0.21, 126.0, 129.0, brightness=255, normal_sign=1.0)
    scene.draw_local_led_rect(dir_name, 0.22, 0.34, 0.11, 126.0, 129.0, brightness=255, normal_sign=-1.0)
    scene.draw_local_led_rect(dir_name, 1.62, 1.74, 0.11, 126.0, 129.0, brightness=255, normal_sign=-1.0)

    # 7) 3-Axis Robotic Arm (Moves across f0..f3!)
    # Frame kinematics: (carriage_x, y_reach, z_elbow_hp, tool_x, tool_y, tool_hp)
    if frame_idx == 0:
        cx, cy_reach, elbow_z, tool_x, tool_y, tool_hp = 0.56, 0.38, 108.0, 0.58, 0.44, 88.0
    elif frame_idx == 1:
        cx, cy_reach, elbow_z, tool_x, tool_y, tool_hp = 0.44, 0.48, 97.0, 0.50, 0.52, 72.0
    elif frame_idx == 2:
        cx, cy_reach, elbow_z, tool_x, tool_y, tool_hp = 0.84, 0.54, 94.0, 0.78, 0.52, 71.0
    else:  # frame 3
        cx, cy_reach, elbow_z, tool_x, tool_y, tool_hp = 1.08, 0.46, 98.0, 1.18, 0.50, 73.0

    # Active workpiece clamped on tabletop (so sparks make physical sense)
    scene.draw_local_box(
        dir_name, 0.46, 0.82, 0.42, 0.62, 67.2, 71.0,
        top_col=COL_WORKPIECE_METAL, front_col=COL_WORKPIECE_WOOD, side_col=shade_color(COL_WORKPIECE_WOOD, 0.82),
        edge_highlight=False, depth_bias=0.05,
    )

    # X-axis sliding carriage block on the gantry rail
    scene.draw_local_box(
        dir_name, cx - 0.08, cx + 0.08, 0.12, 0.27, 118.0, 134.0,
        top_col=COL_ARM_ORANGE_HI, front_col=COL_ARM_ORANGE, side_col=COL_ARM_ORANGE_SHADE,
        depth_bias=0.16,
    )
    # Y-axis horizontal slide boom extending forward from carriage
    scene.draw_local_box(
        dir_name, cx - 0.04, cx + 0.04, 0.22, cy_reach + 0.04, 120.0, 126.0,
        top_col=COL_STEEL_TOP_HI, front_col=COL_STEEL_LEFT, side_col=COL_STEEL_RIGHT,
        depth_bias=0.17,
    )
    # Z-axis vertical piston & shoulder housing
    scene.draw_local_box(
        dir_name, cx - 0.045, cx + 0.045, cy_reach - 0.045, cy_reach + 0.045, elbow_z, 123.0,
        top_col=COL_ARM_ORANGE_HI, front_col=COL_ARM_ORANGE, side_col=COL_ARM_ORANGE_SHADE,
        depth_bias=0.18,
    )
    # Articulated lower arm segment from elbow -> wrist/tool head
    scene.draw_local_segment(
        dir_name,
        (cx, cy_reach, elbow_z),
        (tool_x, tool_y, tool_hp + 5.0),
        radius_xy=0.030,
        radius_hp=2.8,
        col=COL_ARM_ORANGE,
        depth_bias=0.20,
    )
    # Wrist servo & twin-jaw machining head
    scene.draw_local_box(
        dir_name, tool_x - 0.032, tool_x + 0.032, tool_y - 0.032, tool_y + 0.032,
        tool_hp, tool_hp + 6.0,
        top_col=COL_FRAME_MID, front_col=COL_STEEL_DARK, side_col=COL_FRAME_DARK,
        depth_bias=0.22,
    )

    # 8) Working Sparks (only frames f1..f3)
    if frame_idx > 0:
        scene.draw_spark_burst(dir_name, (tool_x, tool_y, tool_hp), frame_idx, seed=1)
        scene.draw_spark_burst(dir_name, (1.40, 0.50, 74.0), frame_idx, seed=4)

    # 9) Split global 2x1 canvas seamlessly into Tile 0 (0,0) and Tile 1 (1,0 or 0,1)
    tile0 = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    tile1 = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    led0 = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))
    led1 = Image.new("RGBA", (TILE_W, TILE_H), (0, 0, 0, 0))

    p0 = tile0.load()
    p1 = tile1.load()
    l0 = led0.load()
    l1 = led1.load()

    split_by_wx = dir_name in ("s", "n")
    shift_x = -64 if split_by_wx else 64
    shift_y = -32

    def belongs_to_half1(wx: float, wy: float) -> bool:
        return (wx >= 1.0) if split_by_wx else (wy >= 1.0)

    for iy in range(scene.h):
        for ix in range(scene.w):
            idx = iy * scene.w + ix
            # Compute screen coordinate relative to Tile 0 (origin at world 0,0)
            tx0 = ix - int(round(scene.ox))
            ty0 = iy - int(round(scene.oy))

            # Shadow (pure black 0,0,0,a)
            sa = scene.shadow_alpha[idx]
            if sa > 0 and scene.shadow_wpos[idx] is not None and scene.rgb[idx] is None:
                swx, swy = scene.shadow_wpos[idx]
                if belongs_to_half1(swx, swy):
                    tx, ty = tx0 + shift_x, ty0 + shift_y
                    if 0 <= tx < TILE_W and 0 <= ty < TILE_H:
                        p1[tx, ty] = (0, 0, 0, sa)
                else:
                    if 0 <= tx0 < TILE_W and 0 <= ty0 < TILE_H:
                        p0[tx0, ty0] = (0, 0, 0, sa)

            # Solid opaque object pixel (a == 255)
            col = scene.rgb[idx]
            wpos = scene.wpos[idx]
            if col is not None and wpos is not None:
                wx, wy, _ = wpos
                if belongs_to_half1(wx, wy):
                    tx, ty = tx0 + shift_x, ty0 + shift_y
                    if 0 <= tx < TILE_W and 0 <= ty < TILE_H:
                        p1[tx, ty] = (col[0], col[1], col[2], 255)
                else:
                    if 0 <= tx0 < TILE_W and 0 <= ty0 < TILE_H:
                        p0[tx0, ty0] = (col[0], col[1], col[2], 255)

            # LED mask pixel (only base frame uses LED mask, a == 255)
            lcol = scene.led_rgb[idx]
            lwpos = scene.led_wpos[idx]
            if lcol is not None and lwpos is not None:
                wx, wy, _ = lwpos
                if belongs_to_half1(wx, wy):
                    tx, ty = tx0 + shift_x, ty0 + shift_y
                    if 0 <= tx < TILE_W and 0 <= ty < TILE_H:
                        l1[tx, ty] = (lcol[0], lcol[1], lcol[2], 255)
                else:
                    if 0 <= tx0 < TILE_W and 0 <= ty0 < TILE_H:
                        l0[tx0, ty0] = (lcol[0], lcol[1], lcol[2], 255)

    return tile0, tile1, led0, led1


def assert_no_halo_pixels(img: Image.Image, label: str) -> None:
    bad = 0
    for r, g, b, a in img.get_flattened_data():
        if 0 < a < 255 and (r > 0 or g > 0 or b > 0):
            bad += 1
    if bad > 0:
        raise ValueError(f"{label}: detected {bad} non-black semi-transparent pixels!")


def composite_pair(tile0: Image.Image, tile1: Image.Image, dir_name: str,
                   led0: Image.Image | None = None, led1: Image.Image | None = None,
                   led_tint: tuple[int, int, int] = (40, 240, 100)) -> Image.Image:
    """Reassemble Tile 0 + Tile 1 at exact PZ isometric relative offsets for inspection/icon."""
    canvas = Image.new("RGBA", (220, 300), (0, 0, 0, 0))
    if dir_name in ("s", "n"):
        x0, y0 = 14, 8
        x1, y1 = x0 + 64, y0 + 32
    else:
        x0, y0 = 78, 8
        x1, y1 = x0 - 64, y0 + 32
    canvas.alpha_composite(tile0, (x0, y0))
    canvas.alpha_composite(tile1, (x1, y1))

    def tint_led(mask: Image.Image) -> Image.Image:
        out = Image.new("RGBA", mask.size, (0, 0, 0, 0))
        mp = mask.load()
        op = out.load()
        for yy in range(mask.height):
            for xx in range(mask.width):
                r, _, _, a = mp[xx, yy]
                if a > 0:
                    f = r / 255.0
                    op[xx, yy] = (clamp_u8(led_tint[0] * f), clamp_u8(led_tint[1] * f), clamp_u8(led_tint[2] * f), a)
        return out

    if led0 is not None:
        canvas.alpha_composite(tint_led(led0), (x0, y0))
    if led1 is not None:
        canvas.alpha_composite(tint_led(led1), (x1, y1))
    return canvas


def build_inventory_icon(t0: Image.Image, t1: Image.Image, l0: Image.Image, l1: Image.Image) -> Image.Image:
    comp = composite_pair(t0, t1, "s", l0, l1, (48, 255, 110))
    bbox = comp.getbbox()
    if bbox:
        comp = comp.crop(bbox)
    icon = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    scale = min(56.0 / max(1, comp.width), 56.0 / max(1, comp.height))
    nw = max(1, int(round(comp.width * scale)))
    nh = max(1, int(round(comp.height * scale)))
    resized = comp.resize((nw, nh), Image.Resampling.NEAREST)
    icon.paste(resized, ((64 - nw) // 2, (64 - nh) // 2), resized)
    return icon


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent
    sprites_dir = repo_root / "assets" / "sprites"
    sprites_dir.mkdir(parents=True, exist_ok=True)
    tex_dir = repo_root / "mod" / "StorageNetwork2" / "42" / "media" / "textures"
    tex_dir.mkdir(parents=True, exist_ok=True)

    previews: list[tuple[str, Image.Image]] = []
    icon_parts = None

    for d in DIRS:
        led0_saved: Image.Image | None = None
        led1_saved: Image.Image | None = None
        for f in FRAMES:
            t0, t1, l0, l1 = render_workbench(d, f)
            p0 = sprites_dir / f"sn2_bench_{d}_0_f{f}.png"
            p1 = sprites_dir / f"sn2_bench_{d}_1_f{f}.png"
            assert_no_halo_pixels(t0, p0.name)
            assert_no_halo_pixels(t1, p1.name)
            t0.save(p0)
            t1.save(p1)

            if f == 0:
                lp0 = sprites_dir / f"sn2_bench_{d}_0_led.png"
                lp1 = sprites_dir / f"sn2_bench_{d}_1_led.png"
                assert_no_halo_pixels(l0, lp0.name)
                assert_no_halo_pixels(l1, lp1.name)
                l0.save(lp0)
                l1.save(lp1)
                led0_saved, led1_saved = l0, l1
                previews.append((f"{d.upper()} idle", composite_pair(t0, t1, d, l0, l1, (48, 255, 110))))
                if d == "s":
                    icon_parts = (t0, t1, l0, l1)
            elif d == "s":
                previews.append((f"S f{f}", composite_pair(t0, t1, d, led0_saved, led1_saved, (52, 194, 255))))

    if icon_parts is not None:
        icon = build_inventory_icon(*icon_parts)
        icon.save(tex_dir / "Item_SN2_Workbench.png")

    # Save visual contact sheet to scratch folder for inspection
    scratch_dir = Path(r"C:\Users\Astla\.gemini\antigravity\brain\82b8f4ae-b875-48e0-a2b9-3715bf68357f\scratch")
    scratch_dir.mkdir(parents=True, exist_ok=True)
    cols = 4
    rows = 2
    sheet = Image.new("RGBA", (cols * 220, rows * 300), (42, 46, 52, 255))
    for i, (_, im) in enumerate(previews[:8]):
        gx = (i % cols) * 220
        gy = (i // cols) * 300
        sheet.alpha_composite(im, (gx, gy))
    sheet.save(scratch_dir / "workbench_preview.png")
    print(f"[generate_workbench_sprites] OK: 32 base/anim + 8 led + icon generated.")


if __name__ == "__main__":
    main()
