package com.storagenetwork2;

import zombie.core.properties.PropertyContainer;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.SpriteDetails.IsoFlagType;
import zombie.iso.objects.IsoThumpable;
import zombie.iso.sprite.IsoSprite;
import zombie.iso.sprite.IsoSpriteManager;
import zombie.tileDepth.TileDepthTexture;
import zombie.tileDepth.TileDepthTextureManager;

import java.util.concurrent.ThreadLocalRandom;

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

    public static final String LIGHT_OFF = "OFF";
    public static final String LIGHT_GREEN = "GREEN";
    public static final String LIGHT_RED = "RED";
    public static final String LIGHT_BLUE_BRIGHT = "BLUE_BRIGHT";
    public static final String LIGHT_BLUE_DIM = "BLUE_DIM";
    public static final String LIGHT_RANDOM = "RANDOM";

    private static final float[][] RANDOM_LED_PALETTE = {
            { 0.16f, 1.00f, 0.42f }, // neon green
            { 0.20f, 0.76f, 1.00f }, // cyber blue
            { 0.05f, 1.00f, 0.92f }, // cyan
            { 1.00f, 0.88f, 0.14f }, // amber yellow
            { 1.00f, 0.48f, 0.08f }, // neon orange
            { 1.00f, 0.18f, 0.82f }, // magenta pink
            { 0.68f, 0.25f, 1.00f }, // electric purple
            { 1.00f, 0.16f, 0.22f }, // crimson red
            { 0.92f, 0.96f, 1.00f }, // ice white
    };

    public static final String SHEET_PREFIX = "sn2_devices_01_";
    public static final String LED_SHEET_PREFIX = "sn2_led_01_";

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
                if (id >= 8 && id <= 11) return TYPE_FRIDGE;
                if (id >= 12 && id <= 15) return TYPE_INCINERATOR;
                if (id >= 16 && id <= 31) return TYPE_CABLE;
            } catch (NumberFormatException ignored) {
            }
        }
        if (spriteName.startsWith("sn2_term_")) return TYPE_TERMINAL;
        if (spriteName.startsWith("sn2_crate_")) return TYPE_CRATE;
        if (spriteName.startsWith("sn2_fridge_")) return TYPE_FRIDGE;
        if (spriteName.startsWith("sn2_incin_")) return TYPE_INCINERATOR;
        if (spriteName.startsWith("sn2_cable_")) return TYPE_CABLE;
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
        for (String d : DIRS) {
            if (spriteName.startsWith("sn2_term_" + d + "_")
                    || spriteName.startsWith("sn2_fridge_" + d + "_")
                    || spriteName.startsWith("sn2_incin_" + d + "_")) {
                return d;
            }
        }
        return "";
    }

    private static int slotId(String type, String dir, int cableMask) {
        String t = normalizeType(type);
        int idx = dirIndex(dir);
        switch (t) {
            case TYPE_CRATE:
                return 4;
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
        return SHEET_PREFIX + slotId(type, dir, cableMask);
    }

    public static String ledSpriteName(String type, String dir, int cableMask) {
        return LED_SHEET_PREFIX + slotId(type, dir, cableMask);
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
        if (baseProbe == null || ledProbe == null) {
            return false;
        }

        ensureCrateDepthFallback(mgr);
        IsoSprite crateSpr = mgr.getSprite(SHEET_PREFIX + "4");
        boolean hasDepth = crateSpr != null && crateSpr.depthTexture != null && !crateSpr.depthTexture.isEmpty();
        if (!hasDepth) {
            return false;
        }

        int[] solidSlots = { 0, 1, 2, 3, 4, 8, 9, 10, 11, 12, 13, 14, 15 };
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
                "[StorageNetwork2] Verified native tilepack sprites (sn2_devices_01_0..31 & sn2_led_01_0..31), crateDepth=true"
        );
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
        if (!verified) {
            ensureRegistered();
        }

        String normType = normalizeType(type);
        boolean isCable = TYPE_CABLE.equals(normType);
        String baseName = baseSpriteName(normType, dir, cableMask);
        IsoSprite baseSprite = IsoSpriteManager.instance.getSprite(baseName);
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
        if (obj == null) return;
        String mode = (lightMode == null) ? LIGHT_OFF : lightMode;
        if (LIGHT_OFF.equals(mode)) {
            obj.setOverlaySprite((String) null, -1.0f, -1.0f, -1.0f, -1.0f, false);
            return;
        }

        String ledName = ledSpriteName(type, dir, cableMask);
        if (IsoSpriteManager.instance.getSprite(ledName) == null) {
            return;
        }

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
            case LIGHT_BLUE_DIM:
                r = 0.05f;
                g = 0.25f;
                b = 0.48f;
                a = 0.85f;
                break;
            case LIGHT_RANDOM: {
                ThreadLocalRandom rng = ThreadLocalRandom.current();
                float[] rgb = RANDOM_LED_PALETTE[rng.nextInt(RANDOM_LED_PALETTE.length)];
                boolean dim = rng.nextInt(100) < 22;
                float scale = dim ? 0.30f : 1.0f;
                r = rgb[0] * scale;
                g = rgb[1] * scale;
                b = rgb[2] * scale;
                a = dim ? 0.85f : 1.0f;
                break;
            }
            case LIGHT_GREEN:
            default:
                r = 0.16f;
                g = 1.0f;
                b = 0.42f;
                a = 1.0f;
                break;
        }
        obj.setOverlaySprite(ledName, r, g, b, a, false);
    }
}
