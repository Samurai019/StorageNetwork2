package com.storagenetwork2;

import zombie.inventory.InventoryItem;
import zombie.inventory.ItemContainer;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/**
 * Core in-memory AE2-style virtual storage vault with:
 * - Save-wide shared storage & 5-tier weight capacity (100 / 300 / 1000 / 3000 / 10000)
 * - Preservation upgrade modules (Fridge using Sandbox FridgeFactor, Freezer with zero decay)
 * - Atomic binary persistence (v2 format, backward-compatible with v1)
 */
public final class StorageVault {

    private static final int MAGIC = 0x534E3256; // "SN2V"
    private static final int FORMAT_VERSION_V1 = 1;
    private static final int FORMAT_VERSION_V2 = 2;
    private static final int FORMAT_VERSION_V3 = 3;

    public static final double[] WEIGHT_TIERS = { 100.0, 300.0, 1000.0, 3000.0, 10000.0 };

    private final Map<String, StorageEntry> entries = new LinkedHashMap<>();
    private long totalItems = 0L;
    private double totalWeight = 0.0;
    private int weightTier = 0; // 0..4
    private boolean hasFridgeModule = false;
    private boolean hasFreezerModule = false;
    private boolean hasTrashModule = false;
    private boolean dirty = false;

    public static final class DepositOutcome {
        public final boolean ok;
        public final String reason; // "OK", "NULL", "OVERWEIGHT", "ERROR"
        public final double itemWeight;
        public final double currentWeight;
        public final double maxWeight;

        public DepositOutcome(boolean ok, String reason, double itemWeight, double currentWeight, double maxWeight) {
            this.ok = ok;
            this.reason = reason;
            this.itemWeight = itemWeight;
            this.currentWeight = currentWeight;
            this.maxWeight = maxWeight;
        }
    }

    public static final class QueryResult {
        public final int totalMatched;
        public final int totalTypes;
        public final long totalItems;
        public final double totalWeight;
        public final double maxWeight;
        public final int weightTier;
        public final boolean hasFridge;
        public final boolean hasFreezer;
        public final boolean hasTrash;
        public final List<StorageEntry> page;
        public final Map<String, Integer> categoryCounts;

        public QueryResult(
                int totalMatched,
                int totalTypes,
                long totalItems,
                double totalWeight,
                double maxWeight,
                int weightTier,
                boolean hasFridge,
                boolean hasFreezer,
                boolean hasTrash,
                List<StorageEntry> page,
                Map<String, Integer> categoryCounts
        ) {
            this.totalMatched = totalMatched;
            this.totalTypes = totalTypes;
            this.totalItems = totalItems;
            this.totalWeight = totalWeight;
            this.maxWeight = maxWeight;
            this.weightTier = weightTier;
            this.hasFridge = hasFridge;
            this.hasFreezer = hasFreezer;
            this.hasTrash = hasTrash;
            this.page = page;
            this.categoryCounts = categoryCounts;
        }
    }

    public synchronized void clear() {
        entries.clear();
        totalItems = 0L;
        totalWeight = 0.0;
        weightTier = 0;
        hasFridgeModule = false;
        hasFreezerModule = false;
        hasTrashModule = false;
        dirty = false;
    }

    public synchronized boolean isDirty() {
        return dirty;
    }

    public synchronized int getTotalTypes() {
        return entries.size();
    }

    public synchronized long getTotalItems() {
        return totalItems;
    }

    public synchronized double getTotalWeight() {
        return Math.max(0.0, totalWeight);
    }

    public synchronized int getWeightTier() {
        return weightTier;
    }

    public synchronized int getMaxWeightTier() {
        return WEIGHT_TIERS.length - 1;
    }

    public synchronized double getMaxWeight() {
        int idx = Math.max(0, Math.min(WEIGHT_TIERS.length - 1, weightTier));
        return WEIGHT_TIERS[idx];
    }

    public synchronized double getNextMaxWeight() {
        if (weightTier >= WEIGHT_TIERS.length - 1) {
            return -1.0;
        }
        return WEIGHT_TIERS[weightTier + 1];
    }

    public synchronized boolean hasFridgeModule() {
        return hasFridgeModule;
    }

    public synchronized boolean hasFreezerModule() {
        return hasFreezerModule;
    }

    public synchronized boolean hasTrashModule() {
        return hasTrashModule;
    }

    public synchronized boolean canUpgradeWeight() {
        return weightTier < WEIGHT_TIERS.length - 1;
    }

    public synchronized boolean upgradeWeightTier() {
        if (!canUpgradeWeight()) {
            return false;
        }
        weightTier++;
        dirty = true;
        return true;
    }

