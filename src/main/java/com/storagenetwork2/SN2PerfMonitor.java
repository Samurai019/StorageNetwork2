package com.storagenetwork2;

import se.krka.kahlua.vm.KahluaTable;
import zombie.Lua.LuaManager;

import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Lightweight rolling-window performance monitor for StorageNetwork2.
 * Zero allocation and near-zero overhead (single volatile check) when disabled.
 */
public final class SN2PerfMonitor {

    private static final class MetricBucket {
        int count;
        long totalNs;
        long maxNs;
        long peakNs;
    }

    private static final Object LOCK = new Object();
    private static volatile boolean enabled = false;
    private static long windowStartMs = System.currentTimeMillis();
    private static final Map<String, MetricBucket> BUCKETS = new LinkedHashMap<>();

    private static final String[] TOP_LEVEL_KEYS = {
            "ledPulse",
            "workbenchAnim",
            "deposit",
            "withdraw",
            "query",
            "diskSave"
    };

    private SN2PerfMonitor() {}

    public static boolean isEnabled() {
        return enabled;
    }

    public static void setEnabled(boolean on) {
        synchronized (LOCK) {
            enabled = on;
            BUCKETS.clear();
            windowStartMs = System.currentTimeMillis();
        }
    }

    public static void reset() {
        synchronized (LOCK) {
            BUCKETS.clear();
            windowStartMs = System.currentTimeMillis();
        }
    }

    public static void recordDuration(String key, long elapsedNs) {
        if (!enabled || key == null) return;
        long ns = Math.max(0L, elapsedNs);
        synchronized (LOCK) {
            MetricBucket b = BUCKETS.computeIfAbsent(key, k -> new MetricBucket());
            b.count++;
            b.totalNs += ns;
            if (ns > b.maxNs) b.maxNs = ns;
            if (ns > b.peakNs) b.peakNs = ns;
        }
    }

    public static void recordCount(String key) {
        if (!enabled || key == null) return;
        synchronized (LOCK) {
            MetricBucket b = BUCKETS.computeIfAbsent(key, k -> new MetricBucket());
            b.count++;
        }
    }

    private static double nsToMs(long ns) {
        return ns / 1_000_000.0;
    }

    public static KahluaTable pollSnapshot() {
        KahluaTable root = LuaManager.platform.newTable();
        KahluaTable metricsTable = LuaManager.platform.newTable();

        long now = System.currentTimeMillis();
        long windowMs;
        long totalTopLevelNs = 0L;

        synchronized (LOCK) {
            windowMs = Math.max(1L, now - windowStartMs);
            windowStartMs = now;

            for (String topKey : TOP_LEVEL_KEYS) {
                MetricBucket b = BUCKETS.get(topKey);
                if (b != null) {
                    totalTopLevelNs += b.totalNs;
                }
            }

            for (Map.Entry<String, MetricBucket> entry : BUCKETS.entrySet()) {
                MetricBucket b = entry.getValue();
                KahluaTable row = LuaManager.platform.newTable();
                row.rawset("count", (double) b.count);
                row.rawset("totalMs", nsToMs(b.totalNs));
                row.rawset("maxMs", nsToMs(b.maxNs));
                row.rawset("peakMs", nsToMs(b.peakNs));
                metricsTable.rawset(entry.getKey(), row);

                b.count = 0;
                b.totalNs = 0L;
                b.maxNs = 0L;
            }
        }

        root.rawset("enabled", enabled);
        root.rawset("windowMs", (double) windowMs);
        root.rawset("totalJavaMs", nsToMs(totalTopLevelNs));
        root.rawset("metrics", metricsTable);
        return root;
    }
}
