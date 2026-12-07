package com.storagenetwork2;

import zombie.core.properties.PropertyContainer;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.SpriteDetails.IsoFlagType;
import zombie.iso.objects.IsoThumpable;
import zombie.iso.sprite.IsoSprite;
import zombie.iso.sprite.IsoSpriteInstance;
import zombie.iso.sprite.IsoSpriteManager;
import zombie.tileDepth.TileDepthTexture;
import zombie.tileDepth.TileDepthTextureManager;

import java.util.ArrayList;

/**
 * Resolves sprite names and applies dynamic RGB LED overlays for StorageNetwork2's
 * 5 smart network devices. All base sprites, Moveables properties, CanScrap rules,
 * occlusion flags, and B42 depth assignments are loaded natively by the game engine from
 * {@code SN2_Devices.pack}, {@code sn2_devices.tiles}, and {@code common/media/tileDepthTextureAssignments.txt}.
 */
public final class DeviceSpriteRegistry {

    public static final String TYPE_TERMINAL = "TERMINAL";
    public static final String TYPE_CRATE = "CRATE";
    public static final String TYPE_FRIDGE = "FRIDGE";
    public static final String TYPE_INCINERATOR = "INCINERATOR";
    public static final String TYPE_CABLE = "CABLE";
    public static final String TYPE_WORKBENCH = "WORKBENCH";
    public static final String TYPE_WIRELESS_STATION = "WIRELESS_STATION";

    public static final String LIGHT_OFF = "OFF";
    public static final String LIGHT_GREEN = "GREEN";
    public static final String LIGHT_RED = "RED";
    public static final String LIGHT_BLUE_BRIGHT = "BLUE_BRIGHT";

    public static final String SHEET_PREFIX = "sn2_devices_01_";
    public static final String LED_SHEET_PREFIX = "sn2_led_01_";
    public static final String BENCH_SHEET_PREFIX = "sn2_bench_01_";
    public static final String BENCH_LED_SHEET_PREFIX = "sn2_bench_led_01_";
    public static final String CABLE_STUB_SHEET_PREFIX = "sn2_cable_stub_01_";

    private static final String[] DIRS = { "s", "e", "n", "w" };
    private static boolean verified = false;

    private DeviceSpriteRegistry() {}

    public static String normalizeDir(String dir) {
        if (dir == null) return "s";
        String d = dir.trim().toLowerCase();
        if ("s".equals(d) || "e".equals(d) || "n".equals(d) || "w".equals(d)) {
            return d;
        }
        return "s";
    }

    public static int dirIndex(String dir) {
        String d = normalizeDir(dir);
        switch (d) {
            case "e": return 1;
            case "n": return 2;
            case "w": return 3;
            case "s":
            default:  return 0;
        }
    }

    public static String normalizeType(String type) {
        if (type == null) return "";
        return type.trim().toUpperCase();
    }

    public static String typeFromSpriteName(String spriteName) {
        if (spriteName == null || spriteName.isEmpty()) return "";
        if (spriteName.startsWith(SHEET_PREFIX)) {
            try {
                int id = Integer.parseInt(spriteName.substring(SHEET_PREFIX.length()));
                if (id >= 0 && id <= 3) return TYPE_TERMINAL;
                if (id == 4) return TYPE_CRATE;
                if (id == 5) return TYPE_WIRELESS_STATION;
                if (id >= 8 && id <= 11) return TYPE_FRIDGE;
                if (id >= 12 && id <= 15) return TYPE_INCINERATOR;
                if (id >= 16 && id <= 31) return TYPE_CABLE;
            } catch (NumberFormatException ignored) {
            }
        }
        if (spriteName.startsWith(BENCH_SHEET_PREFIX)) {
            try {
                int id = Integer.parseInt(spriteName.substring(BENCH_SHEET_PREFIX.length()));
                if (id >= 0 && id <= 31) return TYPE_WORKBENCH;
            } catch (NumberFormatException ignored) {
            }
        }
        if (spriteName.startsWith("sn2_term_")) return TYPE_TERMINAL;
        if (spriteName.startsWith("sn2_crate_")) return TYPE_CRATE;
        if (spriteName.startsWith("sn2_fridge_")) return TYPE_FRIDGE;
        if (spriteName.startsWith("sn2_incin_")) return TYPE_INCINERATOR;
        if (spriteName.startsWith("sn2_cable_")) return TYPE_CABLE;
        if (spriteName.startsWith("sn2_bench_")) return TYPE_WORKBENCH;
        if (spriteName.startsWith("sn2_wireless_")) return TYPE_WIRELESS_STATION;
        return "";
    }

