package com.storagenetwork2;

import zombie.SandboxOptions;

/**
 * Reads StorageNetwork2 sandbox options with safe defaults and bounds.
 */
public final class SN2SandboxConfig {

    private SN2SandboxConfig() {}

    private static boolean getBool(String fullName, boolean fallback) {
        try {
            if (SandboxOptions.instance != null) {
                SandboxOptions.SandboxOption opt = SandboxOptions.instance.getOptionByName(fullName);
                if (opt instanceof SandboxOptions.BooleanSandboxOption b) {
                    return b.getValue();
                }
            }
        } catch (Throwable ignored) {
        }
        return fallback;
    }

    private static int getInt(String fullName, int fallback, int min, int max) {
        try {
            if (SandboxOptions.instance != null) {
                SandboxOptions.SandboxOption opt = SandboxOptions.instance.getOptionByName(fullName);
                if (opt instanceof SandboxOptions.IntegerSandboxOption i) {
                    return Math.max(min, Math.min(max, i.getValue()));
                }
            }
        } catch (Throwable ignored) {
        }
        return fallback;
    }

    private static double getDouble(String fullName, double fallback, double min, double max) {
        try {
            if (SandboxOptions.instance != null) {
                SandboxOptions.SandboxOption opt = SandboxOptions.instance.getOptionByName(fullName);
                if (opt instanceof SandboxOptions.DoubleSandboxOption d) {
                    return Math.max(min, Math.min(max, d.getValue()));
                }
            }
        } catch (Throwable ignored) {
        }
        return fallback;
    }

    public static boolean isPowerRequired() {
        return getBool("StorageNetwork2.RequirePower", true);
    }

    public static double getTerminalInteractRange() {
        return getDouble("StorageNetwork2.TerminalInteractRange", 4.0, 1.5, 15.0);
    }

    public static int getTransferTimePercent() {
        return getInt("StorageNetwork2.TransferTimePercent", 100, 0, 500);
    }

    public static double getCrateCapacity() {
        return getInt("StorageNetwork2.CrateCapacity", 80, 10, 10000);
    }

    public static double getFridgeCapacity() {
        return getInt("StorageNetwork2.FridgeCapacity", 40, 10, 10000);
    }

    public static int getMaxWorkbenches() {
        return getInt("StorageNetwork2.MaxWorkbenches", 1, 1, 16);
    }

    public static int getWorkbenchEfficiencyPercent() {
        return getInt("StorageNetwork2.WorkbenchEfficiencyPercent", 50, 10, 500);
    }

    public static boolean isDelegatedGrantXp() {
        return getBool("StorageNetwork2.DelegatedGrantXp", false);
    }

    public static boolean isWirelessEnabled() {
        return getBool("StorageNetwork2.EnableWirelessTerminal", true);
    }

    public static double getWirelessBatteryDrainPerKg() {
        return getDouble("StorageNetwork2.WirelessBatteryDrainPerKg", 0.005, 0.0, 0.1);
    }
}
