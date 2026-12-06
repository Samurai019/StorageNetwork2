package com.storagenetwork2;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Manages isolated per-terminal StorageVault instances and atomic binary persistence (v6 format).
 * Maintains backward-compatible migration for legacy v1-v4 saves via a one-time LEGACY_DEFAULT slot,
 * and persists network topology snapshots for map-wide wireless access across unloaded chunks.
 */
public final class NetworkVaultManager {

    public static final String LEGACY_NETWORK_ID = "LEGACY_DEFAULT";

    private static final int MAGIC = 0x534E3256; // "SN2V"
    private static final int FORMAT_VERSION_V1 = 1;
    private static final int FORMAT_VERSION_V2 = 2;
    private static final int FORMAT_VERSION_V3 = 3;
    private static final int FORMAT_VERSION_V4 = 4;
    private static final int FORMAT_VERSION_V5 = 5;
    private static final int FORMAT_VERSION_V6 = 6;
    private static final int FORMAT_VERSION_V7 = 7;

    public static final class NetworkSnapshot {
        public final int tx;
        public final int ty;
        public final int tz;
        public final boolean hasWirelessStation;
        public final int wirelessStationCount;
        public final int crateCount;
        public final int fridgeCount;
        public final int incineratorCount;
        public final int workbenchCount;
        public final int cableCount;
        public final double normalMaxWeight;
        public final double fridgeMaxWeight;
        public final boolean hasIncinerator;
        public final boolean hasWorkbench;
        public final boolean conflict;
        public final boolean lastPowered;
        public final boolean hadGeneratorPower;
        public double backupBatteryCharge;
        public final double backupBatteryCapMult;
        public final String backupBatteryName;

        public NetworkSnapshot(
                int tx, int ty, int tz,
                boolean hasWirelessStation, int wirelessStationCount,
                int crateCount, int fridgeCount, int incineratorCount, int workbenchCount, int cableCount,
                double normalMaxWeight, double fridgeMaxWeight,
                boolean hasIncinerator, boolean hasWorkbench,
                boolean conflict, boolean lastPowered, boolean hadGeneratorPower,
                double backupBatteryCharge, double backupBatteryCapMult, String backupBatteryName
        ) {
            this.tx = tx;
            this.ty = ty;
            this.tz = tz;
            this.hasWirelessStation = hasWirelessStation;
            this.wirelessStationCount = wirelessStationCount;
            this.crateCount = crateCount;
            this.fridgeCount = fridgeCount;
            this.incineratorCount = incineratorCount;
            this.workbenchCount = workbenchCount;
            this.cableCount = cableCount;
            this.normalMaxWeight = normalMaxWeight;
            this.fridgeMaxWeight = fridgeMaxWeight;
            this.hasIncinerator = hasIncinerator;
            this.hasWorkbench = hasWorkbench;
            this.conflict = conflict;
            this.lastPowered = lastPowered;
            this.hadGeneratorPower = hadGeneratorPower;
            this.backupBatteryCharge = backupBatteryCharge;
            this.backupBatteryCapMult = backupBatteryCapMult > 0.0 ? backupBatteryCapMult : 1.0;
            this.backupBatteryName = backupBatteryName != null ? backupBatteryName : "";
        }

        public boolean sameTopologyAs(NetworkSnapshot o) {
            if (o == null) return false;
            return tx == o.tx && ty == o.ty && tz == o.tz
                    && hasWirelessStation == o.hasWirelessStation
                    && wirelessStationCount == o.wirelessStationCount
                    && crateCount == o.crateCount
                    && fridgeCount == o.fridgeCount
                    && incineratorCount == o.incineratorCount
                    && workbenchCount == o.workbenchCount
                    && cableCount == o.cableCount
                    && Double.compare(normalMaxWeight, o.normalMaxWeight) == 0
                    && Double.compare(fridgeMaxWeight, o.fridgeMaxWeight) == 0
                    && hasIncinerator == o.hasIncinerator
                    && hasWorkbench == o.hasWorkbench
                    && conflict == o.conflict
                    && lastPowered == o.lastPowered
                    && hadGeneratorPower == o.hadGeneratorPower
                    && Double.compare(backupBatteryCharge, o.backupBatteryCharge) == 0
                    && Double.compare(backupBatteryCapMult, o.backupBatteryCapMult) == 0
                    && backupBatteryName.equals(o.backupBatteryName);
        }
    }

