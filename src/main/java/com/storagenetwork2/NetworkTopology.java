package com.storagenetwork2;

import se.krka.kahlua.vm.KahluaTable;
import zombie.GameTime;
import zombie.SandboxOptions;
import zombie.iso.IsoCell;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoLightSource;
import zombie.iso.IsoObject;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Queue;
import java.util.Set;
import java.util.concurrent.ThreadLocalRandom;

/**
 * Discovers connected StorageNetwork2 components via 4-cardinal same-floor BFS,
 * computes cable auto-tiling bitmasks, evaluates terminal-centralized power,
 * detects multi-terminal conflicts and capacity overloads, and updates device LED overlays.
 */
public final class NetworkTopology {

    public static final double CAPACITY_PER_CRATE = 80.0;
    public static final double CAPACITY_PER_FRIDGE = 40.0;
    private static final int MAX_BFS_SQUARES = 2048;

    private static final int[][] DIRS_NESW = {
            { 0, -1, 1 }, // N -> bit 0
            { 1,  0, 2 }, // E -> bit 1
            { 0,  1, 4 }, // S -> bit 2
            {-1,  0, 8 }, // W -> bit 3
    };

    private record SquareKey(int x, int y, int z) {}
    private static final Map<SquareKey, IsoLightSource> WORKBENCH_LIGHTS = new HashMap<>();

    private NetworkTopology() {}

    public static final class DeviceRef {
        public final IsoObject object;
        public final IsoGridSquare square;
        public final String type;
        public final String dir;
        public final String networkId;
        public final int half;

        public DeviceRef(IsoObject object, IsoGridSquare square, String type, String dir, String networkId, int half) {
            this.object = object;
            this.square = square;
            this.type = type;
            this.dir = dir;
            this.networkId = networkId;
            this.half = half;
        }
    }

    public static final class TopologyInfo {
        public final List<DeviceRef> allDevices = new ArrayList<>();
        public final List<DeviceRef> terminals = new ArrayList<>();
        public final List<DeviceRef> crates = new ArrayList<>();
        public final List<DeviceRef> fridges = new ArrayList<>();
        public final List<DeviceRef> incinerators = new ArrayList<>();
        public final List<DeviceRef> workbenches = new ArrayList<>();
        public final List<DeviceRef> cables = new ArrayList<>();
        public final List<DeviceRef> wirelessStations = new ArrayList<>();
        public final Set<IsoGridSquare> visitedSquares = new HashSet<>();

        public boolean conflict = false;
        public boolean powered = false;
        public IsoObject hostTerminal = null;
        public String hostNetworkId = "";
        public double normalMaxWeight = 0.0;
        public double fridgeMaxWeight = 0.0;
        public boolean hasIncinerator = false;
        public boolean hasWorkbench = false;
        public int workbenchCount = 0;
        public boolean hasWirelessStation = false;
        public boolean usingBackupBattery = false;
        public boolean hasBackupBattery = false;
        public double backupBatteryCharge = 0.0;
        public double backupBatteryCapMult = 1.0;
        public String backupBatteryName = "";
        public String backupBatteryType = "";
    }

    public static String getDeviceType(IsoObject obj) {
        if (obj == null) {
            return "";
        }
        if (obj.getSprite() != null && obj.getSprite().getName() != null) {
            String bySprite = DeviceSpriteRegistry.typeFromSpriteName(obj.getSprite().getName());
            if (!bySprite.isEmpty()) {
                return bySprite;
            }
        }
        if (!obj.hasModData()) {
            return "";
        }
        KahluaTable md = obj.getModData();
        if (md == null) {
            return "";
        }
        Object t = md.rawget("sn2Type");
        if (t instanceof String s && !s.isEmpty()) {
            return DeviceSpriteRegistry.normalizeType(s);
        }
        if (Boolean.TRUE.equals(md.rawget("sn2Terminal"))) {
            return DeviceSpriteRegistry.TYPE_TERMINAL;
        }
        return "";
    }

