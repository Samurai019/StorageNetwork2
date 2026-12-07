package com.storagenetwork2;

import zombie.characters.IsoPlayer;
import zombie.iso.IsoGridSquare;
import zombie.iso.areas.SafeHouse;
import zombie.network.GameClient;
import zombie.network.GameServer;

/**
 * Environment and SafeHouse permission helpers for Single-Player, Co-op Host,
 * Dedicated Server, and Multiplayer Client execution modes.
 */
public final class SN2NetMode {

    private SN2NetMode() {
    }

    public static boolean isServer() {
        return GameServer.server;
    }

    public static boolean isClient() {
        return GameClient.client;
    }

    public static boolean isSinglePlayer() {
        return !GameServer.server && !GameClient.client;
    }

    public static boolean isHeadlessServer() {
        return GameServer.server && !GameClient.client;
    }

    public static boolean canPlayerAccessSquare(IsoPlayer player, IsoGridSquare sq) {
        if (isSinglePlayer() || player == null || sq == null) {
            return true;
        }
        try {
            return SafeHouse.isSafehouseAllowInteract(sq, player)
                    && SafeHouse.isSafehouseAllowLoot(sq, player);
        } catch (Throwable t) {
            return true;
        }
    }
}
