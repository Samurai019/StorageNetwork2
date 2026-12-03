package com.storagenetwork2;

import zombie.core.TilePropertyAliasMap;
import zombie.core.properties.PropertyContainer;
import zombie.core.textures.Texture;
import zombie.core.textures.TexturePackPage;
import zombie.entity.components.spriteconfig.SpriteConfigManager;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.SpriteDetails.IsoFlagType;
import zombie.iso.objects.IsoThumpable;
import zombie.iso.sprite.IsoSprite;
import zombie.iso.sprite.IsoSpriteManager;
import zombie.tileDepth.TileDepthTexture;
import zombie.tileDepth.TileDepthTextureManager;

/**
 * Registers all custom 128x256 isometric sprites and LED overlay masks for StorageNetwork2's
 * 5 smart network devices (Terminal, Crate, Fridge, Incinerator, Cable) under canonical
 * B42 Moveables sheet names {@code sn2_devices_01_<ID>} so native Pickup/Place/Rotate,
 * vertical crate stacking, tile placement blocking, and Moveables preview icons all work
 * cleanly alongside dynamic RGB overlay lights.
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

    public static final String SHEET_PREFIX = "sn2_devices_01_";

    private static final String[] DIRS = { "s", "e", "n", "w" };
    private static final String[] TERM_STATES = { "on", "off" };
    private static final String[] BUILD_ENTITY_NAMES = {
            "SN2_SmartTerminal",
            "SN2_SmartCrate",
            "SN2_SmartFridge",
            "SN2_SmartIncinerator",
            "SN2_SmartCable"
    };
    private static boolean registered = false;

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

    public static String baseSpriteName(String type, String dir, int cableMask) {
        String t = normalizeType(type);
        int idx = dirIndex(dir);
        switch (t) {
            case TYPE_TERMINAL:
                return SHEET_PREFIX + idx; // 0..3
            case TYPE_CRATE:
                return SHEET_PREFIX + "4";
            case TYPE_FRIDGE:
                return SHEET_PREFIX + (8 + idx); // 8..11
            case TYPE_INCINERATOR:
                return SHEET_PREFIX + (12 + idx); // 12..15
            case TYPE_CABLE:
                int m = Math.max(0, Math.min(15, cableMask));
                return SHEET_PREFIX + (16 + m); // 16..31
            default:
                return SHEET_PREFIX + "0";
        }
    }

    public static String ledSpriteName(String type, String dir, int cableMask) {
        String t = normalizeType(type);
        String d = normalizeDir(dir);
        switch (t) {
            case TYPE_TERMINAL:
                return "sn2_term_" + d + "_led";
            case TYPE_CRATE:
                return "sn2_crate_led";
            case TYPE_FRIDGE:
                return "sn2_fridge_" + d + "_led";
            case TYPE_INCINERATOR:
                return "sn2_incin_" + d + "_led";
            case TYPE_CABLE:
                int m = Math.max(0, Math.min(15, cableMask));
                return "sn2_cable_" + m + "_led";
            default:
                return "sn2_term_" + d + "_led";
        }
    }

    private static void ensureAliasValue(String key, String value) {
        if (key == null || value == null) return;
        TilePropertyAliasMap aliasMap = TilePropertyAliasMap.instance;
        if (aliasMap != null) {
            int propId = aliasMap.getIDFromPropertyName(key);
            if (propId >= 0 && propId < aliasMap.properties.size()) {
                TilePropertyAliasMap.TileProperty tp = aliasMap.properties.get(propId);
                if (tp != null && !tp.possibleValues.isEmpty() && !tp.idMap.containsKey(value)) {
                    int newIdx = tp.possibleValues.size();
                    tp.possibleValues.add(value);
                    tp.idMap.put(value, newIdx);
                }
            }
        }
    }

    private static void setTileProperty(PropertyContainer props, String key, String value) {
        if (props == null || key == null) return;
        String val = (value != null) ? value : "";
        ensureAliasValue(key, val);
        props.set(key, val);
    }

    private static boolean isBuildEntitiesReady() {
        for (String name : BUILD_ENTITY_NAMES) {
            if (SpriteConfigManager.GetObjectInfo(name) == null) {
                return false;
            }
        }
        return true;
    }

    private static boolean isAliasMapReady() {
        TilePropertyAliasMap aliasMap = TilePropertyAliasMap.instance;
        if (aliasMap == null) return false;
        int customItemId = aliasMap.getIDFromPropertyName("CustomItem");
        if (customItemId < 0 || customItemId >= aliasMap.properties.size()) {
            return false;
        }
        TilePropertyAliasMap.TileProperty tp = aliasMap.properties.get(customItemId);
        return tp != null && tp.idMap.containsKey("StorageNetwork2.SmartTerminal");
    }

    private static boolean isTileDefinitionsLoaded() {
        TilePropertyAliasMap aliasMap = TilePropertyAliasMap.instance;
        return aliasMap != null && aliasMap.getIDFromPropertyName("CustomItem") >= 0;
    }

    private static TileDepthTexture resolveCrateDepthTexture(IsoSpriteManager mgr) {
        if (mgr != null) {
            IsoSprite vanillaCrate = mgr.getSprite("carpentry_01_16");
            if (vanillaCrate != null && vanillaCrate.depthTexture != null && !vanillaCrate.depthTexture.isEmpty()) {
                return vanillaCrate.depthTexture;
            }
        }
        try {
            TileDepthTexture t = TileDepthTextureManager.getInstance().getTextureFromTileName("carpentry_01_16");
            if (t != null && !t.isEmpty()) {
                return t;
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    private static boolean isCrateDepthAttached(IsoSpriteManager mgr) {
        if (mgr == null) return true;
        IsoSprite crateSpr = mgr.getSprite(SHEET_PREFIX + "4");
        if (crateSpr != null && crateSpr.depthTexture != null && !crateSpr.depthTexture.isEmpty()) {
            return true;
        }
        return resolveCrateDepthTexture(mgr) == null;
    }

    private static void registerTextureAlias(String spriteName, Texture tex) {
        if (spriteName == null || tex == null) return;
        Texture.nullTextures.remove(spriteName);
        TexturePackPage.subTextureMap.put(spriteName, tex);
    }

    private static boolean registerOverlaySprite(IsoSpriteManager mgr, String name, String pngName, boolean floorCable) {
        String texPath = "media/textures/SN2/" + pngName;
        IsoSprite sprite = mgr.getSprite(name);
        if (sprite == null) {
            sprite = mgr.AddSprite(name);
        }
        if (sprite == null) {
            return false;
        }
        sprite.setName(name);
        sprite.LoadFramesNoDirPageSimple(texPath);
        Texture tex = sprite.LoadSingleTexture(texPath);
        registerTextureAlias(name, tex);

        PropertyContainer props = sprite.getProperties();
        if (floorCable) {
            sprite.attachedFloor = true;
            if (props != null) {
                props.set(IsoFlagType.attachedFloor);
                props.set(IsoFlagType.FloorOverlay);
                props.CreateKeySet();
            }
        } else if (props != null) {
            props.CreateKeySet();
        }
        if (tex == null) {
            System.err.println("[StorageNetwork2] Failed to load texture: " + texPath);
            return false;
        }
        return true;
    }

    private static boolean registerMoveableSprite(
            IsoSpriteManager mgr,
            int spriteId,
            String pngName,
            String customItem,
            String customName,
            String pickUpWeight,
            boolean solidDevice,
            boolean floorCable,
            boolean stackableCrate,
            int dirIdx,
            int dirGroupBaseId,
            String scrapMaterial,
            String scrapMaterial2,
            String scrapSize
    ) {
        String name = SHEET_PREFIX + spriteId;
        String texPath = "media/textures/SN2/" + pngName;
        IsoSprite sprite = mgr.getSprite(name);
        if (sprite == null) {
            sprite = mgr.AddSprite(name);
        }
        if (sprite == null) {
            return false;
        }
        sprite.setName(name);
        sprite.LoadFramesNoDirPageSimple(texPath);
        Texture tex = sprite.LoadSingleTexture(texPath);
        registerTextureAlias(name, tex);

        PropertyContainer props = sprite.getProperties();
        if (props != null) {
            setTileProperty(props, "IsMoveAble", "");
            setTileProperty(props, "CustomItem", customItem);
            setTileProperty(props, "GroupName", "SN2");
            setTileProperty(props, "CustomName", customName);
            setTileProperty(props, "PickUpWeight", pickUpWeight);
            setTileProperty(props, "PickUpLevel", "0");

            if (floorCable) {
                sprite.attachedFloor = true;
                setTileProperty(props, "MoveType", "FloorRug");
                props.set(IsoFlagType.attachedFloor);
                props.set(IsoFlagType.FloorOverlay);
            } else if (solidDevice) {
                setTileProperty(props, "MoveType", "Object");
                props.set(IsoFlagType.solidtrans);
                setTileProperty(props, "BlocksPlacement", "");
                if (stackableCrate) {
                    setTileProperty(props, "IsTable", "");
                    setTileProperty(props, "IsStackable", "");
                    setTileProperty(props, "Surface", "32");
                } else {
                    setTileProperty(props, "IsHigh", "");
                }
            }

            if (dirIdx >= 0 && dirGroupBaseId >= 0) {
                setTileProperty(props, "Facing", DIRS[dirIdx].toUpperCase());
                setTileProperty(props, "Soffset", String.valueOf(dirGroupBaseId - spriteId));
                setTileProperty(props, "Eoffset", String.valueOf(dirGroupBaseId + 1 - spriteId));
                setTileProperty(props, "Noffset", String.valueOf(dirGroupBaseId + 2 - spriteId));
                setTileProperty(props, "Woffset", String.valueOf(dirGroupBaseId + 3 - spriteId));
            }
            if (scrapMaterial != null && !scrapMaterial.isEmpty()) {
                setTileProperty(props, "CanScrap", "");
                setTileProperty(props, "Material", scrapMaterial);
                if (scrapMaterial2 != null && !scrapMaterial2.isEmpty()) {
                    setTileProperty(props, "Material2", scrapMaterial2);
                }
                if (scrapSize != null && !scrapSize.isEmpty()) {
                    setTileProperty(props, "ScrapSize", scrapSize);
                }
            }
            props.CreateKeySet();
        }

        if (tex == null) {
            System.err.println("[StorageNetwork2] Failed to load texture: " + texPath);
            return false;
        }
        return true;
    }

    public static synchronized boolean ensureRegistered() {
        IsoSpriteManager mgr = IsoSpriteManager.instance;
        if (mgr == null) {
            return false;
        }
        if (registered && isAliasMapReady() && isCrateDepthAttached(mgr) && isBuildEntitiesReady()) {
            return true;
        }
        boolean allOk = true;

        // 1) Canonical Moveables sprites (sn2_devices_01_0..31)
        for (int i = 0; i < 4; i++) {
            String d = DIRS[i];
            allOk &= registerMoveableSprite(
                    mgr, i, "sn2_term_" + d + "_off.png",
                    "StorageNetwork2.SmartTerminal", "Storage Terminal", "200",
                    true, false, false, i, 0,
                    "Electric", "MetalPlates", "Large"
            );
            allOk &= registerMoveableSprite(
                    mgr, 8 + i, "sn2_fridge_" + d + "_base.png",
                    "StorageNetwork2.SmartFridge", "Smart Fridge", "200",
                    true, false, false, i, 8,
                    "Fridge", "Electric", "Large"
            );
            allOk &= registerMoveableSprite(
                    mgr, 12 + i, "sn2_incin_" + d + "_base.png",
                    "StorageNetwork2.SmartIncinerator", "Smart Incinerator", "150",
                    true, false, false, i, 12,
                    "MetalPlates", "Electric", "Medium"
            );
        }

        allOk &= registerMoveableSprite(
                mgr, 4, "sn2_crate_base.png",
                "StorageNetwork2.SmartCrate", "Smart Crate", "100",
                true, false, true, -1, -1,
                "SmallMetalPlates", "Electric", "Medium"
        );

        for (int mask = 0; mask < 16; mask++) {
            allOk &= registerMoveableSprite(
                    mgr, 16 + mask, "sn2_cable_" + mask + "_base.png",
                    "StorageNetwork2.SmartCable", "Smart Cable", "10",
                    false, true, false, -1, -1,
                    "Electric", null, "Small"
            );
        }

        // 2) LED Overlay Masks
        for (String d : DIRS) {
            allOk &= registerOverlaySprite(mgr, "sn2_term_" + d + "_led", "sn2_term_" + d + "_led.png", false);
            allOk &= registerOverlaySprite(mgr, "sn2_fridge_" + d + "_led", "sn2_fridge_" + d + "_led.png", false);
            allOk &= registerOverlaySprite(mgr, "sn2_incin_" + d + "_led", "sn2_incin_" + d + "_led.png", false);
        }
        allOk &= registerOverlaySprite(mgr, "sn2_crate_led", "sn2_crate_led.png", false);
        for (int mask = 0; mask < 16; mask++) {
            allOk &= registerOverlaySprite(mgr, "sn2_cable_" + mask + "_led", "sn2_cable_" + mask + "_led.png", true);
        }

        // 3) Legacy non-sheet aliases for backward save compatibility
        for (String d : DIRS) {
            for (String st : TERM_STATES) {
                allOk &= registerOverlaySprite(mgr, "sn2_term_" + d + "_" + st, "sn2_term_" + d + "_" + st + ".png", false);
            }
            allOk &= registerOverlaySprite(mgr, "sn2_fridge_" + d + "_base", "sn2_fridge_" + d + "_base.png", false);
            allOk &= registerOverlaySprite(mgr, "sn2_incin_" + d + "_base", "sn2_incin_" + d + "_base.png", false);
        }
        allOk &= registerOverlaySprite(mgr, "sn2_crate_base", "sn2_crate_base.png", false);
        for (int mask = 0; mask < 16; mask++) {
            allOk &= registerOverlaySprite(mgr, "sn2_cable_" + mask + "_base", "sn2_cable_" + mask + "_base.png", true);
        }

        // Only mark fully registered once tile definitions have populated TilePropertyAliasMap
        TileDepthTexture crateDepth = resolveCrateDepthTexture(mgr);
        if (crateDepth != null) {
            for (String crateSprName : new String[] { SHEET_PREFIX + "4", "sn2_crate_led", "sn2_crate_base" }) {
                IsoSprite spr = mgr.getSprite(crateSprName);
                if (spr != null) {
                    spr.depthTexture = crateDepth;
                }
            }
        }

        if (isTileDefinitionsLoaded() && isAliasMapReady() && !isBuildEntitiesReady()) {
            for (String entityName : BUILD_ENTITY_NAMES) {
                ensureAliasValue("EntityScriptName", entityName);
            }
            SpriteConfigManager.InitScriptsPostTileDef();
        }

        registered = allOk && isTileDefinitionsLoaded() && isAliasMapReady() && isBuildEntitiesReady();
        if (registered) {
            System.out.println("[StorageNetwork2] Registered all Moveables device sprites (sn2_devices_01_0..31), aliases, depth=" + (crateDepth != null) + ", buildEntities=" + isBuildEntitiesReady() + ", and LED masks.");
        }
        return allOk;
    }

    public static boolean applyDeviceVisual(
            IsoObject obj,
            String type,
            String dir,
            int cableMask,
            String lightMode
    ) {
        if (obj == null) return false;
        IsoSpriteManager mgr = IsoSpriteManager.instance;
        if (!registered || !isAliasMapReady() || !isCrateDepthAttached(mgr)) {
            ensureRegistered();
        }

        String normType = normalizeType(type);
        boolean isCable = TYPE_CABLE.equals(normType);
        String baseName = baseSpriteName(normType, dir, cableMask);
        IsoSprite baseSprite = IsoSpriteManager.instance.getSprite(baseName);
        if (baseSprite == null) {
            ensureRegistered();
            baseSprite = IsoSpriteManager.instance.getSprite(baseName);
        }
        if (baseSprite == null) {
            return false;
        }

        boolean needsSquareRecalc = false;
        if (!isCable && obj instanceof IsoThumpable th) {
            if (!th.isBlockAllTheSquare() || th.isCanPassThrough() || th.isThumpable()) {
                th.setCanPassThrough(false);
                th.setBlockAllTheSquare(true);
                th.setIsThumpable(false);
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
            ensureRegistered();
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
