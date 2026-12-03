package com.storagenetwork2;

import me.zed_0xff.zombie_buddy.Exposer;
import se.krka.kahlua.vm.KahluaTable;
import zombie.Lua.LuaManager;
import zombie.ZomboidFileSystem;
import zombie.characters.IsoGameCharacter;
import zombie.inventory.InventoryItem;
import zombie.inventory.ItemContainer;
import zombie.iso.IsoObject;

import java.io.IOException;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.List;
import java.util.Map;

/**
 * Lua-facing bridge exposed as global table {@code StorageNetwork2}.
 */
@Exposer.LuaClass(name = "StorageNetwork2")
public class StorageNetworkAPI {

    private static final String SAVE_FILENAME = "StorageNetwork2.dat";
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

    public static boolean ensureSpritesRegistered() {
        return TerminalSpriteRegistry.ensureRegistered();
    }

    public static String getTerminalSpriteName(String dir, boolean powered) {
        return TerminalSpriteRegistry.spriteName(dir, powered);
    }

    public static boolean applyTerminalSprite(IsoObject obj, String dir, boolean powered) {
        return TerminalSpriteRegistry.applyToObject(obj, dir, powered);
    }

    public static boolean onGameStart() {
        TerminalSpriteRegistry.ensureRegistered();
        VAULT.clear();
        Path path = resolveSavePath();
        if (path == null) {
            System.out.println("[StorageNetwork2] onGameStart: no active save path resolved yet.");
            return false;
        }
        try {
            VAULT.loadFromFile(path);
            System.out.println("[StorageNetwork2] Loaded " + VAULT.getTotalItemsAllZones() + " items ("
                    + VAULT.getTotalTypesAllZones() + " buckets, normal=" + round2(VAULT.getNormalCurrentWeight()) + "/"
                    + round2(VAULT.getNormalMaxWeight()) + " kg, fridge=" + round2(VAULT.getFridgeCurrentWeight()) + "/"
                    + round2(VAULT.getFridgeMaxWeight()) + " kg, trash=" + VAULT.hasTrashModule() + ") from " + path);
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

    /**
     * Inspects a Moveable furniture item to see what terminal upgrade it can provide.
     */
    public static KahluaTable inspectFurnitureUpgrade(InventoryItem item) {
        FurnitureAnalyzer.FurnitureInfo info = FurnitureAnalyzer.analyze(item, VAULT.hasTrashModule());
        KahluaTable res = LuaManager.platform.newTable();
        res.rawset("eligible", info.eligible);
        res.rawset("kind", info.kind);
        res.rawset("name", info.displayName);
        res.rawset("rawCapacity", round2(info.rawCapacity));
        res.rawset("bonusCapacity", round2(info.bonusCapacity));
        return res;
    }

    /**
     * Consumes a Moveable furniture item from container to permanently upgrade the terminal.
     */
    public static KahluaTable consumeFurnitureUpgrade(IsoGameCharacter player, ItemContainer container, InventoryItem item) {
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

        FurnitureAnalyzer.FurnitureInfo info = FurnitureAnalyzer.analyze(item, VAULT.hasTrashModule());
        if (!info.eligible) {
            res.rawset("ok", false);
            res.rawset("reason", "NOT_ELIGIBLE");
            return res;
        }

        VAULT.applyFurnitureUpgrade(info);
        container.Remove(item);
        container.setDrawDirty(true);
        save();

        res.rawset("ok", true);
        res.rawset("reason", "OK");
        res.rawset("kind", info.kind);
        res.rawset("name", info.displayName);
        res.rawset("bonusCapacity", round2(info.bonusCapacity));
        res.rawset("normalMaxWeight", round2(VAULT.getNormalMaxWeight()));
        res.rawset("fridgeMaxWeight", round2(VAULT.getFridgeMaxWeight()));
        res.rawset("hasTrash", VAULT.hasTrashModule());
        return res;
    }

    /**
     * Deposits a single item into the specified zone ("NORMAL" or "FRIDGE").
     */
    public static KahluaTable depositItem(IsoGameCharacter player, ItemContainer container, InventoryItem item, String zoneName) {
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
        int zoneId = StorageVault.parseZone(zoneName);
        try {
            StorageVault.DepositOutcome out = VAULT.deposit(zoneId, item);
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

    public static KahluaTable withdraw(String zoneName, String bucketKey, int count, ItemContainer targetContainer) {
        long startNs = System.nanoTime();
        int zoneId = StorageVault.parseZone(zoneName);
        int withdrawn = VAULT.withdraw(zoneId, bucketKey, count, targetContainer);
        if (withdrawn > 0) {
            save();
        }
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;

        KahluaTable res = LuaManager.platform.newTable();
        res.rawset("withdrawn", (double) withdrawn);
        res.rawset("remaining", (double) VAULT.getEntryCount(zoneId, bucketKey));
        res.rawset("currentWeight", round2(VAULT.getCurrentWeight(zoneId)));
        res.rawset("maxWeight", round2(VAULT.getMaxWeight(zoneId)));
        res.rawset("elapsedMs", round2(elapsedMs));
        return res;
    }

    public static KahluaTable deleteItems(String zoneName, String bucketKey, int count) {
        long startNs = System.nanoTime();
        int zoneId = StorageVault.parseZone(zoneName);
        int deleted = VAULT.deleteItems(zoneId, bucketKey, count);
        if (deleted > 0) {
            save();
        }
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;

        KahluaTable res = LuaManager.platform.newTable();
        res.rawset("deleted", (double) deleted);
        res.rawset("remaining", (double) VAULT.getEntryCount(zoneId, bucketKey));
        res.rawset("currentWeight", round2(VAULT.getCurrentWeight(zoneId)));
        res.rawset("maxWeight", round2(VAULT.getMaxWeight(zoneId)));
        res.rawset("elapsedMs", round2(elapsedMs));
        return res;
    }

    public static KahluaTable getUpgradeStatus() {
        KahluaTable res = LuaManager.platform.newTable();
        res.rawset("normalBaseWeight", round2(StorageVault.BASE_NORMAL_WEIGHT));
        res.rawset("normalBonusWeight", round2(VAULT.getNormalBonusWeight()));
        res.rawset("normalMaxWeight", round2(VAULT.getNormalMaxWeight()));
        res.rawset("normalCurrentWeight", round2(VAULT.getNormalCurrentWeight()));
        res.rawset("fridgeBonusWeight", round2(VAULT.getFridgeBonusWeight()));
        res.rawset("fridgeMaxWeight", round2(VAULT.getFridgeMaxWeight()));
        res.rawset("fridgeCurrentWeight", round2(VAULT.getFridgeCurrentWeight()));
        res.rawset("hasTrash", VAULT.hasTrashModule());
        res.rawset("fridgeFactor", (double) ItemClassifier.getSandboxFridgeFactor());
        res.rawset("foodRotSpeed", (double) ItemClassifier.getSandboxFoodRotSpeed());

        KahluaTable recTable = LuaManager.platform.newTable();
        List<StorageVault.ConsumedRecord> records = VAULT.getConsumedRecords();
        int idx = 1;
        for (StorageVault.ConsumedRecord r : records) {
            KahluaTable row = LuaManager.platform.newTable();
            row.rawset("kind", r.kind);
            row.rawset("name", r.name);
            row.rawset("count", (double) r.count);
            row.rawset("totalBonus", round2(r.totalBonus));
            recTable.rawset(idx++, row);
        }
        res.rawset("records", recTable);
        return res;
    }

    public static KahluaTable query(
            String zoneName,
            String searchText,
            String categoryFilter,
            String sortMode,
            boolean ascending,
            int offset,
            int limit
    ) {
        long startNs = System.nanoTime();
        int zoneId = StorageVault.parseZone(zoneName);
        StorageVault.QueryResult qr = VAULT.query(zoneId, searchText, categoryFilter, sortMode, ascending, offset, limit);
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;

        KahluaTable root = LuaManager.platform.newTable();
        root.rawset("zone", zoneId == StorageVault.ZONE_FRIDGE ? "FRIDGE" : "NORMAL");
        root.rawset("totalMatched", (double) qr.totalMatched);
        root.rawset("totalTypes", (double) qr.totalTypes);
        root.rawset("totalItems", (double) qr.totalItems);
        root.rawset("currentWeight", round2(qr.currentWeight));
        root.rawset("maxWeight", round2(qr.maxWeight));
        root.rawset("normalCurrentWeight", round2(qr.normalCurrentWeight));
        root.rawset("normalMaxWeight", round2(qr.normalMaxWeight));
        root.rawset("fridgeCurrentWeight", round2(qr.fridgeCurrentWeight));
        root.rawset("fridgeMaxWeight", round2(qr.fridgeMaxWeight));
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
}