    public static String dirFromSpriteName(String spriteName) {
        if (spriteName == null || spriteName.isEmpty()) return "";
        if (spriteName.startsWith(SHEET_PREFIX)) {
            try {
                int id = Integer.parseInt(spriteName.substring(SHEET_PREFIX.length()));
                if (id >= 0 && id <= 3) return DIRS[id];
                if (id >= 8 && id <= 11) return DIRS[id - 8];
                if (id >= 12 && id <= 15) return DIRS[id - 12];
            } catch (NumberFormatException ignored) {
            }
        }
        if (spriteName.startsWith(BENCH_SHEET_PREFIX)) {
            try {
                int id = Integer.parseInt(spriteName.substring(BENCH_SHEET_PREFIX.length()));
                if (id >= 0 && id <= 31) {
                    int base = id % 8;
                    return DIRS[base / 2];
                }
            } catch (NumberFormatException ignored) {
            }
        }
        for (String d : DIRS) {
            if (spriteName.startsWith("sn2_term_" + d + "_")
                    || spriteName.startsWith("sn2_fridge_" + d + "_")
                    || spriteName.startsWith("sn2_incin_" + d + "_")
                    || spriteName.startsWith("sn2_bench_" + d + "_")) {
                return d;
            }
        }
        return "";
    }

    public static int halfFromSpriteName(String spriteName) {
        if (spriteName == null || spriteName.isEmpty()) return 0;
        if (spriteName.startsWith(BENCH_SHEET_PREFIX)) {
            try {
                int id = Integer.parseInt(spriteName.substring(BENCH_SHEET_PREFIX.length()));
                if (id >= 0 && id <= 31) {
                    return (id % 8) & 1;
                }
            } catch (NumberFormatException ignored) {
            }
        }
        if (spriteName.contains("_1_")) {
            return 1;
        }
        return 0;
    }

    public static int workbenchBaseSlot(String dir, int half) {
        return dirIndex(dir) * 2 + (half & 1);
    }

    public static int workbenchAnimSlot(String dir, int half, int frame) {
        int f = Math.max(0, Math.min(3, frame));
        return f * 8 + workbenchBaseSlot(dir, half);
    }

    public static String workbenchSpriteName(String dir, int half, int frame) {
        return BENCH_SHEET_PREFIX + workbenchAnimSlot(dir, half, frame);
    }

    public static String workbenchLedSpriteName(String dir, int half) {
        return BENCH_LED_SHEET_PREFIX + workbenchBaseSlot(dir, half);
    }

    private static int slotId(String type, String dir, int cableMask) {
        String t = normalizeType(type);
        int idx = dirIndex(dir);
        switch (t) {
            case TYPE_CRATE:
                return 4;
            case TYPE_WIRELESS_STATION:
                return 5;
            case TYPE_FRIDGE:
                return 8 + idx;
            case TYPE_INCINERATOR:
                return 12 + idx;
            case TYPE_CABLE:
                return 16 + Math.max(0, Math.min(15, cableMask));
            case TYPE_TERMINAL:
            default:
                return idx;
        }
    }

    public static String baseSpriteName(String type, String dir, int cableMask) {
        String t = normalizeType(type);
        if (TYPE_WORKBENCH.equals(t)) {
            return workbenchSpriteName(dir, cableMask & 1, 0);
        }
        return SHEET_PREFIX + slotId(t, dir, cableMask);
    }

    public static String ledSpriteName(String type, String dir, int cableMask) {
        String t = normalizeType(type);
        if (TYPE_WORKBENCH.equals(t)) {
            return workbenchLedSpriteName(dir, cableMask & 1);
        }
        return LED_SHEET_PREFIX + slotId(t, dir, cableMask);
    }

