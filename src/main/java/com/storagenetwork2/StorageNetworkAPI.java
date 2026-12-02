package com.storagenetwork2;

import me.zed_0xff.zombie_buddy.Exposer;
import se.krka.kahlua.vm.KahluaTable;
import zombie.Lua.LuaManager;
import zombie.ZomboidFileSystem;
import zombie.characters.IsoGameCharacter;
import zombie.inventory.InventoryItem;
import zombie.inventory.ItemContainer;
import zombie.scripting.objects.ItemTag;

import java.io.IOException;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * Lua-facing bridge exposed as global table {@code StorageNetwork2}.
 */
@Exposer.LuaClass(name = "StorageNetwork2")
public class StorageNetworkAPI {

    private static final String SAVE_FILENAME = "StorageNetwork2.dat";
    private static final StorageVault VAULT = new StorageVault();

    public static String getCurrentSavePathString() {
        try {
            String path = ZomboidFileSystem.instance.getFileNameInCurrentSave(SAVE_FILENAME);
            return path != null ? path : "";
        } catch (Throwable t) {
            return "";
        }
    }

    private static Path resolveSavePath() {
        String p = getCurrentSavePathString();
        if (p == null || p.isEmpty()) {
            return null;
        }
        return Paths.get(p);
    }

    public static boolean onGameStart() {
        VAULT.clear();
        Path path = resolveSavePath();
        if (path == null) {
            System.out.println("[StorageNetwork2] onGameStart: no active save path resolved yet.");
            return false;
        }
        try {
            VAULT.loadFromFile(path);
            System.out.println("[StorageNetwork2] Loaded " + VAULT.getTotalItems() + " items ("
                    + VAULT.getTotalTypes() + " buckets) from " + path);
            return true;
        } catch (IOException e) {
            System.err.println("[StorageNetwork2] Failed to load vault from " + path + ": " + e.getMessage());
            e.printStackTrace();
            return false;
        }
    }

    public static boolean save() {
        Path path = resolveSavePath();
        if (path == null) {
            return false;
        }
        try {
            VAULT.saveToFile(path);
            return true;
        } catch (IOException e) {
            System.err.println("[StorageNetwork2] Failed to save vault to " + path + ": " + e.getMessage());
            e.printStackTrace();
            return false;
        }
    }

    public static boolean saveIfDirty() {
        if (!VAULT.isDirty()) {
            return true;
        }
        return save();
    }

    public static boolean depositItem(IsoGameCharacter player, ItemContainer container, InventoryItem item) {
        if (container == null || item == null) {
            return false;
        }
        if (player != null && (player.isEquipped(item) || player.isAttachedItem(item))) {
            return false;
        }
        try {
            if (VAULT.deposit(item)) {
                container.Remove(item);
                container.setDrawDirty(true);
                return true;
            }
        } catch (IOException e) {
            System.err.println("[StorageNetwork2] Failed to deposit item " + item.getFullType() + ": " + e.getMessage());
        }
        return false;
    }

    private static boolean isKeyRingItem(InventoryItem item) {
        if (item == null) {
            return false;
        }
        if (item.isKeyRing() || item.hasTag(ItemTag.KEY_RING)) {
            return true;
        }
        String type = item.getType();
        return type != null && type.toLowerCase().contains("keyring");
    }

