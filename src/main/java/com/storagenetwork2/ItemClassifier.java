package com.storagenetwork2;

import zombie.core.random.Rand;
import zombie.inventory.InventoryItem;
import zombie.inventory.InventoryItemFactory;
import zombie.inventory.ItemContainer;
import zombie.inventory.types.InventoryContainer;
import zombie.iso.IsoWorld;

import java.io.IOException;
import java.nio.BufferOverflowException;
import java.nio.ByteBuffer;
import java.util.Locale;

/**
 * Classifies Project Zomboid InventoryItems into either:
 * 1) PURE_STACK (stateless base InventoryItem with default state)
 * 2) SNAPSHOT_LIST (any subclass or stateful item, serialized natively via saveWithSize/loadItem)
 */
public final class ItemClassifier {

    private static final int INITIAL_BUFFER_SIZE = 8192;
    private static final int MAX_BUFFER_SIZE = 4 * 1024 * 1024; // 4 MB safety cap for huge nested bags

    private ItemClassifier() {}

    public static final class ClassifiedItem {
        public final byte mode;
        public final String bucketKey;
        public final String fullType;
        public final String displayName;
        public final String category;
        public final String detailTag;
        public final float unitWeight;
        public final StorageEntry.SnapshotBlob snapshot; // null if PURE_STACK

        public ClassifiedItem(
                byte mode,
                String bucketKey,
                String fullType,
                String displayName,
                String category,
                String detailTag,
                float unitWeight,
                StorageEntry.SnapshotBlob snapshot
        ) {
            this.mode = mode;
            this.bucketKey = bucketKey;
            this.fullType = fullType;
            this.displayName = displayName;
            this.category = category;
            this.detailTag = detailTag;
            this.unitWeight = unitWeight;
            this.snapshot = snapshot;
        }
    }

    /**
     * Conservative check: only exact base InventoryItem instances with no special state
     * are folded into PURE_STACK. Everything else is preserved losslessly as a native snapshot.
     */
    public static boolean isPlainStackable(InventoryItem item) {
        if (item == null) {
            return false;
        }
        // Subclasses (Food, HandWeapon, Clothing, InventoryContainer, DrainableComboItem, Literature, Key, etc.)
        // always use the lossless snapshot path.
        if (item.getClass() != InventoryItem.class) {
            return false;
        }
        if (item.hasModData()) {
            return false;
        }
        if (item.isCustomName() || item.isFavorite() || item.isBroken()) {
            return false;
        }
        if (item.getCondition() != item.getConditionMax()) {
            return false;
        }
        if (item.getMaxUses() > 1) {
            return false;
        }
        if (item.getFluidContainerFromSelfOrWorldItem() != null) {
            return false;
        }
        return true;
    }

    /**
     * Computes true total weight of an item including nested container contents
     * (without applying backpack weight reduction, so containers cannot bypass weight limits).
     */
    public static float computeTotalWeight(InventoryItem item) {
        if (item == null) {
            return 0.0f;
        }
        if (item instanceof InventoryContainer bag) {
            float total = item.getActualWeight() + item.getExtraItemsWeight();
            ItemContainer inner = bag.getItemContainer();
            if (inner != null && inner.getItems() != null) {
                for (InventoryItem child : inner.getItems()) {
                    total += computeTotalWeight(child);
                }
            }
            return total;
        }
        return item.getUnequippedWeight();
    }

    public static ClassifiedItem classifyAndCapture(InventoryItem item) throws IOException {
        String fullType = safeString(item.getFullType(), "Base.Unknown");
        String displayName = safeString(item.getDisplayName(), safeString(item.getName(), fullType));
        String category = safeString(item.getDisplayCategory(), safeString(item.getCategory(), "Item"));
        float weight = computeTotalWeight(item);

        if (isPlainStackable(item)) {
            String key = "P|" + fullType;
            return new ClassifiedItem(
                    StorageEntry.MODE_PURE_STACK,
                    key,
                    fullType,
                    displayName,
                    category,
                    "",
                    weight,
                    null
            );
        }

        String detailTag = buildDetailTag(item);
        StorageEntry.SnapshotBlob blob = serializeItem(item);

        // Include rounded weight for non-empty containers so bags with different contents never merge into one bucket.
        String weightPart = "";
        if (item instanceof InventoryContainer bag) {
            ItemContainer inner = bag.getItemContainer();
            if (inner != null && inner.getItems() != null && !inner.getItems().isEmpty()) {
                weightPart = "|W:" + String.format(Locale.ROOT, "%.2f", weight);
            }
        }

        String key = "S|" + fullType + "|" + displayName + "|" + detailTag + weightPart;
        return new ClassifiedItem(
                StorageEntry.MODE_SNAPSHOT_LIST,
                key,
                fullType,
                displayName,
                category,
                detailTag,
                weight,
                blob
        );
    }