    private static void ensureCrateDepthFallback(IsoSpriteManager mgr) {
        IsoSprite crateBase = mgr.getSprite(SHEET_PREFIX + "4");
        if (crateBase != null && crateBase.depthTexture != null && !crateBase.depthTexture.isEmpty()) {
            return;
        }
        TileDepthTexture depth = null;
        IsoSprite vanillaCrate = mgr.getSprite("carpentry_01_16");
        if (vanillaCrate != null && vanillaCrate.depthTexture != null && !vanillaCrate.depthTexture.isEmpty()) {
            depth = vanillaCrate.depthTexture;
        } else {
            try {
                TileDepthTexture t = TileDepthTextureManager.getInstance().getTextureFromTileName("carpentry_01_16");
                if (t != null && !t.isEmpty()) {
                    depth = t;
                }
            } catch (Throwable ignored) {
            }
        }
        if (depth != null) {
            for (String sprName : new String[] { SHEET_PREFIX + "4", LED_SHEET_PREFIX + "4" }) {
                IsoSprite spr = mgr.getSprite(sprName);
                if (spr != null && (spr.depthTexture == null || spr.depthTexture.isEmpty())) {
                    spr.depthTexture = depth;
                }
            }
        }
    }

    public static synchronized boolean ensureRegistered() {
        IsoSpriteManager mgr = IsoSpriteManager.instance;
        if (mgr == null) {
            return false;
        }
        if (verified) {
            return true;
        }
        IsoSprite baseProbe = mgr.getSprite(SHEET_PREFIX + "0");
        IsoSprite ledProbe = mgr.getSprite(LED_SHEET_PREFIX + "0");
        IsoSprite benchProbe = mgr.getSprite(BENCH_SHEET_PREFIX + "0");
        IsoSprite benchLedProbe = mgr.getSprite(BENCH_LED_SHEET_PREFIX + "0");
        IsoSprite cableStubProbe = mgr.getSprite(CABLE_STUB_SHEET_PREFIX + "0");
        if (baseProbe == null || ledProbe == null || benchProbe == null || benchLedProbe == null || cableStubProbe == null) {
            return false;
        }

        if (!SN2NetMode.isServer()) {
            ensureCrateDepthFallback(mgr);
            IsoSprite crateSpr = mgr.getSprite(SHEET_PREFIX + "4");
            boolean hasDepth = crateSpr != null && crateSpr.depthTexture != null && !crateSpr.depthTexture.isEmpty();
            if (!hasDepth) {
                return false;
            }
        }

        int[] solidSlots = { 0, 1, 2, 3, 4, 5, 8, 9, 10, 11, 12, 13, 14, 15 };
        for (int sid : solidSlots) {
            IsoSprite spr = mgr.getSprite(SHEET_PREFIX + sid);
            PropertyContainer props = (spr != null) ? spr.getProperties() : null;
            if (spr == null || !spr.solidTrans || props == null || !props.has(IsoFlagType.solidtrans)) {
                System.err.println(
                        "[StorageNetwork2] WARNING: solid slot " + SHEET_PREFIX + sid
                                + " missing solidTrans / IsoFlagType.solidtrans"
                );
            }
        }

        verified = true;
        System.out.println(
                "[StorageNetwork2] Verified native tilepack sprites (sn2_devices_01_0..31, sn2_led_01_0..31, "
                        + "sn2_bench_01_0..31, sn2_bench_led_01_0..7, sn2_cable_stub_01_0..31), crateDepth=true"
        );
        return true;
    }