    public synchronized boolean installFridgeModule() {
        if (hasFridgeModule) {
            return false;
        }
        hasFridgeModule = true;
        dirty = true;
        return true;
    }

    public synchronized boolean installFreezerModule() {
        if (hasFreezerModule) {
            return false;
        }
        hasFreezerModule = true;
        dirty = true;
        return true;
    }

    public synchronized boolean installTrashModule() {
        if (hasTrashModule) {
            return false;
        }
        hasTrashModule = true;
        dirty = true;
        return true;
    }

    /**
     * Permanently deletes up to {@code requestedCount} items from {@code bucketKey}.
     * Requires the Trash module to be installed.
     */
    public synchronized int deleteItems(String bucketKey, int requestedCount) {
        if (!hasTrashModule || bucketKey == null || requestedCount <= 0) {
            return 0;
        }
        StorageEntry entry = entries.get(bucketKey);
        if (entry == null || entry.isEmpty()) {
            return 0;
        }

        int deleted = 0;
        int limit = (int) Math.min(requestedCount, entry.getCount());
        if (entry.mode == StorageEntry.MODE_PURE_STACK) {
            long taken = entry.takePureCount(limit);
            deleted = (int) taken;
            totalItems -= taken;
            totalWeight = Math.max(0.0, totalWeight - (double) entry.unitWeight * taken);
        } else {
            for (int i = 0; i < limit; i++) {
                if (entry.popSnapshot() == null) break;
                deleted++;
                totalItems--;
                totalWeight = Math.max(0.0, totalWeight - entry.unitWeight);
            }
        }

        if (entry.isEmpty()) {
            entries.remove(bucketKey);
        }
        if (totalItems <= 0) {
            totalItems = 0;
            totalWeight = 0.0;
        }
        if (deleted > 0) {
            dirty = true;
        }
        return deleted;
    }

    public synchronized int getPureStackBucketCount() {
        int c = 0;
        for (StorageEntry e : entries.values()) {
            if (e.mode == StorageEntry.MODE_PURE_STACK) c++;
        }
        return c;
    }

    public synchronized int getSnapshotBucketCount() {
        int c = 0;
        for (StorageEntry e : entries.values()) {
            if (e.mode == StorageEntry.MODE_SNAPSHOT_LIST) c++;
        }
        return c;
    }

    /**
     * Captures and stores one InventoryItem into the vault if within weight capacity.
     */
    public synchronized DepositOutcome deposit(InventoryItem item) throws IOException {
        double maxW = getMaxWeight();
        if (item == null) {
            return new DepositOutcome(false, "NULL", 0.0, getTotalWeight(), maxW);
        }

        double itemW = Math.max(0.0, ItemClassifier.computeTotalWeight(item));
        if (totalWeight + itemW > maxW + 1e-4) {
            return new DepositOutcome(false, "OVERWEIGHT", itemW, getTotalWeight(), maxW);
        }

        ItemClassifier.ClassifiedItem classified = ItemClassifier.classifyAndCapture(item);
        StorageEntry entry = entries.get(classified.bucketKey);
        if (entry == null) {
            entry = new StorageEntry(
                    classified.mode,
                    classified.bucketKey,
                    classified.fullType,
                    classified.displayName,
                    classified.category,
                    classified.detailTag,
                    classified.unitWeight
            );
            entries.put(classified.bucketKey, entry);
        }

        if (classified.mode == StorageEntry.MODE_PURE_STACK) {
            entry.addPureCount(1L);
        } else {
            entry.pushSnapshot(classified.snapshot);
        }
        totalItems++;
        totalWeight += entry.unitWeight;
        dirty = true;
        return new DepositOutcome(true, "OK", entry.unitWeight, getTotalWeight(), maxW);
    }

