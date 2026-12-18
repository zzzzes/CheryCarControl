# CheryCarDemo

基于本地 Swift Package [`chery-cloud-sdk`](../chery-cloud-sdk) 搭建的 iOS 车控演示 App 与桌面小组件：登录 → 车库 → 3D 展车台 / 续航能量 / 车控面板 / 四轮胎压 / 车辆定位 / 权限清单 / 全协议目录 → 桌面小组件。

仅作演示与个人工具参考：无自建后端、无蓝牙钥匙。

## 目录结构

```
CheryCarDemo.xcodeproj
CheryCarDemo/               App target
  CheryCarDemoApp.swift     入口、BGAppRefreshTask 注册、深链处理
  CarService.swift          唯一 CheryClient、按车隔离状态、车控状态机与可交互演示态
  CarSceneView.swift        SceneKit 360° 水平+俯仰+缩放 3D 展车台（支持外部 car.usdz）
  VehicleVisualStore.swift  每车自定义外观持久化（绕车视频自动抽 36 帧、多图 360°、单图、USDZ）
  VehicleStageView.swift    统一展车舞台（3D / 360° 实拍转盘 / 单图）与外观导入弹窗
  LoginView.swift           短信（滑块验证）与密码登录、离线演示入口
  GarageView.swift          多车车库卡片、待确认指令票据管理
  CarScreen.swift           单屏零滑动总控台（360° 展台、能量条、4×2 八键车控、一行胎压、三联详情卡）
  HotspotSheet.swift        8 大专属车控面板（门锁、空调/除霜、车窗、寻车、远程启动、尾门/前备箱、座椅、天窗/方向盘）
  Cards.swift               四轮胎压胎温可视化卡、三态远程能力清单、小组件预览页
  ControlCatalogView.swift  53 个协议动作目录浏览器 + 标量/嵌套 JSON 表单编辑器与离线校验
  DemoData.swift            NTSP / STSP 双平台离线演示数据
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

点击车辆主页展台右上角 **「换车模」**，可为每辆车独立绑定自定义外观（持久化在本地 `Application Support/VehicleMedia/`）：

- **绕车视频 → 360° 真车转动（最推荐）**：用手机绕真车平拍一圈 5–10 秒视频，从相册导入后本机自动均匀抽取 36 帧，手指左右滑动即可 360° 旋转你的实拍爱车。
- **多张环拍照片 / 单张爱车照片**：按顺序导入 2–36 张环拍照片同样支持 360° 转动；导入 1 张作为高清静态展台封面。
- **外部 3D 模型（`.usdz`）**：通过文件选择器导入（如 Polycam / Scaniverse / Apple Object Capture 扫描真车导出），支持 360° 水平 + 俯仰角 + 双指缩放无死角查看。
- **默认程序化 3D**：未导入时展示内置程序化 SUV（同样支持全向 360° 轨道旋转与缩放，深浅色无缝融入透明阴影）。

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
```

### 真机签名

- **免费 Apple ID（Personal Team）**：修改两个 target 的 `PRODUCT_BUNDLE_IDENTIFIER`，并移除两个 target 的 **App Groups** capability（免费账号不支持 App Groups，App 本体正常，但桌面小组件无法读取跨进程快照）。
- **Apple Developer Program**：配置 Team 与一致的 App Group ID（默认 `group.com.example.CheryCarDemo`），即可完整使用桌面小组件（iOS 17+ 长按小组件 →「编辑小组件」可切换展示任意已同步车辆）。

## 关键实现与安全边界

- **唯一 `CheryClient`**：所有网络调用由 `CarService` 串行管理，状态/胎压/权限/指令记录严格按车辆 `vin` 隔离。
- **会话安全**：仅 `exportSession()` 存入 Keychain（`AfterFirstUnlockThisDeviceOnly`），密码与手机号不落盘、不打日志。
- **票据安全**：控制请求发出前先落盘 `pending-tickets.json`，写失败直接中止发送；`.uncertain` / `.timeout` 保留票据供手动查询，绝不自动重发。
- **三态展示**：胎压告警与能力清单均严格区分「正常 / 异常 / 未知」，`nil` 永不渲染为正常；STSP `airState` 原码语义未实车确认前保持未知。
