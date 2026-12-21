# AGENTS.md — PDFX 项目工作规范

本文件面向所有在本仓库工作的 AI Agent 与开发者，优先级高于个人偏好。开始任何任务前，先读本文件，再读 [HANDOFF.md](HANDOFF.md)、[NEW_APP_PLAN.md](NEW_APP_PLAN.md)。

## 1. 项目一句话

PDFX 是一个本地优先的 iOS PDF 阅读/编辑 App：**无官方账号、无内购、无服务端订阅校验，网络存储只保留 WebDAV（RFC 4918）**。

## 2. 硬性约束（不可违反）

### 2.1 构建：只在 GitHub Actions

- **所有编译与 IPA 打包必须在 GitHub Actions 完成，禁止在任何本地开发机运行 `xcodebuild` 构建 App 或打包 IPA。**
- 本地只允许：修改代码/文档、`git` 操作、可选的 `xcodegen generate`（仅生成工程文件，不编译、不打包、不签名）。
- 构建入口：`.github/workflows/build-ipa.yml`；CI 会运行 `scripts/install-pdfium.sh` 把 PDFium 下载到 `vendor/pdfium/`（不入库）。
- 产物：artifact `PDFX-unsigned-ipa`，内含 `PDFX-unsigned.ipa`、`PDFX-unsigned.ipa.sha256`、`build.log`。
- Release：`main` 构建成功后自动更新滚动 Release `ci-latest`（标题「PDFX 最新构建（未签名）」），资产为 `PDFX-unsigned.ipa` 与 `.sha256`；下载地址 <https://github.com/TT3301/PDFX/releases/tag/ci-latest>。
- 需要验证编译时：push 分支、开 PR，或 `gh workflow run build-ipa.yml`，以 Actions 结果为准；失败按日志修，不在本地绕。
- 产物是 **unsigned IPA**；签名用主人自己的 7 天证书流程（SideStore / AltStore 等）在设备侧完成。
- 仓库禁止提交：证书、描述文件、私钥、密码、API Token、`.ipa` 文件、签名后的产物。

### 2.2 功能边界（v1，已由主人确认）

保留（本地）：
- 文件管理：导入/打开（Files、分享、拖拽）、最近文件、文件夹
- 阅读：翻页、缩放、目录/书签、搜索、夜间模式
- 注释：高亮、下划线、删除线、批注、手写、形状、文字框、签名
- 页面管理：插入/删除/旋转/提取/合并/拆分/重排
- **完整本地编辑**：文字（真文本对象改字/字号/重排，非覆盖式）、图片（替换/插入/删除/移动/缩放/旋转）、链接（URL/页内跳转增删改）、水印（文字/图片，位置/透明度/旋转/平铺）、涂黑（Redaction，真正移除底层文本与图片内容，非白块遮挡）
- **转换：PDF → Word / Excel（纯本地文本层提取 + Vision OCR 兜底，生成 docx/xlsx）**
- 导出：PDF / 图片 / 文本；打印、分享
- 扫描：VisionKit + Vision OCR
- 表单：PDF 表单填写
- 安全：密码打开/加密
- 网络存储：**仅 WebDAV**（`PROPFIND`/`GET`/`PUT`/`DELETE`/`MKCOL`/`MOVE`/`COPY`；Basic / Digest；凭据只存本机 Keychain；默认 HTTPS；自签证书默认拒绝、需用户显式信任）

明确不做（7 类裁剪清单，2026-12-21 最终确认）：
1. 账号与登录：Readdle 个人/企业账号、Apple/Google 登录、Middleman 认证、登录引导与云端状态同步
2. 付费、订阅与营销：内购（StoreKit / StoreKit 2）、付费墙、试用/优惠券/回捞营销、收据与订阅服务端校验、恢复购买、评分弹窗、推广与营销推送、VPP
3. 第三方云盘与非 WebDAV 协议：Google Drive、Dropbox、OneDrive、SharePoint、Box、FTP/FTPS、SFTP、SMB/CIFS、专属 iCloud Drive 同步引擎、自动后台同步/冲突合并/离线队列
4. 统计、埋点与遥测：行为统计、广告归因、营销分析、设备标识采集、远程配置与 A/B 实验（含 Firebase / AppsFlyer / Amplitude 等）
5. AI 与联网增值：AI Copilot / PDF 对话问答、AI 总结、在线翻译
6. 无关多媒体与冗余扩展：TTS 语音朗读、内置音视频/YouTube 播放、非 PDF 杂项文档与压缩包管理、桌面小组件与多余系统扩展（仅保留主 App 与系统「打开方式」）
7. 云端处理与协同：云端文件转换、云端电子签章认证与多人协同审阅

已知限制：文本编辑支持仅替换 / 自动缩小字号 / 自动重排（实验性）；自动重排按原宽度换行并下移同列下方对象，复杂版式可能变形，不是全文排版引擎级别。

> 边界变更必须由主人明确确认，并同步更新 [HANDOFF.md](HANDOFF.md)、[NEW_APP_PLAN.md](NEW_APP_PLAN.md)、[REVERSE_ENGINEERING_DEV_DOC.md](REVERSE_ENGINEERING_DEV_DOC.md)。

### 2.3 平台与工程

| 项 | 约定 |
|---|---|
| App 名称 | PDFX |
| Bundle ID | `com.example.pdfx`（占位，后续可改） |
| 最低系统 | **iOS 26.0** |
| 设备 | iPhone + iPad（`TARGETED_DEVICE_FAMILY = 1,2`） |
| 语言/UI | Swift 6 + SwiftUI；复杂页面可 UIKit 桥接 |
| PDF 引擎 | 阅读/注释用 PDFKit；文本对象编辑用 PDFium（CI 下载预编译 framework）；转换用本地 OOXML 生成 |
| 工程文件 | XcodeGen（`project.yml` 是唯一真源；`*.xcodeproj` 不提交） |
| 依赖管理 | Swift Package Manager |
| 本地化 | 简体中文 + 英文（默认） |