    /**
     * Deposits all eligible items from a container in one fast Java loop.
     * Skips equipped items, hotbar-attached items, key rings in player inventory,
     * and optionally favorited items.
     */
    public static KahluaTable depositContainer(IsoGameCharacter player, ItemContainer container, boolean skipFavorites) {
        long startNs = System.nanoTime();
        int deposited = 0;
        int skipped = 0;

        if (container != null) {
            boolean isPlayerMainInv = (player != null && container == player.getInventory());
            List<InventoryItem> snapshot = new ArrayList<>(container.getItems());
            for (InventoryItem item : snapshot) {
                if (item == null) continue;
                if (player != null && (player.isEquipped(item) || player.isAttachedItem(item))) {
                    skipped++;
                    continue;
                }
                if (isPlayerMainInv && isKeyRingItem(item)) {
                    skipped++;
                    continue;
                }
                if (skipFavorites && item.isFavorite()) {
                    skipped++;
                    continue;
                }
                try {
                    if (VAULT.deposit(item)) {
                        container.Remove(item);
                        deposited++;
                    } else {
                        skipped++;
                    }
                } catch (IOException e) {
                    System.err.println("[StorageNetwork2] Skipped item on error (" + item.getFullType() + "): " + e.getMessage());
                    skipped++;
                }
            }
            if (deposited > 0) {
                container.setDrawDirty(true);
                save();
            }
        }

        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;
        KahluaTable res = LuaManager.platform.newTable();
        res.rawset("deposited", (double) deposited);
        res.rawset("skipped", (double) skipped);
        res.rawset("elapsedMs", Math.round(elapsedMs * 100.0) / 100.0);
        return res;
    }

    public static KahluaTable withdraw(String bucketKey, int count, ItemContainer targetContainer) {
        long startNs = System.nanoTime();
        int withdrawn = VAULT.withdraw(bucketKey, count, targetContainer);
        if (withdrawn > 0) {
            save();
        }
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;

        KahluaTable res = LuaManager.platform.newTable();
        res.rawset("withdrawn", (double) withdrawn);
        res.rawset("remaining", (double) VAULT.getEntryCount(bucketKey));
        res.rawset("elapsedMs", Math.round(elapsedMs * 100.0) / 100.0);
        return res;
    }

    public static KahluaTable query(
            String searchText,
            String categoryFilter,
            String sortMode,
            boolean ascending,
            int offset,
            int limit
    ) {
        long startNs = System.nanoTime();
        StorageVault.QueryResult qr = VAULT.query(searchText, categoryFilter, sortMode, ascending, offset, limit);
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;

        KahluaTable root = LuaManager.platform.newTable();
        root.rawset("totalMatched", (double) qr.totalMatched);
        root.rawset("totalTypes", (double) qr.totalTypes);
        root.rawset("totalItems", (double) qr.totalItems);
        root.rawset("elapsedMs", Math.round(elapsedMs * 100.0) / 100.0);

        KahluaTable itemsTable = LuaManager.platform.newTable();
        int idx = 1;
        for (StorageEntry e : qr.page) {
            KahluaTable row = LuaManager.platform.newTable();
            row.rawset("key", e.bucketKey);
            row.rawset("fullType", e.fullType);
            row.rawset("name", e.displayName);
            row.rawset("category", e.category);
            row.rawset("detail", e.detailTag);
            row.rawset("count", (double) e.getCount());
            row.rawset("weight", (double) Math.round(e.unitWeight * 100.0f) / 100.0);
            row.rawset("isPureStack", e.mode == StorageEntry.MODE_PURE_STACK);
            itemsTable.rawset(idx++, row);
        }
        root.rawset("items", itemsTable);

        KahluaTable catsTable = LuaManager.platform.newTable();
        int cIdx = 1;
        for (Map.Entry<String, Integer> c : qr.categoryCounts.entrySet()) {
            KahluaTable cRow = LuaManager.platform.newTable();
            cRow.rawset("name", c.getKey());
            cRow.rawset("count", (double) c.getValue());
            catsTable.rawset(cIdx++, cRow);
        }
        root.rawset("categories", catsTable);

        return root;
    }

    public static KahluaTable getStats() {
        KahluaTable res = LuaManager.platform.newTable();
        res.rawset("totalTypes", (double) VAULT.getTotalTypes());
        res.rawset("totalItems", (double) VAULT.getTotalItems());
        res.rawset("totalWeight", Math.round(VAULT.getTotalWeight() * 100.0) / 100.0);
        res.rawset("pureStackBuckets", (double) VAULT.getPureStackBucketCount());
        res.rawset("snapshotBuckets", (double) VAULT.getSnapshotBucketCount());
        res.rawset("savePath", getCurrentSavePathString());
        return res;
    }
}
