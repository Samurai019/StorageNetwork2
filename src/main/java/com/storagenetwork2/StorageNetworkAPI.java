package com.storagenetwork2;

import me.zed_0xff.zombie_buddy.Exposer;
import se.krka.kahlua.vm.KahluaTable;
import zombie.Lua.LuaManager;
import zombie.ZomboidFileSystem;
import zombie.characters.IsoGameCharacter;
import zombie.entity.components.crafting.recipe.HandcraftLogic;
import zombie.inventory.InventoryItem;
import zombie.inventory.InventoryItemFactory;
import zombie.inventory.ItemContainer;
import zombie.inventory.types.DrainableComboItem;
import zombie.inventory.types.Food;
import zombie.iso.IsoCell;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.IsoWorld;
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
        long t0 = SN2PerfMonitor.isEnabled() ? System.nanoTime() : 0L;
        try {
            VAULTS.saveToFile(path);
            return true;
        } catch (IOException e) {
            System.err.println("[StorageNetwork2] Failed to save vaults to " + path + ": " + e.getMessage());
            e.printStackTrace();
            return false;
        } finally {
            if (t0 != 0L) {
                SN2PerfMonitor.recordDuration("diskSave", System.nanoTime() - t0);
            }
        }
    }

    public static boolean saveIfDirty() {
        if (!VAULTS.isDirty()) {
            return true;
        }
        return save();
    }

    public static void setPerfMonitorEnabled(boolean enabled) {
        SN2PerfMonitor.setEnabled(enabled);
    }

    public static KahluaTable pollPerfSnapshot() {
        return SN2PerfMonitor.pollSnapshot();
    }

    public static void resetPerfMonitor() {
        SN2PerfMonitor.reset();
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

    private static IsoObject resolveTerminalObjectOnly(Object target) {
        if (target instanceof IsoObject obj) {
            return (obj.getSquare() != null) ? obj : null;
        }
        if (target instanceof String netId && !netId.isEmpty()) {
            NetworkVaultManager.NetworkSnapshot snap = VAULTS.getSnapshot(netId);
            if (snap == null) {
                return null;
            }
            IsoCell cell = (IsoWorld.instance != null) ? IsoWorld.instance.getCell() : null;
            IsoGridSquare sq = (cell != null) ? cell.getGridSquare(snap.tx, snap.ty, snap.tz) : null;
            if (sq == null) {
                return null;
            }
            List<IsoObject> objs = sq.getObjects();
            if (objs != null) {
                for (int i = 0; i < objs.size(); i++) {
                    IsoObject cand = objs.get(i);
                    if (DeviceSpriteRegistry.TYPE_TERMINAL.equals(NetworkTopology.getDeviceType(cand))
                            && netId.equals(NetworkTopology.getNetworkId(cand))) {
                        return cand;
                    }
                }
            }
        }
        return null;
    }

    public static void pulseNetworkTransferLights(Object target, boolean active, String zoneName, boolean includeWireless) {
        IsoObject termObj = resolveTerminalObjectOnly(target);
        if (termObj == null) return;
        boolean wireless = includeWireless || (target instanceof String);
        NetworkTopology.pulseTransferLights(termObj, active, zoneName, wireless, VAULTS);
    }

    public static void removeWorkbenchLightAtSquare(IsoGridSquare sq) {
        NetworkTopology.removeWorkbenchLightAtSquare(sq);
    }

    public static void setWorkbenchWorkingAnimation(Object target, boolean active, int frameIndex) {
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || rt.terminalObj == null) return;
        NetworkTopology.setWorkbenchWorkingAnimation(rt.terminalObj, active, frameIndex, VAULTS);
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
            Object target,
            IsoGameCharacter chr,
            KahluaTable realContainers,
            String searchText,
            String categoryFilter,
            boolean onlyCraftable
    ) {
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || rt.info.conflict || !rt.info.powered) {
            KahluaTable res = CraftEngine.queryCraftRecipes(chr, realContainers, null, false, searchText, categoryFilter, onlyCraftable);
            res.rawset("hasWorkbench", false);
            res.rawset("workbenchCount", 0.0);
            return res;
        }
        StorageVault vault = getVaultIfPresent(rt.networkId);
        boolean coolingActive = rt.fridgeCount > 0;
        KahluaTable res = CraftEngine.queryCraftRecipes(chr, realContainers, vault, coolingActive, searchText, categoryFilter, onlyCraftable);
        res.rawset("hasWorkbench", rt.info.hasWorkbench);
        res.rawset("workbenchCount", (double) rt.info.workbenchCount);
        return res;
    }

    public static KahluaTable getCraftRecipeDetail(
            Object target,
            IsoGameCharacter chr,
            KahluaTable realContainers,
            String recipeName,
            KahluaTable preferredTypes
    ) {
        boolean coolingActive = false;
        boolean hasWorkbench = false;
        int workbenchCount = 0;
        StorageVault vault = null;
        ResolvedTarget rt = resolveTarget(target);
        if (rt.valid && !rt.info.conflict && rt.info.powered) {
            vault = getVaultIfPresent(rt.networkId);
            coolingActive = rt.fridgeCount > 0;
            hasWorkbench = rt.info.hasWorkbench;
            workbenchCount = rt.info.workbenchCount;
        }
        KahluaTable res = CraftEngine.getCraftRecipeDetail(chr, realContainers, vault, coolingActive, recipeName, preferredTypes);
        res.rawset("hasWorkbench", hasWorkbench);
        res.rawset("workbenchCount", (double) workbenchCount);
        return res;
    }

    public static KahluaTable planCraftStep(
            Object target,
            IsoGameCharacter chr,
            KahluaTable realContainers,
            String recipeName,
            KahluaTable preferredTypes
    ) {
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid) {
            return CraftEngine.planCraftStep(chr, realContainers, null, false, recipeName, preferredTypes);
        }
        if (rt.info.conflict || !rt.info.powered) {
            KahluaTable err = LuaManager.platform.newTable();
            err.rawset("ok", false);
            err.rawset("reason", rt.info.conflict ? "CONFLICT" : "NO_POWER");
            return err;
        }
        StorageVault vault = getVaultIfPresent(rt.networkId);
        boolean coolingActive = rt.fridgeCount > 0;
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

    private static final class ResolvedTarget {
        boolean valid = false;
        boolean remoteUnloaded = false;
        String wirelessError = "";
        String networkId = "";
        IsoObject terminalObj = null;
        NetworkTopology.TopologyInfo info = new NetworkTopology.TopologyInfo();
        int terminalCount = 0;
        int crateCount = 0;
        int fridgeCount = 0;
        int incineratorCount = 0;
        int cableCount = 0;
        int wirelessStationCount = 0;
    }

    private static ResolvedTarget resolveTarget(Object target) {
        ResolvedTarget rt = new ResolvedTarget();
        if (target instanceof IsoObject obj) {
            if (obj.getSquare() == null) {
                return rt;
            }
            rt.networkId = NetworkTopology.ensureTerminalIdentity(obj, VAULTS);
            rt.terminalObj = obj;
            rt.info = NetworkTopology.scanFromSquareCached(obj.getSquare(), VAULTS);
            rt.valid = true;
            rt.terminalCount = rt.info.terminals.size();
            rt.crateCount = rt.info.crates.size();
            rt.fridgeCount = rt.info.fridges.size();
            rt.incineratorCount = rt.info.incinerators.size();
            rt.cableCount = rt.info.cables.size();
            rt.wirelessStationCount = rt.info.wirelessStations.size();
            return rt;
        }
        if (target instanceof String netId && !netId.isEmpty()) {
            rt.networkId = netId;
            NetworkVaultManager.NetworkSnapshot snap = VAULTS.getSnapshot(netId);
            if (snap == null) {
                rt.wirelessError = "NOT_FOUND";
                return rt;
            }
            IsoCell cell = (IsoWorld.instance != null) ? IsoWorld.instance.getCell() : null;
            IsoGridSquare sq = (cell != null) ? cell.getGridSquare(snap.tx, snap.ty, snap.tz) : null;
            if (sq != null) {
                IsoObject foundTerminal = null;
                List<IsoObject> objs = sq.getObjects();
                if (objs != null) {
                    for (int i = 0; i < objs.size(); i++) {
                        IsoObject cand = objs.get(i);
                        if (DeviceSpriteRegistry.TYPE_TERMINAL.equals(NetworkTopology.getDeviceType(cand))
                                && netId.equals(NetworkTopology.getNetworkId(cand))) {
                            foundTerminal = cand;
                            break;
                        }
                    }
                }
                if (foundTerminal == null) {
                    rt.wirelessError = "TERMINAL_MISSING";
                    return rt;
                }
                rt.terminalObj = foundTerminal;
                rt.info = NetworkTopology.scanFromSquareCached(sq, VAULTS);
                rt.valid = true;
                rt.remoteUnloaded = false;
                rt.terminalCount = rt.info.terminals.size();
                rt.crateCount = rt.info.crates.size();
                rt.fridgeCount = rt.info.fridges.size();
                rt.incineratorCount = rt.info.incinerators.size();
                rt.cableCount = rt.info.cables.size();
                rt.wirelessStationCount = rt.info.wirelessStations.size();
                return rt;
            }

            // Home chunk is unloaded: synthesize live power and snapshot topology
            NetworkTopology.TopologyInfo info = new NetworkTopology.TopologyInfo();
            info.hostNetworkId = netId;
            info.conflict = snap.conflict;
            boolean hasExternalPower = !SN2SandboxConfig.isPowerRequired()
                    || NetworkTopology.isGridPowerActive()
                    || (snap.lastPowered && snap.hadGeneratorPower);
            info.backupBatteryCharge = snap.backupBatteryCharge;
            info.backupBatteryCapMult = snap.backupBatteryCapMult;
            info.backupBatteryName = snap.backupBatteryName;
            info.hasBackupBattery = !snap.backupBatteryName.isEmpty() && snap.backupBatteryCharge > 0.0001;
            info.powered = hasExternalPower || snap.backupBatteryCharge > 0.0001;
            info.usingBackupBattery = (!hasExternalPower) && (snap.backupBatteryCharge > 0.0001);
            info.hasWirelessStation = snap.hasWirelessStation;
            info.normalMaxWeight = snap.crateCount * SN2SandboxConfig.getCrateCapacity();
            info.fridgeMaxWeight = snap.fridgeCount * SN2SandboxConfig.getFridgeCapacity();
            info.hasIncinerator = snap.hasIncinerator;
            info.hasWorkbench = snap.hasWorkbench;
            info.workbenchCount = snap.workbenchCount;

            rt.info = info;
            rt.valid = true;
            rt.remoteUnloaded = true;
            rt.terminalCount = 1;
            rt.crateCount = snap.crateCount;
            rt.fridgeCount = snap.fridgeCount;
            rt.incineratorCount = snap.incineratorCount;
            rt.cableCount = snap.cableCount;
            rt.wirelessStationCount = snap.wirelessStationCount;
            return rt;
        }
        return rt;
    }

    public static KahluaTable bindWirelessTerminal(IsoObject terminalObj, InventoryItem wirelessItem) {
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null || terminalObj.getSquare() == null || wirelessItem == null) {
            res.rawset("ok", false);
            return res;
        }
        IsoGridSquare sq = terminalObj.getSquare();
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        NetworkTopology.TopologyInfo info = NetworkTopology.scanFromSquare(sq, VAULTS);

        KahluaTable md = wirelessItem.getModData();
        if (md != null) {
            md.rawset("sn2NetworkId", netId);
            md.rawset("sn2BoundX", (double) sq.getX());
            md.rawset("sn2BoundY", (double) sq.getY());
            md.rawset("sn2BoundZ", (double) sq.getZ());
        }
        VAULTS.updateSnapshot(netId, info);
        saveIfDirty();

        res.rawset("ok", true);
        res.rawset("networkId", netId);
        res.rawset("hasWirelessStation", info.hasWirelessStation);
        res.rawset("powered", info.powered);
        res.rawset("conflict", info.conflict);
        res.rawset("x", (double) sq.getX());
        res.rawset("y", (double) sq.getY());
        res.rawset("z", (double) sq.getZ());
        return res;
    }

    private static double resolveExactWirelessBattery(DrainableComboItem d) {
        double itemFloat = Math.max(0.0, Math.min(1.0, d.getCurrentUsesFloat()));
        if (d.hasModData() && d.getModData() != null) {
            Object raw = d.getModData().rawget("sn2BatteryExact");
            if (raw instanceof Number n) {
                double exact = Math.max(0.0, Math.min(1.0, n.doubleValue()));
                double tol = Math.max(0.015, d.getUseDelta() * 1.5);
                if (Math.abs(exact - itemFloat) <= tol) {
                    return exact;
                }
            }
        }
        return itemFloat;
    }

    public static double getWirelessBatteryLevel(InventoryItem item) {
        if (item instanceof DrainableComboItem d) {
            return resolveExactWirelessBattery(d);
        }
        return 0.0;
    }

    public static KahluaTable drainWirelessBattery(InventoryItem item, double weightKg) {
        KahluaTable res = LuaManager.platform.newTable();
        if (!(item instanceof DrainableComboItem d)) {
            res.rawset("ok", false);
            res.rawset("remaining", 0.0);
            res.rawset("drained", 0.0);
            return res;
        }
        double cur = resolveExactWirelessBattery(d);
        double perKg = SN2SandboxConfig.getWirelessBatteryDrainPerKg();
        double delta = Math.max(0.0, weightKg) * perKg;
        double next = Math.max(0.0, cur - delta);
        KahluaTable md = d.getModData();
        if (md != null) {
            md.rawset("sn2BatteryExact", next);
        }
        d.setCurrentUsesFloat((float) next);
        if (next <= 0.0001) {
            d.setCurrentUses(0);
        }
        res.rawset("ok", true);
        res.rawset("remaining", next);
        res.rawset("drained", cur - next);
        return res;
    }

    private static boolean isSmallDisposableBattery(String batType) {
        return "Base.Battery".equals(batType);
    }

    public static double getSupportedTerminalBatteryMultiplier(InventoryItem item) {
        if (!(item instanceof DrainableComboItem)) {
            return 0.0;
        }
        String ft = item.getFullType();
        if (ft == null || ft.isEmpty()) {
            return 0.0;
        }
        if ("Base.Battery".equals(ft)) {
            return 1.0;
        }
        String lower = ft.toLowerCase();
        if (ft.startsWith("Base.CarBattery") || lower.contains("carbattery")) {
            return 10.0;
        }
        try {
            if (item.hasTag(zombie.scripting.objects.ItemTag.get(zombie.scripting.objects.ResourceLocation.of("base:carbattery")))) {
                return 10.0;
            }
        } catch (Throwable ignored) {
        }
        return 0.0;
    }

    public static KahluaTable installTerminalBattery(IsoObject terminalObj, InventoryItem batteryItem) {
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null || terminalObj.getSquare() == null || !(batteryItem instanceof DrainableComboItem d)) {
            res.rawset("ok", false);
            res.rawset("reason", "INVALID");
            return res;
        }
        double mult = getSupportedTerminalBatteryMultiplier(batteryItem);
        if (mult <= 0.0) {
            res.rawset("ok", false);
            res.rawset("reason", "UNSUPPORTED");
            return res;
        }
        float charge = Math.max(0.0f, Math.min(1.0f, d.getCurrentUsesFloat()));
        if (charge <= 0.0001f) {
            res.rawset("ok", false);
            res.rawset("reason", "EMPTY");
            return res;
        }
        if (!NetworkTopology.getBackupBatteryType(terminalObj).isEmpty()) {
            res.rawset("ok", false);
            res.rawset("reason", "ALREADY_INSTALLED");
            return res;
        }

        if (batteryItem.getContainer() == null && batteryItem.getWorldItem() == null) {
            res.rawset("ok", false);
            res.rawset("reason", "ITEM_MISSING");
            return res;
        }
        String batType = batteryItem.getFullType();
        String batName = batteryItem.getDisplayName() != null ? batteryItem.getDisplayName() : batType;

        ItemContainer src = batteryItem.getContainer();
        if (src != null) {
            src.Remove(batteryItem);
            src.setDrawDirty(true);
        } else {
            IsoWorldInventoryObject worldItem = batteryItem.getWorldItem();
            if (worldItem != null) {
                worldItem.removeFromWorld();
                worldItem.removeFromSquare();
            }
        }

        KahluaTable md = terminalObj.getModData();
        if (md != null) {
            md.rawset("sn2BackupBatType", batType);
            md.rawset("sn2BackupBatName", batName);
            md.rawset("sn2BackupBatCharge", (double) charge);
            md.rawset("sn2BackupBatCapMult", mult);
        }

        NetworkTopology.refreshNeighborhood(terminalObj.getSquare(), VAULTS);
        NetworkTopology.invalidateTopologyCache();
        saveIfDirty();

        res.rawset("ok", true);
        res.rawset("name", batName);
        res.rawset("charge", (double) charge);
        res.rawset("capMult", mult);
        return res;
    }

    public static KahluaTable removeTerminalBattery(IsoObject terminalObj, ItemContainer targetContainer) {
        KahluaTable res = LuaManager.platform.newTable();
        if (terminalObj == null || targetContainer == null || !terminalObj.hasModData() || terminalObj.getModData() == null) {
            res.rawset("ok", false);
            return res;
        }
        KahluaTable md = terminalObj.getModData();
        Object rawType = md.rawget("sn2BackupBatType");
        if (!(rawType instanceof String batType) || batType.isEmpty()) {
            res.rawset("ok", false);
            return res;
        }
        double charge = NetworkTopology.getBackupBatteryCharge(terminalObj);
        String batName = NetworkTopology.getBackupBatteryName(terminalObj);

        if (!(isSmallDisposableBattery(batType) && charge <= 0.0001)) {
            InventoryItem restored = InventoryItemFactory.CreateItem(batType);
            if (restored == null) {
                res.rawset("ok", false);
                res.rawset("reason", "CREATE_FAILED");
                return res;
            }
            if (restored instanceof DrainableComboItem d) {
                d.setCurrentUsesFloat((float) Math.max(0.0, Math.min(1.0, charge)));
            }
            targetContainer.AddItem(restored);
            targetContainer.setDrawDirty(true);
        }

        md.rawset("sn2BackupBatType", null);
        md.rawset("sn2BackupBatName", null);
        md.rawset("sn2BackupBatCharge", null);
        md.rawset("sn2BackupBatCapMult", null);

        if (terminalObj.getSquare() != null) {
            NetworkTopology.refreshNeighborhood(terminalObj.getSquare(), VAULTS);
        }
        NetworkTopology.invalidateTopologyCache();
        saveIfDirty();

        res.rawset("ok", true);
        res.rawset("name", batName);
        res.rawset("charge", charge);
        return res;
    }

    public static KahluaTable drainTerminalBackupBattery(Object target, double weightKg) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || !rt.info.usingBackupBattery) {
            res.rawset("drained", 0.0);
            res.rawset("remaining", rt.valid ? rt.info.backupBatteryCharge : 0.0);
            res.rawset("depleted", false);
            return res;
        }
        double perKg = SN2SandboxConfig.getWirelessBatteryDrainPerKg();
        double mult = Math.max(1.0, rt.info.backupBatteryCapMult);
        double delta = (Math.max(0.0, weightKg) * perKg) / mult;
        double cur = rt.info.backupBatteryCharge;
        double next = Math.max(0.0, cur - delta);
        boolean depleted = (next <= 0.0001);

        if (rt.terminalObj != null && rt.terminalObj.getModData() != null) {
            KahluaTable md = rt.terminalObj.getModData();
            String batType = NetworkTopology.getBackupBatteryType(rt.terminalObj);
            if (depleted) {
                next = 0.0;
                if (isSmallDisposableBattery(batType)) {
                    md.rawset("sn2BackupBatType", null);
                    md.rawset("sn2BackupBatName", null);
                    md.rawset("sn2BackupBatCharge", null);
                    md.rawset("sn2BackupBatCapMult", null);
                } else {
                    md.rawset("sn2BackupBatCharge", 0.0);
                }
            } else {
                md.rawset("sn2BackupBatCharge", next);
            }
            if (rt.terminalObj.getSquare() != null) {
                NetworkTopology.invalidateTopologyCache();
                NetworkTopology.scanFromSquare(rt.terminalObj.getSquare(), VAULTS);
                if (depleted) {
                    NetworkTopology.refreshComponentVisuals(rt.terminalObj.getSquare(), VAULTS);
                }
            }
        } else {
            next = VAULTS.drainSnapshotBackupBattery(rt.networkId, weightKg);
            depleted = (next <= 0.0001);
            NetworkTopology.invalidateTopologyCache();
        }
        saveIfDirty();

        res.rawset("drained", cur - next);
        res.rawset("remaining", next);
        res.rawset("depleted", depleted);
        return res;
    }

    public static KahluaTable inspectTerminalState(Object target) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid) {
            res.rawset("valid", false);
            res.rawset("wirelessError", rt.wirelessError);
            return res;
        }
        String netId = rt.networkId;
        NetworkTopology.TopologyInfo info = rt.info;
        StorageVault vault = VAULTS.getIfPresent(netId);

        double normalCur = vault != null ? vault.getNormalCurrentWeight() : 0.0;
        double fridgeCur = vault != null ? vault.getFridgeCurrentWeight() : 0.0;
        boolean overloaded = !info.conflict && vault != null && vault.isOverloaded(info.normalMaxWeight, info.fridgeMaxWeight);
        boolean isEmpty = (vault == null || vault.isEmptyAllZones());

        res.rawset("valid", true);
        res.rawset("networkId", netId);
        res.rawset("powered", info.powered);
        res.rawset("conflict", info.conflict);
        res.rawset("terminalCount", (double) rt.terminalCount);
        res.rawset("overloaded", overloaded);
        res.rawset("crateCount", (double) rt.crateCount);
        res.rawset("fridgeCount", (double) rt.fridgeCount);
        res.rawset("incineratorCount", (double) rt.incineratorCount);
        res.rawset("workbenchCount", (double) info.workbenchCount);
        res.rawset("cableCount", (double) rt.cableCount);
        res.rawset("wirelessStationCount", (double) rt.wirelessStationCount);
        res.rawset("hasWirelessStation", info.hasWirelessStation);
        res.rawset("remoteUnloaded", rt.remoteUnloaded);
        res.rawset("wirelessError", rt.wirelessError);
        res.rawset("usingBackupBattery", info.usingBackupBattery);
        res.rawset("hasBackupBattery", info.hasBackupBattery);
        res.rawset("backupBatteryCharge", info.backupBatteryCharge);
        res.rawset("backupBatteryCapMult", info.backupBatteryCapMult);
        res.rawset("backupBatteryName", info.backupBatteryName);
        res.rawset("backupBatteryType", info.backupBatteryType);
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

    public static KahluaTable canDepositItem(Object target, String zoneName, InventoryItem item) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || item == null) {
            res.rawset("ok", false);
            res.rawset("reason", !rt.valid && !rt.wirelessError.isEmpty() ? rt.wirelessError : "NULL");
            return res;
        }
        NetworkTopology.TopologyInfo info = rt.info;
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
        StorageVault vault = VAULTS.getOrCreate(rt.networkId);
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
            Object target,
            IsoGameCharacter player,
            ItemContainer container,
            InventoryItem item,
            String zoneName
    ) {
        long t0 = SN2PerfMonitor.isEnabled() ? System.nanoTime() : 0L;
        try {
            KahluaTable res = LuaManager.platform.newTable();
            ResolvedTarget rt = resolveTarget(target);
            if (!rt.valid || container == null || item == null) {
                res.rawset("ok", false);
                res.rawset("reason", !rt.valid && !rt.wirelessError.isEmpty() ? rt.wirelessError : "NULL");
                return res;
            }
            if (player != null && (player.isEquipped(item) || player.isAttachedItem(item))) {
                res.rawset("ok", false);
                res.rawset("reason", "EQUIPPED");
                return res;
            }

            NetworkTopology.TopologyInfo info = rt.info;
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

            if (item.getContainer() != container || !container.contains(item)) {
                res.rawset("ok", false);
                res.rawset("reason", "ITEM_MISSING");
                return res;
            }

            int zoneId = StorageVault.parseZone(zoneName);
            double maxW = (zoneId == StorageVault.ZONE_FRIDGE) ? info.fridgeMaxWeight : info.normalMaxWeight;
            StorageVault vault = VAULTS.getOrCreate(rt.networkId);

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
        } finally {
            if (t0 != 0L) {
                SN2PerfMonitor.recordDuration("deposit", System.nanoTime() - t0);
            }
        }
    }

    /**
     * Routes a newly crafted output item directly into the terminal's vault
     * (preferring FRIDGE zone for perishable food when active, otherwise NORMAL zone).
     * Leaves the item untouched in inventory/world if the vault cannot accept it.
     */
    public static KahluaTable depositCraftOutput(
            Object target,
            IsoGameCharacter player,
            InventoryItem item
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || item == null) {
            res.rawset("ok", false);
            res.rawset("reason", !rt.valid && !rt.wirelessError.isEmpty() ? rt.wirelessError : "NULL");
            return res;
        }
        if (player != null && (player.isEquipped(item) || player.isAttachedItem(item))) {
            res.rawset("ok", false);
            res.rawset("reason", "EQUIPPED");
            return res;
        }
        if (item.getContainer() == null && item.getWorldItem() == null) {
            res.rawset("ok", false);
            res.rawset("reason", "ITEM_MISSING");
            return res;
        }

        NetworkTopology.TopologyInfo info = rt.info;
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

        StorageVault vault = VAULTS.getOrCreate(rt.networkId);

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
                saveIfDirty();
            }

            res.rawset("ok", out.ok);
            res.rawset("reason", out.reason);
            res.rawset("itemWeight", round2(out.itemWeight));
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
            Object target,
            IsoGameCharacter player,
            InventoryItem item,
            String preferredZoneName
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || item == null) {
            res.rawset("ok", false);
            res.rawset("reason", !rt.valid && !rt.wirelessError.isEmpty() ? rt.wirelessError : "NULL");
            return res;
        }
        if (item.getContainer() == null && item.getWorldItem() == null) {
            res.rawset("ok", false);
            res.rawset("reason", "ITEM_MISSING");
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

        NetworkTopology.TopologyInfo info = rt.info;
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

        StorageVault vault = VAULTS.getOrCreate(rt.networkId);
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
                saveIfDirty();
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

    public static KahluaTable getWithdrawEntryInfo(Object target, String zoneName, String bucketKey) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || bucketKey == null) {
            res.rawset("exists", false);
            return res;
        }
        StorageVault vault = VAULTS.getIfPresent(rt.networkId);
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
            Object target,
            String zoneName,
            String bucketKey,
            int count,
            ItemContainer targetContainer
    ) {
        long startNs = System.nanoTime();
        boolean perfOn = SN2PerfMonitor.isEnabled();
        try {
            KahluaTable res = LuaManager.platform.newTable();
            ResolvedTarget rt = resolveTarget(target);
            if (!rt.valid) {
                res.rawset("withdrawn", 0.0);
                res.rawset("remaining", 0.0);
                res.rawset("blockedReason", !rt.wirelessError.isEmpty() ? rt.wirelessError : "INVALID");
                return res;
            }

            NetworkTopology.TopologyInfo info = rt.info;
            if (info.conflict || !info.powered) {
                res.rawset("withdrawn", 0.0);
                res.rawset("remaining", 0.0);
                res.rawset("blockedReason", info.conflict ? "CONFLICT" : "NO_POWER");
                return res;
            }

            int zoneId = StorageVault.parseZone(zoneName);
            StorageVault vault = VAULTS.getOrCreate(rt.networkId);
            boolean coolingActive = rt.fridgeCount > 0;
            StorageEntry entryMeta = vault.getEntrySnapshotInfo(zoneId, bucketKey);
            double unitW = (entryMeta != null) ? entryMeta.unitWeight : 0.0;

            int withdrawn = vault.withdraw(zoneId, bucketKey, count, targetContainer, coolingActive);
            double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;
            double maxW = (zoneId == StorageVault.ZONE_FRIDGE) ? info.fridgeMaxWeight : info.normalMaxWeight;

            res.rawset("withdrawn", (double) withdrawn);
            res.rawset("withdrawnWeight", round2(unitW * withdrawn));
            res.rawset("remaining", (double) vault.getEntryCount(zoneId, bucketKey));
            res.rawset("currentWeight", round2(vault.getCurrentWeight(zoneId)));
            res.rawset("maxWeight", round2(maxW));
            res.rawset("overloaded", vault.isOverloaded(info.normalMaxWeight, info.fridgeMaxWeight));
            res.rawset("elapsedMs", round2(elapsedMs));
            return res;
        } finally {
            if (perfOn) {
                SN2PerfMonitor.recordDuration("withdraw", System.nanoTime() - startNs);
            }
        }
    }

    public static KahluaTable withdrawReturningItems(
            Object target,
            String zoneName,
            String bucketKey,
            int count,
            ItemContainer targetContainer
    ) {
        long startNs = System.nanoTime();
        KahluaTable res = LuaManager.platform.newTable();
        KahluaTable itemsTable = LuaManager.platform.newTable();
        res.rawset("items", itemsTable);
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid) {
            res.rawset("withdrawn", 0.0);
            res.rawset("remaining", 0.0);
            res.rawset("blockedReason", !rt.wirelessError.isEmpty() ? rt.wirelessError : "INVALID");
            return res;
        }

        NetworkTopology.TopologyInfo info = rt.info;
        if (info.conflict || !info.powered) {
            res.rawset("withdrawn", 0.0);
            res.rawset("remaining", 0.0);
            res.rawset("blockedReason", info.conflict ? "CONFLICT" : "NO_POWER");
            return res;
        }

        int zoneId = StorageVault.parseZone(zoneName);
        StorageVault vault = VAULTS.getOrCreate(rt.networkId);
        boolean coolingActive = rt.fridgeCount > 0;
        StorageEntry entryMeta = vault.getEntrySnapshotInfo(zoneId, bucketKey);
        double unitW = (entryMeta != null) ? entryMeta.unitWeight : 0.0;

        List<InventoryItem> list = vault.withdrawItems(zoneId, bucketKey, count, targetContainer, coolingActive);
        if (!list.isEmpty()) {
            saveIfDirty();
            int idx = 1;
            for (InventoryItem it : list) {
                itemsTable.rawset(idx++, it);
            }
        }
        double elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0;
        double maxW = (zoneId == StorageVault.ZONE_FRIDGE) ? info.fridgeMaxWeight : info.normalMaxWeight;

        res.rawset("withdrawn", (double) list.size());
        res.rawset("withdrawnWeight", round2(unitW * list.size()));
        res.rawset("remaining", (double) vault.getEntryCount(zoneId, bucketKey));
        res.rawset("currentWeight", round2(vault.getCurrentWeight(zoneId)));
        res.rawset("maxWeight", round2(maxW));
        res.rawset("overloaded", vault.isOverloaded(info.normalMaxWeight, info.fridgeMaxWeight));
        res.rawset("elapsedMs", round2(elapsedMs));
        return res;
    }

    public static KahluaTable deleteItems(Object target, String zoneName, String bucketKey, int count) {
        long startNs = System.nanoTime();
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid) {
            res.rawset("deleted", 0.0);
            res.rawset("remaining", 0.0);
            return res;
        }

        NetworkTopology.TopologyInfo info = rt.info;
        if (info.conflict || !info.powered || !info.hasIncinerator) {
            res.rawset("deleted", 0.0);
            res.rawset("remaining", 0.0);
            return res;
        }

        int zoneId = StorageVault.parseZone(zoneName);
        StorageVault vault = VAULTS.getOrCreate(rt.networkId);
        int deleted = vault.deleteItems(zoneId, bucketKey, count, info.hasIncinerator);
        if (deleted > 0) {
            saveIfDirty();
            if (rt.terminalObj != null && rt.terminalObj.getSquare() != null) {
                NetworkTopology.refreshComponentVisuals(rt.terminalObj.getSquare(), VAULTS);
            }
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

    public static KahluaTable getNetworkStatus(Object target) {
        KahluaTable res = inspectTerminalState(target);
        res.rawset("crateCapacityEach", SN2SandboxConfig.getCrateCapacity());
        res.rawset("fridgeCapacityEach", SN2SandboxConfig.getFridgeCapacity());
        res.rawset("maxWorkbenches", (double) SN2SandboxConfig.getMaxWorkbenches());
        res.rawset("workbenchEfficiencyPercent", (double) SN2SandboxConfig.getWorkbenchEfficiencyPercent());
        res.rawset("delegatedGrantXp", SN2SandboxConfig.isDelegatedGrantXp());
        res.rawset("requirePower", SN2SandboxConfig.isPowerRequired());
        res.rawset("terminalInteractRange", SN2SandboxConfig.getTerminalInteractRange());
        res.rawset("transferTimePercent", (double) SN2SandboxConfig.getTransferTimePercent());
        res.rawset("wirelessEnabled", SN2SandboxConfig.isWirelessEnabled());
        res.rawset("wirelessBatteryDrainPerKg", SN2SandboxConfig.getWirelessBatteryDrainPerKg());
        res.rawset("fridgeFactor", (double) ItemClassifier.getSandboxFridgeFactor());
        res.rawset("foodRotSpeed", (double) ItemClassifier.getSandboxFoodRotSpeed());
        return res;
    }

    public static KahluaTable query(
            Object target,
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

        ResolvedTarget rt = resolveTarget(target);
        NetworkTopology.TopologyInfo info = rt.info;
        String netId = rt.networkId;
        StorageVault existing = (!netId.isEmpty()) ? VAULTS.getIfPresent(netId) : null;
        StorageVault vault = (existing != null) ? existing
                : ((rt.valid && !netId.isEmpty()) ? VAULTS.getOrCreate(netId) : new StorageVault());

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
        root.rawset("valid", rt.valid);
        root.rawset("zone", zoneId == StorageVault.ZONE_FRIDGE ? "FRIDGE" : "NORMAL");
        root.rawset("networkId", netId);
        root.rawset("powered", info.powered);
        root.rawset("conflict", info.conflict);
        root.rawset("overloaded", overloaded);
        root.rawset("crateCount", (double) rt.crateCount);
        root.rawset("fridgeCount", (double) rt.fridgeCount);
        root.rawset("incineratorCount", (double) rt.incineratorCount);
        root.rawset("workbenchCount", (double) info.workbenchCount);
        root.rawset("hasWorkbench", info.hasWorkbench);
        root.rawset("cableCount", (double) rt.cableCount);
        root.rawset("wirelessStationCount", (double) rt.wirelessStationCount);
        root.rawset("hasWirelessStation", info.hasWirelessStation);
        root.rawset("remoteUnloaded", rt.remoteUnloaded);
        root.rawset("wirelessError", rt.wirelessError);
        root.rawset("usingBackupBattery", info.usingBackupBattery);
        root.rawset("hasBackupBattery", info.hasBackupBattery);
        root.rawset("backupBatteryCharge", info.backupBatteryCharge);
        root.rawset("backupBatteryCapMult", info.backupBatteryCapMult);
        root.rawset("backupBatteryName", info.backupBatteryName);
        root.rawset("backupBatteryType", info.backupBatteryType);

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

        if (SN2PerfMonitor.isEnabled()) {
            SN2PerfMonitor.recordDuration("query", System.nanoTime() - startNs);
        }
        return root;
    }
}
