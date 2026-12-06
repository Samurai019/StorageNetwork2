#!/usr/bin/env python3
"""
Build official Project Zomboid Build 42 native assets for StorageNetwork2:
  1. mod/StorageNetwork2/42/media/texturepacks/SN2_Devices.pack         (PZPK v1)
  2. mod/StorageNetwork2/42/media/sn2_devices.tiles                     (tdef v1)
  3. mod/StorageNetwork2/common/media/tileDepthTextureAssignments.txt   (B42 depth assignments)

Usage:
  python tools/build_tilepack.py
"""

from __future__ import annotations

import io
import struct
from pathlib import Path
from PIL import Image

TILE_W = 128
TILE_H = 256
SHEET_COLS = 8
SHEET_ROWS = 4
TILES_PER_SHEET = SHEET_COLS * SHEET_ROWS  # 32

DIRS = ("s", "e", "n", "w")
FACING = ("S", "E", "N", "W")


def _props_4dir(
    custom_item: str,
    custom_name: str,
    facing: str,
    weight: str,
    material: str,
    material2: str,
    scrap_size: str,
) -> list[tuple[str, str]]:
    """Build standard tile property list for a rotatable solid smart device."""
    return [
        ("BlocksPlacement", ""),
        ("CanScrap", ""),
        ("CustomItem", custom_item),
        ("CustomName", custom_name),
        ("Facing", facing),
        ("GroupName", "SN2"),
        ("IsMoveAble", ""),
        ("Material", material),
        ("Material2", material2),
        ("MoveType", "Object"),
        ("PickUpLevel", "0"),
        ("PickUpWeight", weight),
        ("ScrapSize", scrap_size),
        ("solidtrans", ""),
    ]


def _build_device_tileset_spec() -> list[tuple[int, str, list[tuple[str, str]]] | None]:
    """Return 32-slot specification (slot_id, png_filename, tile_props) for sn2_devices_01."""
    slots: list[tuple[int, str, list[tuple[str, str]]] | None] = [None] * TILES_PER_SHEET

    for idx, (d, f) in enumerate(zip(DIRS, FACING)):
        slots[idx] = (
            idx,
            f"sn2_term_{d}_off.png",
            _props_4dir(
                "StorageNetwork2.SmartTerminal", "Storage Terminal", f,
                "200", "Electric", "MetalPlates", "Large",
            ),
        )
        slots[8 + idx] = (
            8 + idx,
            f"sn2_fridge_{d}_base.png",
            _props_4dir(
                "StorageNetwork2.SmartFridge", "Smart Fridge", f,
                "200", "Fridge", "Electric", "Large",
            ),
        )
        slots[12 + idx] = (
            12 + idx,
            f"sn2_incin_{d}_base.png",
            _props_4dir(
                "StorageNetwork2.SmartIncinerator", "Smart Incinerator", f,
                "150", "MetalPlates", "Electric", "Medium",
            ),
        )

    slots[4] = (
        4,
        "sn2_crate_base.png",
        [
            ("BlocksPlacement", ""),
            ("CanScrap", ""),
            ("CustomItem", "StorageNetwork2.SmartCrate"),
            ("CustomName", "Smart Crate"),
            ("GroupName", "SN2"),
            ("IsMoveAble", ""),
            ("IsStackable", ""),
            ("IsTable", ""),
            ("Material", "SmallMetalPlates"),
            ("Material2", "Electric"),
            ("MoveType", "Object"),
            ("PickUpLevel", "0"),
            ("PickUpWeight", "100"),
            ("ScrapSize", "Medium"),
            ("Surface", "27"),
            ("solidtrans", ""),
        ],
    )

    slots[5] = (
        5,
        "sn2_wireless_base.png",
        [
            ("BlocksPlacement", ""),
            ("CanScrap", ""),
            ("CustomItem", "StorageNetwork2.SmartWirelessStation"),
            ("CustomName", "Smart Wireless Station"),
            ("GroupName", "SN2"),
            ("IsMoveAble", ""),
            ("Material", "Electric"),
            ("Material2", "MetalPlates"),
            ("MoveType", "Object"),
            ("PickUpLevel", "0"),
            ("PickUpWeight", "150"),
            ("ScrapSize", "Large"),
            ("solidtrans", ""),
        ],
    )

    for mask in range(16):
        slots[16 + mask] = (
            16 + mask,
            f"sn2_cable_{mask}_base.png",
            [
                ("CanScrap", ""),
                ("CustomItem", "StorageNetwork2.SmartCable"),
                ("CustomName", "Smart Cable"),
                ("FloorOverlay", ""),
                ("GroupName", "SN2"),
                ("IsMoveAble", ""),
                ("Material", "Electric"),
                ("MoveType", "FloorRug"),
                ("PickUpLevel", "0"),
                ("PickUpWeight", "10"),
                ("ScrapSize", "Small"),
                ("attachedFloor", ""),
            ],
        )
    return slots


