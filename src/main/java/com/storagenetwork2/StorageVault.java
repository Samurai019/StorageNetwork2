package com.storagenetwork2;

import zombie.inventory.InventoryItem;
import zombie.inventory.ItemContainer;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/**
 * Per-terminal virtual storage vault (v0.5.0):
 * - Two separate storage zones:
 *     1) NORMAL zone: capacity provided by connected Smart Crates (+80 each)
 *     2) FRIDGE zone: capacity provided by connected Smart Fridges (+40 each, sandbox FridgeFactor decay)
 * - Capacity and incinerator availability are determined dynamically by physical network topology.
 * - Supports overload protection: if storage devices are disconnected while items remain inside,
 *   deposits are rejected while withdraw & delete remain permitted.
 */
public final class StorageVault {

    public static final int ZONE_NORMAL = 0;
    public static final int ZONE_FRIDGE = 1;

    private static final int LEGACY_FORMAT_V2 = 2;

    private static final class ZoneStore {
        final Map<String, StorageEntry> entries = new LinkedHashMap<>();
        long totalItems = 0L;
        double totalWeight = 0.0;

        void clear() {
            entries.clear();
            totalItems = 0L;
            totalWeight = 0.0;
        }
    }

    public static final class DepositOutcome {
        public final boolean ok;
        public final String reason; // "OK", "NULL", "NO_CRATES", "ZONE_LOCKED", "OVERWEIGHT", "ERROR"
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
        public final boolean hasIncinerator;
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
                boolean hasIncinerator,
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
            this.hasIncinerator = hasIncinerator;
            this.page = page;
            this.categoryCounts = categoryCounts;
        }
    }

    private final ZoneStore normalZone = new ZoneStore();
    private final ZoneStore fridgeZone = new ZoneStore();
    private boolean dirty = false;
    private long revision = 1L;

    public static int parseZone(String zoneName) {
        if (zoneName != null && "FRIDGE".equalsIgnoreCase(zoneName.trim())) {
            return ZONE_FRIDGE;
        }
        return ZONE_NORMAL;
    }

    private ZoneStore getStore(int zoneId) {
        return (zoneId == ZONE_FRIDGE) ? fridgeZone : normalZone;
    }

    public synchronized long getRevision() {
        return revision;
    }

    public synchronized void clear() {
        normalZone.clear();
        fridgeZone.clear();
        dirty = false;
        revision++;
    }

    public synchronized boolean isDirty() {
        return dirty;
    }

    public synchronized void clearDirty() {
        dirty = false;
    }

    public synchronized double getNormalCurrentWeight() {
        return Math.max(0.0, normalZone.totalWeight);
    }

    public synchronized double getFridgeCurrentWeight() {
        return Math.max(0.0, fridgeZone.totalWeight);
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

    public synchronized boolean isEmptyAllZones() {
        return normalZone.totalItems <= 0L && fridgeZone.totalItems <= 0L
                && normalZone.entries.isEmpty() && fridgeZone.entries.isEmpty();
    }

    public synchronized boolean isOverloaded(double normalMaxWeight, double fridgeMaxWeight) {
        return (getNormalCurrentWeight() > normalMaxWeight + 1e-4)
                || (getFridgeCurrentWeight() > fridgeMaxWeight + 1e-4);
    }

    public synchronized StorageEntry getEntrySnapshotInfo(int zoneId, String bucketKey) {
        if (bucketKey == null) return null;
        return getStore(zoneId).entries.get(bucketKey);
    }

    public synchronized long getEntryCount(int zoneId, String bucketKey) {
        StorageEntry entry = getStore(zoneId).entries.get(bucketKey);
        return entry != null ? entry.getCount() : 0L;
    }

    public synchronized DepositOutcome canDeposit(int zoneId, InventoryItem item, double maxWeight) {
        double curW = getCurrentWeight(zoneId);
        if (item == null) {
            return new DepositOutcome(false, "NULL", 0.0, curW, maxWeight);
        }
        if (maxWeight <= 0.0) {
            String reason = (zoneId == ZONE_FRIDGE) ? "ZONE_LOCKED" : "NO_CRATES";
            return new DepositOutcome(false, reason, 0.0, curW, maxWeight);
        }
        double itemW = Math.max(0.0, ItemClassifier.computeTotalWeight(item));
        if (curW + itemW > maxWeight + 1e-4) {
            return new DepositOutcome(false, "OVERWEIGHT", itemW, curW, maxWeight);
        }
        return new DepositOutcome(true, "OK", itemW, curW, maxWeight);
    }

    /**
     * Captures and stores one InventoryItem into the specified zone if within dynamic capacity.
     */
    public synchronized DepositOutcome deposit(int zoneId, InventoryItem item, double maxWeight) throws IOException {
        DepositOutcome check = canDeposit(zoneId, item, maxWeight);
        if (!check.ok) {
            return check;
        }

        ZoneStore store = getStore(zoneId);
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
        revision++;
        return new DepositOutcome(true, "OK", entry.unitWeight, getCurrentWeight(zoneId), maxWeight);
    }

    /**
     * Withdraws up to {@code requestedCount} items from {@code bucketKey} in {@code zoneId}.
     * Fridge zone uses sandbox FridgeFactor decay only when {@code coolingActive} is true.
     */
    public synchronized int withdraw(
            int zoneId,
            String bucketKey,
            int requestedCount,
            ItemContainer targetContainer,
            boolean coolingActive
    ) {
        return withdrawItems(zoneId, bucketKey, requestedCount, targetContainer, coolingActive).size();
    }

    /**
     * Withdraws up to {@code requestedCount} items into {@code targetContainer} and returns
     * the exact restored/created {@link InventoryItem} instances in withdrawal order.
     */
    public synchronized List<InventoryItem> withdrawItems(
            int zoneId,
            String bucketKey,
            int requestedCount,
            ItemContainer targetContainer,
            boolean coolingActive
    ) {
        List<InventoryItem> out = new ArrayList<>();
        if (bucketKey == null || requestedCount <= 0 || targetContainer == null) {
            return out;
        }
        ZoneStore store = getStore(zoneId);
        StorageEntry entry = store.entries.get(bucketKey);
        if (entry == null || entry.isEmpty()) {
            return out;
        }

        boolean useFridgeFactor = (zoneId == ZONE_FRIDGE) && coolingActive;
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
                    out.add(created);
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
                    out.add(restored);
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
        if (!out.isEmpty()) {
            targetContainer.setDrawDirty(true);
            dirty = true;
            revision++;
        }
        return out;
    }

    /**
     * Lightweight read-only view of a stored bucket across NORMAL or FRIDGE zones for direct craft matching.
     * Avoids eager item deserialization and imposes zero item count caps.
     */
    public static final class VaultBucketView {
        public final int zoneId;
        public final String zoneName;
        public final String bucketKey;
        public final String fullType;
        public final String displayName;
        public final int mode;
        public final long count;
        public final float unitWeight;
        public final StorageEntry.SnapshotBlob sampleBlob;

        VaultBucketView(int zoneId, String zoneName, StorageEntry entry) {
            this.zoneId = zoneId;
            this.zoneName = zoneName;
            this.bucketKey = entry.bucketKey;
            this.fullType = entry.fullType;
            this.displayName = entry.displayName;
            this.mode = entry.mode;
            this.count = entry.getCount();
            this.unitWeight = entry.unitWeight;
            if (entry.mode == StorageEntry.MODE_SNAPSHOT_LIST && !entry.getSnapshots().isEmpty()) {
                this.sampleBlob = entry.getSnapshots().peekFirst();
            } else {
                this.sampleBlob = null;
            }
        }
    }

    /**
     * Returns lightweight metadata snapshots of every non-empty bucket in both NORMAL and FRIDGE zones.
     * Runs under vault lock with zero InventoryItem deserialization overhead.
     */
    public synchronized List<VaultBucketView> snapshotAllBuckets() {
        List<VaultBucketView> out = new ArrayList<>(normalZone.entries.size() + fridgeZone.entries.size());
        for (StorageEntry e : normalZone.entries.values()) {
            if (!e.isEmpty()) {
                out.add(new VaultBucketView(ZONE_NORMAL, "NORMAL", e));
            }
        }
        for (StorageEntry e : fridgeZone.entries.values()) {
            if (!e.isEmpty()) {
                out.add(new VaultBucketView(ZONE_FRIDGE, "FRIDGE", e));
            }
        }
        return out;
    }

    /**
     * Permanently deletes up to {@code requestedCount} items from {@code bucketKey} in {@code zoneId}.
     * Requires an active connected Smart Incinerator.
     */
    public synchronized int deleteItems(int zoneId, String bucketKey, int requestedCount, boolean hasIncinerator) {
        if (!hasIncinerator || bucketKey == null || requestedCount <= 0) {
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
            revision++;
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

    public synchronized QueryResult query(
            int zoneId,
            double normalMaxWeight,
            double fridgeMaxWeight,
            boolean hasIncinerator,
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

        matched.sort(buildComparator(sortMode, ascending));

        int safeOffset = Math.max(0, offset);
        int safeLimit = Math.max(1, limit);
        int end = Math.min(matched.size(), safeOffset + safeLimit);
        List<StorageEntry> page = (safeOffset < end)
                ? new ArrayList<>(matched.subList(safeOffset, end))
                : new ArrayList<>();

        double zoneCur = getCurrentWeight(zoneId);
        double zoneMax = (zoneId == ZONE_FRIDGE) ? fridgeMaxWeight : normalMaxWeight;

        return new QueryResult(
                zoneId,
                matched.size(),
                store.entries.size(),
                store.totalItems,
                zoneCur,
                zoneMax,
                getNormalCurrentWeight(),
                normalMaxWeight,
                getFridgeCurrentWeight(),
                fridgeMaxWeight,
                hasIncinerator,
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

    synchronized void writeVaultPayload(DataOutputStream out) throws IOException {
        writeZoneEntries(out, normalZone);
        writeZoneEntries(out, fridgeZone);
    }

    synchronized void readVaultPayload(DataInputStream in, int version, double fallbackNow, boolean hasFridgeZoneInStream) throws IOException {
        readZoneEntries(in, normalZone, version, fallbackNow);
        if (hasFridgeZoneInStream) {
            readZoneEntries(in, fridgeZone, version, fallbackNow);
        }
        dirty = false;
        revision++;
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
                    double storedHours = (version >= LEGACY_FORMAT_V2) ? in.readDouble() : fallbackNow;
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
}