    public static String getDeviceDir(IsoObject obj) {
        if (obj == null) return "s";
        if (obj.getSprite() != null && obj.getSprite().getName() != null) {
            String bySprite = DeviceSpriteRegistry.dirFromSpriteName(obj.getSprite().getName());
            if (!bySprite.isEmpty()) {
                return bySprite;
            }
        }
        if (!obj.hasModData()) return "s";
        KahluaTable md = obj.getModData();
        if (md == null) return "s";
        Object d = md.rawget("sn2Dir");
        return (d instanceof String s) ? DeviceSpriteRegistry.normalizeDir(s) : "s";
    }

    public static String getNetworkId(IsoObject obj) {
        if (obj == null || !obj.hasModData()) return "";
        KahluaTable md = obj.getModData();
        if (md == null) return "";
        Object id = md.rawget("sn2NetworkId");
        return (id instanceof String s) ? s : "";
    }

    public static String ensureTerminalIdentity(IsoObject obj, NetworkVaultManager vaultMgr) {
        if (obj == null) return "";
        String type = getDeviceType(obj);
        if (!DeviceSpriteRegistry.TYPE_TERMINAL.equals(type)) {
            return "";
        }
        KahluaTable md = obj.getModData();
        if (md == null) return "";

        Object rawType = md.rawget("sn2Type");
        if (!(rawType instanceof String s) || s.isEmpty()) {
            md.rawset("sn2Type", DeviceSpriteRegistry.TYPE_TERMINAL);
        }
        if (!Boolean.TRUE.equals(md.rawget("sn2Terminal"))) {
            md.rawset("sn2Terminal", Boolean.TRUE);
        }
        if (!(md.rawget("sn2Dir") instanceof String)) {
            md.rawset("sn2Dir", "s");
        }
        Object rawId = md.rawget("sn2NetworkId");
        if (rawId instanceof String id && !id.isEmpty()) {
            return id;
        }
        String assigned = vaultMgr.claimLegacyOrAllocate();
        md.rawset("sn2NetworkId", assigned);
        return assigned;
    }

    public static int getWorkbenchHalf(IsoObject obj) {
        if (obj == null) return 0;
        if (obj.getSprite() != null && obj.getSprite().getName() != null) {
            String spr = obj.getSprite().getName();
            if (spr.startsWith(DeviceSpriteRegistry.BENCH_SHEET_PREFIX) || spr.startsWith("sn2_bench_")) {
                return DeviceSpriteRegistry.halfFromSpriteName(spr);
            }
        }
        if (obj.hasModData() && obj.getModData() != null) {
            Object h = obj.getModData().rawget("sn2Half");
            if (h instanceof Number n) {
                return n.intValue() & 1;
            }
        }
        return 0;
    }

    public static List<DeviceRef> getDevicesOnSquare(IsoGridSquare sq) {
        List<DeviceRef> out = new ArrayList<>(2);
        if (sq == null) return out;

        List<IsoObject> objs = sq.getObjects();
        if (objs != null) {
            for (int i = 0; i < objs.size(); i++) {
                IsoObject obj = objs.get(i);
                String t = getDeviceType(obj);
                if (!t.isEmpty()) {
                    int half = DeviceSpriteRegistry.TYPE_WORKBENCH.equals(t) ? getWorkbenchHalf(obj) : 0;
                    out.add(new DeviceRef(obj, sq, t, getDeviceDir(obj), getNetworkId(obj), half));
                }
            }
        }
        return out;
    }

    public static boolean hasWorkbenchOnSquare(IsoGridSquare sq) {
        if (sq == null) return false;
        List<IsoObject> objs = sq.getObjects();
        if (objs == null) return false;
        for (int i = 0; i < objs.size(); i++) {
            if (DeviceSpriteRegistry.TYPE_WORKBENCH.equals(getDeviceType(objs.get(i)))) {
                return true;
            }
        }
        return false;
    }

    public static synchronized void clearAllWorkbenchLights() {
        WORKBENCH_LIGHTS.clear();
    }

    public static synchronized void removeWorkbenchLightAtSquare(IsoGridSquare sq) {
        if (sq == null) return;
        SquareKey key = new SquareKey(sq.getX(), sq.getY(), sq.getZ());
        IsoLightSource existing = WORKBENCH_LIGHTS.remove(key);
        if (existing != null) {
            IsoCell cell = sq.getCell();
            if (cell != null) {
                try {
                    cell.removeLamppost(existing);
                } catch (Throwable ignored) {
                }
            }
        }
    }

