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
 * Core in-memory AE2-style virtual storage vault (v0.3.0):
 * - Two separate storage zones:
 *     1) NORMAL zone: base 100 kg + unlimited 50% capacity upgrades from absorbed container furniture (ambient decay)
 *     2) FRIDGE zone: base 0 kg + unlimited 50% capacity upgrades from absorbed fridge furniture (sandbox FridgeFactor decay)
 * - Trash module: unlocked permanently by absorbing 1 trash bin furniture
 * - Consumed furniture audit log for display in the Upgrade Info panel
 * - Atomic binary persistence (v4 format, backward-compatible with v1/v2/v3)
 */
public final class StorageVault {

    public static final int ZONE_NORMAL = 0;
    public static final int ZONE_FRIDGE = 1;

    public static final double BASE_NORMAL_WEIGHT = 100.0;
    public static final double BASE_FRIDGE_WEIGHT = 0.0;

    private static final int MAGIC = 0x534E3256; // "SN2V"
    private static final int FORMAT_VERSION_V1 = 1;
    private static final int FORMAT_VERSION_V2 = 2;
    private static final int FORMAT_VERSION_V3 = 3;
    private static final int FORMAT_VERSION_V4 = 4;

    private static final class ZoneStore {
        final int zoneId;
        final Map<String, StorageEntry> entries = new LinkedHashMap<>();
        long totalItems = 0L;
        double totalWeight = 0.0;

        ZoneStore(int zoneId) {
            this.zoneId = zoneId;
        }

        void clear() {
            entries.clear();
            totalItems = 0L;
            totalWeight = 0.0;
        }
    }

    public static final class ConsumedRecord {
        public final String kind; // NORMAL, FRIDGE, TRASH
        public final String name;
        public int count;
        public double totalBonus;

        public ConsumedRecord(String kind, String name, int count, double totalBonus) {
            this.kind = kind;
            this.name = name;
            this.count = count;
            this.totalBonus = totalBonus;
        }
    }

    public static final class DepositOutcome {
        public final boolean ok;
        public final String reason; // "OK", "NULL", "OVERWEIGHT", "ZONE_LOCKED", "ERROR"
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
        public final int zoneId;
        public final int totalMatched;
        public final int totalTypes;
        public final long totalItems;
        public final double currentWeight;
        public final double maxWeight;
        public final double normalCurrentWeight;
        public final double normalMaxWeight;
        public final double fridgeCurrentWeight;
        public final double fridgeMaxWeight;
        public final boolean hasTrash;
        public final List<StorageEntry> page;
        public final Map<String, Integer> categoryCounts;

        public QueryResult(
                int zoneId,
                int totalMatched,
                int totalTypes,
                long totalItems,
                double currentWeight,
                double maxWeight,
                double normalCurrentWeight,
                double normalMaxWeight,
                double fridgeCurrentWeight,
                double fridgeMaxWeight,
                boolean hasTrash,
                List<StorageEntry> page,
                Map<String, Integer> categoryCounts
        ) {
            this.zoneId = zoneId;
            this.totalMatched = totalMatched;
            this.totalTypes = totalTypes;
            this.totalItems = totalItems;
            this.currentWeight = currentWeight;
            this.maxWeight = maxWeight;
            this.normalCurrentWeight = normalCurrentWeight;
            this.normalMaxWeight = normalMaxWeight;
            this.fridgeCurrentWeight = fridgeCurrentWeight;
            this.fridgeMaxWeight = fridgeMaxWeight;
            this.hasTrash = hasTrash;
            this.page = page;
            this.categoryCounts = categoryCounts;
        }
    }

    private final ZoneStore normalZone = new ZoneStore(ZONE_NORMAL);
    private final ZoneStore fridgeZone = new ZoneStore(ZONE_FRIDGE);
    private final Map<String, ConsumedRecord> consumedRecords = new LinkedHashMap<>();

    private double normalBonusWeight = 0.0;
    private double fridgeBonusWeight = 0.0;
    private boolean hasTrashModule = false;
    private boolean dirty = false;

    public static int parseZone(String zoneName) {
        if (zoneName != null && "FRIDGE".equalsIgnoreCase(zoneName.trim())) {
            return ZONE_FRIDGE;
        }
        return ZONE_NORMAL;
    }

