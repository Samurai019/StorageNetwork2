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
import java.util.IdentityHashMap;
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

    private static final int MAX_BFS_SQUARES = 2048;

    private static final int[][] DIRS_NESW = {
            { 0, -1, 1 }, // N -> bit 0
            { 1,  0, 2 }, // E -> bit 1
            { 0,  1, 4 }, // S -> bit 2
            {-1,  0, 8 }, // W -> bit 3
    };

    private record SquareKey(int x, int y, int z) {}

    private static final long TRANSFER_CACHE_TTL_MS = 500L;
    private static final long TOPOLOGY_CACHE_TTL_MS = 250L;

    private static final class DeviceBurstState {
        int blueTicksLeft;
        int blinksLeftInBurst;
        boolean currentlyOff;
        String lastAppliedLight;
    }

    private static final class ActiveTransferCache {
        long expiresAtMs;
        String zoneName;
        boolean includeWireless;
        String steadyMode;
        boolean unavailable;
        List<DeviceRef> targets;
    }

    private static final class CachedTopology {
        long expiresAtMs;
        TopologyInfo info;
    }

    private static final class DiscoState {
        IsoObject terminalObj;
        long topologyExpiresAtMs;
        List<DeviceRef> solidDevices = List.of();
        List<DeviceRef> cables = List.of();
        final Map<IsoObject, Long> deviceNextFlashMs = new IdentityHashMap<>();
        float cableHue;
        float cableR;
        float cableG;
        float cableB;
        long cableNextFlashMs;
    }

    private static final Map<SquareKey, IsoLightSource> WORKBENCH_LIGHTS = new HashMap<>();
    private static final Map<IsoObject, DeviceBurstState> TRANSFER_BURST_STATES = new IdentityHashMap<>();
    private static final Map<SquareKey, ActiveTransferCache> ACTIVE_TRANSFER_CACHES = new HashMap<>();
    private static final Map<SquareKey, CachedTopology> TOPOLOGY_SCAN_CACHES = new HashMap<>();
    private static final Set<SquareKey> WORKING_WORKBENCH_SQUARES = new HashSet<>();
    private static final Map<SquareKey, DiscoState> DISCO_STATES = new HashMap<>();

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
        public double baseNormalMaxWeight = 0.0;
        public double baseFridgeMaxWeight = 0.0;
        public double capacityMultiplier = 1.0;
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
        if (vaultMgr == null || SN2NetMode.isClient()) {
            return "";
        }
        String assigned = vaultMgr.claimLegacyOrAllocate();
        md.rawset("sn2NetworkId", assigned);
        if (SN2NetMode.isServer()) {
            obj.transmitModData();
        }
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
        TRANSFER_BURST_STATES.clear();
        ACTIVE_TRANSFER_CACHES.clear();
        TOPOLOGY_SCAN_CACHES.clear();
        WORKING_WORKBENCH_SQUARES.clear();
    }

    public static void invalidateTopologyCache() {
        TOPOLOGY_SCAN_CACHES.clear();
    }

    public static synchronized void removeWorkbenchLightAtSquare(IsoGridSquare sq) {
        if (sq == null || SN2NetMode.isHeadlessServer()) return;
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
        if (sq == null || SN2NetMode.isHeadlessServer()) return;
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

    public static boolean squareHasCable(IsoGridSquare sq) {
        if (sq == null) return false;
        List<IsoObject> objs = sq.getObjects();
        if (objs == null) return false;
        for (int i = 0; i < objs.size(); i++) {
            if (DeviceSpriteRegistry.TYPE_CABLE.equals(getDeviceType(objs.get(i)))) {
                return true;
            }
        }
        return false;
    }

    public static boolean squareHasNonCableDevice(IsoGridSquare sq) {
        if (sq == null) return false;
        List<IsoObject> objs = sq.getObjects();
        if (objs == null) return false;
        for (int i = 0; i < objs.size(); i++) {
            String t = getDeviceType(objs.get(i));
            if (!t.isEmpty() && !DeviceSpriteRegistry.TYPE_CABLE.equals(t)) {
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

    /**
     * Computes the cardinal bitmask of neighboring Smart Cables touching a non-cable device square,
     * used to attach a floor-layer connection stub underneath the device.
     */
    public static int computeDeviceCableStubMask(IsoGridSquare sq) {
        if (sq == null || squareHasCable(sq) || !squareHasNonCableDevice(sq)) {
            return 0;
        }
        IsoCell cell = sq.getCell();
        if (cell == null) return 0;
        int x = sq.getX();
        int y = sq.getY();
        int z = sq.getZ();
        int mask = 0;
        for (int[] d : DIRS_NESW) {
            IsoGridSquare nb = cell.getGridSquare(x + d[0], y + d[1], z);
            if (squareHasCable(nb)) {
                mask |= d[2];
            }
        }
        return mask;
    }

    private static void pruneStaleWorkbenchTracking(IsoCell cell) {
        if (cell == null) return;
        WORKBENCH_LIGHTS.entrySet().removeIf(e -> {
            SquareKey k = e.getKey();
            IsoGridSquare sq = cell.getGridSquare(k.x, k.y, k.z);
            if (sq == null || !hasWorkbenchOnSquare(sq)) {
                try {
                    cell.removeLamppost(e.getValue());
                } catch (Throwable ignored) {
                }
                return true;
            }
            return false;
        });
        WORKING_WORKBENCH_SQUARES.removeIf(k -> {
            IsoGridSquare sq = cell.getGridSquare(k.x, k.y, k.z);
            return sq == null || !hasWorkbenchOnSquare(sq);
        });
    }

    public static TopologyInfo scanFromSquareCached(IsoGridSquare startSq, NetworkVaultManager vaultMgr) {
        if (startSq == null) {
            return new TopologyInfo();
        }
        SquareKey key = new SquareKey(startSq.getX(), startSq.getY(), startSq.getZ());
        long now = System.currentTimeMillis();
        CachedTopology cached = TOPOLOGY_SCAN_CACHES.get(key);
        if (cached != null && now < cached.expiresAtMs && cached.info != null) {
            SN2PerfMonitor.recordCount("bfsCacheHit");
            return cached.info;
        }
        TOPOLOGY_SCAN_CACHES.entrySet().removeIf(e -> now >= e.getValue().expiresAtMs);
        TopologyInfo info = scanFromSquare(startSq, vaultMgr);
        CachedTopology next = new CachedTopology();
        next.expiresAtMs = now + TOPOLOGY_CACHE_TTL_MS;
        next.info = info;
        TOPOLOGY_SCAN_CACHES.put(key, next);
        return info;
    }

    public static TopologyInfo scanFromSquare(IsoGridSquare startSq, NetworkVaultManager vaultMgr) {
        long t0 = SN2PerfMonitor.isEnabled() ? System.nanoTime() : 0L;
        try {
            return scanFromSquareInternal(startSq, vaultMgr);
        } finally {
            if (t0 != 0L) {
                SN2PerfMonitor.recordDuration("bfsScan", System.nanoTime() - t0);
            }
        }
    }

    private static TopologyInfo scanFromSquareInternal(IsoGridSquare startSq, NetworkVaultManager vaultMgr) {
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
                if (ref.object != null && !SN2NetMode.isClient()) {
                    KahluaTable md = ref.object.getModData();
                    if (md != null) {
                        boolean mdChanged = false;
                        if (!ref.type.equals(md.rawget("sn2Type"))) {
                            md.rawset("sn2Type", ref.type);
                            mdChanged = true;
                        }
                        if (!ref.dir.equals(md.rawget("sn2Dir"))) {
                            md.rawset("sn2Dir", ref.dir);
                            mdChanged = true;
                        }
                        if (DeviceSpriteRegistry.TYPE_WORKBENCH.equals(ref.type)) {
                            Object hRaw = md.rawget("sn2Half");
                            if (!(hRaw instanceof Number hn) || hn.intValue() != ref.half) {
                                md.rawset("sn2Half", (double) ref.half);
                                mdChanged = true;
                            }
                        }
                        if (mdChanged && SN2NetMode.isServer()) {
                            ref.object.transmitModData();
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
            String batName = getBackupBatteryName(host.object);
            if (vaultMgr != null && !info.hostNetworkId.isEmpty() && !batType.isEmpty()) {
                NetworkVaultManager.NetworkSnapshot prevSnap = vaultMgr.getSnapshot(info.hostNetworkId);
                if (prevSnap != null
                        && prevSnap.backupBatteryName.equals(batName)
                        && prevSnap.backupBatteryCharge >= 0.0
                        && prevSnap.backupBatteryCharge < batCharge - 0.0005) {
                    batCharge = prevSnap.backupBatteryCharge;
                    KahluaTable hostMd = host.object.hasModData() ? host.object.getModData() : null;
                    if (batCharge <= 0.0001 && "Base.Battery".equals(batType)) {
                        batCharge = 0.0;
                        batType = "";
                        batName = "";
                        if (hostMd != null) {
                            hostMd.rawset("sn2BackupBatType", null);
                            hostMd.rawset("sn2BackupBatName", null);
                            hostMd.rawset("sn2BackupBatCharge", null);
                            hostMd.rawset("sn2BackupBatCapMult", null);
                        }
                    } else if (hostMd != null) {
                        hostMd.rawset("sn2BackupBatCharge", batCharge);
                    }
                    if (SN2NetMode.isServer()) {
                        host.object.transmitModData();
                    }
                }
            }
            info.backupBatteryCharge = batCharge;
            info.backupBatteryCapMult = batType.isEmpty() ? 1.0 : getBackupBatteryCapMult(host.object);
            info.backupBatteryName = batName;
            info.backupBatteryType = batType;
            info.hasBackupBattery = !batType.isEmpty();
            info.powered = hasExternalPower || batCharge > 0.0001;
            info.usingBackupBattery = (!hasExternalPower) && (batCharge > 0.0001);
        }
        if (!info.conflict) {
            double baseNormal = info.crates.size() * SN2SandboxConfig.getCrateCapacity();
            double baseFridge = info.fridges.size() * SN2SandboxConfig.getFridgeCapacity();
            double mult = (vaultMgr != null && !info.hostNetworkId.isEmpty())
                    ? vaultMgr.getCapacityMultiplier(info.hostNetworkId)
                    : 1.0;
            info.baseNormalMaxWeight = baseNormal;
            info.baseFridgeMaxWeight = baseFridge;
            info.capacityMultiplier = mult;
            info.normalMaxWeight = Math.round(baseNormal * mult * 100.0) / 100.0;
            info.fridgeMaxWeight = Math.round(baseFridge * mult * 100.0) / 100.0;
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
        if (info == null || vaultMgr == null || info.conflict || info.hostNetworkId == null || info.hostNetworkId.isEmpty()) {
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

    public static void invalidateScanCache() {
        TOPOLOGY_SCAN_CACHES.clear();
    }

    public static TopologyInfo refreshComponentVisuals(IsoGridSquare sq, NetworkVaultManager vaultMgr) {
        ACTIVE_TRANSFER_CACHES.clear();
        TOPOLOGY_SCAN_CACHES.clear();
        TopologyInfo info = scanFromSquare(sq, vaultMgr);
        String lightMode = resolveSteadyLightMode(info, vaultMgr);
        Set<IsoGridSquare> syncedFloors = new HashSet<>();
        for (DeviceRef dev : info.allDevices) {
            if (DeviceSpriteRegistry.TYPE_WORKBENCH.equals(dev.type)) {
                boolean wbPowered = !info.terminals.isEmpty()
                        ? info.powered
                        : (!SN2SandboxConfig.isPowerRequired() || squareHasPower(dev.square));
                DeviceSpriteRegistry.applyWorkbenchVisual(dev.object, dev.dir, dev.half, 0, lightMode, true);
                syncWorkbenchLight(dev.square, wbPowered);
                if (dev.square != null && syncedFloors.add(dev.square)) {
                    DeviceSpriteRegistry.syncDeviceFloorCableStub(
                            dev.square,
                            computeDeviceCableStubMask(dev.square),
                            lightMode
                    );
                }
            } else {
                int mask = DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)
                        ? computeCableMask(dev.square)
                        : 0;
                DeviceSpriteRegistry.applyDeviceVisual(dev.object, dev.type, dev.dir, mask, lightMode);
                if (dev.square != null && syncedFloors.add(dev.square)) {
                    int stubMask = squareHasNonCableDevice(dev.square)
                            ? computeDeviceCableStubMask(dev.square)
                            : 0;
                    String stubLight = (stubMask > 0) ? lightMode : DeviceSpriteRegistry.LIGHT_OFF;
                    DeviceSpriteRegistry.syncDeviceFloorCableStub(dev.square, stubMask, stubLight);
                }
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
        ACTIVE_TRANSFER_CACHES.clear();
        TOPOLOGY_SCAN_CACHES.clear();
        Set<IsoGridSquare> processed = new HashSet<>();

        if (!hasWorkbenchOnSquare(centerSq)) {
            removeWorkbenchLightAtSquare(centerSq);
        }
        if (!squareHasNonCableDevice(centerSq)) {
            DeviceSpriteRegistry.syncDeviceFloorCableStub(centerSq, 0, DeviceSpriteRegistry.LIGHT_OFF);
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
                if (!squareHasNonCableDevice(nb)) {
                    DeviceSpriteRegistry.syncDeviceFloorCableStub(nb, 0, DeviceSpriteRegistry.LIGHT_OFF);
                }
                if (!processed.contains(nb) && squareHasAnyDevice(nb)) {
                    TopologyInfo info = refreshComponentVisuals(nb, vaultMgr);
                    processed.addAll(info.visitedSquares);
                }
            }
        }
        pruneStaleWorkbenchTracking(cell);
    }

    /**
     * Client-side visual sync helper used when receiving MP server broadcasts:
     * applies LED overlays, floor-attached cable stubs, and workbench lamp lights locally
     * without reading or mutating any client-side NetworkVaultManager state.
     */
    public static void syncClientVisualsAtSquare(IsoGridSquare sq, String lightMode, boolean wbPowered) {
        if (sq == null || SN2NetMode.isHeadlessServer()) return;
        String resolvedLight = (lightMode != null && !lightMode.isEmpty()) ? lightMode : DeviceSpriteRegistry.LIGHT_OFF;
        TopologyInfo info = scanFromSquareInternal(sq, null);
        Set<IsoGridSquare> syncedFloors = new HashSet<>();
        for (DeviceRef dev : info.allDevices) {
            if (dev.square == null) continue;
            if (DeviceSpriteRegistry.TYPE_WORKBENCH.equals(dev.type)) {
                DeviceSpriteRegistry.applyLedOverlayByName(
                        dev.object,
                        DeviceSpriteRegistry.workbenchLedSpriteName(dev.dir, dev.half),
                        resolvedLight
                );
                syncWorkbenchLight(dev.square, wbPowered);
                if (syncedFloors.add(dev.square)) {
                    DeviceSpriteRegistry.syncDeviceFloorCableStub(
                            dev.square,
                            computeDeviceCableStubMask(dev.square),
                            resolvedLight
                    );
                }
            } else {
                int mask = DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)
                        ? computeCableMask(dev.square)
                        : 0;
                DeviceSpriteRegistry.applyOverlayLight(dev.object, dev.type, dev.dir, mask, resolvedLight);
                if (syncedFloors.add(dev.square)) {
                    int stubMask = squareHasNonCableDevice(dev.square)
                            ? computeDeviceCableStubMask(dev.square)
                            : 0;
                    String stubLight = (stubMask > 0) ? resolvedLight : DeviceSpriteRegistry.LIGHT_OFF;
                    DeviceSpriteRegistry.syncDeviceFloorCableStub(dev.square, stubMask, stubLight);
                }
            }
        }
        IsoCell cell = sq.getCell();
        if (cell != null) {
            if (!hasWorkbenchOnSquare(sq)) {
                removeWorkbenchLightAtSquare(sq);
            }
            if (!squareHasNonCableDevice(sq)) {
                DeviceSpriteRegistry.syncDeviceFloorCableStub(sq, 0, DeviceSpriteRegistry.LIGHT_OFF);
            }
            int x = sq.getX();
            int y = sq.getY();
            int z = sq.getZ();
            for (int[] d : DIRS_NESW) {
                IsoGridSquare nb = cell.getGridSquare(x + d[0], y + d[1], z);
                if (nb != null) {
                    if (!hasWorkbenchOnSquare(nb)) {
                        removeWorkbenchLightAtSquare(nb);
                    }
                    if (!squareHasNonCableDevice(nb)) {
                        DeviceSpriteRegistry.syncDeviceFloorCableStub(nb, 0, DeviceSpriteRegistry.LIGHT_OFF);
                    }
                }
            }
        }
    }

    private static void restoreWorkbenchVisuals(TopologyInfo info, String steadyMode) {
        for (DeviceRef dev : info.workbenches) {
            if (dev.square == null) continue;
            WORKING_WORKBENCH_SQUARES.remove(new SquareKey(dev.square.getX(), dev.square.getY(), dev.square.getZ()));
            boolean wbPowered = !info.terminals.isEmpty()
                    ? info.powered
                    : (!SN2SandboxConfig.isPowerRequired() || squareHasPower(dev.square));
            DeviceSpriteRegistry.applyWorkbenchVisual(dev.object, dev.dir, dev.half, 0, steadyMode, true);
            syncWorkbenchLight(dev.square, wbPowered);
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

        long t0 = SN2PerfMonitor.isEnabled() ? System.nanoTime() : 0L;
        try {
            TopologyInfo info = scanFromSquare(sq, vaultMgr);
            String steadyMode = resolveSteadyLightMode(info, vaultMgr);
            if (!active || info.conflict || !info.powered || info.hostTerminal == null || info.workbenches.isEmpty()) {
                restoreWorkbenchVisuals(info, steadyMode);
                return;
            }

            int frame = ((Math.max(1, frameIndex) - 1) % 3) + 1;
            for (DeviceRef dev : info.workbenches) {
                if (dev.square == null) continue;
                WORKING_WORKBENCH_SQUARES.add(new SquareKey(dev.square.getX(), dev.square.getY(), dev.square.getZ()));
                DeviceSpriteRegistry.applyWorkbenchVisual(
                        dev.object,
                        dev.dir,
                        dev.half,
                        frame,
                        DeviceSpriteRegistry.LIGHT_BLUE_BRIGHT,
                        false
                );
                syncWorkbenchLight(dev.square, true);
            }
        } finally {
            if (t0 != 0L) {
                SN2PerfMonitor.recordDuration("workbenchAnim", System.nanoTime() - t0);
            }
        }
    }

    public static void pulseTransferLights(
            IsoObject terminalObj,
            boolean active,
            String zoneName,
            boolean includeWireless,
            NetworkVaultManager vaultMgr
    ) {
        if (terminalObj == null) return;
        IsoGridSquare sq = terminalObj.getSquare();
        if (sq == null) return;

        long t0 = SN2PerfMonitor.isEnabled() ? System.nanoTime() : 0L;
        try {
            pulseTransferLightsInternal(terminalObj, sq, active, zoneName, includeWireless, vaultMgr);
        } finally {
            if (t0 != 0L) {
                SN2PerfMonitor.recordDuration("ledPulse", System.nanoTime() - t0);
            }
        }
    }

    private static void pulseTransferLightsInternal(
            IsoObject terminalObj,
            IsoGridSquare sq,
            boolean active,
            String zoneName,
            boolean includeWireless,
            NetworkVaultManager vaultMgr
    ) {

        SquareKey termKey = new SquareKey(sq.getX(), sq.getY(), sq.getZ());
        if (!active) {
            ACTIVE_TRANSFER_CACHES.remove(termKey);
            TRANSFER_BURST_STATES.entrySet().removeIf(e -> {
                IsoObject obj = e.getKey();
                return obj == null || obj.getSquare() == null || obj.getObjectIndex() < 0;
            });
            TopologyInfo info = scanFromSquare(sq, vaultMgr);
            String steadyMode = resolveSteadyLightMode(info, vaultMgr);
            for (DeviceRef dev : info.allDevices) {
                if (dev.square == null) continue;
                SquareKey key = new SquareKey(dev.square.getX(), dev.square.getY(), dev.square.getZ());
                TRANSFER_BURST_STATES.remove(dev.object);
                if (DeviceSpriteRegistry.TYPE_WORKBENCH.equals(dev.type) && WORKING_WORKBENCH_SQUARES.contains(key)) {
                    continue;
                }
                int mask = DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)
                        ? computeCableMask(dev.square)
                        : 0;
                DeviceSpriteRegistry.applyDeviceVisual(dev.object, dev.type, dev.dir, mask, steadyMode);
            }
            return;
        }

        long now = System.currentTimeMillis();
        String zoneKey = (zoneName != null && !zoneName.isEmpty()) ? zoneName : "NORMAL";
        ActiveTransferCache cache = ACTIVE_TRANSFER_CACHES.get(termKey);
        if (cache == null
                || now >= cache.expiresAtMs
                || cache.includeWireless != includeWireless
                || !cache.zoneName.equalsIgnoreCase(zoneKey)) {
            ACTIVE_TRANSFER_CACHES.entrySet().removeIf(e -> now >= e.getValue().expiresAtMs);
            TRANSFER_BURST_STATES.entrySet().removeIf(e -> {
                IsoObject obj = e.getKey();
                return obj == null || obj.getSquare() == null || obj.getObjectIndex() < 0;
            });
            TopologyInfo info = scanFromSquare(sq, vaultMgr);
            String steadyMode = resolveSteadyLightMode(info, vaultMgr);
            ActiveTransferCache nextCache = new ActiveTransferCache();
            nextCache.expiresAtMs = now + TRANSFER_CACHE_TTL_MS;
            nextCache.zoneName = zoneKey;
            nextCache.includeWireless = includeWireless;
            nextCache.steadyMode = steadyMode;

            if (info.conflict || !info.powered || info.hostTerminal == null) {
                nextCache.unavailable = true;
                nextCache.targets = List.of();
                ACTIVE_TRANSFER_CACHES.put(termKey, nextCache);
                for (DeviceRef dev : info.allDevices) {
                    if (dev.square == null) continue;
                    SquareKey key = new SquareKey(dev.square.getX(), dev.square.getY(), dev.square.getZ());
                    TRANSFER_BURST_STATES.remove(dev.object);
                    if (DeviceSpriteRegistry.TYPE_WORKBENCH.equals(dev.type) && WORKING_WORKBENCH_SQUARES.contains(key)) {
                        continue;
                    }
                    int mask = DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)
                            ? computeCableMask(dev.square)
                            : 0;
                    DeviceSpriteRegistry.applyDeviceVisual(dev.object, dev.type, dev.dir, mask, steadyMode);
                }
                return;
            }

            boolean matchCrate = "BOTH".equalsIgnoreCase(zoneKey) || !"FRIDGE".equalsIgnoreCase(zoneKey);
            boolean matchFridge = "BOTH".equalsIgnoreCase(zoneKey) || "FRIDGE".equalsIgnoreCase(zoneKey);
            List<DeviceRef> targets = new ArrayList<>();
            for (DeviceRef dev : info.allDevices) {
                if (dev.square == null) continue;
                SquareKey key = new SquareKey(dev.square.getX(), dev.square.getY(), dev.square.getZ());
                if (DeviceSpriteRegistry.TYPE_WORKBENCH.equals(dev.type) && WORKING_WORKBENCH_SQUARES.contains(key)) {
                    continue;
                }
                boolean participates = (matchCrate && DeviceSpriteRegistry.TYPE_CRATE.equals(dev.type))
                        || (matchFridge && DeviceSpriteRegistry.TYPE_FRIDGE.equals(dev.type))
                        || (includeWireless && DeviceSpriteRegistry.TYPE_WIRELESS_STATION.equals(dev.type));
                if (participates) {
                    targets.add(dev);
                } else if (TRANSFER_BURST_STATES.remove(dev.object) != null) {
                    int mask = DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)
                            ? computeCableMask(dev.square)
                            : 0;
                    DeviceSpriteRegistry.applyDeviceVisual(dev.object, dev.type, dev.dir, mask, steadyMode);
                }
            }
            nextCache.unavailable = false;
            nextCache.targets = targets;
            ACTIVE_TRANSFER_CACHES.put(termKey, nextCache);
            cache = nextCache;
        }

        if (cache.unavailable || cache.targets.isEmpty()) {
            return;
        }

        int targetCount = cache.targets.size();
        ThreadLocalRandom rng = ThreadLocalRandom.current();
        for (DeviceRef dev : cache.targets) {
            if (dev.square == null || dev.object == null) continue;

            DeviceBurstState state = TRANSFER_BURST_STATES.get(dev.object);
            if (state == null) {
                state = new DeviceBurstState();
                state.currentlyOff = false;
                state.blinksLeftInBurst = 0;
                state.blueTicksLeft = (targetCount <= 1) ? rng.nextInt(4, 14) : rng.nextInt(3, 28);
                TRANSFER_BURST_STATES.put(dev.object, state);
            }

            String lightMode;
            if (state.currentlyOff) {
                // Strictly 1 tick dark: always snap straight back to bright blue
                state.currentlyOff = false;
                lightMode = DeviceSpriteRegistry.LIGHT_BLUE_BRIGHT;
                if (state.blinksLeftInBurst <= 0) {
                    state.blueTicksLeft = (targetCount <= 1) ? rng.nextInt(12, 30) : rng.nextInt(16, 45);
                }
            } else if (state.blinksLeftInBurst > 0) {
                // Fire one crisp 1-tick dark blip
                state.currentlyOff = true;
                state.blinksLeftInBurst--;
                lightMode = DeviceSpriteRegistry.LIGHT_OFF;
            } else {
                // Long steady bright blue rest
                lightMode = DeviceSpriteRegistry.LIGHT_BLUE_BRIGHT;
                state.blueTicksLeft--;
                if (state.blueTicksLeft <= 0) {
                    state.blinksLeftInBurst = rng.nextInt(1, 4); // 1 to 3 rapid blips
                }
            }

            if (!lightMode.equals(state.lastAppliedLight)) {
                DeviceSpriteRegistry.applyOverlayLight(dev.object, dev.type, dev.dir, 0, lightMode);
                SN2PerfMonitor.recordCount("ledOverlay");
                state.lastAppliedLight = lightMode;
            }
        }
    }

    private static void hsvToRgb(float hueDeg, float[] outRgb) {
        float h = ((hueDeg % 360.0f) + 360.0f) % 360.0f / 60.0f;
        int sector = (int) Math.floor(h);
        float f = h - sector;
        float q = 1.0f - f;
        switch (sector % 6) {
            case 0 -> { outRgb[0] = 1.0f; outRgb[1] = f;    outRgb[2] = 0.0f; }
            case 1 -> { outRgb[0] = q;    outRgb[1] = 1.0f; outRgb[2] = 0.0f; }
            case 2 -> { outRgb[0] = 0.0f; outRgb[1] = 1.0f; outRgb[2] = f;    }
            case 3 -> { outRgb[0] = 0.0f; outRgb[1] = q;    outRgb[2] = 1.0f; }
            case 4 -> { outRgb[0] = f;    outRgb[1] = 0.0f; outRgb[2] = 1.0f; }
            default -> { outRgb[0] = 1.0f; outRgb[1] = 0.0f; outRgb[2] = q;   }
        }
    }

    private static void tickSingleDisco(
            DiscoState state,
            NetworkVaultManager vaultMgr,
            long now,
            boolean forceInit
    ) {
        if (state == null || state.terminalObj == null) return;
        IsoGridSquare sq = state.terminalObj.getSquare();
        if (sq == null) return;

        if (forceInit || now >= state.topologyExpiresAtMs) {
            TopologyInfo info = scanFromSquareInternal(sq, null);
            List<DeviceRef> solids = new ArrayList<>();
            List<DeviceRef> cables = new ArrayList<>();
            for (DeviceRef dev : info.allDevices) {
                if (dev == null || dev.object == null || dev.square == null) continue;
                if (DeviceSpriteRegistry.TYPE_CABLE.equals(dev.type)) {
                    cables.add(dev);
                } else {
                    solids.add(dev);
                }
            }
            state.solidDevices = solids;
            state.cables = cables;
            state.topologyExpiresAtMs = now + 3000L;
        }

        ThreadLocalRandom rng = ThreadLocalRandom.current();
        float[] rgb = new float[3];

        // Cables & under-device floor cable stubs: flash slower (1400 ms) with one unified RGB color
        if (forceInit || now >= state.cableNextFlashMs) {
            if (forceInit) {
                state.cableHue = rng.nextFloat() * 360.0f;
            } else {
                state.cableHue = (state.cableHue + 70.0f + rng.nextFloat() * 220.0f) % 360.0f;
            }
            hsvToRgb(state.cableHue, rgb);
            state.cableR = rgb[0];
            state.cableG = rgb[1];
            state.cableB = rgb[2];
            state.cableNextFlashMs = now + 1400L;

            for (DeviceRef cable : state.cables) {
                if (cable.object == null || cable.square == null) continue;
                int mask = computeCableMask(cable.square);
                DeviceSpriteRegistry.applyDeviceRgbLight(
                        cable.object,
                        cable.type,
                        cable.dir,
                        mask,
                        state.cableR,
                        state.cableG,
                        state.cableB
                );
            }
            Set<IsoGridSquare> syncedFloors = new HashSet<>();
            for (DeviceRef solid : state.solidDevices) {
                if (solid.square == null || !syncedFloors.add(solid.square)) continue;
                int stubMask = computeDeviceCableStubMask(solid.square);
                if (stubMask > 0) {
                    DeviceSpriteRegistry.syncDeviceFloorCableStubRgb(
                            solid.square,
                            stubMask,
                            state.cableR,
                            state.cableG,
                            state.cableB
                    );
                }
            }
        }

        // All non-cable devices: flash faster (180-420 ms) with independent random RGB colors
        for (DeviceRef dev : state.solidDevices) {
            if (dev.object == null || dev.square == null) continue;
            Long nextMs = state.deviceNextFlashMs.get(dev.object);
            if (forceInit || nextMs == null || now >= nextMs) {
                hsvToRgb(rng.nextFloat() * 360.0f, rgb);
                DeviceSpriteRegistry.applyDeviceRgbLight(
                        dev.object,
                        dev.type,
                        dev.dir,
                        0,
                        rgb[0],
                        rgb[1],
                        rgb[2]
                );
                state.deviceNextFlashMs.put(dev.object, now + rng.nextLong(180L, 420L));
            }
        }
    }

    public static boolean toggleDiscoMode(IsoObject terminalObj, NetworkVaultManager vaultMgr) {
        if (terminalObj == null || SN2NetMode.isHeadlessServer()) return false;
        IsoGridSquare sq = terminalObj.getSquare();
        if (sq == null) return false;
        SquareKey key = new SquareKey(sq.getX(), sq.getY(), sq.getZ());
        if (DISCO_STATES.remove(key) != null) {
            if (!SN2NetMode.isClient()) {
                refreshNeighborhood(sq, vaultMgr);
            }
            return false;
        }
        DiscoState state = new DiscoState();
        state.terminalObj = terminalObj;
        DISCO_STATES.put(key, state);
        tickSingleDisco(state, vaultMgr, System.currentTimeMillis(), true);
        return true;
    }

    public static boolean isDiscoMode(IsoObject terminalObj) {
        if (terminalObj == null) return false;
        IsoGridSquare sq = terminalObj.getSquare();
        if (sq == null) return false;
        return DISCO_STATES.containsKey(new SquareKey(sq.getX(), sq.getY(), sq.getZ()));
    }

    public static boolean hasAnyDiscoActive() {
        return !DISCO_STATES.isEmpty();
    }

    public static void clearDiscoModes() {
        DISCO_STATES.clear();
    }

    public static void tickDiscoModes(NetworkVaultManager vaultMgr) {
        if (DISCO_STATES.isEmpty() || SN2NetMode.isHeadlessServer()) {
            return;
        }
        long now = System.currentTimeMillis();
        var it = DISCO_STATES.entrySet().iterator();
        while (it.hasNext()) {
            DiscoState state = it.next().getValue();
            IsoObject termObj = (state != null) ? state.terminalObj : null;
            if (termObj == null || termObj.getSquare() == null || termObj.getObjectIndex() < 0) {
                it.remove();
                continue;
            }
            tickSingleDisco(state, vaultMgr, now, false);
        }
    }
}
