# CheryCarDemo

基于本地 Swift Package [`chery-cloud-sdk`](../chery-cloud-sdk) 搭建的 iOS 车控演示 App 与桌面小组件：登录 → 车库 → 3D 展车台 / 续航能量 / 车控面板 / 四轮胎压 / 车辆定位 / 权限清单 / 全协议目录 / STSP 高级功能 / DTSP 行程记录 → 桌面小组件。

仅作演示与个人工具参考：无自建后端、无蓝牙钥匙。

## 目录结构

```
CheryCarDemo.xcodeproj
CheryCarDemo/               App target
  CheryCarDemoApp.swift     入口、BGAppRefreshTask 注册、深链处理
  CarService.swift          唯一 CheryClient、按车隔离状态、车控状态机与可交互演示态
  CarSceneView.swift        SceneKit 360° 水平+俯仰+缩放 3D 展车台（内置艾瑞泽 8 USDZ，支持外部 car.usdz）
  VehicleVisualStore.swift  每车自定义外观持久化（绕车视频自动抽 36 帧、多图 360°、单图、USDZ）
  VehicleStageView.swift    统一展车舞台（3D / 360° 实拍转盘 / 单图）与外观导入弹窗
  arrizo8.usdz              2024 款艾瑞泽 8 1.6T 智版车模（1.6T 290T 车身，钻石银 + 黑色内饰）
  ShowroomWeb/              全屏白棚 3D 展厅的本地网页资源（index.html / model-viewer.min.js / arrizo8.glb）
  LoginView.swift           短信（滑块验证）与密码登录、离线演示入口
  GarageView.swift          多车车库卡片、待确认指令票据管理
  CarScreen.swift           首页（3D 展台 + 四轮胎压标签、能量条、门锁/气候/启动主控、5 键常用动作）、车辆页（工具入口、位置、能力清单）、我的页
  HotspotSheet.swift        8 大专属车控面板（门锁、空调/除霜、车窗、寻车、远程启动、尾门/前备箱、座椅、天窗/方向盘）
  Cards.swift               四轮胎压胎温可视化卡、三态远程能力清单、小组件预览页
  ControlCatalogView.swift  53 个协议动作目录 + 26 项 STSP 高级功能 + DTSP 行程记录
  DemoData.swift            NTSP / DTSP / STSP 三平台离线演示数据
  KeychainStore.swift       会话 Token Keychain 持久化
  TicketStore.swift         指令发送前本地留痕
  Haptics.swift             触感反馈
Shared/                     App 与小组件共享编译
  Theme.swift               统一深浅色设计系统
  Components.swift          通用卡片、状态胶囊、按钮样式
  CarSnapshot.swift         最小车况快照与 App Group 读写
  WidgetViews.swift         小号 / 中号 / 空态小组件视图
CheryCarWidget/             WidgetKit extension
  CarStatusWidget.swift     iOS 17+ 多车选择（AppIntentConfiguration）与 iOS 16 降级支持
```

## 360° 爱车展台与自定义车模

**艾瑞泽 8 内置真实车模**：车名包含「艾瑞泽 / Arrizo」或实车内部代号 `M1E` 时，首页 3D 展台直接加载随包 `ShowroomWeb/`（`@google/model-viewer` + `arrizo8.glb`，2024 款 1.6T 智版外观：钻石银车漆、黑色内饰、透明玻璃可见座舱细节）。支持启动期间后台预热与驶入动画、360° 拖动旋转、俯仰自动防截断、双指缩放看内饰、一键切换正俯视对称四轮胎压模式，以及珠光白 / 钻石银 / 极光蓝 / 苍岭绿 / 曜石黑五色车漆与自定义车辆显示名称。其他车型继续使用参数化光滑放样 SUV / 轿跑模型或自定义导入模型。

点击车辆主页展台右上角 **「换车模」**，可为每辆车独立绑定自定义外观（持久化在本地 `Application Support/VehicleMedia/`）：

- **绕车视频 → 360° 真车转动（最推荐）**：用手机绕真车平拍一圈 5–10 秒视频，从相册导入后本机自动均匀抽取 36 帧，手指左右滑动即可 360° 旋转你的实拍爱车。
- **多张环拍照片 / 单张爱车照片**：按顺序导入 2–36 张环拍照片同样支持 360° 转动；导入 1 张作为高清静态展台封面。
- **外部 3D 模型（`.usdz`）**：通过文件选择器导入（如 Polycam / Scaniverse / Apple Object Capture 扫描真车导出），支持 360° 水平 + 俯仰角 + 双指缩放无死角查看。
- **默认程序化 3D**：非艾瑞泽车型未导入自定义外观时，展示内置程序化 SUV / 溜背轿跑（同样支持全向 360° 轨道旋转与缩放，深浅色无缝融入透明阴影）。

