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
 * Manages isolated per-terminal StorageVault instances and atomic binary persistence (v5 format).
 * Maintains backward-compatible migration for legacy v1-v4 saves via a one-time LEGACY_DEFAULT slot.
 */
public final class NetworkVaultManager {

    public static final String LEGACY_NETWORK_ID = "LEGACY_DEFAULT";

    private static final int MAGIC = 0x534E3256; // "SN2V"
    private static final int FORMAT_VERSION_V1 = 1;
    private static final int FORMAT_VERSION_V2 = 2;
    private static final int FORMAT_VERSION_V3 = 3;
    private static final int FORMAT_VERSION_V4 = 4;
    private static final int FORMAT_VERSION_V5 = 5;

    private final Map<String, StorageVault> vaults = new LinkedHashMap<>();
    private boolean legacyClaimed = false;
    private boolean managerDirty = false;

    public synchronized void clear() {
        vaults.clear();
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
        try (DataOutputStream out = new DataOutputStream(new BufferedOutputStream(Files.newOutputStream(tmp)))) {
            out.writeInt(MAGIC);
            out.writeInt(FORMAT_VERSION_V5);
            out.writeInt(toWrite.size());
            for (Map.Entry<String, StorageVault> e : toWrite) {
                out.writeUTF(e.getKey());
                e.getValue().writeVaultPayload(out);
            }
            out.flush();
        }

        try {
            Files.move(tmp, path, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException atomicUnsupported) {
            Files.move(tmp, path, StandardCopyOption.REPLACE_EXISTING);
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
            if (version < FORMAT_VERSION_V1 || version > FORMAT_VERSION_V5) {
                throw new IOException("Unsupported StorageNetwork2 save version: " + version);
            }

            if (version == FORMAT_VERSION_V5) {
                int count = in.readInt();
                for (int i = 0; i < count; i++) {
                    String netId = in.readUTF();
                    StorageVault vault = new StorageVault();
                    vault.readVaultPayload(in, version, fallbackNow, true);
                    if (!vault.isEmptyAllZones()) {
                        vaults.put(netId, vault);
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
