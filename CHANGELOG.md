# Changelog

## v1.0.1 (2026-12-18)

### Build 42.23 Compatibility / Build 42.23 兼容
- **Java API**: Updated `GameServer.getPlayers()` calls in `StorageNetworkAPI.java` from `ArrayList<IsoPlayer>` to `List<IsoPlayer>` for Project Zomboid Build 42.23 compatibility.
- **Java 接口**：适配 Build 42.23 将 `GameServer.getPlayers()` 返回值由 `ArrayList<IsoPlayer>` 调整为 `List<IsoPlayer>` 的变更。

### Multiplayer Fixes / 多人联机修复
- **Device Building**: Moved `SN2BuildCallbacks` into `media/lua/shared/StorageNetwork2/SN2_BuildCallbacks.lua` so both client and dedicated server execute build validation (`OnIsValid`) and initialization (`OnCreate`); added `OnCreate` to `SN2_SmartCable`.
- **建造设备**：将建造回调 `SN2BuildCallbacks` 迁移至共享目录 `lua/shared/`，修复多人独立服务器建造读条结束后校验找不到回调导致设备未生成的问题，并为智能线缆补齐 `OnCreate`。
- **Item Withdrawal & Deposit**: Fixed MP clients querying the empty local `VAULTS` during `SN2_QueueWithdraw` and `SN2WithdrawAction:isValid()`, and aligned MP deposit capacity pre-checks and wireless remote access with server state.
- **存取物品**：修复多人客户端取出物品时误查本地空仓库导致无法取出的问题，并同步修正多人存入负重预检与无线远程存取校验。
- **Personal Wireless Terminal Binding**: Synced bound network metadata (`sn2NetworkId` / coordinates) back to the client item `modData` on bind success, added type-based fallback lookup in `serverBindWireless` with explicit failure reasons, and moved debug item spawning to server-authoritative `debugSpawnItems`.
- **个人无线终端绑定**：修复多人绑定后客户端物品 `modData` 未同步及调试刷出物品服务端不可见导致绑定报 `UNKNOWN` 的问题。
- **Debug Place / Remove**: Moved `-debug` context menu device placement and dismantling in MP to server-authoritative `debugPlace` / `debugRemove` commands so server topology and tile occupancy stay in sync.
- **调试放置/拆除**：多人模式下右键调试菜单放置与拆除改为服务端权威执行，修复终端识别不到调试设备及拆除后原地无法再建的问题。
- **LED Visual Sync**: Added debounced initial/chunk-load `refreshNet` on MP join and a short retry on `netVisuals` so newly joined worlds and freshly built devices light up automatically without clicking the terminal.
- **网络灯效同步**：修复进服时灯效默认关闭、建造后不会立刻亮灯需要手动点终端才刷新的问题。
- **Client-Side Localization**: Localized terminal item names and craft recipe names/inputs/outputs using each player's own client language (`getItemNameFromFullType` / `CraftRecipe:getTranslationName`) when connected to an English dedicated server.
- **客户端多语言显示**：修复连接英文独立服务器时终端物品与合成配方变成英文的问题，改为按各玩家客户端本地语言显示。

### Crafting & UI Fixes / 合成与界面修复
- **Delegated Craft Stop & Mode Lock**: Included terminal coordinates in server `wbStatus` stop broadcasts and swept alias keys in `SN2WorkbenchJobManager.mpJobs` so clicking **Stop Queue** cleanly stops progress and unlocks controls; locked only the inactive workbench mode button during active crafting to match output destination button styling.
- **托管制造停止与按钮锁定**：修复点击「停止队列」后进度条继续运行、按钮锁死的问题；托管运行期间改为仅锁定未激活的「辅助制造」切换按钮（样式与产物去向保持一致）。
- **Transfer Flicker**: Removed `SN2TransferFlicker.start` from MP handcrafting so crates/fridges only pulse during actual transfers, and broadcast `pulseLights(active=false)` when timed flickers expire.
- **灯效闪烁**：移除手工合成期间对板条箱/冰箱灯效的误触发闪烁，并修复多人定时闪烁结束后不停止的问题。
- **Translation Formatting**: Escaped literal `%` signs (`%%`) in CN/EN `UI.json` and `Sandbox.json` to eliminate `UnknownFormatConversionException` warnings in the Members UI and Sandbox options.
- **翻译占位符警告**：转义中英文 `UI.json` 与 `Sandbox.json` 中的字面百分号 `%%`，消除打开网络成员菜单后日志持续刷 `WARN` 的问题。