def _build_led_tileset_spec() -> list[tuple[int, str, list[tuple[str, str]]] | None]:
    """Return 32-slot specification (slot_id, png_filename, tile_props) for sn2_led_01."""
    slots: list[tuple[int, str, list[tuple[str, str]]] | None] = [None] * TILES_PER_SHEET

    for idx, d in enumerate(DIRS):
        slots[idx] = (idx, f"sn2_term_{d}_led.png", [])
        slots[8 + idx] = (8 + idx, f"sn2_fridge_{d}_led.png", [])
        slots[12 + idx] = (12 + idx, f"sn2_incin_{d}_led.png", [])

    slots[4] = (4, "sn2_crate_led.png", [])
    slots[5] = (5, "sn2_wireless_led.png", [])

    for mask in range(16):
        slots[16 + mask] = (
            16 + mask,
            f"sn2_cable_{mask}_led.png",
            [("FloorOverlay", ""), ("attachedFloor", "")],
        )
    return slots


def _build_bench_tileset_spec() -> list[tuple[int, str, list[tuple[str, str]]] | None]:
    """Return 32-slot specification for sn2_bench_01 (2x1 rotatable workbench + 3 anim frames)."""
    slots: list[tuple[int, str, list[tuple[str, str]]] | None] = [None] * TILES_PER_SHEET

    # Grid positions matching B42 2x1 furniture:
    # S / N: half 0 = (0,0), half 1 = (1,0)
    # E / W: half 0 = (0,0), half 1 = (0,1)
    grid_pos_map = {
        ("s", 0): "0,0",
        ("s", 1): "1,0",
        ("n", 0): "0,0",
        ("n", 1): "1,0",
        ("e", 0): "0,0",
        ("e", 1): "0,1",
        ("w", 0): "0,0",
        ("w", 1): "0,1",
    }

    for dir_idx, (d, f) in enumerate(zip(DIRS, FACING)):
        for half in (0, 1):
            base_slot = dir_idx * 2 + half
            slots[base_slot] = (
                base_slot,
                f"sn2_bench_{d}_{half}_f0.png",
                [
                    ("BlocksPlacement", ""),
                    ("CanScrap", ""),
                    ("CustomItem", "StorageNetwork2.SmartWorkbench"),
                    ("CustomName", "Smart Workbench"),
                    ("Facing", f),
                    ("ForceSingleItem", ""),
                    ("GenericCraftingSurface", "true"),
                    ("GroupName", "SN2"),
                    ("IsLow", ""),
                    ("IsMoveAble", ""),
                    ("IsTable", ""),
                    ("Material", "MetalPlates"),
                    ("Material2", "Electric"),
                    ("MoveType", "Object"),
                    ("PickUpLevel", "0"),
                    ("PickUpWeight", "250"),
                    ("ScrapSize", "Large"),
                    ("SpriteGridPos", grid_pos_map[(d, half)]),
                    ("Surface", "33"),
                    ("solidtrans", ""),
                ],
            )

            # Working animation frames f1..f3 (slots 8..31) — no SpriteGridPos / IsMoveAble
            # so IsoSpriteGrid validation keeps idle slots 0..7 as the sole 2x1 moveable grid.
            for frame in (1, 2, 3):
                anim_slot = frame * 8 + base_slot
                slots[anim_slot] = (
                    anim_slot,
                    f"sn2_bench_{d}_{half}_f{frame}.png",
                    [
                        ("BlocksPlacement", ""),
                        ("GenericCraftingSurface", "true"),
                        ("IsLow", ""),
                        ("IsTable", ""),
                        ("Surface", "33"),
                        ("solidtrans", ""),
                    ],
                )
    return slots


def _build_bench_led_tileset_spec() -> list[tuple[int, str, list[tuple[str, str]]] | None]:
    """Return 32-slot specification for sn2_bench_led_01."""
    slots: list[tuple[int, str, list[tuple[str, str]]] | None] = [None] * TILES_PER_SHEET
    for dir_idx, d in enumerate(DIRS):
        for half in (0, 1):
            base_slot = dir_idx * 2 + half
            slots[base_slot] = (base_slot, f"sn2_bench_{d}_{half}_led.png", [])
    return slots


