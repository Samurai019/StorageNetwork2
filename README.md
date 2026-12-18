**English** | [简体中文](README_CN.md)

# StorageNetwork2

<p align="center">
  <img src="mod/StorageNetwork2/42/poster.png" alt="StorageNetwork2 Cover" width="360" />
</p>

A high-performance **AE2-style (Applied Energistics 2) virtual item storage network** mod for **Project Zomboid (Build 42+)**, powered by the [ZombieBuddy](https://github.com/zed-0xff/ZombieBuddy) Java Agent framework.

- **Current Version**: `v1.0.1`
- **Target Game**: Project Zomboid **Build 42+**
- **Required Dependency**: [ZombieBuddy](https://github.com/zed-0xff/ZombieBuddy) (`>= 2.0.0`)
- **Steam Workshop**: [StorageNetwork2 (Workshop ID: 3852323924)](https://steamcommunity.com/sharedfiles/filedetails/?id=3852323924) (`Mod ID: StorageNetwork2`)

> [!WARNING]
> **Notice**
> - This mod has only received limited single-player testing. Although multiplayer is supported, bugs may still exist—please use with caution, especially on dedicated servers.
> - *99% of this mod was built by **Gemini 4 Neon**—and yes, I single-handedly came up with the name!*

---

## Overview & Why Java + ZombieBuddy?

Tired of rummaging through dozens of crates and watching your FPS drop as base loot piles up?

Inspired by Minecraft's **Applied Energistics 2 (AE2)** and **Refined Storage**, **StorageNetwork2** moves item indexing, search, sorting, serialization, food spoilage math, and binary persistence to native **Java 25** via ZombieBuddy, while keeping the Lua terminal UI lightweight through virtual paging (`< 1ms` queries).

Unlike container-scanning mods that rely on Kahlua VM loops over dozens of physical crates, your items are maintained in a unified virtual ledger—no endless crate hunting and no container-induced lag.

---

## Key Features (`v1.0.0`)

- **Dual-Zone Virtual Storage**: Separate **General** and **Refrigerated** zones supporting instant multi-keyword search, category filtering, sorting (`count / name / category / weight`), multi-select / range-select, timed stack transfers, and drag-and-drop deposits.
- **Lossless Native Item Engine**: Two-tier storage (`Pure Stack` for plain items + lossless `saveWithSize`/`loadItem` native snapshots for stateful gear, attachments, fluids, containers, ModData, and durability), automatic unique ID regeneration on withdraw, and true recursive container weight calculation.
- **Integrated Crafting Terminal**: Reads both vanilla and modded recipes directly, pulling ingredients from your inventory and the network automatically; borrowed tools are returned after crafting, and crafted outputs can go to your inventory or straight into storage.
- **2×1 Smart Workbench Automation**: Unlocks **Assisted Crafting** (faster manual crafting at the terminal) and **Autonomous / Delegated Crafting** (queue recipes and walk away while the workbench crafts in the background with spark effects and deposits outputs into the network).
- **Multiplayer & Member Permissions**: Server-authoritative sync across network owners and invited members, with dynamic team-averaged capacity bonuses from **Organized (`+30%`)** and **Disorganized (`-30%`)** traits.
- **Backup Battery Power & Wireless Access**: Slot small batteries (`Base.Battery`) or car batteries (`CarBattery1/2/3`) directly into Terminals for emergency power, and pair a **Smart Wireless Station** with a **Smart Personal Wireless Terminal** for map-wide remote access even across unloaded chunks.
- **Persistent UI State**: Remembers window positions, sizes, crafting panel expanded state, column widths, split widths, active zone, and filter/sort preferences across sessions (`StorageNetwork2_ui_state.ini`).
- **Sandbox Options & Debug Easter Egg**: Configure power requirements, crate/fridge capacities, workbench efficiency & limits, wireless toggle & battery drain, and toggle **Disco Mode** (RGB lighting) from the Terminal right-click menu in `-debug` mode.

---

## Devices & Items

All devices can be built from the vanilla **Build 42 Build Menu (Electrical)** and picked up, placed, rotated, or dismantled using the vanilla Moveables tool.

| Device / Item | Role | Details |
| :--- | :--- | :--- |
| **Smart Storage Terminal** | Core Controller | Requires power (grid, generator, or backup battery). Opens storage/crafting UI, topology & member panels, and binds wireless terminals (`1` per network). |
| **Smart Crate** | General Storage | Adds **`+80`** General capacity by default (configurable). Stackable up to **3 high** on the same tile (`+240` per stack). |
| **Smart Fridge** | Cold Storage | Adds **`+40`** Refrigerated capacity by default (configurable). Preserves perishables using your save's Sandbox refrigeration setting (`FridgeFactor × FoodRotSpeed`). |
| **Smart Incinerator** | Waste Disposal | Connecting at least `1` unlocks **Delete Selected** at the bottom of the Terminal for permanent cleanup. |
| **Smart Workbench (`2×1`)** | Automated Crafting | Two-tile industrial bench unlocking **Assisted** and **Autonomous** crafting modes in the Terminal. |
| **Smart Cable** | Network Conduit | Non-blocking floor conduit with 4-way auto-tiling and automatic under-device stubs for bridging rooms and floors. |
| **Smart Wireless Station** | Map-Wide Relay | Enables remote wireless access for players bound to that network while powered. |
| **Smart Personal Wireless Terminal** | Handheld Access | Equip on belt or keep in inventory; insert a battery and right-click your home Terminal to bind, then open the full network anywhere (consumes battery per kg transferred). |

---

## Installation (Players)

1. Subscribe to **[ZombieBuddy](https://github.com/zed-0xff/ZombieBuddy)** (`>= 2.0.0`) and **[StorageNetwork2](https://steamcommunity.com/sharedfiles/filedetails/?id=3852323924)** on the Steam Workshop.
2. Enable both **ZombieBuddy** and **StorageNetwork2** in your Build 42 Mod Manager (making sure ZombieBuddy loads cleanly).
3. If migrating an existing save or testing on multiplayer, back up your save first and report any issues with your `Zomboid/console.txt` log to [GitHub Issues](https://github.com/Samurai019/StorageNetwork2/issues).

---

## Build & Deploy (Developers)

- **Requirements**: Java **25**, Gradle **9+**, Project Zomboid **Build 42+**, `ZombieBuddy.jar`
- **Steps**:
  1. Copy `gradle.properties.example` to `gradle.properties` and configure `pzDir`, `zbJar`, and `pzModsDir`.
  2. Build the Java backend JAR and package it into `mod/StorageNetwork2/42/media/java/`:
     ```bash
     gradle build
     ```
  3. Deploy the complete mod directly to your local `Zomboid/mods/StorageNetwork2` directory:
     ```bash
     gradle installToGame
     ```

---

## Changelog Highlights

- **`v1.0.1`** — Project Zomboid **Build 42.23** compatibility (`GameServer.getPlayers()` `List<IsoPlayer>`), shared client/server `SN2BuildCallbacks` fixing multiplayer device building, multiplayer item withdrawal & wireless terminal binding fixes, server-authoritative debug place/remove/spawn, automatic LED refresh on join/build, client-side localization for items & craft recipes on English dedicated servers, delegated craft stop & mode-lock fixes, and escaped `%` signs in translations.
- **`v1.0.0`** — Persistent UI window layout & state memory (`SN2_UIState.lua`), realistic 3D Smart Fridge remake (`SN2_Devices.pack`), vanilla surface-height Smart Crate stacking fix, Debug **Disco Mode** RGB lighting easter egg, and in-game mod `poster.png` for Workshop release.
- **`v0.8.0–v0.9.x`** — Multiplayer support with server-authoritative sync, member invitation & permission management, team-averaged Organized/Disorganized capacity bonuses, and 2×1 Workbench sprite/tile alignment.
- **`v0.7.0`** — Smart Wireless Station, Smart Personal Wireless Terminal, map-wide cached remote access across unloaded chunks, Terminal backup battery power (`Base.Battery` / Car Batteries), and left-click screen-space Terminal picking.
- **`v0.6.0`** — Integrated Terminal Crafting panel, 2×1 Smart Workbench (Assist + Delegated crafting), and Sandbox Options.
- **`v0.5.0`** — Physical modular AE2-style device network (`Terminal`, `Crate`, `Fridge`, `Incinerator`, `Cable`), B42 Build Menu & Moveables integration, timed transfer actions, and 4-state dynamic LED overlays.
- **`v0.1.0–v0.4.0`** — Core Java 25 `StorageVault` engine, dual-zone storage with food spoilage settlement, drag-and-drop deposits, and custom 4-direction isometric Terminal sprites.