    public static boolean applyWorkbenchVisual(
            IsoObject obj,
            String dir,
            int half,
            int animFrame,
            String lightMode,
            boolean allowSquareRecalc
    ) {
        if (obj == null) return false;
        if (!verified && !ensureRegistered()) {
            return false;
        }
        IsoSpriteManager mgr = IsoSpriteManager.instance;
        if (mgr == null) return false;
        String baseName = workbenchSpriteName(dir, half, animFrame);
        IsoSprite baseSprite = mgr.getSprite(baseName);
        if (baseSprite == null) {
            return false;
        }

        boolean needsSquareRecalc = false;
        if (obj instanceof IsoThumpable th) {
            if (!th.isBlockAllTheSquare() || th.isCanPassThrough() || !th.isThumpable()) {
                th.setCanPassThrough(false);
                th.setBlockAllTheSquare(true);
                th.setIsThumpable(true);
                if (th.getMaxHealth() <= 0) {
                    th.setMaxHealth(300);
                    th.setHealth(300);
                }
                needsSquareRecalc = true;
            }
        }

        IsoSprite current = obj.getSprite();
        if (current == null || !baseName.equals(current.getName())) {
            obj.setSprite(baseSprite);
            if (SN2NetMode.isServer()) {
                obj.transmitUpdatedSpriteToClients();
            }
            if (allowSquareRecalc) {
                needsSquareRecalc = true;
            }
        }

        applyLedOverlayByName(obj, workbenchLedSpriteName(dir, half), lightMode);

        if (needsSquareRecalc && allowSquareRecalc) {
            IsoGridSquare sq = obj.getSquare();
            if (sq != null) {
                sq.RecalcProperties();
                sq.RecalcAllWithNeighbours(true);
            }
        }
        return true;
    }

    public static boolean applyDeviceVisual(
            IsoObject obj,
            String type,
            String dir,
            int cableMask,
            String lightMode
    ) {
        if (obj == null) return false;
        if (!verified && !ensureRegistered()) {
            return false;
        }

        String normType = normalizeType(type);
        if (TYPE_WORKBENCH.equals(normType)) {
            int half = 0;
            IsoSprite cur = obj.getSprite();
            if (cur != null && cur.getName() != null) {
                half = halfFromSpriteName(cur.getName());
            } else if (obj.hasModData() && obj.getModData() != null) {
                Object rawHalf = obj.getModData().rawget("sn2Half");
                if (rawHalf instanceof Number n) {
                    half = n.intValue() & 1;
                }
            }
            return applyWorkbenchVisual(obj, dir, half, 0, lightMode, true);
        }

        IsoSpriteManager mgr = IsoSpriteManager.instance;
        if (mgr == null) return false;
        boolean isCable = TYPE_CABLE.equals(normType);
        String baseName = baseSpriteName(normType, dir, cableMask);
        IsoSprite baseSprite = mgr.getSprite(baseName);
        if (baseSprite == null) {
            return false;
        }

        boolean needsSquareRecalc = false;
        if (!isCable && obj instanceof IsoThumpable th) {
            if (!th.isBlockAllTheSquare() || th.isCanPassThrough() || !th.isThumpable()) {
                th.setCanPassThrough(false);
                th.setBlockAllTheSquare(true);
                th.setIsThumpable(true);
                if (th.getMaxHealth() <= 0) {
                    th.setMaxHealth(300);
                    th.setHealth(300);
                }
                needsSquareRecalc = true;
            }
        }

        IsoSprite current = obj.getSprite();
        if (current == null || !baseName.equals(current.getName())) {
            obj.setSprite(baseSprite);
            if (SN2NetMode.isServer()) {
                obj.transmitUpdatedSpriteToClients();
            }
            needsSquareRecalc = true;
        }

        applyOverlayLight(obj, normType, dir, cableMask, lightMode);

        if (needsSquareRecalc) {
            IsoGridSquare sq = obj.getSquare();
            if (sq != null) {
                sq.RecalcProperties();
                sq.RecalcAllWithNeighbours(true);
            }
        }
        return true;
    }

    public static void applyOverlayLight(
            IsoObject obj,
            String type,
            String dir,
            int cableMask,
            String lightMode
    ) {
        String ledName = ledSpriteName(type, dir, cableMask);
        applyLedOverlayByName(obj, ledName, lightMode);
    }

    public static void applyLedOverlayByName(
            IsoObject obj,
            String ledName,
            String lightMode
    ) {
        if (obj == null || SN2NetMode.isHeadlessServer()) return;
        String mode = (lightMode == null) ? LIGHT_OFF : lightMode;
        if (LIGHT_OFF.equals(mode)) {
            obj.setOverlaySprite((String) null, -1.0f, -1.0f, -1.0f, -1.0f, false);
            return;
        }

        IsoSpriteManager mgr = IsoSpriteManager.instance;
        if (ledName == null || mgr == null || mgr.getSprite(ledName) == null) {
            return;
        }

        float[] rgba = new float[4];
        resolveLightColor(mode, rgba);
        obj.setOverlaySprite(ledName, rgba[0], rgba[1], rgba[2], rgba[3], false);
    }