    private ZoneStore getStore(int zoneId) {
        return (zoneId == ZONE_FRIDGE) ? fridgeZone : normalZone;
    }

    public synchronized void clear() {
        normalZone.clear();
        fridgeZone.clear();
        consumedRecords.clear();
        normalBonusWeight = 0.0;
        fridgeBonusWeight = 0.0;
        hasTrashModule = false;
        dirty = false;
    }

    public synchronized boolean isDirty() {
        return dirty;
    }

    public synchronized double getNormalBonusWeight() {
        return normalBonusWeight;
    }

    public synchronized double getNormalMaxWeight() {
        return BASE_NORMAL_WEIGHT + normalBonusWeight;
    }

    public synchronized double getNormalCurrentWeight() {
        return Math.max(0.0, normalZone.totalWeight);
    }

    public synchronized double getFridgeBonusWeight() {
        return fridgeBonusWeight;
    }

    public synchronized double getFridgeMaxWeight() {
        return BASE_FRIDGE_WEIGHT + fridgeBonusWeight;
    }

    public synchronized double getFridgeCurrentWeight() {
        return Math.max(0.0, fridgeZone.totalWeight);
    }

    public synchronized double getMaxWeight(int zoneId) {
        return (zoneId == ZONE_FRIDGE) ? getFridgeMaxWeight() : getNormalMaxWeight();
    }

    public synchronized double getCurrentWeight(int zoneId) {
        return (zoneId == ZONE_FRIDGE) ? getFridgeCurrentWeight() : getNormalCurrentWeight();
    }

    public synchronized long getTotalItemsAllZones() {
        return normalZone.totalItems + fridgeZone.totalItems;
    }

    public synchronized int getTotalTypesAllZones() {
        return normalZone.entries.size() + fridgeZone.entries.size();
    }

    public synchronized boolean hasTrashModule() {
        return hasTrashModule;
    }

    public synchronized List<ConsumedRecord> getConsumedRecords() {
        return new ArrayList<>(consumedRecords.values());
    }

    /**
     * Applies an already-validated furniture upgrade and records it in the upgrade history.
     */
    public synchronized void applyFurnitureUpgrade(FurnitureAnalyzer.FurnitureInfo info) {
        if (info == null || !info.eligible) {
            return;
        }
        if (FurnitureAnalyzer.KIND_TRASH.equals(info.kind)) {
            hasTrashModule = true;
            addConsumedRecord(FurnitureAnalyzer.KIND_TRASH, info.displayName, 0.0);
            dirty = true;
        } else if (FurnitureAnalyzer.KIND_FRIDGE.equals(info.kind)) {
            fridgeBonusWeight += info.bonusCapacity;
            addConsumedRecord(FurnitureAnalyzer.KIND_FRIDGE, info.displayName, info.bonusCapacity);
            dirty = true;
        } else if (FurnitureAnalyzer.KIND_NORMAL.equals(info.kind)) {
            normalBonusWeight += info.bonusCapacity;
            addConsumedRecord(FurnitureAnalyzer.KIND_NORMAL, info.displayName, info.bonusCapacity);
            dirty = true;
        }
    }

    private void addConsumedRecord(String kind, String name, double bonus) {
        String key = kind + "|" + name;
        ConsumedRecord rec = consumedRecords.get(key);
        if (rec == null) {
            rec = new ConsumedRecord(kind, name, 1, bonus);
            consumedRecords.put(key, rec);
        } else {
            rec.count++;
            rec.totalBonus += bonus;
        }
    }

    /**
     * Captures and stores one InventoryItem into the specified zone if within capacity.
     */
    public synchronized DepositOutcome deposit(int zoneId, InventoryItem item) throws IOException {
        ZoneStore store = getStore(zoneId);
        double maxW = getMaxWeight(zoneId);
        double curW = getCurrentWeight(zoneId);

        if (item == null) {
            return new DepositOutcome(false, "NULL", 0.0, curW, maxW);
        }
        if (zoneId == ZONE_FRIDGE && maxW <= 0.0) {
            return new DepositOutcome(false, "ZONE_LOCKED", 0.0, curW, maxW);
        }

        double itemW = Math.max(0.0, ItemClassifier.computeTotalWeight(item));
        if (store.totalWeight + itemW > maxW + 1e-4) {
            return new DepositOutcome(false, "OVERWEIGHT", itemW, curW, maxW);
        }

        ItemClassifier.ClassifiedItem classified = ItemClassifier.classifyAndCapture(item);
        StorageEntry entry = store.entries.get(classified.bucketKey);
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
            store.entries.put(classified.bucketKey, entry);
        }

