# StorageNetwork2

A high-performance **AE2-style (Applied Energistics 2) virtual item storage network** mod for **Project Zomboid (Build 42+)**, powered by the [ZombieBuddy](https://github.com/zed-0xff/ZombieBuddy) Java Agent framework.

## Why Java + ZombieBuddy?

Pure Lua storage mods in Project Zomboid struggle with large item counts due to Kahlua VM overhead and per-item `InventoryItem` allocations. StorageNetwork2 moves item indexing, search, sorting, serialization, and binary persistence to native Java 25, while keeping the Lua terminal UI lightweight via virtual paging.

## Features (v0.1.0 - Singleplayer Prototype)

- **Two-tier virtual storage engine (`StorageVault`)**:
  - **Pure Stack** for plain stateless items (`fullType + count`)
  - **Lossless Native Snapshot** (`saveWithSize` / `loadItem`) for stateful items (weapons, attachments, food, clothing, fluids, containers with nested items, ModData, durability/uses)
  - Automatic unique item ID regeneration on withdraw to prevent container ID collisions
  - Recursive unreduced total weight calculation for containers (prevents backpack weight-reduction exploits)
- **Fast Java-side query engine**: multi-keyword search, category filtering, sorting (`count / name / category / weight`), and windowed paging (`< 1ms` queries)
- **Atomic per-save binary persistence**: saved to `<current_save>/StorageNetwork2.dat` via temp-file atomic replace
- **Modern resizable Lua Terminal UI (`F8` / context menu)**:
  - Bottom-right drag-to-resize with dynamic row count & responsive controls
  - Draggable column header dividers (`Name | Category | Weight | Count`)
  - `Ctrl+Click` multi-select, `Shift+Click` range select, double-click quick withdraw, batch withdraw (`1 / 5 / 10 / 50 / All`)
  - Built-in B42 JSON translations (`CN` / `EN`)
  - Player key ring protection during bulk deposits

## Requirements

- Project Zomboid **Build 42+**
- [ZombieBuddy](https://github.com/zed-0xff/ZombieBuddy) installed and enabled
- **Java 25** & **Gradle 9+** (for building from source)

## Build & Deploy

1. Copy `gradle.properties.example` to `gradle.properties` and set your local `pzDir`, `zbJar`, and `pzModsDir`.
2. Build the mod JAR:
   ```bash
   gradle build
   ```
3. Deploy directly to your local Project Zomboid `mods/` folder:
   ```bash
   gradle installToGame
   ```
