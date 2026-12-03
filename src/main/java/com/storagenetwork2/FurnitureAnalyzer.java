package com.storagenetwork2;

import zombie.core.properties.PropertyContainer;
import zombie.inventory.InventoryItem;
import zombie.inventory.types.Moveable;
import zombie.iso.SpriteDetails.IsoFlagType;
import zombie.iso.sprite.IsoSprite;
import zombie.iso.sprite.IsoSpriteManager;

/**
 * Inspects Moveable furniture items in a player's inventory using Project Zomboid's
 * IsoSpriteManager + PropertyContainer to determine:
 * - Whether it is a container furniture piece
 * - Whether it belongs to TRASH (bin/garbage), FRIDGE (fridge/freezer), or NORMAL container
 * - Its real container capacity and the 50% upgrade bonus granted to the terminal
 */
public final class FurnitureAnalyzer {

    public static final String KIND_NONE = "NONE";
    public static final String KIND_NORMAL = "NORMAL";
    public static final String KIND_FRIDGE = "FRIDGE";
    public static final String KIND_TRASH = "TRASH";

    private static final double CAPACITY_RATIO = 0.5;

    private FurnitureAnalyzer() {}

    public static final class FurnitureInfo {
        public final boolean eligible;
        public final String kind; // NONE, NORMAL, FRIDGE, TRASH
        public final String displayName;
        public final String spriteName;
        public final double rawCapacity;
        public final double bonusCapacity;

        public FurnitureInfo(
                boolean eligible,
                String kind,
                String displayName,
                String spriteName,
                double rawCapacity,
                double bonusCapacity
        ) {
            this.eligible = eligible;
            this.kind = kind;
            this.displayName = displayName;
            this.spriteName = spriteName;
            this.rawCapacity = rawCapacity;
            this.bonusCapacity = bonusCapacity;
        }

        public static FurnitureInfo none() {
            return new FurnitureInfo(false, KIND_NONE, "", "", 0.0, 0.0);
        }
    }

    public static FurnitureInfo analyze(InventoryItem item, boolean trashAlreadyUnlocked) {
        if (!(item instanceof Moveable moveable)) {
            return FurnitureInfo.none();
        }
        String spriteName = moveable.getWorldSprite();
        if (spriteName == null || spriteName.isEmpty()) {
            return FurnitureInfo.none();
        }

        IsoSprite sprite = IsoSpriteManager.instance.getSprite(spriteName);
        if (sprite == null) {
            return FurnitureInfo.none();
        }
        PropertyContainer props = sprite.getProperties();
        if (props == null) {
            return FurnitureInfo.none();
        }

        String displayName = safeName(item, moveable, spriteName);
        String containerType = safeLower(props.get("container"));
        String customName = safeLower(props.get("CustomName"));
        String groupName = safeLower(props.get("GroupName"));
        String spriteLower = spriteName.toLowerCase();

        boolean hasContainerFlag = props.has(IsoFlagType.container) || !containerType.isEmpty();
        double containerCap = parsePositiveDouble(props.get("ContainerCapacity"));
        double freezerCap = parsePositiveDouble(props.get("FreezerCapacity"));
        if (freezerCap <= 0.0 && props.has("Freezer")) {
            freezerCap = 15.0; // Matches vanilla IsoObject.createContainersFromSpriteProperties default
        }

        // 1) Trash / Bin furniture
        boolean isTrash = containerType.equals("bin")
                || containerType.equals("garbage")
                || containerType.equals("trash")
                || containerType.equals("dumpster")
                || (hasContainerFlag && (
                    customName.contains("trash")
                    || customName.contains("garbage")
                    || customName.contains("bin")
                    || customName.contains("dumpster")
                    || groupName.contains("trash")
                    || groupName.contains("garbage")
                    || groupName.contains("dumpster")
                    || spriteLower.contains("trash")
                ));

        if (isTrash) {
            if (!trashAlreadyUnlocked) {
                return new FurnitureInfo(true, KIND_TRASH, displayName, spriteName, containerCap, 0.0);
            }
            // Once trash deletion is already unlocked, extra bins can still be absorbed for 50% normal capacity if they have capacity.
            if (containerCap > 0.0) {
                return new FurnitureInfo(true, KIND_NORMAL, displayName, spriteName, containerCap, round2(containerCap * CAPACITY_RATIO));
            }
            return FurnitureInfo.none();
        }

        // 2) Fridge / Freezer furniture -> adds 50% capacity to the Fridge zone
        boolean isFridge = containerType.equals("fridge")
                || containerType.equals("freezer")
                || freezerCap > 0.0;

        if (isFridge) {
            double totalColdCap = containerCap + freezerCap;
            if (totalColdCap <= 0.0) {
                return FurnitureInfo.none();
            }
            return new FurnitureInfo(true, KIND_FRIDGE, displayName, spriteName, totalColdCap, round2(totalColdCap * CAPACITY_RATIO));
        }

        // 3) Ordinary container furniture -> adds 50% capacity to the Normal zone
        if (hasContainerFlag && containerCap > 0.0) {
            return new FurnitureInfo(true, KIND_NORMAL, displayName, spriteName, containerCap, round2(containerCap * CAPACITY_RATIO));
        }

        return FurnitureInfo.none();
    }

    private static String safeName(InventoryItem item, Moveable moveable, String fallback) {
        String d = item.getDisplayName();
        if (d != null && !d.isEmpty()) return d;
        String m = moveable.getMovableFullName();
        if (m != null && !m.isEmpty()) return m;
        String n = item.getName();
        if (n != null && !n.isEmpty()) return n;
        return fallback;
    }

    private static String safeLower(String s) {
        return (s != null) ? s.trim().toLowerCase() : "";
    }

    private static double parsePositiveDouble(String raw) {
        if (raw == null || raw.isEmpty()) {
            return 0.0;
        }
        try {
            double v = Double.parseDouble(raw.trim());
            return v > 0.0 ? v : 0.0;
        } catch (NumberFormatException ignored) {
            return 0.0;
        }
    }

    private static double round2(double v) {
        return Math.round(v * 100.0) / 100.0;
    }
}
