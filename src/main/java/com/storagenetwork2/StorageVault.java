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
 * Core in-memory AE2-style virtual storage vault with atomic binary persistence.
 */
public final class StorageVault {

    private static final int MAGIC = 0x534E3256; // "SN2V"
    private static final int FORMAT_VERSION = 1;

    private final Map<String, StorageEntry> entries = new LinkedHashMap<>();
    private long totalItems = 0L;
    private boolean dirty = false;

    public static final class QueryResult {
        public final int totalMatched;
        public final int totalTypes;
        public final long totalItems;
        public final List<StorageEntry> page;
        public final Map<String, Integer> categoryCounts;

        public QueryResult(
                int totalMatched,
                int totalTypes,
                long totalItems,
                List<StorageEntry> page,
                Map<String, Integer> categoryCounts
        ) {
            this.totalMatched = totalMatched;
            this.totalTypes = totalTypes;
            this.totalItems = totalItems;
            this.page = page;
            this.categoryCounts = categoryCounts;
        }
    }

    public synchronized void clear() {
        entries.clear();
        totalItems = 0L;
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
        double sum = 0.0;
        for (StorageEntry e : entries.values()) {
            sum += (double) e.unitWeight * e.getCount();
        }
        return sum;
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
     * Captures and stores one InventoryItem into the vault.
     * Caller should remove the item from its source container ONLY if this returns true.
     */
    public synchronized boolean deposit(InventoryItem item) throws IOException {
        if (item == null) {
            return false;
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
        dirty = true;
        return true;
    }

    /**
     * Withdraws up to {@code requestedCount} items from {@code bucketKey} into {@code targetContainer}.
     * Returns the actual number of items withdrawn.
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
                    InventoryItem restored = ItemClassifier.deserializeSnapshot(blob);
                    ensureContainerUniqueId(restored, targetContainer);
                    targetContainer.AddItem(restored);
                    totalItems--;
                    withdrawn++;
                } catch (IOException ex) {
                    // Roll back so we never eat the player's item
                    entry.pushSnapshot(blob);
                    System.err.println("[StorageNetwork2] Failed to restore snapshot " + entry.fullType + ": " + ex.getMessage());
                    break;
                }
            }
        }

        if (entry.isEmpty()) {
            entries.remove(bucketKey);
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

        return new QueryResult(matched.size(), entries.size(), totalItems, page, categoryCounts);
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
            out.writeInt(FORMAT_VERSION);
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

        try (DataInputStream in = new DataInputStream(new BufferedInputStream(Files.newInputStream(path)))) {
            int magic = in.readInt();
            if (magic != MAGIC) {
                throw new IOException("Invalid StorageNetwork2 save header: 0x" + Integer.toHexString(magic));
            }
            int version = in.readInt();
            if (version != FORMAT_VERSION) {
                throw new IOException("Unsupported StorageNetwork2 save version: " + version);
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
                    }
                } else if (mode == StorageEntry.MODE_SNAPSHOT_LIST) {
                    int blobCount = in.readInt();
                    for (int b = 0; b < blobCount; b++) {
                        int worldVersion = in.readInt();
                        int len = in.readInt();
                        byte[] data = new byte[len];
                        in.readFully(data);
                        entry.pushSnapshot(new StorageEntry.SnapshotBlob(worldVersion, data));
                        totalItems++;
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
