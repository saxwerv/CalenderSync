# CalenderSync

华为端日程同步 App（ArkTS / HarmonyOS）。

## 功能

- **近场方案**：局域网 HTTP 连接 iPhone 上的星河桥服务（端口 18084），写入 / 拉取日程，按 uid 修改 / 删除
- **iCloud 方案**：Apple ID + App 专用密码，通过 CalDAV 写入 / 读取 iCloud 日历，iPhone 自动同步
- **AI 语音填槽**：ASR 语音识别 + DeepSeek V4 Flash 解析字段（标题 / 时间 / 地点 / 提醒 / 重复），全量覆盖填表
- **日程字段**：标题 / 日期 / 起止时间 / 备注 / 地点 / 日历名 / 提前提醒 / 重复规则
- **苹果 → 华为日历**：拉取 iPhone 日程写入华为系统默认日历，uid 标记幂等，支持定时 + 手动同步

## 页面

- `pages/Index.ets` — 方案入口（近场 / iCloud）
- `pages/NearField.ets` — 近场页：连接、语音、填表、拉取、同步
- `pages/ICloudSync.ets` — iCloud 页：配置、写入、读取

## 服务

- `services/CalendarBridgeClient.ets` — 近场 HTTP 客户端
- `services/CalDavClient.ets` — CalDAV 客户端
- `services/VoiceScheduleParser.ets` — DeepSeek JSON 解析
- `services/AsrManager.ets` — 语音识别
- `services/LocalCalendarSync.ets` — 写入华为本机日历
- `services/SyncConfigStore.ets` / `ICloudConfigStore.ets` — 配置持久化

## 配套

iOS 端星河桥服务见 `saxwerv/XingHeBridge`（EventKit 读写 + HTTP 服务）。
