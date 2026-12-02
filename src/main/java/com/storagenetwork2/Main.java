package com.storagenetwork2;

import me.zed_0xff.zombie_buddy.Exposer;

public class Main {
    public static void main(String[] args) {
        System.out.println("[StorageNetwork2] Java backend initialized (v0.1.0)");
        Exposer.exposeClass(StorageNetworkAPI.class);
    }
}