    private final Map<String, StorageVault> vaults = new LinkedHashMap<>();
    private final Map<String, NetworkSnapshot> snapshots = new LinkedHashMap<>();
    private boolean legacyClaimed = false;
    private boolean managerDirty = false;

    public synchronized void clear() {
        vaults.clear();
        snapshots.clear();
        legacyClaimed = false;
        managerDirty = false;
    }

    public synchronized String allocateNetworkId() {
        return "net_" + UUID.randomUUID().toString().replace("-", "").substring(0, 12);
    }

    /**
     * Claims the migrated legacy vault ID if one exists in memory from a v1-v4 save
     * and hasn't been bound to a terminal yet; otherwise allocates a new network ID.
     */
    public synchronized String claimLegacyOrAllocate() {
        if (!legacyClaimed && vaults.containsKey(LEGACY_NETWORK_ID)) {
            legacyClaimed = true;
            return LEGACY_NETWORK_ID;
        }
        return allocateNetworkId();
    }

    public synchronized StorageVault getOrCreate(String networkId) {
        if (networkId == null || networkId.isEmpty()) {
            return null;
        }
        return vaults.computeIfAbsent(networkId, k -> new StorageVault());
    }

    public synchronized StorageVault getIfPresent(String networkId) {
        if (networkId == null || networkId.isEmpty()) {
            return null;
        }
        return vaults.get(networkId);
    }

    public synchronized void removeVault(String networkId) {
        if (networkId == null || networkId.isEmpty()) return;
        if (vaults.remove(networkId) != null) {
            managerDirty = true;
        }
        if (snapshots.remove(networkId) != null) {
            managerDirty = true;
        }
    }

    public synchronized void updateSnapshot(String networkId, NetworkTopology.TopologyInfo info) {
        if (networkId == null || networkId.isEmpty() || info == null || info.conflict || info.hostTerminal == null) {
            return;
        }
        var sq = info.hostTerminal.getSquare();
        if (sq == null) {
            return;
        }
        boolean hadGen = false;
        try {
            hadGen = sq.haveElectricity();
        } catch (Throwable ignored) {
        }
        NetworkSnapshot next = new NetworkSnapshot(
                sq.getX(), sq.getY(), sq.getZ(),
                info.hasWirelessStation,
                info.wirelessStations.size(),
                info.crates.size(),
                info.fridges.size(),
                info.incinerators.size(),
                info.workbenchCount,
                info.cables.size(),
                info.normalMaxWeight,
                info.fridgeMaxWeight,
                info.hasIncinerator,
                info.hasWorkbench,
                info.conflict,
                info.powered,
                hadGen,
                info.backupBatteryCharge,
                info.backupBatteryCapMult,
                info.backupBatteryName
        );
        NetworkSnapshot prev = snapshots.get(networkId);
        if (!next.sameTopologyAs(prev)) {
            snapshots.put(networkId, next);
            managerDirty = true;
        }
    }

    public synchronized double drainSnapshotBackupBattery(String networkId, double weightKg) {
        NetworkSnapshot s = getSnapshot(networkId);
        if (s == null || s.backupBatteryCharge <= 0.0) return 0.0;
        double perKg = SN2SandboxConfig.getWirelessBatteryDrainPerKg();
        double delta = (Math.max(0.0, weightKg) * perKg) / Math.max(1.0, s.backupBatteryCapMult);
        double next = Math.max(0.0, s.backupBatteryCharge - delta);
        if (Double.compare(next, s.backupBatteryCharge) != 0) {
            s.backupBatteryCharge = next;
            managerDirty = true;
        }
        return next;
    }