    public static synchronized void syncWorkbenchLight(IsoGridSquare sq, boolean lit) {
        if (sq == null) return;
        IsoCell cell = sq.getCell();
        if (cell == null) return;
        SquareKey key = new SquareKey(sq.getX(), sq.getY(), sq.getZ());
        IsoLightSource existing = WORKBENCH_LIGHTS.get(key);
        if (!lit) {
            if (existing != null) {
                WORKBENCH_LIGHTS.remove(key);
                try {
                    cell.removeLamppost(existing);
                } catch (Throwable ignored) {
                }
            }
            return;
        }
        if (existing == null || !existing.isActive()) {
            if (existing != null) {
                try {
                    cell.removeLamppost(existing);
                } catch (Throwable ignored) {
                }
            }
            IsoLightSource light = new IsoLightSource(sq.getX(), sq.getY(), sq.getZ(), 0.96f, 0.92f, 0.80f, 5);
            cell.addLamppost(light);
            WORKBENCH_LIGHTS.put(key, light);
        }
    }

    public static boolean squareHasAnyDevice(IsoGridSquare sq) {
        if (sq == null) return false;
        List<IsoObject> objs = sq.getObjects();
        if (objs == null) return false;
        for (int i = 0; i < objs.size(); i++) {
            if (!getDeviceType(objs.get(i)).isEmpty()) {
                return true;
            }
        }
        return false;
    }

    public static boolean isGridPowerActive() {
        try {
            int shutDay = (SandboxOptions.instance != null) ? SandboxOptions.instance.getElecShutModifier() : -1;
            if (shutDay > -1 && GameTime.getInstance() != null && GameTime.getInstance().getNightsSurvived() < shutDay) {
                return true;
            }
        } catch (Throwable ignored) {
        }
        return false;
    }

    public static boolean hasGeneratorPower(IsoGridSquare sq) {
        return sq != null && sq.haveElectricity();
    }

    public static double getBackupBatteryCharge(IsoObject terminalObj) {
        if (terminalObj == null || !terminalObj.hasModData() || terminalObj.getModData() == null) {
            return 0.0;
        }
        Object v = terminalObj.getModData().rawget("sn2BackupBatCharge");
        if (v instanceof Number n) {
            return Math.max(0.0, Math.min(1.0, n.doubleValue()));
        }
        return 0.0;
    }

    public static double getBackupBatteryCapMult(IsoObject terminalObj) {
        if (terminalObj == null || !terminalObj.hasModData() || terminalObj.getModData() == null) {
            return 1.0;
        }
        String batType = getBackupBatteryType(terminalObj);
        if (!batType.isEmpty()) {
            String lower = batType.toLowerCase();
            if (batType.startsWith("Base.CarBattery") || lower.contains("carbattery")) {
                return 10.0;
            }
            if ("Base.Battery".equals(batType)) {
                return 1.0;
            }
        }
        Object v = terminalObj.getModData().rawget("sn2BackupBatCapMult");
        if (v instanceof Number n && n.doubleValue() > 0.0) {
            return n.doubleValue();
        }
        return 1.0;
    }

    public static String getBackupBatteryName(IsoObject terminalObj) {
        if (terminalObj == null || !terminalObj.hasModData() || terminalObj.getModData() == null) {
            return "";
        }
        Object v = terminalObj.getModData().rawget("sn2BackupBatName");
        return (v instanceof String s) ? s : "";
    }

    public static String getBackupBatteryType(IsoObject terminalObj) {
        if (terminalObj == null || !terminalObj.hasModData() || terminalObj.getModData() == null) {
            return "";
        }
        Object v = terminalObj.getModData().rawget("sn2BackupBatType");
        return (v instanceof String s) ? s : "";
    }

    public static boolean squareHasPower(IsoGridSquare sq) {
        if (sq == null) return false;
        return hasGeneratorPower(sq) || isGridPowerActive();
    }