    public static void applyLedOverlayRgb(
            IsoObject obj,
            String ledName,
            float r,
            float g,
            float b
    ) {
        if (obj == null || SN2NetMode.isHeadlessServer()) return;
        IsoSpriteManager mgr = IsoSpriteManager.instance;
        if (ledName == null || mgr == null || mgr.getSprite(ledName) == null) {
            return;
        }
        obj.setOverlaySprite(ledName, r, g, b, 1.0f, false);
    }

    public static void applyDeviceRgbLight(
            IsoObject obj,
            String type,
            String dir,
            int cableMask,
            float r,
            float g,
            float b
    ) {
        if (obj == null || SN2NetMode.isHeadlessServer()) return;
        String normType = normalizeType(type);
        if (TYPE_WORKBENCH.equals(normType)) {
            int half = 0;
            IsoSprite cur = obj.getSprite();
            if (cur != null && cur.getName() != null) {
                half = halfFromSpriteName(cur.getName());
            } else if (obj.hasModData() && obj.getModData() != null) {
                Object rawHalf = obj.getModData().rawget("sn2Half");
                if (rawHalf instanceof Number n) {
                    half = n.intValue() & 1;
                }
            }
            applyLedOverlayRgb(obj, workbenchLedSpriteName(dir, half), r, g, b);
            return;
        }
        applyLedOverlayRgb(obj, ledSpriteName(normType, dir, cableMask), r, g, b);
    }

    private static void resolveLightColor(String mode, float[] outRgba) {
        float r, g, b, a;
        switch (mode) {
            case LIGHT_RED:
                r = 1.0f;
                g = 0.16f;
                b = 0.16f;
                a = 1.0f;
                break;
            case LIGHT_BLUE_BRIGHT:
                r = 0.20f;
                g = 0.76f;
                b = 1.0f;
                a = 1.0f;
                break;
            case LIGHT_GREEN:
            default:
                r = 0.16f;
                g = 1.0f;
                b = 0.42f;
                a = 1.0f;
                break;
        }
        outRgba[0] = r;
        outRgba[1] = g;
        outRgba[2] = b;
        outRgba[3] = a;
    }

    public static boolean isCableStubSpriteName(String name) {
        if (name == null) return false;
        if (name.startsWith(CABLE_STUB_SHEET_PREFIX)) {
            try {
                int slot = Integer.parseInt(name.substring(CABLE_STUB_SHEET_PREFIX.length()));
                return slot >= 0 && slot <= 31;
            } catch (NumberFormatException ignored) {
                return false;
            }
        }
        int slot = -1;
        if (name.startsWith(SHEET_PREFIX)) {
            try {
                slot = Integer.parseInt(name.substring(SHEET_PREFIX.length()));
            } catch (NumberFormatException ignored) {
                return false;
            }
        } else if (name.startsWith(LED_SHEET_PREFIX)) {
            try {
                slot = Integer.parseInt(name.substring(LED_SHEET_PREFIX.length()));
            } catch (NumberFormatException ignored) {
                return false;
            }
        }
        return slot >= 16 && slot <= 31;
    }

    private static IsoSpriteInstance newFloorStubInstance(IsoSprite spr) {
        IsoSpriteInstance inst = IsoSpriteInstance.get(spr);
        inst.tintr = 1.0f;
        inst.tintg = 1.0f;
        inst.tintb = 1.0f;
        inst.alpha = 1.0f;
        inst.targetAlpha = 1.0f;
        inst.copyTargetAlpha = false;
        inst.multiplyObjectAlpha = false;
        inst.offX = 0.0f;
        inst.offY = 0.0f;
        inst.offZ = 0.0f;
        inst.flip = false;
        return inst;
    }