def _build_cable_stub_tileset_spec() -> list[tuple[int, str, list[tuple[str, str]]] | None]:
    """Return 32-slot specification for pre-baked green (0..15) and red (16..31) floor cable stubs."""
    slots: list[tuple[int, str, list[tuple[str, str]]] | None] = [None] * TILES_PER_SHEET
    for mask in range(16):
        slots[mask] = (
            mask,
            f"sn2_cable_{mask}_green.png",
            [("FloorOverlay", ""), ("attachedFloor", "")],
        )
        slots[16 + mask] = (
            16 + mask,
            f"sn2_cable_{mask}_red.png",
            [("FloorOverlay", ""), ("attachedFloor", "")],
        )
    return slots


def _validate_and_load_sprite(path: Path) -> Image.Image:
    """Load a 128x256 RGBA sprite and reject non-black semi-transparent halo pixels."""
    if not path.is_file():
        raise FileNotFoundError(f"Missing sprite source: {path}")
    img = Image.open(path).convert("RGBA")
    if img.size != (TILE_W, TILE_H):
        raise ValueError(f"{path.name}: expected {TILE_W}x{TILE_H}, got {img.size}")

    bad_pixels = 0
    for r, g, b, a in img.get_flattened_data():
        if 0 < a < 255 and (r > 0 or g > 0 or b > 0):
            bad_pixels += 1
    if bad_pixels > 0:
        raise ValueError(
            f"{path.name}: found {bad_pixels} non-black semi-transparent pixels "
            "(will render white halo in B42 fboRenderChunk)"
        )
    return img


def _write_pack_string(buf: io.BytesIO, text: str) -> None:
    raw = text.encode("utf-8")
    buf.write(struct.pack("<I", len(raw)))
    buf.write(raw)


def _read_pack_string(data: bytes, offset: int) -> tuple[str, int]:
    (slen,) = struct.unpack_from("<I", data, offset)
    offset += 4
    return data[offset : offset + slen].decode("utf-8"), offset + slen


