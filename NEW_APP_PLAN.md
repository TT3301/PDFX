# PDFX：无账号、无内购、仅 WebDAV 的本地优先 PDF App 重做方案

目标：做一个名为 **PDFX**、**没有任何官方账号登录、没有内购、没有服务端订阅校验**的本地优先 PDF App；网络存储**只保留 WebDAV 协议**，不接任何第三方云盘 SDK。所有数据在设备本地，全部功能免费开放；不链接 StoreKit，不做付费墙/收据/恢复购买。

---

## 0. 两条路线

| 维度 | 路线 A：继续改现有 IPA | 路线 B：重新开发（推荐） |
|---|---|---|
| 工作量 | 低（补丁级） | 高（全新工程） |
| 可控性 | 差：每次升级要重新定位 | 好：代码自己掌握 |
| 账号残留 | 类/框架仍在，只是入口被屏蔽 | 彻底不存在 |
| 维护 | 脆弱（二进制补丁） | 正常迭代 |
| 结论 | 仅适合临时用 | 适合长期产品 |

**建议：路线 B。** 路线 A 只能"让弹窗消失"，做不到"删除官方账号功能"。

---

## 1. 新 App 的功能边界

### 保留（纯本地）
- 文件管理：导入/打开 PDF（Files、分享、拖拽）、最近文件、文件夹
- 阅读：翻页、缩放、目录/书签、搜索、夜间模式（TTS 朗读 v1 不做）
- 注释：高亮、下划线、删除线、批注、手写、形状、文字框、签名
- 页面管理：插入/删除/旋转/提取/合并/拆分/重排
- **文字编辑：真文本对象编辑（修改原有文字并重排，不是覆盖式）**
- **转换：PDF → Word / Excel（本地文本层提取 + Vision OCR 兜底，生成 docx/xlsx）**
- 导出：导出为 PDF / 图片 / 文本；打印、分享
- 扫描：VisionKit 文档扫描 + Vision OCR
- 表单：PDF 表单填写（PDFKit 支持）
- 安全：密码打开/加密（PDFKit 支持）

### 唯一保留的网络存储：WebDAV
- 协议：RFC 4918 WebDAV（基于 HTTP/HTTPS）
- 认证：Basic / Digest（可选 OAuth 不实现）
- 方法：`PROPFIND`（列目录）、`GET`（下载）、`PUT`（上传）、`DELETE`、`MKCOL`、`MOVE`、`COPY`
- 能力：浏览远端目录、打开远端 PDF（可先下载到本地缓存）、上传/覆盖、新建文件夹、删除、重命名、复制/移动
- 安全：默认 HTTPS；自签证书需用户手动信任（可选开关）；凭据只存本机 Keychain
- 实现：`URLSession` + `XMLParser`（解析 207 Multi-Status），或轻量 SPM 库
- 不做：自动同步、后台同步、冲突合并、离线队列（v1 不做，按需再加）

### 明确不做（无账号、无内购、无第三方云盘）
- Readdle 个人账号（邮箱 / Google / Apple 登录）
- 企业/商业账号（business.pdfexpert.com、Web 登录、SSO）
- Middleman 云认证（middleman.apps.readdle.com）
- 订阅服务端校验（license.pdfexpert.com）、收据上传、恢复购买
- **内购：不链接 StoreKit / StoreKit 2，不做付费墙、产品列表、收据、恢复购买、订阅管理**
- 试用 / 优惠券 / 回捞营销（RDMarketingUserActivityModule）
- 推送注册、VPP
- 统计上报（RD2Statistics / Firebase / AppsFlyer / Amplitude）
- **所有第三方云盘 SDK/集成**：Google Drive、Dropbox、OneDrive、SharePoint、Box、FTP/FTPS、SFTP、SMB/CIFS
- iCloud Drive 专属集成（仅保留系统 Files 的本地文件访问）
- **TTS 朗读（v1 不做）**