    public static int computeCableMask(IsoGridSquare sq) {
        if (sq == null) return 0;
        IsoCell cell = sq.getCell();
        if (cell == null) return 0;
        int x = sq.getX();
        int y = sq.getY();
        int z = sq.getZ();
        int mask = 0;
        for (int[] d : DIRS_NESW) {
            IsoGridSquare nb = cell.getGridSquare(x + d[0], y + d[1], z);
            if (squareHasAnyDevice(nb)) {
                mask |= d[2];
            }
        }
        return mask;
    }

    public static TopologyInfo scanFromSquare(IsoGridSquare startSq, NetworkVaultManager vaultMgr) {
        TopologyInfo info = new TopologyInfo();
        if (startSq == null) {
            return info;
        }
        IsoCell cell = startSq.getCell();
        if (cell == null) {
            return info;
        }
        if (!squareHasAnyDevice(startSq)) {
            return info;
        }

        Queue<IsoGridSquare> queue = new ArrayDeque<>();
        info.visitedSquares.add(startSq);
        queue.add(startSq);

        while (!queue.isEmpty() && info.visitedSquares.size() < MAX_BFS_SQUARES) {
            IsoGridSquare cur = queue.poll();
            List<DeviceRef> devs = getDevicesOnSquare(cur);
            if (devs.isEmpty()) {
                continue;
            }
            for (DeviceRef ref : devs) {
                if (ref.object != null) {
                    KahluaTable md = ref.object.getModData();
                    if (md != null) {
                        md.rawset("sn2Type", ref.type);
                        md.rawset("sn2Dir", ref.dir);
                        if (DeviceSpriteRegistry.TYPE_WORKBENCH.equals(ref.type)) {
                            md.rawset("sn2Half", (double) ref.half);
                        }
                    }
                }
                info.allDevices.add(ref);
                switch (ref.type) {
                    case DeviceSpriteRegistry.TYPE_TERMINAL:
                        String netId = ensureTerminalIdentity(ref.object, vaultMgr);
                        DeviceRef fixedRef = new DeviceRef(ref.object, ref.square, ref.type, ref.dir, netId, 0);
                        info.terminals.add(fixedRef);
                        break;
                    case DeviceSpriteRegistry.TYPE_CRATE:
                        info.crates.add(ref);
                        break;
                    case DeviceSpriteRegistry.TYPE_FRIDGE:
                        info.fridges.add(ref);
                        break;
                    case DeviceSpriteRegistry.TYPE_INCINERATOR:
                        info.incinerators.add(ref);
                        break;
                    case DeviceSpriteRegistry.TYPE_WORKBENCH:
                        info.workbenches.add(ref);
                        break;
                    case DeviceSpriteRegistry.TYPE_CABLE:
                        info.cables.add(ref);
                        break;
                    case DeviceSpriteRegistry.TYPE_WIRELESS_STATION:
                        info.wirelessStations.add(ref);
                        break;
                    default:
                        break;
                }
            }

            int x = cur.getX();
            int y = cur.getY();
            int z = cur.getZ();
            for (int[] d : DIRS_NESW) {
                IsoGridSquare nb = cell.getGridSquare(x + d[0], y + d[1], z);
                if (nb != null && !info.visitedSquares.contains(nb) && squareHasAnyDevice(nb)) {
                    info.visitedSquares.add(nb);
                    queue.add(nb);
                }
            }
        }

        info.conflict = info.terminals.size() > 1;
        if (info.terminals.size() == 1) {
            DeviceRef host = info.terminals.get(0);
            info.hostTerminal = host.object;
            info.hostNetworkId = host.networkId;
            boolean hasExternalPower = !SN2SandboxConfig.isPowerRequired() || squareHasPower(host.square);
            double batCharge = getBackupBatteryCharge(host.object);
            String batType = getBackupBatteryType(host.object);
            info.backupBatteryCharge = batCharge;
            info.backupBatteryCapMult = getBackupBatteryCapMult(host.object);
            info.backupBatteryName = getBackupBatteryName(host.object);
            info.backupBatteryType = batType;
            info.hasBackupBattery = !batType.isEmpty();
            info.powered = hasExternalPower || batCharge > 0.0001;
            info.usingBackupBattery = (!hasExternalPower) && (batCharge > 0.0001);
        }
        if (!info.conflict) {
            info.normalMaxWeight = info.crates.size() * SN2SandboxConfig.getCrateCapacity();
            info.fridgeMaxWeight = info.fridges.size() * SN2SandboxConfig.getFridgeCapacity();
            info.hasIncinerator = !info.incinerators.isEmpty();
            info.hasWorkbench = !info.workbenches.isEmpty();
            info.workbenchCount = info.workbenches.isEmpty()
                    ? 0
                    : Math.max(1, (info.workbenches.size() + 1) / 2);
            info.hasWirelessStation = !info.wirelessStations.isEmpty();
            if (vaultMgr != null && info.terminals.size() == 1 && !info.hostNetworkId.isEmpty()) {
                vaultMgr.updateSnapshot(info.hostNetworkId, info);
            }
        }
        return info;
    }