def build_pack_and_tiles(
    sprites_dir: Path,
    pack_path: Path,
    tiles_path: Path,
) -> tuple[int, int]:
    """Assemble multi-page SN2_Devices.pack (PZPK v1) and sn2_devices.tiles (tdef v1)."""
    pages = [
        (
            "SN2_Devices0",
            [
                ("sn2_devices_01", "sn2_devices_01.png", 1, _build_device_tileset_spec()),
                ("sn2_led_01", "sn2_led_01.png", 2, _build_led_tileset_spec()),
            ],
        ),
        (
            "SN2_Devices1",
            [
                ("sn2_bench_01", "sn2_bench_01.png", 3, _build_bench_tileset_spec()),
                ("sn2_bench_led_01", "sn2_bench_led_01.png", 4, _build_bench_led_tileset_spec()),
            ],
        ),
        (
            "SN2_Devices2",
            [
                ("sn2_cable_stub_01", "sn2_cable_stub_01.png", 5, _build_cable_stub_tileset_spec()),
            ],
        ),
    ]

    all_tilesets = [ts for _, page_sets in pages for ts in page_sets]
    total_entries = 0

    tiles_buf = io.BytesIO()
    tiles_buf.write(b"tdef")
    tiles_buf.write(struct.pack("<II", 1, len(all_tilesets)))

    pack_buf = io.BytesIO()
    pack_buf.write(b"PZPK")
    pack_buf.write(struct.pack("<II", 1, len(pages)))

    for page_name, page_sets in pages:
        atlas_w = SHEET_COLS * TILE_W                  # 1024
        atlas_h = (SHEET_ROWS * len(page_sets)) * TILE_H  # 2048
        atlas = Image.new("RGBA", (atlas_w, atlas_h), (0, 0, 0, 0))
        pack_entries: list[tuple[str, int, int, int, int, int, int, int, int]] = []

        for ts_index, (ts_name, ts_fname, ts_num, slots) in enumerate(page_sets):
            row_offset = ts_index * SHEET_ROWS
            tiles_buf.write(ts_name.encode("utf-8") + b"\n")
            tiles_buf.write(ts_fname.encode("utf-8") + b"\n")
            tiles_buf.write(struct.pack("<4i", SHEET_COLS, SHEET_ROWS, ts_num, TILES_PER_SHEET))

            for slot_id in range(TILES_PER_SHEET):
                entry = slots[slot_id]
                if entry is not None:
                    _, png_name, props = entry
                    tile_img = _validate_and_load_sprite(sprites_dir / png_name)
                    col = slot_id % SHEET_COLS
                    row = row_offset + (slot_id // SHEET_COLS)
                    px = col * TILE_W
                    py = row * TILE_H
                    atlas.paste(tile_img, (px, py))
                    pack_entries.append(
                        (f"{ts_name}_{slot_id}", px, py, TILE_W, TILE_H, 0, 0, TILE_W, TILE_H)
                    )
                else:
                    props = []

                tiles_buf.write(struct.pack("<i", len(props)))
                for k, v in props:
                    tiles_buf.write(k.encode("utf-8") + b"\n")
                    tiles_buf.write(v.encode("utf-8") + b"\n")

        png_out = io.BytesIO()
        atlas.save(png_out, format="PNG")
        png_bytes = png_out.getvalue()

        _write_pack_string(pack_buf, page_name)
        pack_buf.write(struct.pack("<II", len(pack_entries), 1))
        for name, x, y, w, h, ox, oy, ow, oh in pack_entries:
            _write_pack_string(pack_buf, name)
            pack_buf.write(struct.pack("<8i", x, y, w, h, ox, oy, ow, oh))
        pack_buf.write(struct.pack("<I", len(png_bytes)))
        pack_buf.write(png_bytes)
        total_entries += len(pack_entries)

    pack_path.parent.mkdir(parents=True, exist_ok=True)
    tiles_path.parent.mkdir(parents=True, exist_ok=True)
    pack_path.write_bytes(pack_buf.getvalue())
    tiles_path.write_bytes(tiles_buf.getvalue())
    return total_entries, len(all_tilesets)


def write_depth_assignments(assign_path: Path) -> None:
    """Write official B42 tileDepthTextureAssignments.txt reusing carpentry_01_16 crate depth."""
    assign_path.parent.mkdir(parents=True, exist_ok=True)
    assign_path.write_text(
        "tileDepthTextureAssignments\n"
        "{\n"
        "    VERSION = 1,\n"
        "    sn2_devices_01_4 = carpentry_01_16,\n"
        "    sn2_led_01_4 = carpentry_01_16,\n"
        "}\n",
        encoding="utf-8",
    )


def verify_outputs(pack_path: Path, tiles_path: Path, assign_path: Path, expected_entries: int) -> None:
    """Perform round-trip binary parsing verification on generated .pack, .tiles, and depth assignments."""
    pdata = pack_path.read_bytes()
    assert pdata[:4] == b"PZPK", "Bad .pack magic"
    ver, num_pages = struct.unpack_from("<II", pdata, 4)
    assert ver == 1 and num_pages == 3
    off = 12
    seen_names: set[str] = set()
    total_parsed = 0
    for pidx in range(num_pages):
        page_name, off = _read_pack_string(pdata, off)
        assert page_name == f"SN2_Devices{pidx}"
        n_entries, mask = struct.unpack_from("<II", pdata, off)
        off += 8
        assert mask == 1
        total_parsed += n_entries
        for _ in range(n_entries):
            ename, off = _read_pack_string(pdata, off)
            _, _, w, h, _, _, ow, oh = struct.unpack_from("<8i", pdata, off)
            off += 32
            assert w == TILE_W and h == TILE_H and ow == TILE_W and oh == TILE_H
            seen_names.add(ename)
        (plen,) = struct.unpack_from("<I", pdata, off)
        off += 4
        atlas_check = Image.open(io.BytesIO(pdata[off : off + plen]))
        atlas_check.verify()
        off += plen
    assert total_parsed == expected_entries
    assert off == len(pdata), "Trailing bytes mismatch in .pack"
    assert "sn2_devices_01_0" in seen_names and "sn2_led_01_4" in seen_names
    assert "sn2_devices_01_5" in seen_names and "sn2_led_01_5" in seen_names
    assert "sn2_bench_01_0" in seen_names and "sn2_bench_01_31" in seen_names
    assert "sn2_bench_led_01_0" in seen_names and "sn2_bench_led_01_7" in seen_names
    assert "sn2_cable_stub_01_0" in seen_names and "sn2_cable_stub_01_31" in seen_names

    tdata = tiles_path.read_bytes()
    assert tdata[:4] == b"tdef", "Bad .tiles magic"
    tver, n_sets = struct.unpack_from("<II", tdata, 4)
    assert tver == 1 and n_sets == 5
    toff = 12

    def _read_line() -> str:
        nonlocal toff
        nl = tdata.index(b"\n", toff)
        line = tdata[toff:nl].decode("utf-8")
        toff = nl + 1
        return line

    props_by_tile: dict[str, dict[str, str]] = {}
    for _ in range(n_sets):
        sname = _read_line()
        _read_line()
        cols, rows, _, n_tiles = struct.unpack_from("<4i", tdata, toff)
        toff += 16
        assert cols == SHEET_COLS and rows == SHEET_ROWS and n_tiles == TILES_PER_SHEET
        for tid in range(n_tiles):
            (np,) = struct.unpack_from("<i", tdata, toff)
            toff += 4
            tile_props: dict[str, str] = {}
            for _ in range(np):
                k = _read_line()
                v = _read_line()
                tile_props[k] = v
            props_by_tile[f"{sname}_{tid}"] = tile_props
    assert toff == len(tdata), "Trailing bytes mismatch in .tiles"
    assert props_by_tile["sn2_devices_01_4"].get("IsStackable") == ""
    solid_slots = (0, 1, 2, 3, 4, 5, 8, 9, 10, 11, 12, 13, 14, 15)
    for sid in solid_slots:
        tprops = props_by_tile[f"sn2_devices_01_{sid}"]
        assert tprops.get("solidtrans") == "", f"slot {sid} missing solidtrans"
        assert tprops.get("BlocksPlacement") == "", f"slot {sid} missing BlocksPlacement"
        assert tprops.get("IsMoveAble") == "", f"slot {sid} missing IsMoveAble"
        assert tprops.get("CanScrap") == "", f"slot {sid} missing CanScrap"
        assert "IsHigh" not in tprops, f"slot {sid} must not have IsHigh"
        assert "ScrapUseTool" not in tprops, f"slot {sid} must not have ScrapUseTool"
    assert "CanScrap" in props_by_tile["sn2_devices_01_16"]

    # Validate 2x1 Smart Workbench base slots (0..7) & anim slots (8..31)
    for sid in range(8):
        bprops = props_by_tile[f"sn2_bench_01_{sid}"]
        assert bprops.get("GenericCraftingSurface") == "true", f"bench {sid} missing GenericCraftingSurface"
        assert bprops.get("IsTable") == "", f"bench {sid} missing IsTable"
        assert bprops.get("Surface") == "33", f"bench {sid} missing Surface=33"
        assert bprops.get("ForceSingleItem") == "", f"bench {sid} missing ForceSingleItem"
        assert bprops.get("CustomItem") == "StorageNetwork2.SmartWorkbench"
        assert "SpriteGridPos" in bprops, f"bench {sid} missing SpriteGridPos"
    for sid in range(8, 32):
        aprops = props_by_tile[f"sn2_bench_01_{sid}"]
        assert aprops.get("GenericCraftingSurface") == "true"
        assert "SpriteGridPos" not in aprops, f"bench anim {sid} must not have SpriteGridPos"
        assert "IsMoveAble" not in aprops, f"bench anim {sid} must not have IsMoveAble"

    assign_text = assign_path.read_text(encoding="utf-8")
    assert "VERSION = 1," in assign_text
    assert "sn2_devices_01_4 = carpentry_01_16," in assign_text
    assert "sn2_led_01_4 = carpentry_01_16," in assign_text


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent
    sprites_dir = repo_root / "assets" / "sprites"
    mod_root = repo_root / "mod" / "StorageNetwork2"
    pack_path = mod_root / "42" / "media" / "texturepacks" / "SN2_Devices.pack"
    tiles_path = mod_root / "42" / "media" / "sn2_devices.tiles"
    assign_path = mod_root / "common" / "media" / "tileDepthTextureAssignments.txt"

    entries, sets = build_pack_and_tiles(sprites_dir, pack_path, tiles_path)
    write_depth_assignments(assign_path)
    verify_outputs(pack_path, tiles_path, assign_path, entries)

    print(
        f"[build_tilepack] OK: {entries} pack entries, {sets} tilesets, "
        f"pack={pack_path.stat().st_size}B, tiles={tiles_path.stat().st_size}B"
    )


if __name__ == "__main__":
    main()
