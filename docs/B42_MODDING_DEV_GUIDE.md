# Project Zomboid B42 + ZombieBuddy Mod 开发手册

这是一份面向 **StorageNetwork2** 及同类 **Project Zomboid Build 42 + ZombieBuddy** 家具/设备扩展 Mod 的实战开发手册。

和单纯记录报错的“踩坑记录”不同，这本手册把 **“标准流程应该怎么做”** 和 **“容易踩的坑千万别怎么做”** 合并到一起——以后不管是往存储网络里加新设备（比如自动洗衣机、烘干机），还是开一个全新的 B42 家具/功能 Mod，按第二章的标准步骤走一遍基本就能一次成功。

---

## 目录

- [零、模组命名与文案规范（StorageNetwork2 专用）](#零模组命名与文案规范storagenetwork2-专用)
- [一、工程目录与职责地图（什么文件放哪里）](#一工程目录与职责地图什么文件放哪里)
- [二、标准开发流程（应该怎么做）](#二标准开发流程应该怎么做)
  - [2.1 美术与贴图制作规范](#21-美术与贴图制作规范)
  - [2.2 原版资产打包管线（`.pack` + `.tiles` + 深度图分配）](#22-原版资产打包管线pack--tiles--深度图分配)
  - [2.3 接入原版搬运（Moveables）与拆除（`CanScrap`）](#23-接入原版搬运moveables与拆除canscrap)
  - [2.4 接入 B42 建筑菜单 vs 合成菜单](#24-接入-b42-建筑菜单-vs-合成菜单)
  - [2.5 中英文多语言翻译分工（4 个 JSON）](#25-中英文多语言翻译分工4-个-json)
  - [2.6 编译、干净部署与游戏内验收流程](#26-编译干净部署与游戏内验收流程)
  - [2.7 独立 ISUI 窗口设计规范（缩放、裁剪与文案）](#27-独立-isui-窗口设计规范缩放裁剪与文案)
  - [2.8 多人联机与服务器同步规范（StorageNetwork2 架构）](#28-多人联机与服务器同步规范storagenetwork2-架构)
- [三、实战踩坑避雷录（不该做什么 — 21 个深坑归档）](#三实战踩坑避雷录不该做什么--21-个深坑归档)
- [四、新增设备 / 发版前 9 条快速自检清单](#四新增设备--发版前-9-条快速自检清单)

---

## 零、模组命名与文案规范（StorageNetwork2 专用）

所有面向玩家的游戏内 UI、建造/物品翻译、沙盒分页和 `mod.info` 均需遵守以下统一命名规范：

- **Mod 中文名**：**智能存储网络2**
- **Mod 英文名**：**`StorageNetwork2`**
- **统一简写**：**`SN2`**（用于内部键名 `UI_SN2_*`、`SN2_*` 以及子窗口短标题，如 `SN2 网络拓扑状态`、`SN2 终端合成台`、`SN2 Terminal Crafting`）
- **设备命名规则**：所有实体设备中文名统一以 **“智能”** 开头（`智能存储终端`、`智能板条箱`、`智能冷藏柜`、`智能焚化炉`、`智能工作台`、`智能线缆`），方便玩家在建造与搬运菜单中一次搜全。
- **灵感表述边界**：游戏内标题、沙盒分页、设备名与右键菜单**不使用 `AE2`**；仅在 `README.md` 或 `mod.info` 简介中介绍玩法灵感来源时，可保留 `AE2-style` / `灵感来自 AE2` 等说明性文字。
- **UI 文案风格**：界面标签与提示语保持简洁直观，避免冗余括号解释，功能细节统一写在建造说明（`Tooltip.json`）或沙盒选项说明（`Sandbox.json`）中。

---

## 一、工程目录与职责地图（什么文件放哪里）

先把源码工程与游戏运行目录的划分理清楚，避免文件放错层级导致游戏读取不到：

```text
storAgenEtwork2/
├── src/main/java/com/storagenetwork2/      # Java 25 + ZombieBuddy 后端源码
│   ├── Main.java                           # 入口：暴露 StorageNetworkAPI 给 Lua
│   ├── StorageNetworkAPI.java              # Lua ↔ Java 桥接静态方法
│   ├── NetworkVaultManager.java            # 多终端独立仓库与 v5 二进制存档管理
│   ├── StorageVault.java                   # 物品聚合堆叠、完整快照、腐烂公式计算
│   ├── NetworkTopology.java                # 4邻域BFS组网、线缆掩码、分区闪烁控制
│   └── DeviceSpriteRegistry.java           # 贴图槽位映射与 RGB LED 遮罩叠加
│
├── assets/sprites/                         # 原始 128x256 PNG 底图与 LED 遮罩（不直接打进Mod）
├── tools/build_tilepack.py                 # 一键打包脚本：生成 .pack / .tiles / 深度图分配表
├── docs/B42_MODDING_DEV_GUIDE.md           # 本开发手册
├── build.gradle                            # Gradle 编译与 installToGame 部署配置
│
└── mod/StorageNetwork2/                    # Mod 发行与部署根目录
    ├── common/                             # 【重要】全版本共享根目录（B42 深度图分配表放这里！）
    │   └── media/
    │       └── tileDepthTextureAssignments.txt # B42 官方深度图映射（如复用 carpentry_01_16）
    └── 42/                                 # Build 42 专属目录
        ├── mod.info                        # 声明 Java 包、pack=SN2_Devices、tiledef=sn2_devices 7421
        └── media/
            ├── sn2_devices.tiles           # 原版图块属性定义（tdef v1）
            ├── texturepacks/
            │   └── SN2_Devices.pack        # 原版纹理图集（PZPK v1）
            ├── java/StorageNetwork2.jar    # 编译产物（由 gradle build 生成）
            ├── scripts/
            │   ├── SN2_Items.txt           # 家具 Moveable 物品定义（背包里的成品）
            │   └── SN2_Entities.txt        # 建筑菜单实体与 xuiSkin 样式定义
            ├── textures/
            │   └── Item_SN2_*.png          # 5 张 64x64 背包/建筑菜单图标（原版走散图）
            └── lua/
                ├── client/StorageNetwork2/ # 终端/拓扑UI、定时传输、右键/Moveables/Build 钩子
                └── shared/Translate/{CN,EN}/
                    ├── ItemName.json       # 物品名字
                    ├── Recipes.json        # 建筑菜单名称
                    ├── Tooltip.json        # 建筑菜单悬浮简介
                    └── UI.json             # 弹窗文字与右键菜单提示
```

> **特别记住 B42 的 `42/` 与 `common/` 分工**：
> `.pack`、`.tiles`、`scripts/`、`lua/`、`Item_*.png` 放在 `42/media/` 下；而 `TileDepthTextureAssignmentManager`（B42 深度图分配管理器）在读取 Mod 深度图复用规则时固定查找 `Mod.mediaFile.common`，也就是 **`common/media/tileDepthTextureAssignments.txt`**！
> 并且不要用 `common/media/depthmaps/DEPTH_<tileset>.png` 来给仅存在于 Mod `.pack` 里的图集配深度图——因为引擎在加载 Mod `.pack` **之前**就去推算图集行数了，会导致行数为 0 而不加载！复用原版相近体积家具（如 `sn2_devices_01_4 = carpentry_01_16`）最稳、最省体积。

---

## 二、标准开发流程（应该怎么做）

下面以 **“给网络新增一个智能设备”** 为例，给出标准化的 6 步做法。

### 2.1 美术与贴图制作规范

0. **视觉风格锚定（Style Anchor — 必须与既有设备统一）**：
   - **风格基准**：严格对齐 [sn2_term_s_off.png](file:///f:/WorkSpace/storAgenEtwork2/assets/sprites/sn2_term_s_off.png) 与 [sn2_crate_base.png](file:///f:/WorkSpace/storAgenEtwork2/assets/sprites/sn2_crate_base.png) 的 **1993 复古军工写实厚涂 / 3D 渲染质感**——哑光橄榄绿工业漆面 + 深枪灰 / 拉丝冷钢顶盖与边缘金属磨痕 + 柔和倒角高光、散热百叶及机械细节，符合 Project Zomboid 写实末世工业设备调性。
   - **严格禁止**：**禁止粗颗粒像素风（Chunky Pixel Art）、纯色扁平色块、以及粗黑卡通描边**。即便目标尺寸是 `128×256` 或 `64×64`，也应先生成高分辨率写实渲染/厚涂图，再按下方管线缩放到位，保留材质明暗过渡与金属质感。
   - **白底写实素材标准后处理管线**（参考 [process_wireless_sprites.py](file:///f:/WorkSpace/storAgenEtwork2/tools/process_wireless_sprites.py)）：
     1. 原图统一采用**纯白 `#FFFFFF` 无阴影背景**，确保无地面杂物或卡通描边。
     2. 边界洪泛抠白底（`thresh=212`）+ **2 轮高分辨率外缘灰白剥离**（防止细金属杆、天线等在缩小时混入白边）。
     3. 盒式采样（`BOX`）缩放到目标像素尺寸并做**硬边二值化（`alpha >= 175 -> 255`）**。
     4. **剪影内向色彩净化**：对所有紧邻透明区的外轮廓像素，若亮度明显高于内侧邻域则替换为内侧邻域均值或压暗，彻底消除白底残留亮边。
     5. 单独叠加纯黑 `(0, 0, 0, alpha)` 接触阴影（可叠放箱子除外），并在深灰背景合成图上目视核对零白边后再打入图集。

1. **尺寸规格**：
   - 世界家具底图与 LED 遮罩：**`128 × 256` RGBA PNG**，格子底面菱形中心在 **`(64, 224)`**。
   - 背包物品 & 建筑菜单图标：**`64 × 64` RGBA PNG**，命名 `Item_<名称>.png`（放在 `42/media/textures/`）。
2. **边缘防白边铁律（`fboRenderChunk`）**：
   - **主体层**：透明通道必须严格二值化，只允许 `0`（全透明）和 `255`（全不透明）；缩放时不要用 `LANCZOS` 对带透明通道的整图插值，要用盒式采样（`BOX`）+ 硬边二值化。
   - **阴影层**：地面接触阴影必须和主体分开画，且像素颜色严格为**纯黑** `(0, 0, 0, alpha)`；**可叠放的箱子类家具不要画外部地面阴影**。
   - **LED 遮罩层**：白色发光区域保持硬边、零半透明边缘，运行时靠 Java `setOverlaySprite(ledName, r, g, b, a, false)` 实时着色。
3. **PZ 斜 45° 等距视角 N/E/S/W 方向标准表**（以底面中心 `(64, 224)` 为起点）：

| 地图方向 | 格子坐标偏移 | 屏幕像素方向 | 延伸中点坐标 |
| :--- | :--- | :--- | :--- |
| **北 (`N`)** | `(x, y - 1)` | **右上** | `(96, 208)` |
| **东 (`E`)** | `(x + 1, y)` | **右下** | `(96, 240)` |
| **南 (`S`)** | `(x, y + 1)` | **左下** | `(32, 240)` |
| **西 (`W`)** | `(x - 1, y)` | **左上** | `(32, 208)` |

> 记住口诀：**上北（右上）、下南（左下）、左西（左上）、右东（右下）**。每次画完线缆或 4 向设备，放一套在地上看一圈就能确认。

---

### 2.2 原版资产打包管线（`.pack` + `.tiles` + 深度图分配）

**永远优先用原版 `.pack` + `.tiles` 管线注册家具贴图，不要在 Java 里运行时手写 `IsoSprite` 注入。**

原因很简单：B42 引擎的 `IsoWorld.LoadTileDefinitions()` 会在游戏启动早期自动走完字典建索引（`TilePropertyAliasMap`）、预览缓存（`TexturePackPage`）、`CreateKeySet()`、`sprite.solidTrans` 半虚化开关、4 向偏移（`Soffset`/`Eoffset`/`Noffset`/`Woffset`）、建筑菜单注册和 3D 深度图关联。

1. **在 [mod.info](file:///f:/WorkSpace/storAgenEtwork2/mod/StorageNetwork2/42/mod.info) 中声明资产包与图块定义**：
   ```ini
   pack=SN2_Devices
   tiledef=sn2_devices 7421
   ```
   - `pack=SN2_Devices` 对应 `42/media/texturepacks/SN2_Devices.pack`
   - `tiledef=sn2_devices 7421` 对应 `42/media/sn2_devices.tiles`，后面的文件编号必须在 B42 允许的 Mod 区间 **`100 ~ 8189`** 内，尽量选不易与其他 Mod 碰撞的编号。
2. **在 [build_tilepack.py](file:///f:/WorkSpace/storAgenEtwork2/tools/build_tilepack.py) 中配置图块槽位与属性**：
   将原始 `128×256` PNG 放到 `assets/sprites/`，按 4 类标准设备模板填好 `sn2_devices_01` 与 `sn2_led_01` 的对应槽位（同槽位 `0..31` 一一对应）：

   - **模板 A：4 向立式实心设备（终端 / 冰箱 / 焚化炉）**：占 4 个连续槽位，按 `S, E, N, W` 顺序排：
     - `IsMoveAble=""`, `MoveType="Object"`, `CustomItem="StorageNetwork2.xxx"`, `GroupName="SN2"`, `CustomName="xxx"`, `Facing="S"/"E"/"N"/"W"`
     - `PickUpWeight="200"`, `PickUpLevel="0"`, `BlocksPlacement=""`, `solidtrans=""`（**不要加 `IsHigh`**，原版落地冰箱也没有 `IsHigh`，那是挂墙/吊顶高处物体才用的属性）
     - `CanScrap=""`, `Material="Electric"`（或 `"Fridge"`/`"MetalPlates"`）, `Material2="MetalPlates"`, `ScrapSize="Large"`
   - **模板 B：可垂直叠放的箱子（智能板条箱）**：
     - 改为：`IsTable=""`, `IsStackable=""`, `Surface="32"`, `solidtrans=""`, `BlocksPlacement=""`, `MoveType="Object"`, `IsMoveAble=""`
     - **并在 `write_depth_assignments()` 中生成 `common/media/tileDepthTextureAssignments.txt`**，把箱体底图和 LED 遮罩映射复用原版木箱深度图（`sn2_devices_01_4 = carpentry_01_16`、`sn2_led_01_4 = carpentry_01_16`）。
   - **模板 C：不挡路的地面铺设物（智能线缆）**：
     - 底图：`MoveType="FloorRug"`, `attachedFloor=""`, `FloorOverlay=""`, `IsMoveAble=""`, `PickUpWeight="10"`, `PickUpLevel="0"`, `CanScrap=""`, `Material="Electric"`, `ScrapSize="Small"`（不要加 `solidtrans` 或 `BlocksPlacement`）
     - LED 遮罩图（`sn2_led_01_*`）：`attachedFloor=""`, `FloorOverlay=""`
   - **特别注意**：只要图块加入了 `GroupName` + `CustomName` + `Facing=S/E/N/W`，`IsoWorld` 在加载 `.tiles` 时会自动算出 `Soffset`/`Eoffset`/`Noffset`/`Woffset`，不用手写。

3. **运行打包脚本并核对自检输出**：
   ```bash
   python tools/build_tilepack.py
   ```
   脚本会先扫描每张图确保 **非黑半透明像素为 0**，再生成 `.pack` / `.tiles` / `tileDepthTextureAssignments.txt` 并做 **双向字节读取回验**，打印类似 `[build_tilepack] OK: 58 pack entries, 2 tilesets...` 才算通过。
4. **Java 侧保持轻量**（见 [DeviceSpriteRegistry.java](file:///f:/WorkSpace/storAgenEtwork2/src/main/java/com/storagenetwork2/DeviceSpriteRegistry.java)）：
   只负责按设备类型/方向/线缆掩码算槽位号（`sn2_devices_01_<id>` / `sn2_led_01_<id>`）和调用 `obj.setOverlaySprite(ledName, r, g, b, a, false)` 切灯颜色即可，不操作底层属性字典。

---

### 2.3 接入原版搬运（Moveables）与拆除（`CanScrap`）

1. **定义可搬运物品**（见 [SN2_Items.txt](file:///f:/WorkSpace/storAgenEtwork2/mod/StorageNetwork2/42/media/scripts/SN2_Items.txt)）：
   每个放到世界里又支持放进背包的设备，都在 `module StorageNetwork2` 下写一段 `base:moveable` 物品，`WorldObjectSprite` 指向该设备在图集里的默认朝向（通常是南向 `S` 槽位）：
   ```txt
   item SmartTerminal
   {
       DisplayCategory = Furniture,
       ItemType = base:moveable,
       WorldObjectSprite = sn2_devices_01_0,
       Weight = 20.0,
       Icon = SN2_Terminal,
   }
   ```
   > 这里 `Icon = SN2_Terminal` 对应文件 `42/media/textures/Item_SN2_Terminal.png`（省略开头的 `Item_` 和结尾 `.png`）。

2. **挑选原版拆除材质 `Material`**（决定需要什么工具、加什么经验、掉什么材料）：
   以下是从 B42 原版 [ISMoveableDefinitions.lua](file:///E:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua/shared/Moveables/ISMoveableDefinitions.lua) 核验过的常用电子/金属材质：

   | `Material` 名称 | 所需工具 | 经验技能 | 基础掉落池（按 `ScrapSize` 缩放） |
   | :--- | :--- | :--- | :--- |
   | `"Electric"` | 螺丝刀 (`Base.Screwdriver`) | 电工 (`Electricity`) | 电子废料、电线 |
   | `"Fridge"` | 丙烷喷灯 + 焊工面罩 | 金工 (`MetalWelding`) | 金属板、小金属板、钢块、钢片、螺母与螺栓、螺丝、电线、铜废料 |
   | `"MetalPlates"` | 丙烷喷灯 + 焊工面罩 | 金工 (`MetalWelding`) | 金属板、钢块、钢片、螺母与螺栓 |
   | `"SmallMetalPlates"` | 丙烷喷灯 + 焊工面罩 | 金工 (`MetalWelding`) | 小金属板、钢块、钢片、螺母与螺栓 |
   | `"MetalScrap"` | 丙烷喷灯 + 焊工面罩 | 金工 (`MetalWelding`) | 金属废料、钢块、钢片 |

   - 可以再加 `Material2` 叠加第二套材料池（例如终端主材质 `"Electric"` + 副材质 `"MetalPlates"`，拿螺丝刀拆也能顺带出金属板）。
   - **绝对不要写 `ScrapUseTool` 或 `ScrapUseSkill`**（见坑 6）。

3. **业务守门 Lua 钩子**（见 [SN2_Hooks.lua](file:///f:/WorkSpace/storAgenEtwork2/mod/StorageNetwork2/42/media/lua/client/StorageNetwork2/SN2_Hooks.lua)）：
   原版机制负责通用搬运/拆除，Mod 特有的规则放到 `ISMoveableSpriteProps` hook 里：
   - **非空终端禁止搬运 & 禁止拆除**：同时拦截 `canPickUpMoveable`、`canPickUpMoveableInternal`、`pickUpMoveableInternal`、`canScrapObject`、`canScrapObjectInternal`、`scrapObjectInternal`，并在 `getInfoPanelFlagsGeneral` 里于 `_mode == "pickup" or _mode == "scrap"` 时设置 `InfoPanelFlags.hasItems = true`（显示红字警告）。
   - **放置合法性补充**：在 `canPlaceMoveableInternal` 里阻止高箱/终端/冰箱/焚化炉混占一格，并在叠放箱时设置 `self.yOffsetCursor = crateCount * 32`。
   - **线缆捡起统一归一**：在 `instanceItem` 里把所有 16 态线缆贴图统一映射回 `sn2_devices_01_16`，防止背包里出现 16 种不同图标/无法堆叠的线缆。
   - **所有物理改动收尾刷新电网**：在 `pickUpMoveableInternal`、`placeMoveableInternal`、`rotateMoveableInternal`、`scrapObjectInternal` 执行后调用 `StorageNetwork2.refreshNetworkAtSquare(_square)`。原版建筑菜单和搬运系统已经会自动调用 `RecalcAllWithNeighbours(true)`；只有在 Debug 菜单或 Java 切图等**自己手动增删/换图**的路径里，才需要补写 `RecalcProperties()` 和 `RecalcAllWithNeighbours(true)`。

---

### 2.4 接入 B42 建筑菜单 vs 合成菜单

先做对选型：
- **做完直接进背包的物品**（如消耗品、零件、手里搓一捆电线）→ 用独立 **`craftRecipe`**（会进按 **`B`** 打开的制作/合成菜单）。
- **用左键锤子预览、按 `R` 旋转、直接造在地面上的建筑/家具** → 用 **`entity`** + **`xuiSkin default`**（会进左侧小锤子的 **建筑菜单**）。

在 [SN2_Entities.txt](file:///f:/WorkSpace/storAgenEtwork2/mod/StorageNetwork2/42/media/scripts/SN2_Entities.txt) 中定义建筑实体的标准模板：

1. **皮肤与图标（`xuiSkin default`）**：
   ```txt
   module Base
   {
       xuiSkin default
       {
           entity ES_SN2_SmartTerminal
           {
               LuaWindowClass = ISEntityWindow,
               DisplayName = UI_SN2_DevName_TERMINAL,
               Icon = media/textures/Item_SN2_Terminal.png,
           }
       }
   ```
   > 注意：`Icon` 在这里是完整相对路径（`media/textures/Item_SN2_Terminal.png`），因为底层走的是 `Texture.trygetTexture(...)`。
2. **建筑实体（`entity`）三件套**：
   - `component UiConfig`：绑定上面定义的 `entityStyle = ES_SN2_...`、`uiEnabled = false`。
   - `component SpriteConfig`：
     - **4 向立式设备**写 `face S` / `face E` / `face N` / `face W`；**无方向/箱子**写 `face SINGLE`。
     - **实心设备保留原版 `isThumpable` 默认行为**：**不要写 `isThumpable = false`**（否则会关掉引擎自带的实体碰撞双保险），正常配置原版耐久参数 `health = 300,`（箱子可设 `250`）与 `skillBaseHealth = 50,` 即可。默认沙盒下僵尸不会主动砸不挡路的建筑，想全建筑无敌也可由玩家直接在沙盒选项里调整。
     - **地面平铺物（线缆）**加 `isProp = true,`（让 `ISBuildIsoEntity:setInfo` 走 `FloorRug` 放置路径，不生成挡路的 `IsoThumpable`）。
     - **贴图名唯一性**：同一张贴图名只能出现在一个 `entity` 里，不要跨实体复用。
     - 挂载建造回调：`OnIsValid = SN2BuildCallbacks.solidOnIsValid`（或 `crateOnIsValid` / `cableOnIsValid`）、`OnCreate = SN2BuildCallbacks.onCreate`。
   - `component CraftRecipe`（**不要写 `outputs`**）：
     - `category = Electrical`、`Tags = Electrical`
     - `timedAction`：电工/技工工具组装选 **`MakingElectrical`**，地面轻度布线选 **`BuildLowNoTool`**（除非真的要用喷灯，否则别用 `BuildMetalStructureMedium`）。
     - 多技能需求用分号隔开：`SkillRequired = Mechanics:4;Electricity:3,`、`xpAward = Electricity:35;Mechanics:25,`
     - 多物品任选语法：比如 10 色散装灯泡全兼容写成 `[Base.LightBulb;Base.LightBulbRed;...;Base.LightBulbPink]`（刻意不放 `Base.LightBulbBox` 防止吞整盒）。

---

### 2.5 中英文多语言翻译分工（4 个 JSON）

位于 `42/media/lua/shared/Translate/CN/` 和 `EN/` 下，4 个文件各司其职，不要写混：

| 文件名 | 控制哪里显示的文字 | 键名（Key）写法规则 |
| :--- | :--- | :--- |
| `ItemName.json` | 背包/地面物品名称（如 `SmartCrate`） | `"ItemName_StorageNetwork2.SmartCrate"` |
| `Recipes.json` | **建筑菜单**列表里的建筑名称 | 写 **实体名**，如 `"SN2_SmartCrate": "智能板条箱"` |
| `Tooltip.json` | **建筑菜单**选中项的说明文字 | 写实体 `Tooltip = ...` 的键名，如 `"Tooltip_SN2_BuildCrate"` |
| `UI.json` | 右键菜单、终端/拓扑窗口、警告提示 | `"UI_SN2_..."` |

---

### 2.6 编译、干净部署与游戏内验收流程

1. **如果改了贴图或 `.tiles` 属性**：
   ```bash
   python tools/build_tilepack.py
   ```
2. **如果删掉或重命名了脚本/旧散图目录**：先清理游戏部署目录里的对应旧文件（详见坑 12）。
3. **验证所有翻译 JSON 语法并编译部署**：
   ```bash
   gradle clean build installToGame
   ```
   确认终端输出 `BUILD SUCCESSFUL`，并检查 `C:\Users\Astla\Zomboid\mods\StorageNetwork2` 中 `42/` 与 `common/` 目录文件日期已更新。
4. **进游戏必测 5 件套**：
   - 打开 **建筑菜单 → 电工**：图标、名称、悬浮简介、绿色虚影、旋转（`R`）、板条箱叠放 3 层、建造读条与自动亮灯。
   - **搬运工具（Pickup / Place / Rotate）**：名称与预览小图正常、不能重叠放两台实心设备、非空终端禁止搬运。
   - **拆除工具（Dismantle）**：所需工具与经验正常、非空终端显示红字禁止拆除（即使开 Debug 作弊也不许拆）、叠放箱只能从上往下拆、拆后电网立即更新。
   - **遮挡半虚化 & 深度叠放**：人走到设备正后方设备自动半虚化露出人物；叠高 3 层板条箱接缝无斜条纹闪烁。
   - **灯光反馈**：断电灭、在线绿、超载/双终端冲突红、存取普通区仅板条箱闪蓝灯、存取冷藏区仅冷藏柜闪蓝灯。

---

### 2.7 独立 ISUI 窗口设计规范（缩放、裁剪与文案）

所有从 `ISCollapsableWindow` 派生的独立面板（终端主窗口、网络状态窗、成员权限窗、性能监测窗、邀请弹窗等），统一按以下规范编写：

1. **全窗口标配右下角拖拽缩放**：
   - 在 `new(...)` 中必须显式开启：
     ```lua
     o.resizable = true
     o.minimumWidth = 420   -- 按窗口最小可用宽度设置
     o.minimumHeight = 220  -- 按窗口最小可用高度设置
     ```
   - 所有子控件的位置和宽高**禁止写死在 `createChildren()` 后就不再更新**，必须拆出 `layoutChildren()` 并在 `onResize()` 中重算布局。
   - 计算底部按钮、状态栏与列表高度时，必须扣掉 `local rh = self.resizable and self:resizeWidgetHeight() or 0`，防止右下角拖拽手柄挡住“关闭 / 刷新”按钮。
2. **字号自适应 + `setStencilRect` 强制裁剪**：
   - 使用 `getTextManager():getFontHeight(UIFont.Small)` 与 `MeasureStringX` 算按钮宽度与行高，不要按英文 16px 固定尺寸硬编码高度（中文/高分辨率界面字号通常更大）。
   - 所有在 `render()` / `prerender()` 中用 `drawText` 手绘的标题与列表，必须成对包裹 `self:setStencilRect(...)` 和 `self:clearStencilRect()`（且在每个 `return` 分支前都要调用 `clearStencilRect()`），防止长文本在窄窗口下飞出边框。
3. **按钮回调参数隔离**：
   - `ISButton:new(x, y, w, h, text, target, onclick)` 触发时，引擎会自动把 **`ISButton` 实例作为第一个额外参数** 传给 `onclick(target, button)`。
   - **禁止**把带可选参数的方法（例如 `refreshMembers(newTerminalObj)`）直接传给 `ISButton` 的 `onclick`；必须包一层无参点击处理器（如 `onClickRefresh`），避免按钮实例把业务状态字段覆盖掉。
4. **多人身份显示与紧凑文案**：
   - 需要面向玩家展示网络成员或管理员身份时，统一显示 **`玩家名 (当前角色名)`**（Java 端分别读取 `IsoPlayer.getUsername()` 与 `getDescriptor().getForename()/getSurname()`；两者完全相同时不重复括号）。
   - 窗口内的说明文字保持克制精简，不把长篇规则放进窗口副标题或括号说明里导致横向撑爆；需要动态拼 `%1` 的词条一律避免出现任何多余 `%` 符号。

---

### 2.8 多人联机与服务器同步规范（StorageNetwork2 架构）

以后往智能存储网络里加入新设备或新交互功能时，直接复用现有联机骨架：

1. **三端模式区分（[SN2NetMode.java](file:///f:/WorkSpace/storAgenEtwork2/src/main/java/com/storagenetwork2/SN2NetMode.java)）**：
   - `isSinglePlayer()`：保留零开销本地直调与本地 `StorageNetwork2.dat` 读写。
   - `isServer()`（含 Co-op 主机与 Dedicated 独立服务器）：唯一掌握 `VAULTS` 仓库与成员账本，并负责保存 `StorageNetwork2.dat`。
   - `isClient()`（纯联机客户端）：不读写本地 `.dat`、不改本地空仓库；所有查询/变更走 [SN2_NetClient.lua](file:///f:/WorkSpace/storAgenEtwork2/mod/StorageNetwork2/42/media/lua/client/StorageNetwork2/SN2_NetClient.lua) 发请求给 [SN2_Server.lua](file:///f:/WorkSpace/storAgenEtwork2/mod/StorageNetwork2/42/media/lua/server/StorageNetwork2/SN2_Server.lua)。
2. **权限校验与可序列化的 RPC 数据**：
   - 所有新增服务端操作（存取、合成、设备管理等）在 Java 入口处统一先过 `serverValidateTargetAccess`（安全屋权限 + `NetworkMembership` 成员权限）。
   - 通过 `sendServerCommand` 返回给客户端的 `KahluaTable` 只允许放**字符串、数字、布尔值与嵌套纯表**，禁止直接塞 `InventoryItem` / `ItemContainer` / `Texture` 等 Java 实例。
3. **跨端视效与容器同步**：
   - 服务端改完底座贴图或 `modData` 后分别调用 `transmitUpdatedSpriteToClients` 与 `transmitModData`；LED 灯与地面线缆延伸由服务端广播 `netVisuals` / `pulseLights` / `workbenchAnim` 给客户端渲染；纯无头服务器（`isHeadlessServer()`）跳过一切客户端贴图高亮与 `IsoLightSource` 操作。
   - 服务端改动玩家身上或箱子物品时必须成对同步 `GameServer.sendRemoveItemFromContainer` / `sendAddItemsToContainer` / `sendItemStats`。

---

## 三、实战踩坑避雷录（不该做什么 — 21 个深坑归档）

> 下面标注 **【标准管线已自动消除】** 的 5 个坑，是过去 Java 运行时注图时踩出的；只要按第二章的 `.pack` + `.tiles` + `tileDepthTextureAssignments.txt` 标准流程开发，它们就已经彻底不会再出现。其余 10 个坑仍需在日常写配方、Lua 和部署时保持警惕。

### 贴图与渲染坑

1. **坑 1：自定义 PNG 边缘发白，像抠图没抠干净**
   - **原因**：B42 `fboRenderChunk` 对任何 `0 < alpha < 255` 且 `max(RGB) > 0` 的半透明像素会渲染出刺眼白边；用 `LANCZOS` 缩放整图必产生灰白过渡边缘。
   - **避坑**：主体层透明通道只能 `0` 或 `255`；阴影分离且严格 `(0,0,0,a)`；用 [build_tilepack.py](file:///f:/WorkSpace/storAgenEtwork2/tools/build_tilepack.py) 自动扫描拦截任何非黑半透明像素。

2. **坑 2：可叠放家具接缝出现斜条纹闪烁（Z-Fighting）** *(【标准管线已自动消除】)*
   - **原因**：缺少 B42 `TileDepthTexture` 3D 深度图，且箱体画高略超出 `Surface=32` 或外部画了地面光晕阴影。另外千万注意：**不要试图通过 `common/media/depthmaps/DEPTH_<tileset>.png` 给 Mod `.pack` 图集配深度图**，因为引擎扫描深度图早于 Mod `.pack` 加载，会算出 0 行而忽略！
   - **避坑**：箱子去掉外部阴影，高度压在 `Surface=32` 内，并在 `common/media/tileDepthTextureAssignments.txt` 里映射复用原版 `carpentry_01_16` 的深度图。

3. **坑 3：PZ 等距视角的东南西北（N/E/S/W）方向画反**
   - **原因**：PZ 地图网格在屏幕上旋转了 45°，不是正上下左右。
   - **避坑**：严格照 2.1 节的坐标表绘制：**上北（右上 `96,208`）、下南（左下 `32,240`）、左西（左上 `32,208`）、右东（右下 `96,240`）**。

4. **坑 14：玩家站在自定义家具后面不会自动半虚化** *(【标准管线已自动消除】)*
   - **原因**：B42 `FBORenderCell.isPotentiallyObscuringObject` 对无原版容器的对象只看 **`IsoSprite.solidTrans`** 布尔字段，不看属性表；若只用 Java 调 `props.set(IsoFlagType.solidtrans)` 会漏设它。
   - **避坑**：在 `.tiles` 中写入 `solidtrans=""` 让 `IsoWorld.LoadTileDefinitions` 原生自动开启 `sprite.solidTrans = true`。

### 原版搬运、堆叠与拆除坑

5. **坑 4：搬运时名字全变成“民用无线电台（昂科）”，且预览图空白** *(【标准管线已自动消除】)*
   - **原因**：未注册进 `TilePropertyAliasMap` 的 `CustomItem` 静默回退到索引 `0`（原版 `Base.HamRadio1`）；未放进图集的贴图找不到 `TexturePackPage.subTextureMap`；可搬运贴图必须以 `_<整数>` 结尾。
   - **避坑**：使用 `SN2_Devices.pack` + `sn2_devices.tiles` 并保持 `name_01_<id>` 命名即可全自动避开。

6. **坑 5：两个实心家具能重叠放在同一格，占位属性不生效** *(【标准管线已自动消除】)*
   - **原因**：Java 手写属性后忘了调用 `props.CreateKeySet()`，导致 `IsoGridSquare.RecalcProperties()` 读不到属性。
   - **避坑**：`.tiles` 原生加载自动生成 `KeySet`，但混放限制仍需在 `SN2_Hooks.lua` 的 `canPlaceMoveableInternal` 中加 Lua 判断。

7. **坑 6：`ScrapUseTool` / `ScrapUseSkill` 的反向布尔陷阱**
   - **原因**：原版 `ISMoveableSpriteProps.lua` 源码为 `s.scrapUseTool = not props:has("ScrapUseTool")` 与 `s.scrapUseSkill = not props:has("ScrapUseSkill")`——写了反而会**跳过**工具和技能检查！
   - **避坑**：拆除配置只写 `CanScrap`、`Material`、`Material2`、`ScrapSize`，**绝不写** `ScrapUseTool` 和 `ScrapUseSkill`。

8. **坑 7：Debug 家具作弊会强行绕过拆除拦截**
   - **原因**：`ISMoveableSpriteProps:canScrapObject` 末尾在作弊模式下会强行把 `canScrap = true`。
   - **避坑**：在 `canScrapObject` 最外层、`canScrapObjectInternal` 和 `scrapObjectInternal` 同时拦截非空终端，并在拆完后调 `refreshNetworkAtSquare`。

### 建筑菜单、脚本与部署坑

9. **坑 8：脚本写错位置，设备进成了“合成菜单”而不是“建筑菜单”**
   - **原因**：独立 `craftRecipe`（带 `outputs`）进按 `B` 的合成菜单；`entity`（含 `UiConfig` + `SpriteConfig` + 无 `outputs` 的 `CraftRecipe`）+ `xuiSkin` 才进建筑菜单。
   - **避坑**：原地建造建筑一律写进 `SN2_Entities.txt`，不要再新增独立 `SN2_Recipes.txt`。

10. **坑 9：动态 Java 贴图在建筑菜单里静默消失（启动时序坑）** *(【标准管线已自动消除】)*
    - **原因**：`SpriteConfigManager.InitScriptsPostTileDef()` 运行在 Lua `OnLoadedTileDefinitions` **之前**，Java 后塞的贴图当时还不存在；另外同一贴图名不能被两个 `entity` 共用。
    - **避坑**：`.pack` + `.tiles` 原生加载本来就在 `SpriteConfigManager` 之前就绪；仍需保证每张贴图只归属一个 `entity`。

11. **坑 10：建筑动画声音不搭、`xuiSkin` 图标路径与灯泡兼容**
    - **避坑**：电工/技工组装动作优先用 `MakingElectrical` 或 `BuildLowNoTool`，别照抄焊铁门窗的 `BuildMetalStructureMedium`（会强制播放丙烷喷灯声音和动作）；`xuiSkin` 图标填完整路径 `media/textures/Item_SN2_*.png`；10 色散装灯泡必须在 `inputs` 显式用分号列全并排除 `Base.LightBulbBox`。

12. **坑 11：`IsoThumpable` 的 Getter 命名差异**
    - **避坑**：Setter 是 `th.setIsThumpable(false)`，Getter 是 **`th.isThumpable()`**，不是 `isIsThumpable()`。

13. **坑 12：Gradle 增量复制部署不会删除游戏目录里的旧文件**
    - **原因**：`installToGame`（Gradle `Copy` 任务）只覆盖新增与修改的文件，不清理目标 `mods/` 里已经删掉的文件，容易残留旧脚本（如旧 `SN2_Recipes.txt` 或旧散图文件夹 `42/media/textures/SN2`）。
    - **避坑**：凡是删除或重命名源码脚本/贴图后，务必手动删除 `C:\Users\Astla\Zomboid\mods\StorageNetwork2` 中对应的旧文件再部署。

14. **坑 13：动态指示灯遮罩闪烁要区分存储分区**
    - **避坑**：存取普通区时只让智能板条箱随机明暗闪烁蓝灯，存取冷藏区时只让智能冷藏柜闪烁蓝灯，终端/线缆/焚化炉始终保持绿灯常亮，避免全网乱闪。

15. **坑 15：随意写 `isThumpable = false` 或手动加减物体漏调 `RecalcAllWithNeighbours(true)`，导致没碰撞体积**
    - **原因**：原版 `IsoGridSquare.getSpecialSolid()` 会主动跳过 `isThumpable() == false` 的对象，相当于拿掉了引擎的一层碰撞双保险，只剩周围格子的碰撞矩阵（`collideMatrix`）兜底；一旦在 Debug 菜单放置、移除或切图时只调用了 `RecalcProperties()` 而漏掉 `RecalcAllWithNeighbours(true)`，人物就会直接穿模（或拆除后留空气墙）。另外：`.tiles` 里的 `IsHigh` 是给挂墙/吊顶高处装饰物用的，不该加在落地冰箱/焚化炉上；带 `solidtrans` 的家具紧挨窗户或矮栅栏时原版会主动让路防卡死（属正常设定）。
    - **避坑**：**坚持纯原版路径——不要写 `isThumpable = false`**（默认沙盒僵尸不拆不挡路的家具，耐久按原版配 `health` / `skillBaseHealth` 即可）；在自己手写的 `AddSpecialObject`、`RemoveTileObject`、`setSprite` 代码里，必须成对调用 `square:RecalcProperties()` 和 `square:RecalcAllWithNeighbours(true)`，而原版建筑菜单与搬运系统已经自带刷新，无需重复兜底。

### 物品、翻译与高体素点击拾取坑

16. **坑 16：`base:drainable` 物品被腰带手电筒 Mod 或默认穿戴逻辑被动掉电**
    - **原因**：B42 `DrainableComboItem` 默认启用手持/装备更新计时，一些腰带光源 Mod 会遍历挂在腰带上的 `drainable` 物品或与手电同逻辑扣电。
    - **避坑**：非光源类的可充电/耗电设备（如智能个人无线终端）必须在物品脚本显式写上 `UseWhileEquipped = false,`、`ActivatedItem = false,`、`TicksPerEquipUse = 0,`。

17. **坑 17：翻译 JSON 中写了 `%1%` 导致游戏内显示 `100$s%`**
    - **原因**：B42 的 `getText("key", arg)` 对 `%1%` 后紧跟的 `%` 会解析为格式符残留 `$s%`。
    - **避坑**：任何需要显示百分比的翻译键都只写 **`%1`**，由 Lua 代码传入 `tostring(pct) .. "%"`，并在发版前用脚本扫描拦截 `%\d+%`。

18. **坑 18：高体素单格设备（`128×256`）腰部/键盘区左右斜向格点击漏判**
    - **原因**：在 PZ 2:1 等距视角中，位于 `(x, y)` 的高体素立式设备，底部落在 `(x, y)`、顶部落在 `(x-1, y-1)`，而**中部斜台面恰好投影在 `(x-1, y)` 和 `(x, y-1)` 上方**。若只检查 `(x, y)` 和 `(x+1, y+1)`，鼠标点在键盘台面上就会漏检或被后面的箱子/工作台抢先命中。
    - **避坑**：对主终端的左键单击与右键拾取，使用 `isoToScreenX/Y` + `getCore():getZoom()` 按屏幕像素空间遍历前景顺序 `(1,1)` → `(1,0)` → `(0,1)` → `(0,0)` 并对照真实贴图包围盒命中判定。

### ISUI 窗口、回调与翻译格式化坑

19. **坑 19：`ISButton` 点击回调把按钮本身传入带参方法，导致状态被覆盖（如点“刷新”报 `NOT_FOUND`）**
    - **原因**：PZ 原版 `ISButton` 会按 `onclick(target, self)` 调用回调。若直接把 `SN2MembersWindow.refreshMembers(newTerminalObj, ...)` 绑给刷新按钮，点击时 `newTerminalObj` 会收到按钮控件对象，把原本保存的 `self.terminalObj` 替换掉。
    - **避坑**：所有按钮回调一律使用专门的无参包装方法（如 `onClickRefresh()`），再由它调用内部刷新逻辑。

20. **坑 20：带 `%1` 占位符的翻译词条中其他位置出现裸 `%`，渲染出 `+30%$s` 乱码**
    - **原因**：当翻译字符串包含 `%1` 时，B42 `Translator` 会把整句送入 Java `String.format` 风格解析；此时句子里只要在别处出现单独的 `%`（哪怕写在结尾括号里，如 `加成：%1（+30% / -30%）`），也会触发格式解析异常，残留 `$s` 后缀。
    - **避坑**：含 `%1` / `%2` 等参数的翻译句中**严禁在任何位置写裸 `%`**；需要百分号时由 Lua 拼接好传入（如 `"+30%"`）。

21. **坑 21：独立窗口设为不可缩放（`resizable = false`）且写死像素高度，导致中文字体压按钮或文本飞出框外**
    - **原因**：中文像素字体比英文占位更高、更宽，若面板按英文经验写死高度且关闭 `resizable`，或者子面板没开 `setStencilRect`，文字就会溢出边框并与底部“刷新 / 关闭”按钮重叠。
    - **避坑**：所有独立窗口按 [2.7 节](#27-独立-isui-窗口设计规范缩放裁剪与文案) 强制启用 `resizable = true` + `layoutChildren()` + `onResize()` + `setStencilRect`，并按 `getFontHeight` 动态排布控件。

---

## 四、新增设备 / 发版前 9 条快速自检清单

1. **贴图纯净度**：`assets/sprites/` 里所有 `128×256` PNG 已通过 `build_tilepack.py` 的“非黑半透明像素 = 0”检查；可叠放对象无外部阴影并在 `common/media/tileDepthTextureAssignments.txt` 配好深度图映射。
2. **命名与槽位一致性**：底图放在 `sn2_devices_01_<id>`、LED 遮罩放在 `sn2_led_01_<id>` 同编号槽位；所有 `entity` 之间不复用同一张贴图名。
3. **打包产物同步**：已重新执行 `python tools/build_tilepack.py`，更新了 `SN2_Devices.pack`、`sn2_devices.tiles` 和 `tileDepthTextureAssignments.txt`。
4. **搬运与物品对齐**：`SN2_Items.txt` 配好 `ItemType = base:moveable`、默认朝向 `WorldObjectSprite` 与 `64×64` `Item_*.png` 图标；`SN2_Hooks.lua` 的设备类型映射和 `canPlaceMoveableInternal` 覆盖到新设备。
5. **拆除规则检查**：`.tiles` 属性写了 `CanScrap` / `Material` / `ScrapSize` 且**没有**写 `ScrapUseTool` / `ScrapUseSkill`。
6. **建筑菜单检查**：`SN2_Entities.txt` 配好 `xuiSkin`、`UiConfig`、`SpriteConfig`（地板物记得 `isProp = true`）和匹配的 `timedAction`。
7. **翻译零遗漏**：`ItemName.json`、`Recipes.json`、`Tooltip.json`、`UI.json` 的 CN/EN 版本全部补齐且 JSON 解析无语法错误。
8. **干净部署无残留**：清理过游戏目录中被删除的旧文件，运行 `gradle clean build installToGame` 退出码 `0`，再按 2.6 节进游戏实测 5 件套。
9. **独立 UI 窗口验收**：所有 `ISCollapsableWindow` 独立窗口已按 2.7 节启用 `resizable = true`、动态 `layoutChildren()`/`onResize()`、面板 `setStencilRect` 裁剪、无参按钮回调，且带 `%1` 参数的 UI 词条中无裸 `%`。