    /**
     * Withdraws up to {@code requestedCount} items from {@code bucketKey} into {@code targetContainer}.
     */
    public synchronized int withdraw(String bucketKey, int requestedCount, ItemContainer targetContainer) {
        if (bucketKey == null || requestedCount <= 0 || targetContainer == null) {
            return 0;
        }
        StorageEntry entry = entries.get(bucketKey);
        if (entry == null || entry.isEmpty()) {
            return 0;
        }

        int withdrawn = 0;
        int limit = (int) Math.min(requestedCount, entry.getCount());

        if (entry.mode == StorageEntry.MODE_PURE_STACK) {
            for (int i = 0; i < limit; i++) {
                try {
                    InventoryItem created = ItemClassifier.createPureItem(entry.fullType);
                    ensureContainerUniqueId(created, targetContainer);
                    targetContainer.AddItem(created);
                    entry.takePureCount(1L);
                    totalItems--;
                    totalWeight = Math.max(0.0, totalWeight - entry.unitWeight);
                    withdrawn++;
                } catch (IOException ex) {
                    System.err.println("[StorageNetwork2] Failed to create pure item " + entry.fullType + ": " + ex.getMessage());
                    break;
                }
            }
        } else {
            for (int i = 0; i < limit; i++) {
                StorageEntry.SnapshotBlob blob = entry.popSnapshot();
                if (blob == null) {
                    break;
                }
                try {
                    InventoryItem restored = ItemClassifier.deserializeSnapshot(blob, hasFridgeModule, hasFreezerModule);
                    ensureContainerUniqueId(restored, targetContainer);
                    targetContainer.AddItem(restored);
                    totalItems--;
                    totalWeight = Math.max(0.0, totalWeight - entry.unitWeight);
                    withdrawn++;
                } catch (IOException ex) {
                    entry.pushSnapshot(blob);
                    System.err.println("[StorageNetwork2] Failed to restore snapshot " + entry.fullType + ": " + ex.getMessage());
                    break;
                }
            }
        }

        if (entry.isEmpty()) {
            entries.remove(bucketKey);
        }
        if (totalItems == 0) {
            totalWeight = 0.0;
        }
        if (withdrawn > 0) {
            targetContainer.setDrawDirty(true);
            dirty = true;
        }
        return withdrawn;
    }

    private static void ensureContainerUniqueId(InventoryItem item, ItemContainer targetContainer) {
        int attempts = 0;
        while ((item.getID() == 0 || targetContainer.containsID(item.getID())) && attempts < 16) {
            item.setID(ItemClassifier.nextFreshItemId());
            attempts++;
        }
    }

    public synchronized long getEntryCount(String bucketKey) {
        StorageEntry entry = entries.get(bucketKey);
        return entry != null ? entry.getCount() : 0L;
    }

    public synchronized QueryResult query(
            String searchText,
            String categoryFilter,
            String sortMode,
            boolean ascending,
            int offset,
            int limit
    ) {
        String[] tokens = tokenize(searchText);
        boolean filterCat = categoryFilter != null && !categoryFilter.isEmpty() && !"ALL".equalsIgnoreCase(categoryFilter);

        Map<String, Integer> categoryCounts = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        List<StorageEntry> matched = new ArrayList<>(entries.size());

        for (StorageEntry e : entries.values()) {
            if (e.isEmpty()) continue;
            categoryCounts.merge(e.category, 1, Integer::sum);

            if (filterCat && !e.category.equalsIgnoreCase(categoryFilter)) {
                continue;
            }
            if (tokens.length > 0 && !matchesAllTokens(e, tokens)) {
                continue;
            }
            matched.add(e);
        }

        Comparator<StorageEntry> cmp = buildComparator(sortMode, ascending);
        matched.sort(cmp);

        int safeOffset = Math.max(0, offset);
        int safeLimit = Math.max(1, limit);
        int end = Math.min(matched.size(), safeOffset + safeLimit);
        List<StorageEntry> page = (safeOffset < end)
                ? new ArrayList<>(matched.subList(safeOffset, end))
                : new ArrayList<>();

        return new QueryResult(
                matched.size(),
                entries.size(),
                totalItems,
                getTotalWeight(),
                getMaxWeight(),
                weightTier,
                hasFridgeModule,
                hasFreezerModule,
                hasTrashModule,
                page,
                categoryCounts
        );
    }

    private static String[] tokenize(String searchText) {
        if (searchText == null) return new String[0];
        String trimmed = searchText.trim().toLowerCase();
        if (trimmed.isEmpty()) return new String[0];
        return trimmed.split("\\s+");
    }

    private static boolean matchesAllTokens(StorageEntry entry, String[] tokens) {
        for (String token : tokens) {
            if (!entry.matchesQuery(token)) {
                return false;
            }
        }
        return true;
    }

