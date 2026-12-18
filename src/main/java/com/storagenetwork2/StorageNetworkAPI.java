package com.storagenetwork2;

import me.zed_0xff.zombie_buddy.Exposer;
import se.krka.kahlua.vm.KahluaTable;
import zombie.Lua.LuaManager;
import zombie.ZomboidFileSystem;
import zombie.characters.IsoGameCharacter;
import zombie.characters.IsoPlayer;
import zombie.entity.components.crafting.recipe.HandcraftLogic;
import zombie.network.GameServer;
import zombie.inventory.InventoryItem;
import zombie.inventory.InventoryItemFactory;
import zombie.inventory.ItemContainer;
import zombie.inventory.types.DrainableComboItem;
import zombie.inventory.types.Food;
import zombie.inventory.types.HandWeapon;
import zombie.inventory.types.InventoryContainer;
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
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Lua-facing bridge exposed as global table {@code StorageNetwork2}.
 */
@Exposer.LuaClass(name = "StorageNetwork2")
public class StorageNetworkAPI {

    private static final String SAVE_FILENAME = "StorageNetwork2.dat";
    private static final NetworkVaultManager VAULTS = new NetworkVaultManager();
    private static final long INVITE_TTL_MS = 5 * 60 * 1000L;

    private static final class PendingInvite {
        final String networkId;
        final String inviterUsername;
        final String inviterName;
        final String targetUsername;
        final long createdAtMs;

        PendingInvite(String networkId, String inviterUsername, String inviterName, String targetUsername, long createdAtMs) {
            this.networkId = networkId;
            this.inviterUsername = inviterUsername;
            this.inviterName = inviterName;
            this.targetUsername = targetUsername;
            this.createdAtMs = createdAtMs;
        }
    }

    private static final Map<String, PendingInvite> PENDING_INVITES = new ConcurrentHashMap<>();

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

    public static boolean isMultiplayerClient() {
        return SN2NetMode.isClient();
    }

    public static boolean isMultiplayerServer() {
        return SN2NetMode.isServer();
    }

    public static boolean ensureSpritesRegistered() {
        return DeviceSpriteRegistry.ensureRegistered();
    }