---

## 2. 现有 App 里"官方账号相关"的类（供对照/参考）

| 功能 | 类/框架 | 备注 |
|---|---|---|
| 个人账号 | `RDPersonalAccountManager` | signInWithEmail / Google / Apple、sessionToken、accountState |
| Apple 登录 | `RDAppleSignInController` | ASAuthorizationAppleIDProvider |
| Google 登录 | `RDGoogleSignInController` | GIDSignIn |
| 登录 UI | `RDAccountSignInController`、`_TtC9PDFExpert20SignInViewController`、`_TtC9PDFExpert30AccountSignInHostingController` | |
| 引导流程登录页 | `PDFExpertIntroFlow.framework`：`SignInView`、`SignInViewModel`、`WelcomeView(shouldShowSignIn:)` | SwiftUI |
| 设置页账号入口 | `RDSettingsAccountViewController` | |
| 企业账号 | `RDBusinessAccountManager`、`BusinessAccountWebAuthenticationSession` | business.pdfexpert.com |
| Middleman 认证 | `RDMiddlemanAuthentication` | middleman.apps.readdle.com |
| 订阅/校验 | `RDSubscriptionManager`、`RDSubscriptionManagerState`、`RDSubscriptionManagerStateController`、`RDReceiptPurchasesManager` | license.pdfexpert.com |
| 内购/收据 | `RDInAppPurchaseManager`、`RDAppStoreReceiptController`、`RDTransactionMonitor` | StoreKit / StoreKit 2 |
| 营销 | `RDMarketingUserActivityModule` | 试用/优惠/回捞 |
| 统计 | `RD2Statistics` | 埋点 |
| 用户模型 | `RDPDFExpertUser`、`RDAccountState` | |
| WebDAV | `RD2OnlineServerConfiguratorWebDAV`、`DAVDropbox`、`WebDAV service` | **唯一保留的参考实现** |

---

## 3. 新 App 架构

```
┌─────────────────────────────────────────────┐
│  UI (SwiftUI)                               │
│  LibraryView / Viewer / Annotate / Pages    │
│  Scan / Settings / Export / WebDAVAccounts  │
└───────────────┬─────────────────────────────┘
                │
┌───────────────▼─────────────────────────────┐
│  Domain                                    │
│  DocumentStore（本地文件）                   │
│  WebDAVClient（唯一网络存储）                │
│  AnnotationService / PageService            │
│  OCRService（Vision）                       │
│  ExportService                              │
│  TextEditService（真文本对象编辑/重排）      │
│  ConvertService（PDF→Word/Excel）           │
└───────────────┬─────────────────────────────┘
                │
┌───────────────▼─────────────────────────────┐
│  PDF Engine                                │
│  PDFKit（阅读/注释/表单/加密）               │
│  PDFium（如需编辑/渲染增强）                 │
└─────────────────────────────────────────────┘
                │
┌───────────────▼─────────────────────────────┐
│  Storage（本地 + WebDAV）                    │
│  Files / App Documents                      │
│  Keychain（只存 WebDAV 凭据）                │
└─────────────────────────────────────────────┘
```

**无账号/无内购设计原则**
- 启动即用：不登录、不弹窗、不联网校验
- 所有网络请求默认关闭；只有用户主动添加 WebDAV 服务器才联网
- 不链接 StoreKit，不做付费墙/收据/恢复购买；全部功能免费
- 不做设备指纹/IDFA/统计 SDK；崩溃日志可选本地保存

---

## 4. 技术选型

