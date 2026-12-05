# StorageNetwork2

A high-performance **AE2-style (Applied Energistics 2) virtual item storage network** mod for **Project Zomboid (Build 42+)**, powered by the [ZombieBuddy](https://github.com/zed-0xff/ZombieBuddy) Java Agent framework.

## Why Java + ZombieBuddy?

Pure Lua storage mods in Project Zomboid struggle with large item counts due to Kahlua VM overhead and per-item `InventoryItem` allocations. StorageNetwork2 moves item indexing, search, sorting, serialization, food spoilage math, and binary persistence to native Java 25, while keeping the Lua terminal UI lightweight via virtual paging (`< 1ms` queries).

---

## Development Progress (研发进度)

### Completed (已完成并通过游戏内实测)

- **v0.1.0 — Core Virtual Storage Engine**
  - Two-tier Java storage engine (`StorageVault`): **Pure Stack** for plain items + **Lossless Native Snapshot** (`saveWithSize` / `loadItem`) for stateful items (weapons, attachments, fluids, containers, ModData, durability/uses)
  - Automatic fresh unique item ID regeneration on withdraw (prevents `container already has id` errors)
  - Recursive unreduced total weight calculation for containers (prevents backpack weight-reduction exploits)
  - Fast Java-side multi-keyword search, category filter, sorting (`count / name / category / weight`), and windowed paging
  - Atomic per-save binary persistence (`<current_save>/StorageNetwork2.dat`, backward-compatible across v1/v2/v3)
  - Player key ring protection during bulk deposits
  - Resizable Lua Terminal UI with draggable column header dividers (`Name | Category | Weight | Count`), `Ctrl+Click` multi-select, `Shift+Click` range select, double-click quick withdraw, and B42 JSON translations (`CN` / `EN`)

- **v0.2.0 — Physical Terminal, Power, Weight Upgrades & Modules**
  - **Physical Terminal Furniture**: Uses vanilla desktop computer sprite (`appliances_com_01_72`); removed global hotkey; requires right-clicking a placed terminal within range (auto-closes when walking away or losing power); save-wide shared network across multiple terminals
  - **Electricity Requirement**: Requires active grid power or generator coverage to open and operate
  - **Contextual Deposit**: Inventory right-click `"放入终端"` option only appears while the terminal UI is open
  - **5-Tier Weight Capacity Upgrades**: `100 → 300 → 1000 → 3000 → 10000 kg` with strict overweight rejection (currently 1x `Base.Nails` per tier for testing)
  - **Preservation Module (2-Stage Upgrade)**:
    - `Lv.0` Ambient: settles real decay on withdraw using sandbox `FoodRotSpeed`
    - `Lv.1` Fridge: settles decay on withdraw using exact B42 sandbox `FridgeFactor` × `FoodRotSpeed` (zero background tick cost)
    - `Lv.2` Freezer: zero food decay (syncs `lastAged` on withdraw)
  - **Trash Module**: Unlocks a red **`删除选中`** button in the terminal with native Yes/No confirmation modal (`ISModalDialog`) for permanent deletion

- **v0.3.0 — Furniture Absorption Upgrades, Dual Zones & Drag-and-Drop**
  - **Unlimited Furniture-Based Capacity Upgrades (`FurnitureAnalyzer`)**: Automatically inspects `Moveable` furniture sprite properties (`IsoSpriteManager` + `PropertyContainer`) to work with both vanilla and modded furniture
  - **Normal Storage Zone**: Base `100` capacity + unlimited `50%` capacity expansion by consuming ordinary container furniture from inventory (neutral dark UI theme, ambient decay)
  - **Dedicated Fridge Zone Tab**: Base `0` capacity + unlimited `50%` capacity expansion by consuming fridge/freezer furniture (`ContainerCapacity + FreezerCapacity`, with vanilla `15` default fallback); exclusive ice-blue UI theme; settles spoilage strictly using B42 sandbox `FridgeFactor × FoodRotSpeed` (removed separate freezer tier)
  - **Trash Module**: Consuming 1 trash bin furniture permanently unlocks the red **`删除选中`** button with Yes/No confirmation modal (`ISModalDialog`)
  - **Upgrade Info Panel**: Displays Normal/Fridge capacities, human-readable sandbox preservation effectiveness (e.g. `永不腐坏` / `正常 · 腐烂速度 20%`), scrollable log of all consumed furniture, and unlock guide
  - **Drag-and-Drop Deposit**: Drag items from inventory or nearby containers directly onto the terminal list (with glowing drop highlight) or directly onto the Normal/Fridge tab buttons
  - **Save Format v4**: Stores dual-zone items, unlimited bonuses, trash unlock state, and consumed furniture history (backward-compatible with v1/v2/v3)

- **v0.4.0 — Custom 4-Direction Realistic Terminal Sprites & World Interaction**
  - **Custom 1993 Retro Mainframe Server Terminal Sprites (`128×256` 2:1 Isometric)**: 8 transparent PNG sprites under `42/media/textures/SN2/` covering all 4 directions (`S / E / N / W`) × Powered ON (luminous teal CRT screen + drive bay LEDs) / Powered OFF (dark unlit CRT glass), grounded with subtle contact shadow
  - **Java Sprite Registrar (`TerminalSpriteRegistry`)**: Automatically registers all 8 sprites into `IsoSpriteManager` on game start with `solidtrans`, `BlocksPlacement`, and `Facing` properties (blocks character movement and prevents other furniture from stacking on the same tile)
  - **In-Place 4-Way Rotation & Live Power Visuals**: Right-click terminal to rotate across all 4 directions; automatically switches ON/OFF sprites when grid/generator power changes
  - **Full-Height Right-Click Picking**: Clicking either the lower drive bays or upper CRT screen area opens the terminal context menu

- **v0.5.0 — Physical Smart Storage Network, B42 Build Menu, Moveables/Dismantle, Timed Transfers & Dynamic LEDs**
  - **Removed Furniture Absorption**: Replaced inventory furniture consumption with a physical, modular AE2-style device network
  - **5 Custom 1993 Retro-Industrial Network Devices** (none expose vanilla `ItemContainer`s):
    - **Storage Terminal (`TERMINAL`)**: Independent per-terminal network host (base `0` capacity, max `1` terminal per connected network, must be emptied before pickup or dismantling); terminal-centralized power
    - **Smart Crate (`CRATE`)**: `+80` Normal zone capacity per connected crate; vertically stackable up to 3 high (`Surface=32`, `+240` per tile) with B42 3D depth texture
    - **Smart Fridge (`FRIDGE`)**: 4-way rotatable; `+40` Fridge zone capacity per connected fridge (uses sandbox `FridgeFactor × FoodRotSpeed`)
    - **Smart Incinerator (`INCINERATOR`)**: 4-way rotatable; enables the terminal's red **`删除选中`** button when connected
    - **Smart Cable (`CABLE`)**: Non-blocking floor overlay conduit with 16-state N/E/S/W auto-tiling for bridging across rooms/doors
  - **Overload & Conflict Protection**: Disconnecting crates enters `Overload` (withdraw/delete still allowed, deposits blocked, never drops items); linking `> 1` terminal flags `Conflict`
  - **Vanilla Timed Actions**: Depositing and withdrawing queue `ISBaseTimedAction` (`SN2DepositAction` / `SN2WithdrawAction`) matching B42 transfer speed, light-item (`<= 0.1` wt) batching, and traits
  - **4-State Dynamic Device Lighting**: Overlay LED masks render **OFF** (unpowered), **Green** (online), **Red** (overload or multi-terminal conflict), and **Zone-Specific Random Blue Flicker** (only Crates blink on Normal zone transfers, only Fridges blink on Fridge zone transfers; Terminal/Cable/Incinerator stay steady)
  - **Native B42 Build Menu & Moveables Integration**:
    - All 5 devices are buildable directly from the B42 **Build Menu → Electrical** category (`SN2_Entities.txt` + `xuiSkin` icons, 4-way rotation preview, crate stacking, unified `Mechanics 4 + Electricity 3` for the 4 main devices and `Electricity 2` for Smart Cable, any-color light bulb input)
    - Full native Moveables **Pickup / Place / Rotate / Dismantle (`CanScrap`)** support with custom 64×64 item icons (`SN2_Items.txt`), strict non-empty Terminal protection across all removal paths, and instant topology/light refresh
  - **Compact Network Topology Status Window**: Clean per-network device summary and capacity readout
  - **Debug Placement Submenu**: World right-click `[SN2 Debug] Storage Network Devices` submenu for spawning test items, placing, rotating, and removing devices

- **v0.6.0 — Integrated Terminal Crafting, 2×1 Smart Workbench & Sandbox Options**
  - **Embedded Terminal Crafting Panel**: Resizable split-pane crafting UI integrated inside the Terminal window, querying recipes across player inventory, nearby containers, and both Normal/Fridge network zones with category filter, favorites, alternative tool/ingredient picker, and timed material staging/return
  - **2×1 Smart Workbench (`WORKBENCH`)**: Rotatable 2-tile workbench with working spark animation, local light source, **Assist Mode** (player-driven speed boost) and **Delegated Mode** (autonomous background production), plus dedicated sandbox options (`RequirePower`, `TerminalInteractRange`, `TransferTimePercent`, `CrateCapacity`, `FridgeCapacity`, `MaxWorkbenches`, `WorkbenchEfficiencyPercent`, `DelegatedGrantXp`) and `-debug`-gated debug menu

- **v0.7.0 — Smart Wireless Station, Personal Wireless Terminal, Backup Battery Power & Click-to-Open**
  - **Smart Wireless Station (`WIRELESS_STATION`) & Smart Personal Wireless Terminal (`SmartWirelessTerminal`)**: Realistic 1993 retro-industrial base station (Build Menu → Electrical) and handheld communicator (Craft Menu → Electrical, uses vanilla `Base.Battery`, supports belt attachment & hotbar hotkey toggle, inventory right-click & double-click open)
  - **Map-Wide Remote Access Across Unloaded Chunks (Save Format v7)**: Persists per-network topology snapshots (`tx, ty, tz`, connected devices, power/generator state, backup battery) so bound wireless terminals operate seamlessly anywhere on the map with `[Remote Cached]` status when home chunks are unloaded, plus sandbox options `EnableWirelessTerminal` and `WirelessBatteryDrainPerKg`
  - **Physical Terminal Backup Battery Power**: Main Storage Terminals accept `Base.Battery` (1× / 200 wt) or Car Batteries (`CarBattery1/2/3`, 10× / 2000 wt) via right-click for emergency weight-based power (empty small batteries auto-consume; empty car batteries remain removable for recharging)
  - **Left-Click Open & Screen-Space Picking**: Left-clicking anywhere on a placed Storage Terminal (drive bays, keyboard ledge, or CRT screen) opens it directly like vanilla stations, with screen-space isometric hit-testing across adjacent overlapping tiles

### Planned Next (后续计划)

- **Washer & Dryer Module (自动洗涤与烘干模块)**: Networked laundry device to clean blood, dirt, and wetness from stored clothing
- **Optional Future Extensions**: Power consumption / generator load, multiplayer sync

---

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