### 2.4 隐私与安全

- 启动即用：不登录、不弹窗、不联网校验；只有用户主动添加 WebDAV 服务器才发起网络请求。
- 不接任何统计/崩溃上报 SDK；不采集设备指纹/IDFA。
- WebDAV 凭据只存 Keychain，禁止写入 UserDefaults、日志或源码。
- 默认 HTTPS；自签证书默认拒绝，需用户显式信任并校验证书指纹。
- 日志中禁止打印凭据、Cookie、Authorization 头与文档内容。
- 不链接 StoreKit，不调用 `AppTransaction.shared` / `Transaction.all` / `SKReceiptRefreshRequest`。

## 3. 仓库结构

```
.
├── AGENTS.md                     # 本文件
├── README.md
├── HANDOFF.md                    # 任务交接单（状态/边界/资料）
├── NEW_APP_PLAN.md               # 方案：边界、架构、选型、里程碑
├── REVERSE_ENGINEERING_DEV_DOC.md# 原 App 7.25.8 逆向分析（行为对照）
├── project.yml                   # XcodeGen 工程定义
├── PDFX/                         # App 源码
│   ├── PDFXApp.swift
│   ├── LibraryView.swift
│   ├── DocumentStore.swift
│   ├── PDFViewerView.swift
│   ├── SettingsView.swift
│   └── WebDAVAccountsView.swift
├── .github/workflows/build-ipa.yml
└── samples/                      # 本地样本（.gitignore，不入库）
```

## 4. 开发流程

1. 从 `main` 开分支：`feat/<topic>`、`fix/<topic>`、`docs/<topic>`。
2. 改动源码/工程配置：同步更新 `project.yml`（新增文件无需手动加，XcodeGen 按目录收集）。
3. 提交前自查：无 StoreKit、无第三方云盘 SDK、无凭据、无本地构建产物。
4. push 后等 `Build IPA` workflow 通过；PR 需 CI 绿灯。
5. 功能/边界变化：更新 [HANDOFF.md](HANDOFF.md) 与 [NEW_APP_PLAN.md](NEW_APP_PLAN.md)。
6. 不在仓库里提交 `*.xcodeproj`、`build/`、`DerivedData/`、`*.ipa`。

## 5. 代码规范

- Swift 6 语言模式，严格并发检查；UI 状态与 `UIViewRepresentable` 保持 `@MainActor`。
- 业务按服务拆分：`DocumentStore`、`WebDAVClient`、`TextEditService`、`ConvertService`、`AnnotationService`、`PageService`、`OCRService`、`ExportService`。
- 避免强制解包与 `try!`；错误向上传递并在 UI 给出可读提示。
- 新增第三方依赖前先确认不违反第 2 节边界；优先系统框架。
- 新用户可见文案同时提供简体中文与英文（Localizable）。
- 注释写“为什么”，不写“是什么”。

## 6. 里程碑

| 阶段 | 内容 |
|---|---|
| M0 | 工程骨架：SwiftUI App、文件导入、本地列表、GitHub Actions 构建 |
| M1 | PDF 阅读器：翻页/缩放/目录/搜索/书签 |
| M2 | 注释：高亮/下划线/文字/手写/签名 |
| M3 | 页面管理：旋转/删除/插入/提取/合并/拆分/重排 |
| M4 | 导出/分享/打印；加密与密码 |
| M5 | 扫描 + OCR |
| M6 | 打磨：最近文件、设置、无障碍、本地化 |
| M7 | WebDAV：服务器配置、目录浏览、下载/打开、上传/覆盖、删除/重命名/新建文件夹/复制/移动 |
| M8 | 文字编辑：真文本对象改字、字号、重排 |
| M9 | 图片编辑：替换、插入、删除、移动、缩放、旋转图片对象 |
| M10 | 链接编辑：新增、修改、删除 URL 与页内跳转链接 |
| M11 | 水印：文字/图片水印，位置、透明度、旋转、平铺 |
| M12 | 涂黑（Redaction）：真正移除底层文本/图像内容 |
| M13 | 纯本地 PDF→Word/Excel：文本层提取 + OCR 兜底，生成 docx/xlsx |
| M14 | 打磨与回归：本地化、无障碍、性能、完整回归测试 |

## 7. 参考资料

- [HANDOFF.md](HANDOFF.md)：任务交接单，当前状态与已确认边界。
- [NEW_APP_PLAN.md](NEW_APP_PLAN.md)：功能边界、架构、技术选型、里程碑、风险。
- [REVERSE_ENGINEERING_DEV_DOC.md](REVERSE_ENGINEERING_DEV_DOC.md)：原 App 7.25.8 逆向分析，仅作行为对照。
- 原 App 样本 IPA 只保存在本地 `samples/`，不进入仓库；新 App 不复用旧二进制/框架。

## 8. Agent 检查清单

开始前：
- [ ] 已读本文件与 HANDOFF。
- [ ] 确认改动不越过 v1 边界，不引入账号/内购/第三方云盘。
- [ ] 确认不会在本地触发编译或 IPA 打包。

完成后：
- [ ] 本地只做了源码/文档修改与 git 操作。
- [ ] 已 push 并确认 GitHub Actions `Build IPA` 结果（或明确说明尚未跑）。
- [ ] 已更新相关文档；无凭据/产物入库。
- [ ] 汇报改动、CI 状态、产物 artifact 名称与下载方式。