    private static Comparator<StorageEntry> buildComparator(String sortMode, boolean ascending) {
        String mode = (sortMode == null) ? "COUNT" : sortMode.toUpperCase();
        Comparator<StorageEntry> base;
        switch (mode) {
            case "NAME":
                base = Comparator.comparing((StorageEntry e) -> e.displayName, String.CASE_INSENSITIVE_ORDER)
                        .thenComparing(e -> e.detailTag, String.CASE_INSENSITIVE_ORDER);
                break;
            case "CATEGORY":
                base = Comparator.comparing((StorageEntry e) -> e.category, String.CASE_INSENSITIVE_ORDER)
                        .thenComparing((StorageEntry e) -> e.displayName, String.CASE_INSENSITIVE_ORDER);
                break;
            case "WEIGHT":
                base = Comparator.comparingDouble((StorageEntry e) -> e.unitWeight)
                        .thenComparing((StorageEntry e) -> e.displayName, String.CASE_INSENSITIVE_ORDER);
                break;
            case "COUNT":
            default:
                base = Comparator.comparingLong(StorageEntry::getCount)
                        .thenComparing((StorageEntry e) -> e.displayName, String.CASE_INSENSITIVE_ORDER);
                break;
        }
        return ascending ? base : base.reversed();
    }

    public synchronized void saveToFile(Path path) throws IOException {
        if (path == null) {
            return;
        }
        Path parent = path.getParent();
        if (parent != null && !Files.exists(parent)) {
            Files.createDirectories(parent);
        }
        Path tmp = path.resolveSibling(path.getFileName().toString() + ".tmp");

        try (DataOutputStream out = new DataOutputStream(new BufferedOutputStream(Files.newOutputStream(tmp)))) {
            out.writeInt(MAGIC);
            out.writeInt(FORMAT_VERSION_V3);
            out.writeInt(weightTier);
            out.writeBoolean(hasFridgeModule);
            out.writeBoolean(hasFreezerModule);
            out.writeBoolean(hasTrashModule);
            out.writeInt(entries.size());

            for (StorageEntry entry : entries.values()) {
                out.writeByte(entry.mode);
                out.writeUTF(entry.bucketKey);
                out.writeUTF(entry.fullType);
                out.writeUTF(entry.displayName);
                out.writeUTF(entry.category);
                out.writeUTF(entry.detailTag);
                out.writeFloat(entry.unitWeight);

                if (entry.mode == StorageEntry.MODE_PURE_STACK) {
                    out.writeLong(entry.getCount());
                } else {
                    out.writeInt(entry.getSnapshots().size());
                    for (StorageEntry.SnapshotBlob blob : entry.getSnapshots()) {
                        out.writeInt(blob.worldVersion);
                        out.writeDouble(blob.storedWorldHours);
                        out.writeInt(blob.data.length);
                        out.write(blob.data);
                    }
                }
            }
            out.flush();
        }

        try {
            Files.move(tmp, path, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException atomicUnsupported) {
            Files.move(tmp, path, StandardCopyOption.REPLACE_EXISTING);
        }
        dirty = false;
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
            if (version != FORMAT_VERSION_V1 && version != FORMAT_VERSION_V2 && version != FORMAT_VERSION_V3) {
                throw new IOException("Unsupported StorageNetwork2 save version: " + version);
            }

            if (version >= FORMAT_VERSION_V2) {
                int savedTier = in.readInt();
                weightTier = Math.max(0, Math.min(WEIGHT_TIERS.length - 1, savedTier));
                hasFridgeModule = in.readBoolean();
                hasFreezerModule = in.readBoolean();
            }
            if (version >= FORMAT_VERSION_V3) {
                hasTrashModule = in.readBoolean();
            }

            int count = in.readInt();
            for (int i = 0; i < count; i++) {
                byte mode = in.readByte();
                String bucketKey = in.readUTF();
                String fullType = in.readUTF();
                String displayName = in.readUTF();
                String category = in.readUTF();
                String detailTag = in.readUTF();
                float unitWeight = in.readFloat();

                StorageEntry entry = new StorageEntry(mode, bucketKey, fullType, displayName, category, detailTag, unitWeight);
                if (mode == StorageEntry.MODE_PURE_STACK) {
                    long stackCount = in.readLong();
                    if (stackCount > 0) {
                        entry.addPureCount(stackCount);
                        entries.put(bucketKey, entry);
                        totalItems += stackCount;
                        totalWeight += (double) unitWeight * stackCount;
                    }
                } else if (mode == StorageEntry.MODE_SNAPSHOT_LIST) {
                    int blobCount = in.readInt();
                    for (int b = 0; b < blobCount; b++) {
                        int worldVersion = in.readInt();
                        double storedHours = (version >= FORMAT_VERSION_V2) ? in.readDouble() : fallbackNow;
                        int len = in.readInt();
                        byte[] data = new byte[len];
                        in.readFully(data);
                        entry.pushSnapshot(new StorageEntry.SnapshotBlob(worldVersion, storedHours, data));
                        totalItems++;
                        totalWeight += unitWeight;
                    }
                    if (!entry.isEmpty()) {
                        entries.put(bucketKey, entry);
                    }
                }
            }
        }
        dirty = false;
    }
}
