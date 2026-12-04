package com.storagenetwork2;

import me.zed_0xff.zombie_buddy.Exposer;
import se.krka.kahlua.vm.KahluaTable;
import zombie.Lua.LuaManager;
import zombie.ZomboidFileSystem;
import zombie.characters.IsoGameCharacter;
import zombie.entity.components.crafting.recipe.HandcraftLogic;
import zombie.inventory.InventoryItem;
import zombie.inventory.ItemContainer;
import zombie.inventory.types.Food;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.objects.IsoWorldInventoryObject;
import zombie.scripting.entity.components.crafting.CraftRecipe;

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
    private static final NetworkVaultManager VAULTS = new NetworkVaultManager();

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
        return DeviceSpriteRegistry.ensureRegistered();
    }

    public static String getDeviceBaseSprite(String type, String dir, int cableMask) {
        return DeviceSpriteRegistry.baseSpriteName(type, dir, cableMask);
    }

    public static String allocateNetworkId() {
        return VAULTS.allocateNetworkId();
    }

    public static String migrateLegacyTerminalIfNeeded(IsoObject obj) {
        return NetworkTopology.ensureTerminalIdentity(obj, VAULTS);
    }

    public static boolean onGameStart() {
        DeviceSpriteRegistry.ensureRegistered();
        NetworkTopology.clearAllWorkbenchLights();
        CraftEngine.invalidateCache();
        VAULTS.clear();
        Path path = resolveSavePath();
        if (path == null) {
            System.out.println("[StorageNetwork2] onGameStart: no active save path resolved yet.");
            return false;
        }
        try {
            VAULTS.loadFromFile(path);
            System.out.println("[StorageNetwork2] Loaded " + VAULTS.getTotalItemsAllNetworks()
                    + " items across " + VAULTS.getNetworkCount() + " network(s) from " + path);
            return true;
        } catch (IOException e) {
            System.err.println("[StorageNetwork2] Failed to load vaults from " + path + ": " + e.getMessage());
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
            VAULTS.saveToFile(path);
            return true;
        } catch (IOException e) {
            System.err.println("[StorageNetwork2] Failed to save vaults to " + path + ": " + e.getMessage());
            e.printStackTrace();
            return false;
        }
    }

    public static boolean saveIfDirty() {
        if (!VAULTS.isDirty()) {
            return true;
        }
        return save();
    }

    public static void refreshNetworkAtSquare(IsoGridSquare sq) {
        NetworkTopology.refreshNeighborhood(sq, VAULTS);
    }

    public static void refreshNetworkForObject(IsoObject obj) {
        if (obj == null) return;
        IsoGridSquare sq = obj.getSquare();
        if (sq != null) {
            NetworkTopology.refreshNeighborhood(sq, VAULTS);
        }
    }

    public static void pulseNetworkTransferLights(IsoObject terminalObj, boolean active, String zoneName) {
        NetworkTopology.pulseTransferLights(terminalObj, active, zoneName, VAULTS);
    }

    public static void removeWorkbenchLightAtSquare(IsoGridSquare sq) {
        NetworkTopology.removeWorkbenchLightAtSquare(sq);
    }

    public static void setWorkbenchWorkingAnimation(IsoObject terminalObj, boolean active, int frameIndex) {
        NetworkTopology.setWorkbenchWorkingAnimation(terminalObj, active, frameIndex, VAULTS);
    }

    public static boolean isTerminalEmpty(IsoObject terminalObj) {
        if (terminalObj == null) return true;
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = VAULTS.getIfPresent(netId);
        return vault == null || vault.isEmptyAllZones();
    }

    public static void onTerminalRemoved(String networkId) {
        VAULTS.removeVault(networkId);
        saveIfDirty();
    }

    static StorageVault getVaultIfPresent(String netId) {
        return (netId != null && !netId.isEmpty()) ? VAULTS.getIfPresent(netId) : null;
    }

    public static KahluaTable queryCraftRecipes(
            IsoObject terminalObj,
            IsoGameCharacter chr,
            KahluaTable realContainers,
            String searchText,
            String categoryFilter,
            boolean onlyCraftable
    ) {
        if (terminalObj == null || terminalObj.getSquare() == null) {
            KahluaTable res = CraftEngine.queryCraftRecipes(chr, realContainers, null, false, searchText, categoryFilter, onlyCraftable);
            res.rawset("hasWorkbench", false);
            res.rawset("workbenchCount", 0.0);
            return res;
        }
        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        if (info.conflict || !info.powered) {
            KahluaTable res = CraftEngine.queryCraftRecipes(chr, realContainers, null, false, searchText, categoryFilter, onlyCraftable);
            res.rawset("hasWorkbench", false);
            res.rawset("workbenchCount", 0.0);
            return res;
        }
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = getVaultIfPresent(netId);
        boolean coolingActive = !info.fridges.isEmpty();
        KahluaTable res = CraftEngine.queryCraftRecipes(chr, realContainers, vault, coolingActive, searchText, categoryFilter, onlyCraftable);
        res.rawset("hasWorkbench", info.hasWorkbench);
        res.rawset("workbenchCount", (double) info.workbenchCount);
        return res;
    }

    public static KahluaTable getCraftRecipeDetail(
            IsoObject terminalObj,
            IsoGameCharacter chr,
            KahluaTable realContainers,
            String recipeName,
            KahluaTable preferredTypes
    ) {
        boolean coolingActive = false;
        boolean hasWorkbench = false;
        int workbenchCount = 0;
        StorageVault vault = null;
        if (terminalObj != null && terminalObj.getSquare() != null) {
            NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
            if (!info.conflict && info.powered) {
                String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
                vault = getVaultIfPresent(netId);
                coolingActive = !info.fridges.isEmpty();
                hasWorkbench = info.hasWorkbench;
                workbenchCount = info.workbenchCount;
            }
        }
        KahluaTable res = CraftEngine.getCraftRecipeDetail(chr, realContainers, vault, coolingActive, recipeName, preferredTypes);
        res.rawset("hasWorkbench", hasWorkbench);
        res.rawset("workbenchCount", (double) workbenchCount);
        return res;
    }

    public static KahluaTable planCraftStep(
            IsoObject terminalObj,
            IsoGameCharacter chr,
            KahluaTable realContainers,
            String recipeName,
            KahluaTable preferredTypes
    ) {
        if (terminalObj == null || terminalObj.getSquare() == null) {
            return CraftEngine.planCraftStep(chr, realContainers, null, false, recipeName, preferredTypes);
        }
        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        if (info.conflict || !info.powered) {
            KahluaTable err = LuaManager.platform.newTable();
            err.rawset("ok", false);
            err.rawset("reason", info.conflict ? "CONFLICT" : "NO_POWER");
            return err;
        }
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = getVaultIfPresent(netId);
        boolean coolingActive = !info.fridges.isEmpty();
        return CraftEngine.planCraftStep(chr, realContainers, vault, coolingActive, recipeName, preferredTypes);
    }

    public static boolean toggleCraftFavorite(IsoGameCharacter chr, String recipeName) {
        return CraftEngine.toggleCraftFavorite(chr, recipeName);
    }

    /**
     * Executes {@code HandcraftLogic.performCurrentRecipe()} while optionally suppressing XP awards
     * (used by Delegated Smart Workbench mode so autonomous crafting grants no player skill XP).
     */
    public static boolean performHandcraftRecipe(HandcraftLogic logic, boolean grantXp) {
        if (logic == null) {
            return false;
        }
        if (grantXp) {
            return logic.performCurrentRecipe();
        }
        CraftRecipe recipe = logic.getRecipe();
        if (recipe == null) {
            return logic.performCurrentRecipe();
        }
        ArrayList<CraftRecipe.XpAward> savedXp = recipe.xpAward;
        recipe.xpAward = null;
        try {
            return logic.performCurrentRecipe();
        } finally {
            recipe.xpAward = savedXp;
        }
    }

    private static NetworkTopology.TopologyInfo scanTerminal(IsoObject terminalObj) {
        if (terminalObj == null) return new NetworkTopology.TopologyInfo();
        NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        IsoGridSquare sq = terminalObj.getSquare();
        if (sq == null) return new NetworkTopology.TopologyInfo();
        return NetworkTopology.scanFromSquare(sq, VAULTS);
    }

    public static KahluaTable inspectTerminalState(IsoObject terminalObj) {
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null || terminalObj.getSquare() == null) {
            res.rawset("valid", false);
            return res;
        }
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        StorageVault vault = VAULTS.getIfPresent(netId);

        double normalCur = vault != null ? vault.getNormalCurrentWeight() : 0.0;
        double fridgeCur = vault != null ? vault.getFridgeCurrentWeight() : 0.0;
        boolean overloaded = !info.conflict && vault != null && vault.isOverloaded(info.normalMaxWeight, info.fridgeMaxWeight);
        boolean isEmpty = (vault == null || vault.isEmptyAllZones());

        res.rawset("valid", true);
        res.rawset("networkId", netId);
        res.rawset("powered", info.powered);
        res.rawset("conflict", info.conflict);
        res.rawset("terminalCount", (double) info.terminals.size());
        res.rawset("overloaded", overloaded);
        res.rawset("crateCount", (double) info.crates.size());
        res.rawset("fridgeCount", (double) info.fridges.size());
        res.rawset("incineratorCount", (double) info.incinerators.size());
        res.rawset("workbenchCount", (double) info.workbenchCount);
        res.rawset("cableCount", (double) info.cables.size());
        res.rawset("normalCurrentWeight", round2(normalCur));
        res.rawset("normalMaxWeight", round2(info.normalMaxWeight));
        res.rawset("fridgeCurrentWeight", round2(fridgeCur));
        res.rawset("fridgeMaxWeight", round2(info.fridgeMaxWeight));
        res.rawset("hasIncinerator", info.hasIncinerator);
        res.rawset("hasWorkbench", info.hasWorkbench);
        res.rawset("isEmpty", isEmpty);
        res.rawset("totalItems", (double) (vault != null ? vault.getTotalItemsAllZones() : 0L));
        return res;
    }

    public static KahluaTable canDepositItem(IsoObject terminalObj, String zoneName, InventoryItem item) {
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null || item == null) {
            res.rawset("ok", false);
            res.rawset("reason", "NULL");
            return res;
        }
        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        if (info.conflict) {
            res.rawset("ok", false);
            res.rawset("reason", "CONFLICT");
            return res;
        }
        if (!info.powered) {
            res.rawset("ok", false);
            res.rawset("reason", "NO_POWER");
            return res;
        }

        int zoneId = StorageVault.parseZone(zoneName);
        double maxW = (zoneId == StorageVault.ZONE_FRIDGE) ? info.fridgeMaxWeight : info.normalMaxWeight;
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = VAULTS.getOrCreate(netId);
        StorageVault.DepositOutcome out = vault.canDeposit(zoneId, item, maxW);

        res.rawset("ok", out.ok);
        res.rawset("reason", out.reason);
        res.rawset("itemWeight", round2(out.itemWeight));
        res.rawset("currentWeight", round2(out.currentWeight));
        res.rawset("maxWeight", round2(out.maxWeight));
        return res;
    }

    /**
     * Deposits a single item into the specified zone ("NORMAL" or "FRIDGE") of the terminal's network.
     */
    public static KahluaTable depositItem(
            IsoObject terminalObj,
            IsoGameCharacter player,
            ItemContainer container,
            InventoryItem item,
            String zoneName
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null || container == null || item == null) {
            res.rawset("ok", false);
            res.rawset("reason", "NULL");
            return res;
        }
        if (player != null && (player.isEquipped(item) || player.isAttachedItem(item))) {
            res.rawset("ok", false);
            res.rawset("reason", "EQUIPPED");
            return res;
        }

        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        if (info.conflict) {
            res.rawset("ok", false);
            res.rawset("reason", "CONFLICT");
            return res;
        }
        if (!info.powered) {
            res.rawset("ok", false);
            res.rawset("reason", "NO_POWER");
            return res;
        }

        int zoneId = StorageVault.parseZone(zoneName);
        double maxW = (zoneId == StorageVault.ZONE_FRIDGE) ? info.fridgeMaxWeight : info.normalMaxWeight;
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = VAULTS.getOrCreate(netId);

        try {
            StorageVault.DepositOutcome out = vault.deposit(zoneId, item, maxW);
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

    /**
     * Routes a newly crafted output item directly into the terminal's vault
     * (preferring FRIDGE zone for perishable food when active, otherwise NORMAL zone).
     * Leaves the item untouched in inventory/world if the vault cannot accept it.
     */
    public static KahluaTable depositCraftOutput(
            IsoObject terminalObj,
            IsoGameCharacter player,
            InventoryItem item
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null || item == null) {
            res.rawset("ok", false);
            res.rawset("reason", "NULL");
            return res;
        }
        if (player != null && (player.isEquipped(item) || player.isAttachedItem(item))) {
            res.rawset("ok", false);
            res.rawset("reason", "EQUIPPED");
            return res;
        }

        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        if (info.conflict) {
            res.rawset("ok", false);
            res.rawset("reason", "CONFLICT");
            return res;
        }
        if (!info.powered) {
            res.rawset("ok", false);
            res.rawset("reason", "NO_POWER");
            return res;
        }

        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = VAULTS.getOrCreate(netId);

        boolean isPerishableFood = (item instanceof Food f) && (f.getOffAgeMax() < 1000000);
        int targetZone = StorageVault.ZONE_NORMAL;
        double maxW = info.normalMaxWeight;
        StorageVault.DepositOutcome out = null;

        try {
            if (isPerishableFood && info.fridgeMaxWeight > 0.0) {
                targetZone = StorageVault.ZONE_FRIDGE;
                maxW = info.fridgeMaxWeight;
                out = vault.deposit(targetZone, item, maxW);
                if (!out.ok && info.normalMaxWeight > 0.0) {
                    targetZone = StorageVault.ZONE_NORMAL;
                    maxW = info.normalMaxWeight;
                    out = vault.deposit(targetZone, item, maxW);
                }
            } else {
                out = vault.deposit(targetZone, item, maxW);
            }

            if (out.ok) {
                ItemContainer srcCont = item.getContainer();
                if (srcCont != null) {
                    srcCont.Remove(item);
                    srcCont.setDrawDirty(true);
                } else {
                    IsoWorldInventoryObject worldItem = item.getWorldItem();
                    if (worldItem != null) {
                        worldItem.removeFromWorld();
                        worldItem.removeFromSquare();
                    }
                }
                save();
            }

            res.rawset("ok", out.ok);
            res.rawset("reason", out.reason);
            res.rawset("zone", targetZone == StorageVault.ZONE_FRIDGE ? "FRIDGE" : "NORMAL");
            return res;
        } catch (IOException e) {
            System.err.println("[StorageNetwork2] Failed to deposit craft output " + item.getFullType() + ": " + e.getMessage());
            res.rawset("ok", false);
            res.rawset("reason", "ERROR");
            return res;
        }
    }

    /**
     * Returns a borrowed craft tool (after durability/use deduction) back to its exact origin zone
     * ("NORMAL" or "FRIDGE"). Removes from hands if still equipped by the crafting action.
     */
    public static KahluaTable returnCraftToolToZone(
            IsoObject terminalObj,
            IsoGameCharacter player,
            InventoryItem item,
            String preferredZoneName
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null || item == null) {
            res.rawset("ok", false);
            res.rawset("reason", "NULL");
            return res;
        }
        if (player != null) {
            if (player.getPrimaryHandItem() == item) {
                player.setPrimaryHandItem(null);
            }
            if (player.getSecondaryHandItem() == item) {
                player.setSecondaryHandItem(null);
            }
        }

        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        if (info.conflict) {
            res.rawset("ok", false);
            res.rawset("reason", "CONFLICT");
            return res;
        }
        if (!info.powered) {
            res.rawset("ok", false);
            res.rawset("reason", "NO_POWER");
            return res;
        }

        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = VAULTS.getOrCreate(netId);
        int targetZone = StorageVault.parseZone(preferredZoneName);
        double maxW = (targetZone == StorageVault.ZONE_FRIDGE) ? info.fridgeMaxWeight : info.normalMaxWeight;

        try {
            StorageVault.DepositOutcome out = vault.deposit(targetZone, item, maxW);
            if (out.ok) {
                ItemContainer srcCont = item.getContainer();
                if (srcCont != null) {
                    srcCont.Remove(item);
                    srcCont.setDrawDirty(true);
                } else {
                    IsoWorldInventoryObject worldItem = item.getWorldItem();
                    if (worldItem != null) {
                        worldItem.removeFromWorld();
                        worldItem.removeFromSquare();
                    }
                }
                save();
            }
            res.rawset("ok", out.ok);
            res.rawset("reason", out.reason);
            res.rawset("zone", targetZone == StorageVault.ZONE_FRIDGE ? "FRIDGE" : "NORMAL");
            return res;
        } catch (IOException e) {
            System.err.println("[StorageNetwork2] Failed to return craft tool " + item.getFullType() + ": " + e.getMessage());
            res.rawset("ok", false);
            res.rawset("reason", "ERROR");
            return res;
        }
    }

    public static KahluaTable getWithdrawEntryInfo(IsoObject terminalObj, String zoneName, String bucketKey) {
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null || bucketKey == null) {
            res.rawset("exists", false);
            return res;
        }
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = VAULTS.getIfPresent(netId);
        if (vault == null) {
            res.rawset("exists", false);
            return res;
        }
        int zoneId = StorageVault.parseZone(zoneName);
        StorageEntry entry = vault.getEntrySnapshotInfo(zoneId, bucketKey);
        if (entry == null || entry.isEmpty()) {
            res.rawset("exists", false);
            return res;
        }
        res.rawset("exists", true);
        res.rawset("count", (double) entry.getCount());
        res.rawset("unitWeight", round2(entry.unitWeight));
        res.rawset("displayName", entry.displayName);
        res.rawset("fullType", entry.fullType);
        return res;
    }

    public static KahluaTable withdraw(
            IsoObject terminalObj,
            String zoneName,
            String bucketKey,
            int count,
            ItemContainer targetContainer
    ) {
        long startNs = System.nanoTime();
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null) {
            res.rawset("withdrawn", 0.0);
            res.rawset("remaining", 0.0);
            return res;
        }

        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        if (info.conflict || !info.powered) {
            res.rawset("withdrawn", 0.0);
            res.rawset("remaining", 0.0);
            res.rawset("blockedReason", info.conflict ? "CONFLICT" : "NO_POWER");
            return res;
        }

        int zoneId = StorageVault.parseZone(zoneName);
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = VAULTS.getOrCreate(netId);
        boolean coolingActive = !info.fridges.isEmpty();

        int withdrawn = vault.withdraw(zoneId, bucketKey, count, targetContainer, coolingActive);
        if (withdrawn > 0) {
            save();
        }
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;
        double maxW = (zoneId == StorageVault.ZONE_FRIDGE) ? info.fridgeMaxWeight : info.normalMaxWeight;

        res.rawset("withdrawn", (double) withdrawn);
        res.rawset("remaining", (double) vault.getEntryCount(zoneId, bucketKey));
        res.rawset("currentWeight", round2(vault.getCurrentWeight(zoneId)));
        res.rawset("maxWeight", round2(maxW));
        res.rawset("overloaded", vault.isOverloaded(info.normalMaxWeight, info.fridgeMaxWeight));
        res.rawset("elapsedMs", round2(elapsedMs));
        return res;
    }

    public static KahluaTable withdrawReturningItems(
            IsoObject terminalObj,
            String zoneName,
            String bucketKey,
            int count,
            ItemContainer targetContainer
    ) {
        long startNs = System.nanoTime();
        KahluaTable res = LuaManager.platform.newTable();
        KahluaTable itemsTable = LuaManager.platform.newTable();
        res.rawset("items", itemsTable);
        if (terminalObj == null) {
            res.rawset("withdrawn", 0.0);
            res.rawset("remaining", 0.0);
            return res;
        }

        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        if (info.conflict || !info.powered) {
            res.rawset("withdrawn", 0.0);
            res.rawset("remaining", 0.0);
            res.rawset("blockedReason", info.conflict ? "CONFLICT" : "NO_POWER");
            return res;
        }

        int zoneId = StorageVault.parseZone(zoneName);
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = VAULTS.getOrCreate(netId);
        boolean coolingActive = !info.fridges.isEmpty();

        List<InventoryItem> list = vault.withdrawItems(zoneId, bucketKey, count, targetContainer, coolingActive);
        if (!list.isEmpty()) {
            save();
            int idx = 1;
            for (InventoryItem it : list) {
                itemsTable.rawset(idx++, it);
            }
        }
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;
        double maxW = (zoneId == StorageVault.ZONE_FRIDGE) ? info.fridgeMaxWeight : info.normalMaxWeight;

        res.rawset("withdrawn", (double) list.size());
        res.rawset("remaining", (double) vault.getEntryCount(zoneId, bucketKey));
        res.rawset("currentWeight", round2(vault.getCurrentWeight(zoneId)));
        res.rawset("maxWeight", round2(maxW));
        res.rawset("overloaded", vault.isOverloaded(info.normalMaxWeight, info.fridgeMaxWeight));
        res.rawset("elapsedMs", round2(elapsedMs));
        return res;
    }

    public static KahluaTable deleteItems(IsoObject terminalObj, String zoneName, String bucketKey, int count) {
        long startNs = System.nanoTime();
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null) {
            res.rawset("deleted", 0.0);
            res.rawset("remaining", 0.0);
            return res;
        }

        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        if (info.conflict || !info.powered || !info.hasIncinerator) {
            res.rawset("deleted", 0.0);
            res.rawset("remaining", 0.0);
            return res;
        }

        int zoneId = StorageVault.parseZone(zoneName);
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        StorageVault vault = VAULTS.getOrCreate(netId);
        int deleted = vault.deleteItems(zoneId, bucketKey, count, info.hasIncinerator);
        if (deleted > 0) {
            save();
            NetworkTopology.refreshComponentVisuals(terminalObj.getSquare(), VAULTS);
        }
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;
        double maxW = (zoneId == StorageVault.ZONE_FRIDGE) ? info.fridgeMaxWeight : info.normalMaxWeight;

        res.rawset("deleted", (double) deleted);
        res.rawset("remaining", (double) vault.getEntryCount(zoneId, bucketKey));
        res.rawset("currentWeight", round2(vault.getCurrentWeight(zoneId)));
        res.rawset("maxWeight", round2(maxW));
        res.rawset("elapsedMs", round2(elapsedMs));
        return res;
    }

    public static KahluaTable getNetworkStatus(IsoObject terminalObj) {
        KahluaTable res = inspectTerminalState(terminalObj);
        res.rawset("crateCapacityEach", SN2SandboxConfig.getCrateCapacity());
        res.rawset("fridgeCapacityEach", SN2SandboxConfig.getFridgeCapacity());
        res.rawset("maxWorkbenches", (double) SN2SandboxConfig.getMaxWorkbenches());
        res.rawset("workbenchEfficiencyPercent", (double) SN2SandboxConfig.getWorkbenchEfficiencyPercent());
        res.rawset("delegatedGrantXp", SN2SandboxConfig.isDelegatedGrantXp());
        res.rawset("requirePower", SN2SandboxConfig.isPowerRequired());
        res.rawset("terminalInteractRange", SN2SandboxConfig.getTerminalInteractRange());
        res.rawset("transferTimePercent", (double) SN2SandboxConfig.getTransferTimePercent());
        res.rawset("fridgeFactor", (double) ItemClassifier.getSandboxFridgeFactor());
        res.rawset("foodRotSpeed", (double) ItemClassifier.getSandboxFoodRotSpeed());
        return res;
    }

    public static KahluaTable query(
            IsoObject terminalObj,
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

        NetworkTopology.TopologyInfo info = scanTerminal(terminalObj);
        String netId = (terminalObj != null) ? NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS) : "";
        StorageVault vault = (!netId.isEmpty()) ? VAULTS.getOrCreate(netId) : new StorageVault();

        StorageVault.QueryResult qr = vault.query(
                zoneId,
                info.normalMaxWeight,
                info.fridgeMaxWeight,
                info.hasIncinerator,
                searchText,
                categoryFilter,
                sortMode,
                ascending,
                offset,
                limit
        );
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;
        boolean overloaded = !info.conflict && vault.isOverloaded(info.normalMaxWeight, info.fridgeMaxWeight);

        KahluaTable root = LuaManager.platform.newTable();
        root.rawset("zone", zoneId == StorageVault.ZONE_FRIDGE ? "FRIDGE" : "NORMAL");
        root.rawset("networkId", netId);
        root.rawset("powered", info.powered);
        root.rawset("conflict", info.conflict);
        root.rawset("overloaded", overloaded);
        root.rawset("crateCount", (double) info.crates.size());
        root.rawset("fridgeCount", (double) info.fridges.size());
        root.rawset("incineratorCount", (double) info.incinerators.size());
        root.rawset("workbenchCount", (double) info.workbenchCount);
        root.rawset("hasWorkbench", info.hasWorkbench);
        root.rawset("cableCount", (double) info.cables.size());

        root.rawset("totalMatched", (double) qr.totalMatched);
        root.rawset("totalTypes", (double) qr.totalTypes);
        root.rawset("totalItems", (double) qr.totalItems);
        root.rawset("currentWeight", round2(qr.currentWeight));
        root.rawset("maxWeight", round2(qr.maxWeight));
        root.rawset("normalCurrentWeight", round2(qr.normalCurrentWeight));
        root.rawset("normalMaxWeight", round2(qr.normalMaxWeight));
        root.rawset("fridgeCurrentWeight", round2(qr.fridgeCurrentWeight));
        root.rawset("fridgeMaxWeight", round2(qr.fridgeMaxWeight));
        root.rawset("hasIncinerator", qr.hasIncinerator);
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
