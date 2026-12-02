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
import java.util.Map;

/**
 * Lua-facing bridge exposed as global table {@code StorageNetwork2}.
 */
@Exposer.LuaClass(name = "StorageNetwork2")
public class StorageNetworkAPI {

    private static final String SAVE_FILENAME = "StorageNetwork2.dat";
    private static final String TEST_UPGRADE_ITEM = "Base.Nails";
    private static final StorageVault VAULT = new StorageVault();

    private static double round2(double v) {
        return Math.round(v * 100.0) / 100.0;
    }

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
                    + VAULT.getTotalTypes() + " buckets, " + round2(VAULT.getTotalWeight()) + "/"
                    + round2(VAULT.getMaxWeight()) + " kg, fridge=" + VAULT.hasFridgeModule()
                    + ", freezer=" + VAULT.hasFreezerModule() + ") from " + path);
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

    private static boolean isKeyRingItem(InventoryItem item) {
        if (item == null) return false;
        if (item.isKeyRing() || item.hasTag(ItemTag.KEY_RING)) {
            return true;
        }
        String type = item.getType();
        return type != null && type.toLowerCase().contains("keyring");
    }

    /**
     * Deposits a single item into the virtual network with strict weight limit enforcement.
     * Returns KahluaTable { ok, reason, itemWeight, currentWeight, maxWeight }.
     */
    public static KahluaTable depositItem(IsoGameCharacter player, ItemContainer container, InventoryItem item) {
        KahluaTable res = LuaManager.platform.newTable();
        if (container == null || item == null) {
            res.rawset("ok", false);
            res.rawset("reason", "NULL");
            return res;
        }
        if (player != null && (player.isEquipped(item) || player.isAttachedItem(item))) {
            res.rawset("ok", false);
            res.rawset("reason", "EQUIPPED");
            return res;
        }
        try {
            StorageVault.DepositOutcome out = VAULT.deposit(item);
            res.rawset("ok", out.ok);
            res.rawset("reason", out.reason);
            res.rawset("itemWeight", round2(out.itemWeight));
            res.rawset("currentWeight", round2(out.currentWeight));
            res.rawset("maxWeight", round2(out.maxWeight));
            if (out.ok) {
                container.Remove(item);
                container.setDrawDirty(true);
            }
            return res;
        } catch (IOException e) {
            System.err.println("[StorageNetwork2] Failed to deposit item " + item.getFullType() + ": " + e.getMessage());
            res.rawset("ok", false);
            res.rawset("reason", "ERROR");
            return res;
        }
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
        res.rawset("currentWeight", round2(VAULT.getTotalWeight()));
        res.rawset("maxWeight", round2(VAULT.getMaxWeight()));
        res.rawset("elapsedMs", round2(elapsedMs));
        return res;
    }

    private static boolean consumeOneTestMaterial(IsoGameCharacter player) {
        if (player == null || player.getInventory() == null) {
            return false;
        }
        InventoryItem mat = player.getInventory().getFirstTypeRecurse(TEST_UPGRADE_ITEM);
        if (mat == null) {
            return false;
        }
        ItemContainer c = mat.getContainer();
        if (c != null) {
            c.Remove(mat);
            c.setDrawDirty(true);
            return true;
        }
        return false;
    }

    public static KahluaTable upgradeWeightCapacity(IsoGameCharacter player) {
        KahluaTable res = LuaManager.platform.newTable();
        if (!VAULT.canUpgradeWeight()) {
            res.rawset("ok", false);
            res.rawset("reason", "MAX_TIER");
            res.rawset("maxWeight", round2(VAULT.getMaxWeight()));
            return res;
        }
        if (!consumeOneTestMaterial(player)) {
            res.rawset("ok", false);
            res.rawset("reason", "NO_MATERIAL");
            res.rawset("maxWeight", round2(VAULT.getMaxWeight()));
            return res;
        }
        VAULT.upgradeWeightTier();
        save();
        res.rawset("ok", true);
        res.rawset("reason", "OK");
        res.rawset("weightTier", (double) VAULT.getWeightTier());
        res.rawset("maxWeight", round2(VAULT.getMaxWeight()));
        res.rawset("nextMaxWeight", round2(VAULT.getNextMaxWeight()));
        return res;
    }

    public static KahluaTable installFridgeModule(IsoGameCharacter player) {
        KahluaTable res = LuaManager.platform.newTable();
        if (VAULT.hasFridgeModule()) {
            res.rawset("ok", false);
            res.rawset("reason", "ALREADY_INSTALLED");
            return res;
        }
        if (!consumeOneTestMaterial(player)) {
            res.rawset("ok", false);
            res.rawset("reason", "NO_MATERIAL");
            return res;
        }
        VAULT.installFridgeModule();
        save();
        res.rawset("ok", true);
        res.rawset("reason", "OK");
        return res;
    }

    public static KahluaTable installFreezerModule(IsoGameCharacter player) {
        KahluaTable res = LuaManager.platform.newTable();
        if (VAULT.hasFreezerModule()) {
            res.rawset("ok", false);
            res.rawset("reason", "ALREADY_INSTALLED");
            return res;
        }
        if (!consumeOneTestMaterial(player)) {
            res.rawset("ok", false);
            res.rawset("reason", "NO_MATERIAL");
            return res;
        }
        VAULT.installFreezerModule();
        save();
        res.rawset("ok", true);
        res.rawset("reason", "OK");
        return res;
    }

    public static KahluaTable installTrashModule(IsoGameCharacter player) {
        KahluaTable res = LuaManager.platform.newTable();
        if (VAULT.hasTrashModule()) {
            res.rawset("ok", false);
            res.rawset("reason", "ALREADY_INSTALLED");
            return res;
        }
        if (!consumeOneTestMaterial(player)) {
            res.rawset("ok", false);
            res.rawset("reason", "NO_MATERIAL");
            return res;
        }
        VAULT.installTrashModule();
        save();
        res.rawset("ok", true);
        res.rawset("reason", "OK");
        return res;
    }

    public static KahluaTable deleteItems(String bucketKey, int count) {
        long startNs = System.nanoTime();
        int deleted = VAULT.deleteItems(bucketKey, count);
        if (deleted > 0) {
            save();
        }
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;

        KahluaTable res = LuaManager.platform.newTable();
        res.rawset("deleted", (double) deleted);
        res.rawset("remaining", (double) VAULT.getEntryCount(bucketKey));
        res.rawset("currentWeight", round2(VAULT.getTotalWeight()));
        res.rawset("maxWeight", round2(VAULT.getMaxWeight()));
        res.rawset("elapsedMs", round2(elapsedMs));
        return res;
    }

    public static KahluaTable getUpgradeStatus() {
        KahluaTable res = LuaManager.platform.newTable();
        res.rawset("weightTier", (double) VAULT.getWeightTier());
        res.rawset("maxTier", (double) VAULT.getMaxWeightTier());
        res.rawset("currentWeight", round2(VAULT.getTotalWeight()));
        res.rawset("maxWeight", round2(VAULT.getMaxWeight()));
        res.rawset("nextMaxWeight", round2(VAULT.getNextMaxWeight()));
        res.rawset("hasFridge", VAULT.hasFridgeModule());
        res.rawset("hasFreezer", VAULT.hasFreezerModule());
        res.rawset("hasTrash", VAULT.hasTrashModule());
        res.rawset("fridgeFactor", (double) ItemClassifier.getSandboxFridgeFactor());
        res.rawset("foodRotSpeed", (double) ItemClassifier.getSandboxFoodRotSpeed());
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
        root.rawset("currentWeight", round2(qr.totalWeight));
        root.rawset("maxWeight", round2(qr.maxWeight));
        root.rawset("weightTier", (double) qr.weightTier);
        root.rawset("hasFridge", qr.hasFridge);
        root.rawset("hasFreezer", qr.hasFreezer);
        root.rawset("hasTrash", qr.hasTrash);
        root.rawset("elapsedMs", round2(elapsedMs));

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
            row.rawset("weight", round2(e.unitWeight));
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
        res.rawset("totalWeight", round2(VAULT.getTotalWeight()));
        res.rawset("maxWeight", round2(VAULT.getMaxWeight()));
        res.rawset("weightTier", (double) VAULT.getWeightTier());
        res.rawset("hasFridge", VAULT.hasFridgeModule());
        res.rawset("hasFreezer", VAULT.hasFreezerModule());
        res.rawset("pureStackBuckets", (double) VAULT.getPureStackBucketCount());
        res.rawset("snapshotBuckets", (double) VAULT.getSnapshotBucketCount());
        res.rawset("savePath", getCurrentSavePathString());
        return res;
    }
}