    public synchronized NetworkSnapshot getSnapshot(String networkId) {
        if (networkId == null || networkId.isEmpty()) return null;
        return snapshots.get(networkId);
    }

    public synchronized boolean isDirty() {
        if (managerDirty) return true;
        for (StorageVault v : vaults.values()) {
            if (v.isDirty()) return true;
        }
        return false;
    }

    public synchronized int getNetworkCount() {
        return vaults.size();
    }

    public synchronized long getTotalItemsAllNetworks() {
        long sum = 0L;
        for (StorageVault v : vaults.values()) {
            sum += v.getTotalItemsAllZones();
        }
        return sum;
    }

    public synchronized void saveToFile(Path path) throws IOException {
        if (path == null) {
            return;
        }
        Path parent = path.getParent();
        if (parent != null && !Files.exists(parent)) {
            Files.createDirectories(parent);
        }

        // Only persist non-empty vaults to keep save files tidy
        List<Map.Entry<String, StorageVault>> toWrite = new ArrayList<>();
        for (Map.Entry<String, StorageVault> e : vaults.entrySet()) {
            if (!e.getValue().isEmptyAllZones()) {
                toWrite.add(e);
            }
        }

        Path tmp = path.resolveSibling(path.getFileName().toString() + ".tmp");
        try {
            try (DataOutputStream out = new DataOutputStream(new BufferedOutputStream(Files.newOutputStream(tmp)))) {
                out.writeInt(MAGIC);
                out.writeInt(FORMAT_VERSION_V7);
                out.writeInt(toWrite.size());
                for (Map.Entry<String, StorageVault> e : toWrite) {
                    out.writeUTF(e.getKey());
                    e.getValue().writeVaultPayload(out);
                }
                out.writeInt(snapshots.size());
                for (Map.Entry<String, NetworkSnapshot> e : snapshots.entrySet()) {
                    NetworkSnapshot s = e.getValue();
                    out.writeUTF(e.getKey());
                    out.writeInt(s.tx);
                    out.writeInt(s.ty);
                    out.writeInt(s.tz);
                    out.writeBoolean(s.hasWirelessStation);
                    out.writeInt(s.wirelessStationCount);
                    out.writeInt(s.crateCount);
                    out.writeInt(s.fridgeCount);
                    out.writeInt(s.incineratorCount);
                    out.writeInt(s.workbenchCount);
                    out.writeInt(s.cableCount);
                    out.writeDouble(s.normalMaxWeight);
                    out.writeDouble(s.fridgeMaxWeight);
                    out.writeBoolean(s.hasIncinerator);
                    out.writeBoolean(s.hasWorkbench);
                    out.writeBoolean(s.conflict);
                    out.writeBoolean(s.lastPowered);
                    out.writeBoolean(s.hadGeneratorPower);
                    out.writeDouble(s.backupBatteryCharge);
                    out.writeDouble(s.backupBatteryCapMult);
                    out.writeUTF(s.backupBatteryName);
                }
                out.flush();
            }

            try {
                Files.move(tmp, path, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
            } catch (IOException atomicUnsupported) {
                Files.move(tmp, path, StandardCopyOption.REPLACE_EXISTING);
            }
        } catch (IOException ex) {
            try {
                Files.deleteIfExists(tmp);
            } catch (IOException ignored) {
            }
            throw ex;
        }

        for (StorageVault v : vaults.values()) {
            v.clearDirty();
        }
        managerDirty = false;
    }

    public synchronized void loadFromFile(Path path) throws IOException {
        clear();
        if (path == null || !Files.exists(path)) {
            return;
        }

        double fallbackNow = ItemClassifier.currentWorldAgeHours();
        try (DataInputStream in = new DataInputStream(new BufferedInputStream(Files.newInputStream(path)))) {
            int magic = in.readInt();
            if (magic != MAGIC) {
                throw new IOException("Invalid StorageNetwork2 save header: 0x" + Integer.toHexString(magic));
            }
            int version = in.readInt();
            if (version < FORMAT_VERSION_V1 || version > FORMAT_VERSION_V7) {
                throw new IOException("Unsupported StorageNetwork2 save version: " + version);
            }

            if (version >= FORMAT_VERSION_V5) {
                // Already migrated save: prevent newly placed terminals from claiming LEGACY_DEFAULT
                legacyClaimed = true;
                int count = in.readInt();
                if (count < 0 || count > 100_000) {
                    throw new IOException("Corrupt vault count in save: " + count);
                }
                for (int i = 0; i < count; i++) {
                    String netId = in.readUTF();
                    StorageVault vault = new StorageVault();
                    vault.readVaultPayload(in, version, fallbackNow, true);
                    if (!vault.isEmptyAllZones()) {
                        vaults.put(netId, vault);
                    }
                }
                if (version >= FORMAT_VERSION_V6) {
                    int snapCount = in.readInt();
                    if (snapCount < 0 || snapCount > 100_000) {
                        throw new IOException("Corrupt snapshot count in save: " + snapCount);
                    }
                    for (int i = 0; i < snapCount; i++) {
                        String netId = in.readUTF();
                        int tx = in.readInt();
                        int ty = in.readInt();
                        int tz = in.readInt();
                        boolean hasWireless = in.readBoolean();
                        int wirelessCount = in.readInt();
                        int crateCount = in.readInt();
                        int fridgeCount = in.readInt();
                        int incinCount = in.readInt();
                        int wbCount = in.readInt();
                        int cableCount = in.readInt();
                        double normalMax = in.readDouble();
                        double fridgeMax = in.readDouble();
                        boolean hasIncin = in.readBoolean();
                        boolean hasWb = in.readBoolean();
                        boolean conflict = in.readBoolean();
                        boolean lastPowered = in.readBoolean();
                        boolean hadGen = in.readBoolean();
                        double batCharge = (version >= FORMAT_VERSION_V7) ? in.readDouble() : 0.0;
                        double batMult = (version >= FORMAT_VERSION_V7) ? in.readDouble() : 1.0;
                        String batName = (version >= FORMAT_VERSION_V7) ? in.readUTF() : "";
                        snapshots.put(netId, new NetworkSnapshot(
                                tx, ty, tz, hasWireless, wirelessCount,
                                crateCount, fridgeCount, incinCount, wbCount, cableCount,
                                normalMax, fridgeMax, hasIncin, hasWb,
                                conflict, lastPowered, hadGen,
                                batCharge, batMult, batName
                        ));
                    }
                }
            } else if (version == FORMAT_VERSION_V4) {
                in.readDouble(); // legacy normalBonusWeight
                in.readDouble(); // legacy fridgeBonusWeight
                in.readBoolean(); // legacy hasTrashModule
                int recCount = in.readInt();
                for (int r = 0; r < recCount; r++) {
                    in.readUTF();
                    in.readUTF();
                    in.readInt();
                    in.readDouble();
                }
                StorageVault legacy = new StorageVault();
                legacy.readVaultPayload(in, version, fallbackNow, true);
                if (!legacy.isEmptyAllZones()) {
                    vaults.put(LEGACY_NETWORK_ID, legacy);
                }
            } else {
                if (version >= FORMAT_VERSION_V2) {
                    in.readInt();
                    in.readBoolean();
                    in.readBoolean();
                }
                if (version >= FORMAT_VERSION_V3) {
                    in.readBoolean();
                }
                StorageVault legacy = new StorageVault();
                legacy.readVaultPayload(in, version, fallbackNow, false);
                if (!legacy.isEmptyAllZones()) {
                    vaults.put(LEGACY_NETWORK_ID, legacy);
                }
            }
        }
        managerDirty = false;
    }
}