    private static String buildDetailTag(InventoryItem item) {
        StringBuilder sb = new StringBuilder();
        if (item instanceof InventoryContainer bag) {
            ItemContainer inner = bag.getItemContainer();
            if (inner != null && inner.getItems() != null && !inner.getItems().isEmpty()) {
                sb.append("[内含 ").append(inner.getItems().size()).append(" 件]");
            }
        }
        if (item.isBroken()) {
            if (sb.length() > 0) sb.append(" ");
            sb.append("[损坏]");
        } else if (item.getConditionMax() > 1 && item.getCondition() < item.getConditionMax()) {
            if (sb.length() > 0) sb.append(" ");
            sb.append("[耐久 ").append(item.getCondition()).append("/").append(item.getConditionMax()).append("]");
        }
        if (item.getMaxUses() > 1) {
            if (sb.length() > 0) sb.append(" ");
            sb.append("[余量 ").append(item.getCurrentUses()).append("/").append(item.getMaxUses()).append("]");
        }
        if (item.getFluidContainerFromSelfOrWorldItem() != null) {
            if (sb.length() > 0) sb.append(" ");
            sb.append("[含液体]");
        }
        return sb.toString();
    }

    public static StorageEntry.SnapshotBlob serializeItem(InventoryItem item) throws IOException {
        int cap = INITIAL_BUFFER_SIZE;
        while (cap <= MAX_BUFFER_SIZE) {
            ByteBuffer buf = ByteBuffer.allocate(cap);
            try {
                item.saveWithSize(buf, false);
                buf.flip();
                byte[] bytes = new byte[buf.remaining()];
                buf.get(bytes);
                int worldVersion = IsoWorld.getWorldVersion();
                return new StorageEntry.SnapshotBlob(worldVersion, bytes);
            } catch (BufferOverflowException overflow) {
                cap *= 2;
            }
        }
        throw new IOException("Serialized item exceeds max buffer size (" + MAX_BUFFER_SIZE + " bytes): " + item.getFullType());
    }

    public static int nextFreshItemId() {
        return Rand.Next(2146250223) + 1233423;
    }

    private static void ensureUniqueIdsRecursive(InventoryItem item) {
        if (item == null) return;
        item.setID(nextFreshItemId());
        if (item instanceof InventoryContainer bag) {
            ItemContainer inner = bag.getItemContainer();
            if (inner != null && inner.getItems() != null) {
                for (InventoryItem child : inner.getItems()) {
                    ensureUniqueIdsRecursive(child);
                }
            }
        }
    }

    public static InventoryItem deserializeSnapshot(StorageEntry.SnapshotBlob blob) throws IOException {
        ByteBuffer buf = ByteBuffer.wrap(blob.data);
        InventoryItem restored = InventoryItem.loadItem(buf, blob.worldVersion);
        if (restored == null) {
            throw new IOException("InventoryItem.loadItem returned null (worldVersion=" + blob.worldVersion + ")");
        }
        ensureUniqueIdsRecursive(restored);
        return restored;
    }

    public static InventoryItem createPureItem(String fullType) throws IOException {
        InventoryItem created = InventoryItemFactory.CreateItem(fullType);
        if (created == null) {
            throw new IOException("InventoryItemFactory.CreateItem returned null for " + fullType);
        }
        return created;
    }

    private static String safeString(String s, String fallback) {
        return (s != null && !s.isEmpty()) ? s : fallback;
    }
}
