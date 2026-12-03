package com.storagenetwork2;

import zombie.core.textures.Texture;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.SpriteDetails.IsoFlagType;
import zombie.iso.objects.IsoThumpable;
import zombie.iso.sprite.IsoSprite;
import zombie.iso.sprite.IsoSpriteManager;

/**
 * Registers the 8 custom 128x256 isometric terminal sprites (4 directions x Powered ON/OFF)
 * directly into Project Zomboid's IsoSpriteManager using loose PNG textures under media/textures/SN2/.
 */
public final class TerminalSpriteRegistry {

    private static final String[] DIRS = { "s", "e", "n", "w" };
    private static final String[] STATES = { "on", "off" };
    private static boolean registered = false;

    private TerminalSpriteRegistry() {}

    public static String spriteName(String dir, boolean powered) {
        String d = normalizeDir(dir);
        return "sn2_term_" + d + "_" + (powered ? "on" : "off");
    }

    public static String normalizeDir(String dir) {
        if (dir == null) return "s";
        String d = dir.trim().toLowerCase();
        if ("s".equals(d) || "e".equals(d) || "n".equals(d) || "w".equals(d)) {
            return d;
        }
        return "s";
    }

    public static synchronized boolean ensureRegistered() {
        IsoSpriteManager mgr = IsoSpriteManager.instance;
        if (mgr == null) {
            return false;
        }
        boolean allOk = true;
        for (String d : DIRS) {
            for (String st : STATES) {
                String name = "sn2_term_" + d + "_" + st;
                String texPath = "media/textures/SN2/" + name + ".png";
                IsoSprite sprite = mgr.getSprite(name);
                if (sprite == null) {
                    sprite = mgr.AddSprite(name);
                }
                if (sprite != null) {
                    sprite.setName(name);
                    sprite.LoadFramesNoDirPageSimple(texPath);
                    Texture tex = sprite.LoadSingleTexture(texPath);
                    if (sprite.getProperties() != null) {
                        sprite.getProperties().set(IsoFlagType.solidtrans);
                        sprite.getProperties().set("BlocksPlacement", "");
                        sprite.getProperties().set("Facing", d.toUpperCase());
                    }
                    if (tex == null) {
                        System.err.println("[StorageNetwork2] Failed to load texture: " + texPath);
                        allOk = false;
                    }
                } else {
                    allOk = false;
                }
            }
        }
        registered = allOk;
        if (allOk) {
            System.out.println("[StorageNetwork2] Registered 8 custom terminal sprites (4 dirs x ON/OFF).");
        }
        return allOk;
    }

    public static boolean applyToObject(IsoObject obj, String dir, boolean powered) {
        if (obj == null) return false;
        if (!registered) {
            ensureRegistered();
        }
        String name = spriteName(dir, powered);
        IsoSprite sprite = IsoSpriteManager.instance.getSprite(name);
        if (sprite == null) {
            ensureRegistered();
            sprite = IsoSpriteManager.instance.getSprite(name);
        }
        if (sprite == null) {
            return false;
        }
        boolean collisionChanged = false;
        if (obj instanceof IsoThumpable th) {
            if (!th.isBlockAllTheSquare() || th.isCanPassThrough()) {
                th.setCanPassThrough(false);
                th.setBlockAllTheSquare(true);
                collisionChanged = true;
            }
        }
        IsoSprite current = obj.getSprite();
        boolean spriteChanged = (current == null || !name.equals(current.getName()));
        if (spriteChanged) {
            obj.setSprite(sprite);
        }
        IsoGridSquare sq = obj.getSquare();
        if (sq != null) {
            sq.RecalcProperties();
        }
        return true;
    }
}