### 艾瑞泽 8 车模来源与授权

`CheryCarDemo/arrizo8.usdz` 与 `ShowroomWeb/arrizo8.glb` 均来自 Ddiaz Design 的 Sketchfab 模型 [2023 Chery Arrizo 8 290T](https://sketchfab.com/3d-models/2023-chery-arrizo-8-290t-e6b69aa7329347f4bcd431d13b7dc915)（CC BY-NC-SA 4.0，基于 Arq Vini Boschetti 的 3D Warehouse 模型），仅作个人非商业演示。为贴近 2024 款 1.6T 智版，本项目把 `CarPaint` 调为暖调钻石银，并把车门/仪表台/座椅贴图重着色为黑色内饰；模型署名与授权见白棚页脚、「换车模」弹窗和 README。`ShowroomWeb/model-viewer.min.js` 是 Google 的 `@google/model-viewer` 4.4.0 构建（BSD-3-Clause，已随包离线内置，不访问 CDN）。商用需替换为已获授权模型（如奇瑞官方素材或 CGTrader 商用模型）。

离线演示第 4 辆车「艾瑞泽 8 2024款 1.6T 智」可用于直接查看内置车模：`-demo -car 4`，或 `-demo -car 4 -open showroom` 直达全屏 3D 看车。

## 专属车控与平台差异

所有控制指令均在发送前经过 `ControlCatalog.validatedParameters` 离线校验，并在 `beforeSubmit` 写入本地票据：

| 入口 | 支持操作 | 平台差异处理 |
|---|---|---|
| 门锁 | 整车落锁 / 二次确认解锁 | 锁车走稳定接口，解锁显式开启 `allowUnverified` |
| 空调与除霜 | 16–32℃ 温度、时长、前挡除霜 | NTSP/DTSP 支持同请求除霜；STSP 自动拆分为独立前挡除霜指令 |
| 车窗 | 关 / 通风 / 二次确认开 | NTSP 支持整车与四窗独立选择；STSP/DTSP 自动限制为整车控制 |
| 寻车 | 仅闪灯 / 仅鸣笛 / 闪灯鸣笛 | 全平台统一映射到 `find_car` |
| 远程启动 | 5–30 分钟启动 / 熄火 | 二次确认，并直接展示回执结果 |
| 尾门与前备箱 | 电动尾门开/关；非 STSP 附前备箱 | 开启前二次确认 |
| 座椅舒适 | 加热 / 通风 0–3 档独立调节 | 自动分离加热与通风模式，满足 STSP 不可混发且通风仅前排约束 |
| 天窗与方向盘 | 天窗关/通风/开；方向盘加热 1–3 档 | STSP 天窗自动固定 `skylightType = "0"` |
| 全部协议动作 | 完整 53 个动作浏览器 | 同时支持标量、枚举以及嵌套 JSON `array`/`object` 模板编辑 |

## 装到真机或模拟器

### 模拟器

1. 使用 Xcode 16 打开 `CheryCarDemo.xcodeproj`（保持本目录与 `../chery-cloud-sdk` 相对路径不变）。
2. 选择 iPhone 模拟器，Cmd+R 运行。

调试启动参数：

```bash
xcrun simctl launch booted com.example.CheryCarDemo -demo
xcrun simctl launch booted com.example.CheryCarDemo -demo -detail
xcrun simctl launch booted com.example.CheryCarDemo -demo -car 2
xcrun simctl launch booted com.example.CheryCarDemo -demo -detail -scroll tyres
xcrun simctl launch booted com.example.CheryCarDemo -demo -detail -scroll position
xcrun simctl launch booted com.example.CheryCarDemo -demo -detail -open seat
xcrun simctl launch booted com.example.CheryCarDemo -demo -screen widget
xcrun simctl launch booted com.example.CheryCarDemo -demo -car 2 -screen vehicle -open features
xcrun simctl launch booted com.example.CheryCarDemo -demo -car 2 -screen vehicle -open features -feature charge_schedule
xcrun simctl launch booted com.example.CheryCarDemo -demo -car 3 -screen vehicle -open trip
xcrun simctl launch booted com.example.CheryCarDemo -demo -car 4
xcrun simctl launch booted com.example.CheryCarDemo -demo -car 4 -open showroom
xcrun simctl launch booted com.example.CheryCarDemo -demo -car 4 -open visual
```

### 真机签名

项目默认通过 [Config/Signing.xcconfig](Config/Signing.xcconfig) 管理包名前缀与开发团队（默认占位 `com.example`，不含任何个人团队 ID）。在本地新建 `Config/LocalSigning.xcconfig`（已在 `.gitignore` 中忽略）写入你的个人配置即可：

```xcconfig
APP_BUNDLE_ID_PREFIX = com.yourname
LOCAL_DEVELOPMENT_TEAM = YOURTEAMID
```

- **免费 Apple ID（Personal Team）**：按上述方式配置个人前缀与 Team ID，保持两个 `.entitlements` 不启用 App Groups（主 App 正常运行，桌面小组件暂不跨进程共享）。
- **Apple Developer Program**：可按需开启一致的 App Group ID 并同步更新 `Shared/CarSnapshot.swift` 中的 `appGroup`，即可完整使用桌面小组件。

## 关键实现与安全边界

- **唯一 `CheryClient`**：所有网络调用由 `CarService` 串行管理，状态/胎压/权限/指令记录严格按车辆 `vin` 隔离。
- **会话安全**：仅 `exportSession()` 存入 Keychain（`AfterFirstUnlockThisDeviceOnly`），密码与手机号不落盘、不打日志。
- **票据安全**：控制请求发出前先落盘 `pending-tickets.json`，写失败直接中止发送；`.uncertain` / `.timeout` 保留票据供手动查询，绝不自动重发。
- **三态展示**：胎压告警与能力清单均严格区分「正常 / 异常 / 未知」，`nil` 永不渲染为正常；STSP `airState` 原码语义未实车确认前保持未知。
- **危险动作本机验证**：解锁、开车窗、开尾门/前备箱、开天窗、远程启动/熄火在二次确认后用 Face ID / Touch ID / 锁屏密码再验证一次机主身份；「全部协议动作目录」中的同类危险动作同样过这一层（演示模式跳过）。这是本机门，不替代奇瑞服务端车控密码校验。
- **前后台刷新**：回前台按 90 秒节流刷新车况（`refreshIfStale`），后台 `BGAppRefreshTask` 只续小组件快照、不下发控制。
- **布局安全区**：悬浮底栏与提示条统一由 `safeAreaInset` 承载，车辆/我的两个 Tab 去掉 `NavigationStack` 包裹、改用自定义大标题，滚动内容不再被底栏或提示条永久遮住。
- **STSP 高级功能（26 项）**：车辆 Tab →「STSP 高级功能」（仅平台 2）。字段、分支（如 `charge_schedule` 的 `enabled=0/1`）与校验全部来自 SDK `STSPFeatures.catalog`；提交前用 `STSPFeatures.command` 离线校验，再走 `submitSTSPFeature` + 回执。`power_doors` 开门、`vehicle_power`、`phev_power`、`remote_start` 会先过本机身份验证。
- **DTSP 行程记录**：车辆 Tab →「行程记录」（仅平台 1）。只读调用 `tripRecordState` / `lastTrip` / `lastTripDetail`，三个区块分别显示服务端原值，`points` 只显示数量；失败按区块保留错误信息。

## 与 Android 哈基瑞的差距（后续优先级）

1. **蓝牙数字钥匙（VCK）**：开通、配对/激活、GATT 连接、本地蓝牙控车、靠近解锁/远离上锁、感应距离、云端钥匙管理——iOS 端目前完全没有，是最大差距。
2. **可交互桌面小组件**：哈基瑞小组件可直接控车（网络/蓝牙优先，离线指纹或锁屏验证）；当前 iOS 小组件只读，点击回 App。
3. **哨兵提醒与通知**：后台轮询哨兵消息、按车红点、系统通知；当前只有车况快照刷新。
4. **保养提醒/履历、车机流量**：SDK 还没有对应接口，需先补协议（行程记录已补上）。
5. **服务端车控密码**：当前只有本机生物识别门，尚未接入奇瑞 `/asd/v1/password/*` 校验。