        if (classified.mode == StorageEntry.MODE_PURE_STACK) {
            entry.addPureCount(1L);
        } else {
            entry.pushSnapshot(classified.snapshot);
        }
        store.totalItems++;
        store.totalWeight += entry.unitWeight;
        dirty = true;
        return new DepositOutcome(true, "OK", entry.unitWeight, getCurrentWeight(zoneId), maxW);
    }

    /**
     * Withdraws up to {@code requestedCount} items from {@code bucketKey} in {@code zoneId}.
     * Normal zone uses ambient decay; Fridge zone uses sandbox FridgeFactor decay (no freezer).
     */
    public synchronized int withdraw(int zoneId, String bucketKey, int requestedCount, ItemContainer targetContainer) {
        if (bucketKey == null || requestedCount <= 0 || targetContainer == null) {
            return 0;
        }
        ZoneStore store = getStore(zoneId);
        StorageEntry entry = store.entries.get(bucketKey);
        if (entry == null || entry.isEmpty()) {
            return 0;
        }

        boolean useFridgeFactor = (zoneId == ZONE_FRIDGE);
        int withdrawn = 0;
        int limit = (int) Math.min(requestedCount, entry.getCount());

        if (entry.mode == StorageEntry.MODE_PURE_STACK) {
            for (int i = 0; i < limit; i++) {
                try {
                    InventoryItem created = ItemClassifier.createPureItem(entry.fullType);
                    ensureContainerUniqueId(created, targetContainer);
                    targetContainer.AddItem(created);
                    entry.takePureCount(1L);
                    store.totalItems--;
                    store.totalWeight = Math.max(0.0, store.totalWeight - entry.unitWeight);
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
                    InventoryItem restored = ItemClassifier.deserializeSnapshot(blob, useFridgeFactor, false);
                    ensureContainerUniqueId(restored, targetContainer);
                    targetContainer.AddItem(restored);
                    store.totalItems--;
                    store.totalWeight = Math.max(0.0, store.totalWeight - entry.unitWeight);
                    withdrawn++;
                } catch (IOException ex) {
                    entry.pushSnapshot(blob);
                    System.err.println("[StorageNetwork2] Failed to restore snapshot " + entry.fullType + ": " + ex.getMessage());
                    break;
                }
            }
        }

        if (entry.isEmpty()) {
            store.entries.remove(bucketKey);
        }
        if (store.totalItems <= 0) {
            store.totalItems = 0;
            store.totalWeight = 0.0;
        }
        if (withdrawn > 0) {
            targetContainer.setDrawDirty(true);
            dirty = true;
        }
        return withdrawn;
    }

    /**
     * Permanently deletes up to {@code requestedCount} items from {@code bucketKey} in {@code zoneId}.
     */
    public synchronized int deleteItems(int zoneId, String bucketKey, int requestedCount) {
        if (!hasTrashModule || bucketKey == null || requestedCount <= 0) {
            return 0;
        }
        ZoneStore store = getStore(zoneId);
        StorageEntry entry = store.entries.get(bucketKey);
        if (entry == null || entry.isEmpty()) {
            return 0;
        }

        int deleted = 0;
        int limit = (int) Math.min(requestedCount, entry.getCount());
        if (entry.mode == StorageEntry.MODE_PURE_STACK) {
            long taken = entry.takePureCount(limit);
            deleted = (int) taken;
            store.totalItems -= taken;
            store.totalWeight = Math.max(0.0, store.totalWeight - (double) entry.unitWeight * taken);
        } else {
            for (int i = 0; i < limit; i++) {
                if (entry.popSnapshot() == null) break;
                deleted++;
                store.totalItems--;
                store.totalWeight = Math.max(0.0, store.totalWeight - entry.unitWeight);
            }
        }

        if (entry.isEmpty()) {
            store.entries.remove(bucketKey);
        }
        if (store.totalItems <= 0) {
            store.totalItems = 0;
            store.totalWeight = 0.0;
        }
        if (deleted > 0) {
            dirty = true;
        }
        return deleted;
    }

    private static void ensureContainerUniqueId(InventoryItem item, ItemContainer targetContainer) {
        int attempts = 0;
        while ((item.getID() == 0 || targetContainer.containsID(item.getID())) && attempts < 16) {
            item.setID(ItemClassifier.nextFreshItemId());
            attempts++;
        }
    }

    public synchronized long getEntryCount(int zoneId, String bucketKey) {
        StorageEntry entry = getStore(zoneId).entries.get(bucketKey);
        return entry != null ? entry.getCount() : 0L;
    }

    public synchronized QueryResult query(
            int zoneId,
            String searchText,
            String categoryFilter,
            String sortMode,
            boolean ascending,
            int offset,
            int limit
    ) {
        ZoneStore store = getStore(zoneId);
        String[] tokens = tokenize(searchText);
        boolean filterCat = categoryFilter != null && !categoryFilter.isEmpty() && !"ALL".equalsIgnoreCase(categoryFilter);

        Map<String, Integer> categoryCounts = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        List<StorageEntry> matched = new ArrayList<>(store.entries.size());

        for (StorageEntry e : store.entries.values()) {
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
                zoneId,
                matched.size(),
                store.entries.size(),
                store.totalItems,
                getCurrentWeight(zoneId),
                getMaxWeight(zoneId),
                getNormalCurrentWeight(),
                getNormalMaxWeight(),
                getFridgeCurrentWeight(),
                getFridgeMaxWeight(),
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

    private static void writeZoneEntries(DataOutputStream out, ZoneStore store) throws IOException {
        out.writeInt(store.entries.size());
        for (StorageEntry entry : store.entries.values()) {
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
    }

    private static void readZoneEntries(DataInputStream in, ZoneStore store, int version, double fallbackNow) throws IOException {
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
                    store.entries.put(bucketKey, entry);
                    store.totalItems += stackCount;
                    store.totalWeight += (double) unitWeight * stackCount;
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
                    store.totalItems++;
                    store.totalWeight += unitWeight;
                }
                if (!entry.isEmpty()) {
                    store.entries.put(bucketKey, entry);
                }
            }
        }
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
            out.writeInt(FORMAT_VERSION_V4);
            out.writeDouble(normalBonusWeight);
            out.writeDouble(fridgeBonusWeight);
            out.writeBoolean(hasTrashModule);

            out.writeInt(consumedRecords.size());
            for (ConsumedRecord rec : consumedRecords.values()) {
                out.writeUTF(rec.kind);
                out.writeUTF(rec.name);
                out.writeInt(rec.count);
                out.writeDouble(rec.totalBonus);
            }

            writeZoneEntries(out, normalZone);
            writeZoneEntries(out, fridgeZone);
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
            if (version < FORMAT_VERSION_V1 || version > FORMAT_VERSION_V4) {
                throw new IOException("Unsupported StorageNetwork2 save version: " + version);
            }

            if (version == FORMAT_VERSION_V4) {
                normalBonusWeight = Math.max(0.0, in.readDouble());
                fridgeBonusWeight = Math.max(0.0, in.readDouble());
                hasTrashModule = in.readBoolean();

                int recCount = in.readInt();
                for (int r = 0; r < recCount; r++) {
                    String kind = in.readUTF();
                    String name = in.readUTF();
                    int count = in.readInt();
                    double totalBonus = in.readDouble();
                    consumedRecords.put(kind + "|" + name, new ConsumedRecord(kind, name, count, totalBonus));
                }

                readZoneEntries(in, normalZone, version, fallbackNow);
                readZoneEntries(in, fridgeZone, version, fallbackNow);
            } else {
                // Backward-compatible migration from v1 / v2 / v3 into normalZone
                if (version >= FORMAT_VERSION_V2) {
                    in.readInt();     // legacy weightTier
                    in.readBoolean(); // legacy hasFridgeModule
                    in.readBoolean(); // legacy hasFreezerModule
                }
                if (version >= FORMAT_VERSION_V3) {
                    hasTrashModule = in.readBoolean();
                }
                readZoneEntries(in, normalZone, version, fallbackNow);
            }
        }
        dirty = false;
    }
}