    /**
     * Attaches (or clears) a single pre-baked floor-layer under-device cable stub on
     * {@code sq.getFloor()} so adjacent cables visually run straight underneath devices
     * with identical ambient lighting to normal cables.
     */
    public static void syncDeviceFloorCableStub(IsoGridSquare sq, int stubMask, String lightMode) {
        if (sq == null || SN2NetMode.isHeadlessServer()) return;
        IsoObject floor = sq.getFloor();
        if (floor == null) return;
        if (!verified && !ensureRegistered()) {
            return;
        }

        int mask = Math.max(0, Math.min(15, stubMask));
        String mode = (lightMode == null) ? LIGHT_OFF : lightMode;
        final String wantSprite;
        if (mask <= 0) {
            wantSprite = null;
        } else if (LIGHT_OFF.equals(mode)) {
            wantSprite = SHEET_PREFIX + (16 + mask);
        } else if (LIGHT_RED.equals(mode)) {
            wantSprite = CABLE_STUB_SHEET_PREFIX + (16 + mask);
        } else {
            wantSprite = CABLE_STUB_SHEET_PREFIX + mask;
        }

        // Fast no-op check: skip chunk invalidation when floor stub already matches
        ArrayList<IsoSpriteInstance> attached = floor.getAttachedAnimSprite();
        int matches = 0;
        boolean hasMismatch = false;
        if (attached != null) {
            for (int i = 0; i < attached.size(); i++) {
                IsoSpriteInstance inst = attached.get(i);
                if (inst == null || inst.getParentSprite() == null) continue;
                String sprName = inst.getParentSprite().getName();
                if (!isCableStubSpriteName(sprName)) continue;

                if (wantSprite != null && wantSprite.equals(sprName)) {
                    matches++;
                } else {
                    hasMismatch = true;
                    break;
                }
            }
        }
        int expected = (wantSprite != null) ? 1 : 0;
        if (!hasMismatch && matches == expected) {
            return;
        }

        // Remove only our cable stub entries, leaving vanilla floor rugs/overlays intact
        if (attached != null) {
            for (int i = attached.size() - 1; i >= 0; i--) {
                IsoSpriteInstance inst = attached.get(i);
                if (inst != null && inst.getParentSprite() != null
                        && isCableStubSpriteName(inst.getParentSprite().getName())) {
                    floor.RemoveAttachedAnim(i);
                }
            }
        }

        if (wantSprite == null) {
            return;
        }
        IsoSprite stubSpr = IsoSpriteManager.instance.getSprite(wantSprite);
        if (stubSpr != null) {
            floor.addAttachedAnimSpriteInstance(newFloorStubInstance(stubSpr));
        }
    }

    /**
     * Attaches an unlit dark floor cable base plus a dynamically RGB-tinted LED overlay
     * onto {@code sq.getFloor()} for Disco Mode.
     */
    public static void syncDeviceFloorCableStubRgb(IsoGridSquare sq, int stubMask, float r, float g, float b) {
        if (sq == null || SN2NetMode.isHeadlessServer()) return;
        IsoObject floor = sq.getFloor();
        if (floor == null) return;
        if (!verified && !ensureRegistered()) {
            return;
        }

        ArrayList<IsoSpriteInstance> attached = floor.getAttachedAnimSprite();
        if (attached != null) {
            for (int i = attached.size() - 1; i >= 0; i--) {
                IsoSpriteInstance inst = attached.get(i);
                if (inst != null && inst.getParentSprite() != null
                        && isCableStubSpriteName(inst.getParentSprite().getName())) {
                    floor.RemoveAttachedAnim(i);
                }
            }
        }

        int mask = Math.max(0, Math.min(15, stubMask));
        if (mask <= 0) {
            return;
        }

        IsoSprite baseSpr = IsoSpriteManager.instance.getSprite(SHEET_PREFIX + (16 + mask));
        if (baseSpr != null) {
            floor.addAttachedAnimSpriteInstance(newFloorStubInstance(baseSpr));
        }
        IsoSprite ledSpr = IsoSpriteManager.instance.getSprite(LED_SHEET_PREFIX + (16 + mask));
        if (ledSpr != null) {
            IsoSpriteInstance ledInst = newFloorStubInstance(ledSpr);
            ledInst.tintr = r;
            ledInst.tintg = g;
            ledInst.tintb = b;
            floor.addAttachedAnimSpriteInstance(ledInst);
        }
    }
}