    public static void syncClientVisualsAtSquare(IsoGridSquare sq, String lightMode, boolean wbPowered) {
        NetworkTopology.syncClientVisualsAtSquare(sq, lightMode, wbPowered);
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
        PENDING_INVITES.clear();
        VAULTS.clear();
        if (SN2NetMode.isClient()) {
            return true;
        }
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
        if (SN2NetMode.isClient()) {
            return true;
        }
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
        if (SN2NetMode.isClient()) {
            return true;
        }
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

    public static boolean toggleDiscoMode(IsoObject terminalObj) {
        return NetworkTopology.toggleDiscoMode(terminalObj, VAULTS);
    }

    public static boolean isDiscoMode(IsoObject terminalObj) {
        return NetworkTopology.isDiscoMode(terminalObj);
    }

    public static boolean hasAnyDiscoActive() {
        return NetworkTopology.hasAnyDiscoActive();
    }

    public static void tickDiscoModes() {
        NetworkTopology.tickDiscoModes(VAULTS);
    }

    public static void clearDiscoModes() {
        NetworkTopology.clearDiscoModes();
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
            double baseNormal = snap.crateCount * SN2SandboxConfig.getCrateCapacity();
            double baseFridge = snap.fridgeCount * SN2SandboxConfig.getFridgeCapacity();
            double mult = VAULTS.getCapacityMultiplier(netId);
            info.baseNormalMaxWeight = baseNormal;
            info.baseFridgeMaxWeight = baseFridge;
            info.capacityMultiplier = mult;
            info.normalMaxWeight = Math.round(baseNormal * mult * 100.0) / 100.0;
            info.fridgeMaxWeight = Math.round(baseFridge * mult * 100.0) / 100.0;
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

    private static ResolvedTarget ensureSpMemberSynced(ResolvedTarget rt, Object target) {
        if (SN2NetMode.isSinglePlayer() && rt != null && rt.valid && !rt.networkId.isEmpty()) {
            IsoPlayer sp = IsoPlayer.getInstance();
            if (sp != null && VAULTS.ensureOwnerOrSyncMember(rt.networkId, sp)) {
                NetworkTopology.invalidateScanCache();
                return resolveTarget(target);
            }
        }
        return rt;
    }

    private static void refreshLoadedNetworkVisuals(String networkId) {
        NetworkTopology.invalidateScanCache();
        if (networkId == null || networkId.isEmpty()) return;
        NetworkVaultManager.NetworkSnapshot snap = VAULTS.getSnapshot(networkId);
        if (snap != null && IsoWorld.instance != null && IsoWorld.instance.getCell() != null) {
            IsoGridSquare sq = IsoWorld.instance.getCell().getGridSquare(snap.tx, snap.ty, snap.tz);
            if (sq != null) {
                NetworkTopology.refreshComponentVisuals(sq, VAULTS);
            }
        }
    }

    public static KahluaTable inspectTerminalState(Object target) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = ensureSpMemberSynced(resolveTarget(target), target);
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
        res.rawset("baseNormalMaxWeight", round2(info.baseNormalMaxWeight));
        res.rawset("fridgeCurrentWeight", round2(fridgeCur));
        res.rawset("fridgeMaxWeight", round2(info.fridgeMaxWeight));
        res.rawset("baseFridgeMaxWeight", round2(info.baseFridgeMaxWeight));
        res.rawset("capacityMultiplier", round2(info.capacityMultiplier));
        res.rawset("memberCount", (double) VAULTS.getMemberCount(netId));
        res.rawset("hasIncinerator", info.hasIncinerator);
        res.rawset("hasWorkbench", info.hasWorkbench);
        res.rawset("isEmpty", isEmpty);
        res.rawset("totalItems", (double) (vault != null ? vault.getTotalItemsAllZones() : 0L));
        return res;
    }

    public static KahluaTable canDepositItem(Object target, String zoneName, InventoryItem item) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = ensureSpMemberSynced(resolveTarget(target), target);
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
     * Returns true when an item cannot be deposited because it is worn clothing, hotbar-attached,
     * or actively held as a normal weapon/bag. Heavy items forced into both hands (e.g. 17kg water
     * dispenser bottles, generators, corpses) remain depositable and are removed from hands on deposit.
     */
    public static boolean isBlockedByEquipment(IsoGameCharacter player, InventoryItem item) {
        if (player == null || item == null) {
            return false;
        }
        if (player.isAttachedItem(item)) {
            return true;
        }
        if (!player.isEquipped(item)) {
            return false;
        }
        if (player.isEquippedClothing(item)) {
            return true;
        }
        if (player.isHandItem(item)) {
            if (item.isForceDropHeavyItem() || item.isRequiresEquippedBothHands()) {
                return false;
            }
            if (!(item instanceof HandWeapon) && !(item instanceof InventoryContainer) && item.getUnequippedWeight() >= 10.0f) {
                return false;
            }
        }
        return true;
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
            ResolvedTarget rt = ensureSpMemberSynced(resolveTarget(target), target);
            if (!rt.valid || container == null || item == null) {
                res.rawset("ok", false);
                res.rawset("reason", !rt.valid && !rt.wirelessError.isEmpty() ? rt.wirelessError : "NULL");
                return res;
            }
            if (isBlockedByEquipment(player, item)) {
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
                    if (player != null && player.isHandItem(item)) {
                        player.removeFromHands(item);
                    }
                    container.Remove(item);
                    container.setDrawDirty(true);
                    IsoWorldInventoryObject wi = item.getWorldItem();
                    if (wi != null) {
                        IsoGridSquare wiSq = wi.getSquare();
                        wi.removeFromWorld();
                        wi.removeFromSquare();
                        if (SN2NetMode.isServer() && wiSq != null) {
                            wiSq.transmitRemoveItemFromSquare(wi);
                        }
                    }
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
            ResolvedTarget rt = ensureSpMemberSynced(resolveTarget(target), target);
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

        ResolvedTarget rt = ensureSpMemberSynced(resolveTarget(target), target);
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
        root.rawset("baseNormalMaxWeight", round2(info.baseNormalMaxWeight));
        root.rawset("fridgeCurrentWeight", round2(qr.fridgeCurrentWeight));
        root.rawset("fridgeMaxWeight", round2(qr.fridgeMaxWeight));
        root.rawset("baseFridgeMaxWeight", round2(info.baseFridgeMaxWeight));
        root.rawset("capacityMultiplier", round2(info.capacityMultiplier));
        root.rawset("memberCount", (double) VAULTS.getMemberCount(netId));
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

    // =========================================================================
    // Multiplayer Server-Authoritative RPC Helpers (Co-op Host / Dedicated Server)
    // =========================================================================

    public static IsoObject serverFindTerminalAt(int x, int y, int z) {
        IsoCell cell = (IsoWorld.instance != null) ? IsoWorld.instance.getCell() : null;
        IsoGridSquare sq = (cell != null) ? cell.getGridSquare(x, y, z) : null;
        if (sq == null) return null;
        List<IsoObject> objs = sq.getObjects();
        if (objs == null) return null;
        for (int i = 0; i < objs.size(); i++) {
            IsoObject obj = objs.get(i);
            if (DeviceSpriteRegistry.TYPE_TERMINAL.equals(NetworkTopology.getDeviceType(obj))) {
                return obj;
            }
        }
        return null;
    }

    private static String serverValidateTargetAccess(IsoPlayer player, Object target) {
        if (player == null) return "NULL";
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid) {
            return !rt.wirelessError.isEmpty() ? rt.wirelessError : "NOT_FOUND";
        }
        if (rt.terminalObj != null && rt.terminalObj.getSquare() != null) {
            IsoGridSquare termSq = rt.terminalObj.getSquare();
            if (!SN2NetMode.canPlayerAccessSquare(player, termSq)) {
                return "SAFEHOUSE_DENIED";
            }
            if (!(target instanceof String)) {
                IsoGridSquare pSq = player.getSquare();
                if (pSq == null || Math.abs(pSq.getZ() - termSq.getZ()) > 0) {
                    return "TOO_FAR";
                }
                double maxDist = SN2SandboxConfig.getTerminalInteractRange() + 1.5;
                double dx = termSq.getX() + 0.5 - pSq.getX();
                double dy = termSq.getY() + 0.5 - pSq.getY();
                if (dx * dx + dy * dy > maxDist * maxDist) {
                    return "TOO_FAR";
                }
            }
        }
        if (!rt.networkId.isEmpty()) {
            if (VAULTS.ensureOwnerOrSyncMember(rt.networkId, player)) {
                refreshLoadedNetworkVisuals(rt.networkId);
                saveIfDirty();
            }
            if (!VAULTS.canPlayerOperate(rt.networkId, player)) {
                return "NOT_MEMBER";
            }
        }
        return "OK";
    }

    private static InventoryItem serverResolveWorldOrPlayerItem(
            IsoPlayer player,
            int itemId,
            int contX,
            int contY,
            int contZ,
            int contObjIdx,
            int contIdx
    ) {
        if (player == null || itemId < 0) return null;
        if (contObjIdx < 0) {
            ItemContainer inv = player.getInventory();
            return (inv != null) ? inv.getItemWithIDRecursiv(itemId) : null;
        }
        IsoCell cell = (IsoWorld.instance != null) ? IsoWorld.instance.getCell() : null;
        IsoGridSquare sq = (cell != null) ? cell.getGridSquare(contX, contY, contZ) : null;
        if (sq == null || !SN2NetMode.canPlayerAccessSquare(player, sq)) {
            return null;
        }
        IsoGridSquare pSq = player.getSquare();
        if (pSq != null) {
            double dx = sq.getX() + 0.5 - pSq.getX();
            double dy = sq.getY() + 0.5 - pSq.getY();
            if (Math.abs(pSq.getZ() - sq.getZ()) > 0 || (dx * dx + dy * dy) > 25.0) {
                return null;
            }
        }
        List<IsoObject> objs = sq.getObjects();
        if (objs == null || contObjIdx < 0 || contObjIdx >= objs.size()) {
            return null;
        }
        IsoObject obj = objs.get(contObjIdx);
        if (obj == null) return null;
        ItemContainer container = (contIdx >= 0) ? obj.getContainerByIndex(contIdx) : obj.getContainer();
        if (container == null) {
            container = obj.getContainer();
        }
        return (container != null) ? container.getItemWithIDRecursiv(itemId) : null;
    }

    private static void serverDrainTransferBatteries(IsoPlayer player, Object target, int wirelessItemId, double weightKg) {
        if (weightKg <= 0.0) return;
        if (wirelessItemId >= 0 && player != null && player.getInventory() != null) {
            InventoryItem wItem = player.getInventory().getItemWithIDRecursiv(wirelessItemId);
            if (wItem != null) {
                drainWirelessBattery(wItem, weightKg);
                if (SN2NetMode.isServer()) {
                    GameServer.sendItemStats(wItem);
                }
            }
        }
        KahluaTable bRes = drainTerminalBackupBattery(target, weightKg);
        if (SN2NetMode.isServer() && bRes != null) {
            Object drained = bRes.rawget("drained");
            if (drained instanceof Number n && n.doubleValue() > 0.0) {
                IsoObject termObj = resolveTerminalObjectOnly(target);
                if (termObj != null) {
                    termObj.transmitModData();
                }
            }
        }
    }

    public static KahluaTable serverDepositByItemId(
            IsoPlayer player,
            Object target,
            String zoneName,
            int itemId,
            int contX,
            int contY,
            int contZ,
            int contObjIdx,
            int contIdx,
            int wirelessItemId
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        String access = serverValidateTargetAccess(player, target);
        if (!"OK".equals(access)) {
            res.rawset("ok", false);
            res.rawset("reason", access);
            return res;
        }
        if (wirelessItemId >= 0) {
            if (!SN2SandboxConfig.isWirelessEnabled()) {
                res.rawset("ok", false);
                res.rawset("reason", "WIRELESS_DISABLED");
                return res;
            }
            InventoryItem wItem = (player.getInventory() != null)
                    ? player.getInventory().getItemWithIDRecursiv(wirelessItemId)
                    : null;
            if (wItem == null || getWirelessBatteryLevel(wItem) <= 0.0001) {
                res.rawset("ok", false);
                res.rawset("reason", "WIRELESS_BATTERY_EMPTY");
                return res;
            }
        }

        InventoryItem item = serverResolveWorldOrPlayerItem(player, itemId, contX, contY, contZ, contObjIdx, contIdx);
        if (item == null || item.getContainer() == null) {
            res.rawset("ok", false);
            res.rawset("reason", "ITEM_MISSING");
            return res;
        }
        ItemContainer srcCont = item.getContainer();
        KahluaTable out = depositItem(target, player, srcCont, item, zoneName);
        if (Boolean.TRUE.equals(out.rawget("ok"))) {
            if (SN2NetMode.isServer()) {
                GameServer.sendRemoveItemFromContainer(srcCont, item);
            }
            Object wObj = out.rawget("itemWeight");
            double itemW = (wObj instanceof Number n) ? n.doubleValue() : 0.0;
            serverDrainTransferBatteries(player, target, wirelessItemId, itemW);
            saveIfDirty();
            ResolvedTarget rt = resolveTarget(target);
            out.rawset("networkId", rt.networkId);
        }
        return out;
    }

    public static KahluaTable serverWithdrawToPlayer(
            IsoPlayer player,
            Object target,
            String zoneName,
            String bucketKey,
            int count,
            int wirelessItemId
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        String access = serverValidateTargetAccess(player, target);
        if (!"OK".equals(access) || player == null || player.getInventory() == null) {
            res.rawset("withdrawn", 0.0);
            res.rawset("remaining", 0.0);
            res.rawset("blockedReason", !"OK".equals(access) ? access : "INVALID");
            return res;
        }
        if (wirelessItemId >= 0) {
            if (!SN2SandboxConfig.isWirelessEnabled()) {
                res.rawset("withdrawn", 0.0);
                res.rawset("remaining", 0.0);
                res.rawset("blockedReason", "WIRELESS_DISABLED");
                return res;
            }
            InventoryItem wItem = player.getInventory().getItemWithIDRecursiv(wirelessItemId);
            if (wItem == null || getWirelessBatteryLevel(wItem) <= 0.0001) {
                res.rawset("withdrawn", 0.0);
                res.rawset("remaining", 0.0);
                res.rawset("blockedReason", "WIRELESS_BATTERY_EMPTY");
                return res;
            }
        }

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

        ItemContainer inv = player.getInventory();
        List<InventoryItem> items = vault.withdrawItems(zoneId, bucketKey, count, inv, coolingActive);
        if (!items.isEmpty()) {
            if (SN2NetMode.isServer()) {
                GameServer.sendAddItemsToContainer(inv, new ArrayList<>(items));
            }
            serverDrainTransferBatteries(player, target, wirelessItemId, unitW * items.size());
            saveIfDirty();
        }
        double maxW = (zoneId == StorageVault.ZONE_FRIDGE) ? info.fridgeMaxWeight : info.normalMaxWeight;
        res.rawset("networkId", rt.networkId);
        res.rawset("withdrawn", (double) items.size());
        res.rawset("withdrawnWeight", round2(unitW * items.size()));
        res.rawset("remaining", (double) vault.getEntryCount(zoneId, bucketKey));
        res.rawset("currentWeight", round2(vault.getCurrentWeight(zoneId)));
        res.rawset("maxWeight", round2(maxW));
        res.rawset("overloaded", vault.isOverloaded(info.normalMaxWeight, info.fridgeMaxWeight));
        return res;
    }

    public static KahluaTable serverDeleteItems(
            IsoPlayer player,
            Object target,
            String zoneName,
            String bucketKey,
            int count
    ) {
        String access = serverValidateTargetAccess(player, target);
        if (!"OK".equals(access)) {
            KahluaTable res = LuaManager.platform.newTable();
            res.rawset("deleted", 0.0);
            res.rawset("remaining", 0.0);
            res.rawset("reason", access);
            return res;
        }
        KahluaTable out = deleteItems(target, zoneName, bucketKey, count);
        ResolvedTarget rt = resolveTarget(target);
        out.rawset("networkId", rt.networkId);
        return out;
    }

    public static KahluaTable serverInstallBattery(IsoPlayer player, int tx, int ty, int tz, int batteryItemId) {
        KahluaTable res = LuaManager.platform.newTable();
        IsoObject termObj = serverFindTerminalAt(tx, ty, tz);
        if (player == null || termObj == null || termObj.getSquare() == null || player.getInventory() == null) {
            res.rawset("ok", false);
            res.rawset("reason", "INVALID");
            return res;
        }
        if (!SN2NetMode.canPlayerAccessSquare(player, termObj.getSquare())) {
            res.rawset("ok", false);
            res.rawset("reason", "SAFEHOUSE_DENIED");
            return res;
        }
        String netId = NetworkTopology.ensureTerminalIdentity(termObj, VAULTS);
        if (VAULTS.ensureOwnerOrSyncMember(netId, player)) {
            refreshLoadedNetworkVisuals(netId);
            saveIfDirty();
        }
        if (!VAULTS.canPlayerOperate(netId, player)) {
            res.rawset("ok", false);
            res.rawset("reason", "NOT_MEMBER");
            return res;
        }
        InventoryItem batItem = player.getInventory().getItemWithIDRecursiv(batteryItemId);
        if (batItem == null || batItem.getContainer() == null) {
            res.rawset("ok", false);
            res.rawset("reason", "ITEM_MISSING");
            return res;
        }
        ItemContainer srcCont = batItem.getContainer();
        KahluaTable out = installTerminalBattery(termObj, batItem);
        if (Boolean.TRUE.equals(out.rawget("ok")) && SN2NetMode.isServer()) {
            GameServer.sendRemoveItemFromContainer(srcCont, batItem);
            termObj.transmitModData();
        }
        return out;
    }

    public static KahluaTable serverRemoveBattery(IsoPlayer player, int tx, int ty, int tz) {
        KahluaTable res = LuaManager.platform.newTable();
        IsoObject termObj = serverFindTerminalAt(tx, ty, tz);
        if (player == null || termObj == null || termObj.getSquare() == null || player.getInventory() == null) {
            res.rawset("ok", false);
            res.rawset("reason", "INVALID");
            return res;
        }
        if (!SN2NetMode.canPlayerAccessSquare(player, termObj.getSquare())) {
            res.rawset("ok", false);
            res.rawset("reason", "SAFEHOUSE_DENIED");
            return res;
        }
        String netId = NetworkTopology.ensureTerminalIdentity(termObj, VAULTS);
        if (VAULTS.ensureOwnerOrSyncMember(netId, player)) {
            refreshLoadedNetworkVisuals(netId);
            saveIfDirty();
        }
        if (!VAULTS.canPlayerOperate(netId, player)) {
            res.rawset("ok", false);
            res.rawset("reason", "NOT_MEMBER");
            return res;
        }
        ItemContainer inv = player.getInventory();
        int before = inv.getItems().size();
        KahluaTable out = removeTerminalBattery(termObj, inv);
        if (Boolean.TRUE.equals(out.rawget("ok")) && SN2NetMode.isServer()) {
            if (inv.getItems().size() > before) {
                InventoryItem added = inv.getItems().get(inv.getItems().size() - 1);
                if (added != null) {
                    GameServer.sendAddItemToContainer(inv, added);
                }
            }
            termObj.transmitModData();
        }
        return out;
    }

    public static KahluaTable serverBindWireless(IsoPlayer player, int tx, int ty, int tz, int wirelessItemId) {
        KahluaTable res = LuaManager.platform.newTable();
        IsoObject termObj = serverFindTerminalAt(tx, ty, tz);
        if (player == null || termObj == null || termObj.getSquare() == null || player.getInventory() == null) {
            res.rawset("ok", false);
            res.rawset("reason", termObj == null ? "TERM_NOT_FOUND" : "INVALID_PLAYER");
            return res;
        }
        if (!SN2NetMode.canPlayerAccessSquare(player, termObj.getSquare())) {
            res.rawset("ok", false);
            res.rawset("reason", "SAFEHOUSE_DENIED");
            return res;
        }
        String netId = NetworkTopology.ensureTerminalIdentity(termObj, VAULTS);
        if (VAULTS.ensureOwnerOrSyncMember(netId, player)) {
            refreshLoadedNetworkVisuals(netId);
            saveIfDirty();
        }
        if (!VAULTS.canPlayerOperate(netId, player)) {
            res.rawset("ok", false);
            res.rawset("reason", "NOT_MEMBER");
            return res;
        }
        InventoryItem wItem = player.getInventory().getItemWithIDRecursiv(wirelessItemId);
        if (wItem == null) {
            ArrayList<InventoryItem> allWireless = player.getInventory().getAllTypeRecurse("StorageNetwork2.SmartWirelessTerminal");
            if (allWireless != null && !allWireless.isEmpty()) {
                for (InventoryItem cand : allWireless) {
                    if (cand == null) continue;
                    KahluaTable cmd = cand.getModData();
                    Object existingNet = (cmd != null) ? cmd.rawget("sn2NetworkId") : null;
                    if (existingNet == null || existingNet.toString().isEmpty()) {
                        wItem = cand;
                        break;
                    }
                }
                if (wItem == null) {
                    wItem = allWireless.get(0);
                }
            }
        }
        if (wItem == null) {
            res.rawset("ok", false);
            res.rawset("reason", "ITEM_NOT_FOUND");
            return res;
        }
        KahluaTable out = bindWirelessTerminal(termObj, wItem);
        if (Boolean.TRUE.equals(out.rawget("ok")) && SN2NetMode.isServer()) {
            termObj.transmitModData();
            GameServer.sendItemStats(wItem);
        }
        return out;
    }

    public static KahluaTable serverRefreshNetworkAt(int x, int y, int z) {
        KahluaTable res = LuaManager.platform.newTable();
        IsoCell cell = (IsoWorld.instance != null) ? IsoWorld.instance.getCell() : null;
        IsoGridSquare sq = (cell != null) ? cell.getGridSquare(x, y, z) : null;
        if (sq == null) {
            res.rawset("ok", false);
            return res;
        }
        NetworkTopology.refreshNeighborhood(sq, VAULTS);
        NetworkTopology.TopologyInfo info = NetworkTopology.scanFromSquare(sq, VAULTS);
        String lightMode = NetworkTopology.resolveSteadyLightMode(info, VAULTS);
        boolean wbPowered = !info.terminals.isEmpty()
                ? info.powered
                : (!SN2SandboxConfig.isPowerRequired() || NetworkTopology.squareHasPower(sq));

        res.rawset("ok", true);
        res.rawset("x", (double) x);
        res.rawset("y", (double) y);
        res.rawset("z", (double) z);
        res.rawset("lightMode", lightMode);
        res.rawset("wbPowered", wbPowered);
        res.rawset("networkId", info.hostNetworkId != null ? info.hostNetworkId : "");
        return res;
    }

    // =========================================================================
    // Network Membership & Organized/Disorganized Trait Multiplier APIs
    // =========================================================================

    public static IsoPlayer serverFindOnlinePlayerByUsername(String username) {
        if (username == null || username.trim().isEmpty()) {
            return null;
        }
        String target = username.trim();
        try {
            List<IsoPlayer> players = GameServer.getPlayers();
            if (players != null) {
                for (IsoPlayer p : players) {
                    if (p != null && target.equals(NetworkVaultManager.resolvePlayerKey(p))) {
                        return p;
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    public static boolean registerTerminalCreator(IsoObject terminalObj, IsoGameCharacter player) {
        if (terminalObj == null || player == null || SN2NetMode.isClient()) {
            return false;
        }
        String netId = NetworkTopology.ensureTerminalIdentity(terminalObj, VAULTS);
        if (netId == null || netId.isEmpty()) {
            return false;
        }
        boolean changed = VAULTS.ensureOwnerOrSyncMember(netId, player);
        if (changed) {
            refreshLoadedNetworkVisuals(netId);
            saveIfDirty();
        }
        return changed;
    }

    public static KahluaTable syncPlayerTraits(IsoGameCharacter player) {
        KahluaTable res = LuaManager.platform.newTable();
        if (player == null || SN2NetMode.isClient()) {
            res.rawset("changed", false);
            res.rawset("count", 0.0);
            return res;
        }
        List<String> changedIds = VAULTS.syncPlayerAcrossAllNetworks(player);
        KahluaTable networks = LuaManager.platform.newTable();
        int idx = 1;
        for (String netId : changedIds) {
            refreshLoadedNetworkVisuals(netId);
            NetworkVaultManager.NetworkSnapshot snap = VAULTS.getSnapshot(netId);
            KahluaTable row = LuaManager.platform.newTable();
            row.rawset("networkId", netId);
            if (snap != null) {
                row.rawset("tx", (double) snap.tx);
                row.rawset("ty", (double) snap.ty);
                row.rawset("tz", (double) snap.tz);
            }
            networks.rawset(idx++, row);
        }
        if (!changedIds.isEmpty()) {
            saveIfDirty();
        }
        res.rawset("changed", !changedIds.isEmpty());
        res.rawset("count", (double) changedIds.size());
        res.rawset("networks", networks);
        return res;
    }

    public static boolean canPlayerOperateTarget(Object target, IsoGameCharacter player) {
        if (SN2NetMode.isSinglePlayer()) {
            return true;
        }
        if (player == null) {
            return false;
        }
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || rt.networkId.isEmpty()) {
            return true; // Let downstream query/inspect return standard error
        }
        if (VAULTS.ensureOwnerOrSyncMember(rt.networkId, player)) {
            refreshLoadedNetworkVisuals(rt.networkId);
            saveIfDirty();
        }
        return VAULTS.canPlayerOperate(rt.networkId, player);
    }

    private static void attachSnapshotCoords(String networkId, KahluaTable table) {
        NetworkVaultManager.NetworkSnapshot snap = VAULTS.getSnapshot(networkId);
        if (snap != null) {
            table.rawset("tx", (double) snap.tx);
            table.rawset("ty", (double) snap.ty);
            table.rawset("tz", (double) snap.tz);
        }
    }

    public static KahluaTable getMemberInfo(Object target, IsoGameCharacter viewer) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = ensureSpMemberSynced(resolveTarget(target), target);
        if (!rt.valid || rt.networkId.isEmpty()) {
            res.rawset("ok", false);
            res.rawset("reason", !rt.wirelessError.isEmpty() ? rt.wirelessError : "NOT_FOUND");
            return res;
        }
        String netId = rt.networkId;
        if (viewer != null && VAULTS.ensureOwnerOrSyncMember(netId, viewer)) {
            refreshLoadedNetworkVisuals(netId);
            saveIfDirty();
            rt = resolveTarget(target);
        }

        boolean isMember = VAULTS.canPlayerOperate(netId, viewer);
        boolean isAdmin = VAULTS.isNetworkAdmin(netId, viewer);
        if (!isMember) {
            res.rawset("ok", false);
            res.rawset("reason", "NOT_MEMBER");
            return res;
        }

        NetworkVaultManager.NetworkMembership m = VAULTS.getMembership(netId);
        String adminUser = (m != null) ? m.adminUsername : "";
        String adminDisp = adminUser;
        if (m != null && !adminUser.isEmpty()) {
            NetworkVaultManager.MemberRecord adminRec = m.members.get(adminUser);
            if (adminRec != null && !adminRec.displayName.isEmpty()) {
                adminDisp = adminRec.displayName;
            }
        }
        res.rawset("ok", true);
        res.rawset("networkId", netId);
        res.rawset("adminUsername", adminUser);
        res.rawset("adminDisplayName", adminDisp);
        res.rawset("isAdmin", isAdmin);
        res.rawset("isMember", isMember);
        res.rawset("isSinglePlayer", SN2NetMode.isSinglePlayer());
        res.rawset("capacityMultiplier", round2(VAULTS.getCapacityMultiplier(netId)));
        res.rawset("memberCount", (double) VAULTS.getMemberCount(netId));

        KahluaTable membersTable = LuaManager.platform.newTable();
        int idx = 1;
        if (m != null) {
            for (NetworkVaultManager.MemberRecord rec : m.members.values()) {
                KahluaTable row = LuaManager.platform.newTable();
                row.rawset("username", rec.username);
                row.rawset("displayName", rec.displayName);
                row.rawset("traitState", (double) rec.traitState);
                row.rawset("isAdmin", rec.username.equals(m.adminUsername));
                membersTable.rawset(idx++, row);
            }
        }
        res.rawset("members", membersTable);

        KahluaTable candidates = LuaManager.platform.newTable();
        int cIdx = 1;
        if (SN2NetMode.isServer()) {
            try {
                List<IsoPlayer> players = GameServer.getPlayers();
                if (players != null) {
                    for (IsoPlayer p : players) {
                        if (p == null) continue;
                        String u = NetworkVaultManager.resolvePlayerKey(p);
                        if (m != null && m.members.containsKey(u)) continue;
                        KahluaTable cRow = LuaManager.platform.newTable();
                        cRow.rawset("username", u);
                        cRow.rawset("displayName", NetworkVaultManager.resolvePlayerDisplayName(p));
                        cRow.rawset("traitState", (double) NetworkVaultManager.readPlayerTraitState(p));
                        candidates.rawset(cIdx++, cRow);
                    }
                }
            } catch (Throwable ignored) {
            }
        }
        res.rawset("onlineCandidates", candidates);
        return res;
    }

    public static KahluaTable inviteMember(Object target, IsoGameCharacter actor, String targetUsername) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || rt.networkId.isEmpty() || actor == null) {
            res.rawset("ok", false);
            res.rawset("reason", "INVALID");
            return res;
        }
        String netId = rt.networkId;
        VAULTS.ensureOwnerOrSyncMember(netId, actor);
        if (!VAULTS.isNetworkAdmin(netId, actor)) {
            res.rawset("ok", false);
            res.rawset("reason", "NOT_ADMIN");
            return res;
        }
        if (targetUsername == null || targetUsername.trim().isEmpty()) {
            res.rawset("ok", false);
            res.rawset("reason", "INVALID");
            return res;
        }
        String cleanTarget = targetUsername.trim();
        NetworkVaultManager.NetworkMembership m = VAULTS.getMembership(netId);
        if (m != null && m.members.containsKey(cleanTarget)) {
            res.rawset("ok", false);
            res.rawset("reason", "ALREADY_MEMBER");
            return res;
        }
        IsoPlayer targetPlayer = serverFindOnlinePlayerByUsername(cleanTarget);
        if (targetPlayer == null) {
            res.rawset("ok", false);
            res.rawset("reason", "PLAYER_OFFLINE");
            return res;
        }
        long now = System.currentTimeMillis();
        PENDING_INVITES.entrySet().removeIf(e -> (now - e.getValue().createdAtMs) > INVITE_TTL_MS);

        String invKey = netId + "|" + cleanTarget;
        String inviterUser = NetworkVaultManager.resolvePlayerKey(actor);
        String inviterDisp = NetworkVaultManager.resolvePlayerDisplayName(actor);
        PENDING_INVITES.put(invKey, new PendingInvite(netId, inviterUser, inviterDisp, cleanTarget, now));

        res.rawset("ok", true);
        res.rawset("networkId", netId);
        res.rawset("inviterName", inviterDisp);
        res.rawset("targetUsername", cleanTarget);
        res.rawset("targetDisplayName", NetworkVaultManager.resolvePlayerDisplayName(targetPlayer));
        return res;
    }

    public static KahluaTable respondMemberInvite(IsoGameCharacter invitee, String networkId, boolean accept) {
        KahluaTable res = LuaManager.platform.newTable();
        if (invitee == null || networkId == null || networkId.isEmpty()) {
            res.rawset("ok", false);
            res.rawset("reason", "INVALID");
            return res;
        }
        String key = networkId + "|" + NetworkVaultManager.resolvePlayerKey(invitee);
        PendingInvite inv = PENDING_INVITES.remove(key);
        long now = System.currentTimeMillis();
        if (inv == null || (now - inv.createdAtMs) > INVITE_TTL_MS) {
            res.rawset("ok", false);
            res.rawset("reason", "INVITE_EXPIRED");
            return res;
        }
        res.rawset("ok", true);
        res.rawset("accepted", accept);
        res.rawset("networkId", networkId);
        res.rawset("memberName", NetworkVaultManager.resolvePlayerDisplayName(invitee));
        if (accept) {
            VAULTS.addMember(networkId, invitee);
            refreshLoadedNetworkVisuals(networkId);
            saveIfDirty();
            attachSnapshotCoords(networkId, res);
        }
        return res;
    }

    public static KahluaTable kickMember(Object target, IsoGameCharacter actor, String targetUsername) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || rt.networkId.isEmpty() || actor == null) {
            res.rawset("ok", false);
            res.rawset("reason", "INVALID");
            return res;
        }
        String netId = rt.networkId;
        if (!VAULTS.isNetworkAdmin(netId, actor)) {
            res.rawset("ok", false);
            res.rawset("reason", "NOT_ADMIN");
            return res;
        }
        String outcome = VAULTS.removeMember(netId, targetUsername != null ? targetUsername.trim() : "");
        boolean ok = "OK".equals(outcome);
        res.rawset("ok", ok);
        res.rawset("reason", outcome);
        res.rawset("networkId", netId);
        res.rawset("targetUsername", targetUsername != null ? targetUsername.trim() : "");
        if (ok) {
            refreshLoadedNetworkVisuals(netId);
            saveIfDirty();
            attachSnapshotCoords(netId, res);
        }
        return res;
    }

    public static KahluaTable leaveNetwork(Object target, IsoGameCharacter actor) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || rt.networkId.isEmpty() || actor == null) {
            res.rawset("ok", false);
            res.rawset("reason", "INVALID");
            return res;
        }
        String netId = rt.networkId;
        String outcome = VAULTS.removeMember(netId, NetworkVaultManager.resolvePlayerKey(actor));
        boolean ok = "OK".equals(outcome);
        res.rawset("ok", ok);
        res.rawset("reason", outcome);
        res.rawset("networkId", netId);
        if (ok) {
            refreshLoadedNetworkVisuals(netId);
            saveIfDirty();
            attachSnapshotCoords(netId, res);
        }
        return res;
    }

    public static KahluaTable transferAdmin(Object target, IsoGameCharacter actor, String targetUsername) {
        KahluaTable res = LuaManager.platform.newTable();
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid || rt.networkId.isEmpty() || actor == null) {
            res.rawset("ok", false);
            res.rawset("reason", "INVALID");
            return res;
        }
        String netId = rt.networkId;
        if (!VAULTS.isNetworkAdmin(netId, actor)) {
            res.rawset("ok", false);
            res.rawset("reason", "NOT_ADMIN");
            return res;
        }
        String cleanTarget = targetUsername != null ? targetUsername.trim() : "";
        String outcome = VAULTS.transferAdmin(netId, cleanTarget);
        boolean ok = "OK".equals(outcome);
        res.rawset("ok", ok);
        res.rawset("reason", outcome);
        res.rawset("networkId", netId);
        res.rawset("newAdmin", cleanTarget);
        if (ok) {
            saveIfDirty();
        }
        return res;
    }

    // =========================================================================
    // Multiplayer Server-Authoritative Crafting & Workbench RPC Helpers
    // =========================================================================

    private static List<ItemContainer> serverCollectNearbyContainers(IsoPlayer player) {
        List<ItemContainer> out = new ArrayList<>();
        Set<ItemContainer> seen = new HashSet<>();
        if (player == null) {
            return out;
        }
        ItemContainer mainInv = player.getInventory();
        if (mainInv != null) {
            if (seen.add(mainInv)) {
                out.add(mainInv);
            }
            List<InventoryItem> items = mainInv.getItems();
            if (items != null) {
                for (int i = 0; i < items.size(); i++) {
                    InventoryItem it = items.get(i);
                    if (it instanceof InventoryContainer bag && bag.getItemContainer() != null) {
                        ItemContainer inner = bag.getItemContainer();
                        if (seen.add(inner)) {
                            out.add(inner);
                        }
                    }
                }
            }
        }
        IsoGridSquare pSq = player.getSquare();
        IsoCell cell = (IsoWorld.instance != null) ? IsoWorld.instance.getCell() : null;
        if (pSq != null && cell != null) {
            int px = pSq.getX();
            int py = pSq.getY();
            int pz = pSq.getZ();
            for (int dx = -1; dx <= 1; dx++) {
                for (int dy = -1; dy <= 1; dy++) {
                    IsoGridSquare sq = cell.getGridSquare(px + dx, py + dy, pz);
                    if (sq == null || sq.getObjects() == null) continue;
                    List<IsoObject> objs = sq.getObjects();
                    for (int oi = 0; oi < objs.size(); oi++) {
                        IsoObject obj = objs.get(oi);
                        if (obj == null) continue;
                        int cntCount = obj.getContainerCount();
                        for (int ci = 0; ci < cntCount; ci++) {
                            ItemContainer cont = obj.getContainerByIndex(ci);
                            if (cont != null && seen.add(cont)) {
                                out.add(cont);
                            }
                        }
                        if (cntCount == 0 && obj.getContainer() != null && seen.add(obj.getContainer())) {
                            out.add(obj.getContainer());
                        }
                    }
                }
            }
        }
        return out;
    }

    public static KahluaTable serverCollectNearbyContainersTable(IsoPlayer player) {
        KahluaTable tbl = LuaManager.platform.newTable();
        List<ItemContainer> list = serverCollectNearbyContainers(player);
        int idx = 1;
        for (ItemContainer c : list) {
            tbl.rawset(idx++, c);
        }
        return tbl;
    }

    public static KahluaTable serverQueryCraftRecipes(
            IsoPlayer player,
            Object target,
            String searchText,
            String categoryFilter,
            boolean onlyCraftable
    ) {
        String access = serverValidateTargetAccess(player, target);
        if (!"OK".equals(access)) {
            KahluaTable err = LuaManager.platform.newTable();
            err.rawset("ok", false);
            err.rawset("reason", access);
            err.rawset("recipes", LuaManager.platform.newTable());
            err.rawset("categories", LuaManager.platform.newTable());
            return err;
        }
        KahluaTable res = queryCraftRecipes(
                target,
                player,
                serverCollectNearbyContainersTable(player),
                searchText,
                categoryFilter,
                onlyCraftable
        );
        ResolvedTarget rt = resolveTarget(target);
        res.rawset("ok", true);
        res.rawset("networkId", rt.networkId);
        return res;
    }

    public static KahluaTable serverGetCraftRecipeDetail(
            IsoPlayer player,
            Object target,
            String recipeName,
            KahluaTable preferredTypes
    ) {
        String access = serverValidateTargetAccess(player, target);
        if (!"OK".equals(access)) {
            KahluaTable err = LuaManager.platform.newTable();
            err.rawset("ok", false);
            err.rawset("found", false);
            err.rawset("reason", access);
            return err;
        }
        KahluaTable res = getCraftRecipeDetail(
                target,
                player,
                serverCollectNearbyContainersTable(player),
                recipeName,
                preferredTypes
        );
        ResolvedTarget rt = resolveTarget(target);
        res.rawset("ok", true);
        res.rawset("networkId", rt.networkId);
        return res;
    }

    public static KahluaTable serverCraftPrepare(
            IsoPlayer player,
            Object target,
            String recipeName,
            KahluaTable preferredTypes,
            int wirelessItemId,
            boolean sendItemsToClient
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        String access = serverValidateTargetAccess(player, target);
        if (!"OK".equals(access) || player == null || player.getInventory() == null) {
            res.rawset("ok", false);
            res.rawset("reason", !"OK".equals(access) ? access : "INVALID");
            return res;
        }
        if (wirelessItemId >= 0) {
            if (!SN2SandboxConfig.isWirelessEnabled()) {
                res.rawset("ok", false);
                res.rawset("reason", "WIRELESS_DISABLED");
                return res;
            }
            InventoryItem wItem = player.getInventory().getItemWithIDRecursiv(wirelessItemId);
            if (wItem == null || getWirelessBatteryLevel(wItem) <= 0.0001) {
                res.rawset("ok", false);
                res.rawset("reason", "WIRELESS_BATTERY_EMPTY");
                return res;
            }
        }

        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid) {
            res.rawset("ok", false);
            res.rawset("reason", !rt.wirelessError.isEmpty() ? rt.wirelessError : "INVALID");
            return res;
        }

        KahluaTable realTbl = serverCollectNearbyContainersTable(player);
        KahluaTable plan = planCraftStep(target, player, realTbl, recipeName, preferredTypes);
        if (plan == null || !Boolean.TRUE.equals(plan.rawget("ok"))) {
            if (plan != null) return plan;
            res.rawset("ok", false);
            res.rawset("reason", "MISSING_INPUTS");
            return res;
        }

        StorageVault vault = VAULTS.getOrCreate(rt.networkId);
        boolean coolingActive = rt.fridgeCount > 0;
        ItemContainer inv = player.getInventory();
        ArrayList<InventoryItem> allWithdrawn = new ArrayList<>();
        KahluaTable borrowedItems = LuaManager.platform.newTable();
        int borrowIdx = 1;
        double totalWeight = 0.0;

        Object withdrawsObj = plan.rawget("withdraws");
        if (withdrawsObj instanceof KahluaTable withdrawsTbl) {
            int i = 1;
            while (true) {
                Object rowObj = withdrawsTbl.rawget(i);
                if (!(rowObj instanceof KahluaTable row)) break;
                String zoneStr = String.valueOf(row.rawget("zone"));
                String key = String.valueOf(row.rawget("key"));
                Object cntObj = row.rawget("count");
                int reqCount = (cntObj instanceof Number n) ? n.intValue() : 0;
                boolean isKeep = Boolean.TRUE.equals(row.rawget("isKeep"));
                if (reqCount > 0 && key != null && !key.isEmpty()) {
                    int zoneId = StorageVault.parseZone(zoneStr);
                    StorageEntry meta = vault.getEntrySnapshotInfo(zoneId, key);
                    double unitW = (meta != null) ? meta.unitWeight : 0.0;
                    List<InventoryItem> pulled = vault.withdrawItems(zoneId, key, reqCount, inv, coolingActive);
                    if (!pulled.isEmpty()) {
                        totalWeight += unitW * pulled.size();
                        allWithdrawn.addAll(pulled);
                        if (isKeep) {
                            for (InventoryItem wItem : pulled) {
                                KahluaTable bRow = LuaManager.platform.newTable();
                                bRow.rawset("itemId", (double) wItem.getID());
                                bRow.rawset("sourceZone", zoneStr);
                                borrowedItems.rawset(borrowIdx++, bRow);
                            }
                        }
                    }
                }
                i++;
            }
        }

        if (sendItemsToClient && SN2NetMode.isServer() && !allWithdrawn.isEmpty()) {
            GameServer.sendAddItemsToContainer(inv, allWithdrawn);
        }
        if (totalWeight > 0.0) {
            serverDrainTransferBatteries(player, target, wirelessItemId, totalWeight);
        }
        if (!allWithdrawn.isEmpty() || totalWeight > 0.0) {
            saveIfDirty();
        }

        res.rawset("ok", true);
        res.rawset("networkId", rt.networkId);
        res.rawset("totalToWithdraw", (double) allWithdrawn.size());
        res.rawset("withdrawnWeight", round2(totalWeight));
        res.rawset("borrowedItems", borrowedItems);
        attachSnapshotCoords(rt.networkId, res);
        return res;
    }

    public static KahluaTable serverCraftDepositOutputs(
            IsoPlayer player,
            Object target,
            KahluaTable itemIds,
            int wirelessItemId
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        String access = serverValidateTargetAccess(player, target);
        if (!"OK".equals(access) || player == null || player.getInventory() == null) {
            res.rawset("ok", false);
            res.rawset("deposited", 0.0);
            res.rawset("reason", !"OK".equals(access) ? access : "INVALID");
            return res;
        }
        int deposited = 0;
        double depWeight = 0.0;
        ItemContainer inv = player.getInventory();
        if (itemIds != null) {
            int i = 1;
            while (true) {
                Object idObj = itemIds.rawget(i);
                if (!(idObj instanceof Number n)) break;
                int itemId = n.intValue();
                InventoryItem item = inv.getItemWithIDRecursiv(itemId);
                if (item != null) {
                    ItemContainer srcCont = item.getContainer();
                    KahluaTable dRes = depositCraftOutput(target, player, item);
                    if (Boolean.TRUE.equals(dRes.rawget("ok"))) {
                        deposited++;
                        Object wObj = dRes.rawget("itemWeight");
                        if (wObj instanceof Number wn) depWeight += wn.doubleValue();
                        if (SN2NetMode.isServer() && srcCont != null) {
                            GameServer.sendRemoveItemFromContainer(srcCont, item);
                        }
                    }
                }
                i++;
            }
        }
        if (depWeight > 0.0) {
            serverDrainTransferBatteries(player, target, wirelessItemId, depWeight);
            saveIfDirty();
        }
        ResolvedTarget rt = resolveTarget(target);
        res.rawset("ok", true);
        res.rawset("deposited", (double) deposited);
        res.rawset("depositedWeight", round2(depWeight));
        res.rawset("networkId", rt.networkId);
        attachSnapshotCoords(rt.networkId, res);
        return res;
    }

    public static KahluaTable serverCraftReturnTools(
            IsoPlayer player,
            Object target,
            KahluaTable entries,
            boolean syncClientRemove
    ) {
        KahluaTable res = LuaManager.platform.newTable();
        if (player == null || player.getInventory() == null) {
            res.rawset("ok", false);
            res.rawset("returned", 0.0);
            return res;
        }
        ResolvedTarget rt = resolveTarget(target);
        if (!rt.valid) {
            res.rawset("ok", false);
            res.rawset("returned", 0.0);
            return res;
        }
        int returned = 0;
        ItemContainer inv = player.getInventory();
        if (entries != null) {
            int i = 1;
            while (true) {
                Object rowObj = entries.rawget(i);
                if (!(rowObj instanceof KahluaTable row)) break;
                Object idObj = row.rawget("itemId");
                String zone = String.valueOf(row.rawget("sourceZone"));
                if (idObj instanceof Number n) {
                    InventoryItem item = inv.getItemWithIDRecursiv(n.intValue());
                    if (item != null) {
                        ItemContainer srcCont = item.getContainer();
                        KahluaTable rRes = returnCraftToolToZone(target, player, item, zone);
                        if (Boolean.TRUE.equals(rRes.rawget("ok"))) {
                            returned++;
                            if (syncClientRemove && SN2NetMode.isServer() && srcCont != null) {
                                GameServer.sendRemoveItemFromContainer(srcCont, item);
                            }
                        }
                    }
                }
                i++;
            }
        }
        if (returned > 0) {
            saveIfDirty();
        }
        res.rawset("ok", true);
        res.rawset("returned", (double) returned);
        res.rawset("networkId", rt.networkId);
        return res;
    }

    public static void serverSyncInventoryItemAdd(IsoPlayer player, InventoryItem item) {
        if (SN2NetMode.isServer() && player != null && player.getInventory() != null && item != null) {
            GameServer.sendAddItemToContainer(player.getInventory(), item);
        }
    }

    public static KahluaTable serverDepositSingleCraftOutput(
            IsoPlayer player,
            Object target,
            InventoryItem item,
            int wirelessItemId
    ) {
        KahluaTable res = depositCraftOutput(target, player, item);
        if (Boolean.TRUE.equals(res.rawget("ok"))) {
            Object wObj = res.rawget("itemWeight");
            double itemW = (wObj instanceof Number n) ? n.doubleValue() : 0.0;
            if (itemW > 0.0) {
                serverDrainTransferBatteries(player, target, wirelessItemId, itemW);
            }
            saveIfDirty();
        }
        return res;
    }
}