    public static boolean isComponentOverloaded(TopologyInfo info, NetworkVaultManager vaultMgr) {
        if (info == null || info.conflict || info.hostNetworkId == null || info.hostNetworkId.isEmpty()) {
            return false;
        }
        StorageVault vault = vaultMgr.getIfPresent(info.hostNetworkId);
        if (vault == null) {
            return false;
        }
        return vault.isOverloaded(info.normalMaxWeight, info.fridgeMaxWeight);
    }

    public static String resolveSteadyLightMode(TopologyInfo info, NetworkVaultManager vaultMgr) {
        if (info == null || info.terminals.isEmpty()) {
            return DeviceSpriteRegistry.LIGHT_OFF;
        }
        if (info.conflict) {
            return DeviceSpriteRegistry.LIGHT_RED;
        }
        if (!info.powered) {
            return DeviceSpriteRegistry.LIGHT_OFF;
        }
        if (isComponentOverloaded(info, vaultMgr)) {
            return DeviceSpriteRegistry.LIGHT_RED;
        }
        return DeviceSpriteRegistry.LIGHT_GREEN;
    }

    public static TopologyInfo refreshComponentVisuals(IsoGridSquare sq, NetworkVaultManager vaultMgr) {
        TopologyInfo info = scanFromSquare(sq, vaultMgr);
        String lightMode = resolveSteadyLightMode(info, vaultMgr);
        for (DeviceRef dev : info.allDevices) {
            if (DeviceSpriteRegistry.TYPE_WORKBENCH.equals(dev.type)) {
                boolean wbPowered = !info.terminals.isEmpty()
                        ? info.powered
                        : (!SN2SandboxConfig.isPowerRequired() || squareHasPower(dev.square));
                DeviceSpriteRegistry.applyWorkbenchVisual(dev.object, dev.dir, dev.half, 0, lightMode, true);
                syncWorkbenchLight(dev.square, wbPowered);
            } else {
                int mask = DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)
                        ? computeCableMask(dev.square)
                        : 0;
                DeviceSpriteRegistry.applyDeviceVisual(dev.object, dev.type, dev.dir, mask, lightMode);
            }
        }
        return info;
    }

    /**
     * Refreshes the component at {@code centerSq} as well as any disconnected cardinal
     * neighbors (important when breaking a cable or device splits one network into two).
     */
    public static void refreshNeighborhood(IsoGridSquare centerSq, NetworkVaultManager vaultMgr) {
        if (centerSq == null) return;
        Set<IsoGridSquare> processed = new HashSet<>();

        if (!hasWorkbenchOnSquare(centerSq)) {
            removeWorkbenchLightAtSquare(centerSq);
        }

        if (squareHasAnyDevice(centerSq)) {
            TopologyInfo info = refreshComponentVisuals(centerSq, vaultMgr);
            processed.addAll(info.visitedSquares);
        }

        IsoCell cell = centerSq.getCell();
        if (cell == null) return;
        int x = centerSq.getX();
        int y = centerSq.getY();
        int z = centerSq.getZ();

        for (int[] d : DIRS_NESW) {
            IsoGridSquare nb = cell.getGridSquare(x + d[0], y + d[1], z);
            if (nb != null) {
                if (!hasWorkbenchOnSquare(nb)) {
                    removeWorkbenchLightAtSquare(nb);
                }
                if (!processed.contains(nb) && squareHasAnyDevice(nb)) {
                    TopologyInfo info = refreshComponentVisuals(nb, vaultMgr);
                    processed.addAll(info.visitedSquares);
                }
            }
        }
    }

    public static void setWorkbenchWorkingAnimation(
            IsoObject terminalObj,
            boolean active,
            int frameIndex,
            NetworkVaultManager vaultMgr
    ) {
        if (terminalObj == null) return;
        IsoGridSquare sq = terminalObj.getSquare();
        if (sq == null) return;

        if (!active) {
            refreshComponentVisuals(sq, vaultMgr);
            return;
        }

        TopologyInfo info = scanFromSquare(sq, vaultMgr);
        String steadyMode = resolveSteadyLightMode(info, vaultMgr);
        if (info.conflict || !info.powered || info.hostTerminal == null || info.workbenches.isEmpty()) {
            refreshComponentVisuals(sq, vaultMgr);
            return;
        }

        int frame = ((Math.max(1, frameIndex) - 1) % 3) + 1;
        String benchLed = (frame % 2 == 1)
                ? DeviceSpriteRegistry.LIGHT_BLUE_BRIGHT
                : DeviceSpriteRegistry.LIGHT_BLUE_DIM;

        for (DeviceRef dev : info.allDevices) {
            if (DeviceSpriteRegistry.TYPE_WORKBENCH.equals(dev.type)) {
                DeviceSpriteRegistry.applyWorkbenchVisual(dev.object, dev.dir, dev.half, frame, benchLed, false);
                syncWorkbenchLight(dev.square, true);
            } else {
                int mask = DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)
                        ? computeCableMask(dev.square)
                        : 0;
                DeviceSpriteRegistry.applyDeviceVisual(dev.object, dev.type, dev.dir, mask, steadyMode);
            }
        }
    }

    public static void pulseTransferLights(IsoObject terminalObj, boolean active, String zoneName, NetworkVaultManager vaultMgr) {
        if (terminalObj == null) return;
        IsoGridSquare sq = terminalObj.getSquare();
        if (sq == null) return;

        if (!active) {
            refreshComponentVisuals(sq, vaultMgr);
            return;
        }

        TopologyInfo info = scanFromSquare(sq, vaultMgr);
        String steadyMode = resolveSteadyLightMode(info, vaultMgr);
        if (info.conflict || !info.powered || info.hostTerminal == null) {
            for (DeviceRef dev : info.allDevices) {
                int mask = DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)
                        ? computeCableMask(dev.square)
                        : 0;
                DeviceSpriteRegistry.applyDeviceVisual(dev.object, dev.type, dev.dir, mask, steadyMode);
            }
            return;
        }

        boolean isEasterEgg = "EASTER_EGG".equalsIgnoreCase(zoneName) || "RANDOM".equalsIgnoreCase(zoneName);
        if (isEasterEgg) {
            for (DeviceRef dev : info.allDevices) {
                int mask = DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)
                        ? computeCableMask(dev.square)
                        : 0;
                String lightMode = (DeviceSpriteRegistry.TYPE_CRATE.equals(dev.type)
                        || DeviceSpriteRegistry.TYPE_FRIDGE.equals(dev.type))
                        ? DeviceSpriteRegistry.LIGHT_RANDOM
                        : steadyMode;
                DeviceSpriteRegistry.applyDeviceVisual(dev.object, dev.type, dev.dir, mask, lightMode);
            }
            return;
        }

        String targetType = "FRIDGE".equalsIgnoreCase(zoneName)
                ? DeviceSpriteRegistry.TYPE_FRIDGE
                : DeviceSpriteRegistry.TYPE_CRATE;

        ThreadLocalRandom rng = ThreadLocalRandom.current();
        for (DeviceRef dev : info.allDevices) {
            int mask = DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)
                    ? computeCableMask(dev.square)
                    : 0;
            String lightMode;
            if (targetType.equals(dev.type)) {
                lightMode = (rng.nextInt(100) < 62)
                        ? DeviceSpriteRegistry.LIGHT_BLUE_BRIGHT
                        : DeviceSpriteRegistry.LIGHT_BLUE_DIM;
            } else {
                lightMode = steadyMode;
            }
            DeviceSpriteRegistry.applyDeviceVisual(dev.object, dev.type, dev.dir, mask, lightMode);
        }
    }
}