| 模块 | 方案 |
|---|---|
| 语言/UI | Swift 6 + SwiftUI（**iOS 26+**），复杂页用 UIKit 桥接 |
| PDF 渲染/阅读 | PDFKit（系统） |
| PDF 文字编辑 | **真文本对象编辑**（改字 + 重排）；需 PDFium / MuPDF 或自研排版引擎，PDFKit 不承担改字 |
| PDF → Word/Excel | 本地文本层提取（PDFKit/PDFium）+ Vision OCR 兜底，本地生成 docx/xlsx |
| 编辑/复杂渲染 | PDFium（开源，C++，需桥接）；或商业 SDK（Nutrient/PSPDFKit） |
| 注释/表单 | PDFKit PDFAnnotation / PDFPage |
| OCR | Vision `VNRecognizeTextRequest`（本地，离线） |
| 扫描 | VisionKit `VNDocumentCameraViewController` |
| 文件 | `UIDocumentPickerViewController` / `FileProvider` / `DocumentGroup` |
| 网络存储 | 自研 `WebDAVClient`（URLSession + XMLParser，PROPFIND 207） |
| 加密 | PDFKit 原生密码；Keychain 存 WebDAV 凭据 |
| 依赖管理 | Swift Package Manager |
| 工程 | XcodeGen（`project.yml`）或直接 `.xcodeproj` |

---

## 5. 里程碑

| 阶段 | 内容 | 预估 |
|---|---|---|
| M0 | 工程骨架：SwiftUI App、文件导入、本地列表 | 1-2 天 |
| M1 | PDF 阅读器：翻页/缩放/目录/搜索/书签 | 3-5 天 |
| M2 | 注释：高亮/下划线/文字/手写/签名 | 1 周 |
| M3 | 页面管理：旋转/删除/插入/提取/合并/拆分/重排 | 1 周 |
| M4 | 导出/分享/打印；加密与密码 | 2-3 天 |
| M5 | 扫描 + OCR | 2-3 天 |
| M6 | 打磨：最近文件、设置、无障碍、本地化 | 1 周 |
| M7 | **WebDAV**：服务器配置、目录浏览、下载/打开、上传/覆盖、删除/重命名/新建文件夹 | 1-2 周 |
| M8 | **真文本对象编辑**：修改原文文字、字体/字号、重排 | 3-5 周 |
| M9 | **PDF → Word/Excel**：本地文本提取 + OCR 兜底，生成 docx/xlsx | 1-2 周 |

单人 MVP（M0-M2）约 2-3 周；完整 v1（M0-M9，含真文本编辑与转换）约 3-4 个月。

---

## 6. 风险与注意

1. **PDFKit 编辑能力有限**：真文本对象编辑（改字 + 重排）与 PDF→Word/Excel 转换已确认纳入 v1，需引入 PDFium/MuPDF 或自研引擎，工作量大，需预留引擎接入与测试成本。
2. **不要复用旧 App 的二进制/框架**：Readdle 框架里账号、订阅、遥测、App Group 全部耦合，剥离成本高于重写，且不可维护。
3. **iCloud 与 App Group**：新 App 用自己的 Bundle ID 与 App Group，不依赖旧 App 的容器。
4. **WebDAV 兼容性**：不同服务端（Nextcloud、ownCloud、坚果云、群晖、Apache mod_dav、IIS）对 `PROPFIND` 深度、认证方式、路径编码支持不一致；实现时按 RFC 4918 保守处理，并对常见服务端做兼容测试。
5. **自签证书**：默认拒绝，需用户显式信任并做证书指纹校验。
6. **签名**：仍按你现有 7 天证书流程；上线 App Store 需 99 美元开发者账号。

---

## 7. 下一步

默认按路线 B 推进。建议先做 M0 骨架：
- `project.yml`（XcodeGen）
- `PDFXApp.swift`（SwiftUI 入口）
- `LibraryView.swift`（本地文件列表）
- `PDFViewerView.swift`（PDFKit 包装）
- `SettingsView.swift`（无账号、无内购，只有本地选项与 WebDAV 入口）
- `WebDAVAccountsView.swift`（WebDAV 服务器配置占位）

生成后直接在 Mac 上 `xcodegen && open *.xcodeproj` 即可编译。
