package com.storagenetwork2;

import java.util.ArrayDeque;
import java.util.Deque;

/**
 * Represents one grouped entry ("bucket") in the virtual storage network.
 *
 * Two storage modes:
 * - PURE_STACK: Stateless plain items stored as (fullType + long count).
 * - SNAPSHOT_LIST: Stateful items (weapons, food, clothing, containers, drainables,
 *   fluids, modData, damaged items, etc.) stored as serialized byte snapshots using
 *   Project Zomboid's native saveWithSize/loadItem format.
 */
public final class StorageEntry {

    public static final byte MODE_PURE_STACK = 0;
    public static final byte MODE_SNAPSHOT_LIST = 1;

    public static final class SnapshotBlob {
        public final int worldVersion;
        public final double storedWorldHours;
        public final byte[] data;

        public SnapshotBlob(int worldVersion, double storedWorldHours, byte[] data) {
            this.worldVersion = worldVersion;
            this.storedWorldHours = storedWorldHours;
            this.data = data;
        }
    }

    public final byte mode;
    public final String bucketKey;
    public final String fullType;
    public String displayName;
    public String category;
    public String detailTag;
    public float unitWeight;

    // Used when mode == MODE_PURE_STACK
    private long stackCount;

    // Used when mode == MODE_SNAPSHOT_LIST (LIFO stack for O(1) push/pop)
    private final Deque<SnapshotBlob> snapshots;

    // Pre-computed lowercase fields for fast Java-side search
    private String searchIndexLower;

    public StorageEntry(
            byte mode,
            String bucketKey,
            String fullType,
            String displayName,
            String category,
            String detailTag,
            float unitWeight
    ) {
        this.mode = mode;
        this.bucketKey = bucketKey;
        this.fullType = fullType;
        this.displayName = displayName != null ? displayName : fullType;
        this.category = (category != null && !category.isEmpty()) ? category : "Item";
        this.detailTag = detailTag != null ? detailTag : "";
        this.unitWeight = unitWeight;
        this.stackCount = 0L;
        this.snapshots = (mode == MODE_SNAPSHOT_LIST) ? new ArrayDeque<>() : null;
        rebuildSearchIndex();
    }

    public void rebuildSearchIndex() {
        this.searchIndexLower = (this.displayName + " " + this.fullType + " " + this.category + " " + this.detailTag)
                .toLowerCase();
    }

    public boolean matchesQuery(String lowerQuery) {
        if (lowerQuery == null || lowerQuery.isEmpty()) {
            return true;
        }
        return this.searchIndexLower.contains(lowerQuery);
    }

    public long getCount() {
        return mode == MODE_PURE_STACK ? stackCount : snapshots.size();
    }

    public boolean isEmpty() {
        return getCount() <= 0;
    }

    public void addPureCount(long delta) {
        if (mode != MODE_PURE_STACK) {
            throw new IllegalStateException("Not a pure stack entry: " + bucketKey);
        }
        this.stackCount += delta;
    }

    public long takePureCount(long requested) {
        if (mode != MODE_PURE_STACK) {
            throw new IllegalStateException("Not a pure stack entry: " + bucketKey);
        }
        long taken = Math.min(this.stackCount, Math.max(0L, requested));
        this.stackCount -= taken;
        return taken;
    }

    public void pushSnapshot(SnapshotBlob blob) {
        if (mode != MODE_SNAPSHOT_LIST) {
            throw new IllegalStateException("Not a snapshot entry: " + bucketKey);
        }
        snapshots.push(blob);
    }

    public SnapshotBlob popSnapshot() {
        if (mode != MODE_SNAPSHOT_LIST) {
            throw new IllegalStateException("Not a snapshot entry: " + bucketKey);
        }
        return snapshots.pollFirst();
    }

    public Deque<SnapshotBlob> getSnapshots() {
        return snapshots;
    }
}
