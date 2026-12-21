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
- **完整本地编辑**：文字编辑（真文本对象改字/字号/重排，非覆盖式）、图片编辑、链接编辑、水印、涂黑（Redaction）
- **转换：PDF → Word / Excel（纯本地文本层提取 + Vision OCR 兜底，生成 docx/xlsx）**
- 导出：导出为 PDF / 图片 / 文本；打印、分享
- 扫描：VisionKit 文档扫描 + Vision OCR
- 表单：PDF 表单填写（PDFKit 支持）
- 安全：密码打开/加密（PDFKit 支持）

### 完整本地编辑范围（2026-12-21 确认）
- **文字**：真文本对象改字、字号、重排（非覆盖式；自动重排为实验性）
- **图片**：替换、插入、删除、移动、缩放、旋转
- **链接**：新增、修改、删除 URL 链接与页内跳转链接
- **水印**：文字/图片水印，支持位置、透明度、旋转、平铺
- **涂黑（Redaction）**：按页面/区域真正移除底层文本与图片内容，不是白块遮挡
- **验收口径**：保存后重新打开仍生效；涂黑后复制/提取文本不应再出现被涂黑内容；全部在设备本地完成

### 纯本地转换（2026-12-21 确认）
- PDF → Word（.docx）/ Excel（.xlsx）
- 优先读取 PDF 文本层；无文本层时用 Vision OCR 兜底
- 转换、OCR、文件生成全部在设备本地完成，不上传、不调用云端服务
- 输出通过系统分享/导出；不改变原 PDF

### 唯一保留的网络存储：WebDAV
- 协议：RFC 4918 WebDAV（基于 HTTP/HTTPS）
- 认证：Basic / Digest（可选 OAuth 不实现）
- 方法：`PROPFIND`（列目录）、`GET`（下载）、`PUT`（上传）、`DELETE`、`MKCOL`、`MOVE`、`COPY`
- 能力：浏览远端目录、打开远端 PDF（可先下载到本地缓存）、上传/覆盖、新建文件夹、删除、重命名、复制/移动
- 安全：默认 HTTPS；自签证书需用户手动信任（可选开关）；凭据只存本机 Keychain
- 实现：`URLSession` + `XMLParser`（解析 207 Multi-Status），或轻量 SPM 库
- 不做：自动同步、后台同步、冲突合并、离线队列（v1 不做，按需再加）

### 明确不做（7 类裁剪清单，2026-12-21 最终确认）
1. **账号与登录**：Readdle 个人账号（邮箱 / Google / Apple 登录）、企业/商业账号（SSO / Web 登录）、Middleman 云认证、首次启动登录引导、设置页账号入口与云端状态同步
2. **付费、订阅与营销**：内购（不链接 StoreKit / StoreKit 2）、付费墙、试用/优惠券/回捞营销、收据与订阅服务端校验、恢复购买、评分弹窗、跨应用推广卡片、营销推送与 VPP
3. **第三方云盘与非 WebDAV 协议**：Google Drive、Dropbox、OneDrive、SharePoint、Box、FTP/FTPS、SFTP、SMB/CIFS、专属 iCloud Drive 同步引擎（仅保留系统 Files 本地导入与打开）、自动后台同步/冲突合并/离线队列
4. **统计、埋点与遥测**：行为统计、广告归因、营销分析、设备标识采集、远程配置与 A/B 实验（含 Firebase / AppsFlyer / Amplitude 等）
5. **AI 与联网增值**：AI Copilot / PDF 对话问答、AI 总结、在线翻译
6. **无关多媒体与冗余扩展**：TTS 语音朗读、内置音视频/YouTube 播放、非 PDF 杂项文档与压缩包管理、桌面小组件与多余系统扩展（仅保留主 App 与系统「打开方式」）
7. **云端处理与协同**：云端文件转换、云端电子签章认证与多人协同审阅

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
│  LibraryView / Viewer / Annotate / Edit / Pages │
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
│  ImageEditService（图片对象编辑）            │
│  LinkEditService（URL/页内跳转）             │
│  WatermarkService（文字/图片水印）           │
│  RedactionService（真正移除底层内容）        │
│  ConvertService（纯本地 PDF→Word/Excel）     │
└───────────────┬─────────────────────────────┘
                │
┌───────────────▼─────────────────────────────┐
│  PDF Engine                                │
│  PDFKit（阅读/注释/表单/加密）               │
│  PDFium（文字/图片/内容流编辑/涂黑）         │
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
| PDF 文字编辑 | **真文本对象编辑**（改字 + 字号 + 重排，已接入 PDFium）；PDFKit 不承担改字 |
| PDF 图片编辑 | PDFium 图片对象枚举/替换/插入/变换；保持页面布局，必要时用 PDFKit 渲染辅助 |
| PDF 链接编辑 | PDFKit `PDFAnnotation`（`.link`）/ PDFium 链接对象；支持 URL 与页内跳转 |
| PDF 水印 | PDFium 内容对象 + PDFKit 注释层；文字/图片水印，位置/透明度/旋转/平铺 |
| PDF 涂黑 | PDFium 内容流/对象移除 + 页面重写；必须移除底层文本与图像，不能只覆盖 |
| PDF → Word/Excel | 纯本地文本层提取（PDFKit/PDFium）+ Vision OCR 兜底，本地生成 docx/xlsx |
| 编辑/复杂渲染 | PDFium（开源 C++，已接入） |
| 注释/表单 | PDFKit PDFAnnotation / PDFPage |
| OCR | Vision `VNRecognizeTextRequest`（本地，离线） |
| 扫描 | VisionKit `VNDocumentCameraViewController` |
| 文件 | `UIDocumentPickerViewController` / `FileProvider` / `DocumentGroup` |
| 网络存储 | 自研 `WebDAVClient`（URLSession + XMLParser，PROPFIND 207） |
| 加密 | PDFKit 原生密码；Keychain 存 WebDAV 凭据 |
| 依赖管理 | Swift Package Manager |
| 工程 | XcodeGen（`project.yml` 唯一真源） |

---

## 5. 里程碑

| 阶段 | 内容 | 预估 | 状态 |
|---|---|---|---|
| M0 | 工程骨架：SwiftUI App、文件导入、本地列表 | 1-2 天 | 已完成 |
| M1 | PDF 阅读器：翻页/缩放/目录/搜索/书签 | 3-5 天 | 已完成 |
| M2 | 注释：高亮/下划线/文字/手写/签名 | 1 周 | 已完成 |
| M3 | 页面管理：旋转/删除/插入/提取/合并/拆分/重排 | 1 周 | 已完成 |
| M4 | 导出/分享/打印；加密与密码 | 2-3 天 | 已完成 |
| M5 | 扫描 + OCR | 2-3 天 | 已完成 |
| M6 | 打磨：最近文件、设置、无障碍、本地化 | 1 周 | 已完成 |
| M7 | **WebDAV**：服务器配置、目录浏览、下载/打开、上传/覆盖、删除/重命名/新建文件夹 | 1-2 周 | 已完成 |
| M8 | **文字编辑**：真文本对象改字、字号、重排 | 3-5 周 | 已完成（重排实验性） |
| M9 | **图片编辑**：替换、插入、删除、移动、缩放、旋转图片对象 | 1-2 周 | 待开发 |
| M10 | **链接编辑**：新增、修改、删除 URL 与页内跳转链接 | 3-5 天 | 待开发 |
| M11 | **水印**：文字/图片水印，位置、透明度、旋转、平铺 | 1 周 | 待开发 |
| M12 | **涂黑（Redaction）**：真正移除底层文本/图像内容 | 2-3 周 | 待开发 |
| M13 | **纯本地 PDF→Word/Excel**：文本层提取 + OCR 兜底，生成 docx/xlsx | 1-2 周 | 已完成（基础版） |
| M14 | **打磨与回归**：本地化、无障碍、性能、完整回归测试 | 1-2 周 | 进行中 |

单人 MVP（M0-M2）约 2-3 周；完整 v1（M0–M14，含完整本地编辑与纯本地转换）约 5-6 个月。当前 M0–M8、M13 已完成，剩余 M9–M12、M14 约 2-3 个月。

---

## 6. 风险与注意

1. **PDFKit 编辑能力有限**：文字、图片、链接、水印、涂黑与纯本地转换都超出 PDFKit 的能力边界，需要 PDFium/MuPDF 或自研引擎；其中涂黑和文字重排风险最高。
2. **涂黑必须真正移除内容**：不能只画白块；需移除底层文本/图片内容并验证复制、文本提取、导出后不再出现原文；同时处理注释、表单与元数据残留。
3. **图片编辑保真度**：图片可能是内联图、遮罩、图案或压缩流；替换/删除/变换后需验证页面布局、裁剪与清晰度。
4. **链接编辑兼容性**：链接可能是 URL Action 或 GoTo 目标，也可能是页内注释；新增/修改/删除时需同时保留两类跳转语义。
5. **水印输出一致性**：水印需在保存、打印、分享和导出后都可见；需明确写入页面内容还是注释层，避免被阅读器忽略。
6. **转换保真度**：docx/xlsx 为本地尽力转换；复杂版式、表单、批注和扫描件 OCR 可能无法完全还原，需在 UI 明确提示。
7. **不要复用旧 App 的二进制/框架**：Readdle 框架里账号、订阅、遥测、App Group 全部耦合，剥离成本高于重写，且不可维护。
8. **iCloud 与 App Group**：新 App 用自己的 Bundle ID 与 App Group，不依赖旧 App 的容器。
9. **WebDAV 兼容性**：不同服务端（Nextcloud、ownCloud、坚果云、群晖、Apache mod_dav、IIS）对 `PROPFIND` 深度、认证方式、路径编码支持不一致；实现时按 RFC 4918 保守处理，并对常见服务端做兼容测试。
10. **自签证书**：默认拒绝，需用户显式信任并做证书指纹校验。
11. **签名**：仍按你现有 7 天证书流程；上线 App Store 需 99 美元开发者账号。

---

## 7. 下一步

当前状态：M0–M8、M13 已实现（文字重排为实验性）；接下来按 M9–M12、M14 推进：

1. **M9 图片编辑**：PDFium 图片对象枚举/替换/插入/删除/移动/缩放/旋转；先做单图替换与删除，再做插入与变换。
2. **M10 链接编辑**：读取现有链接注释，支持 URL 与页内跳转的新增/修改/删除。
3. **M11 水印**：文字/图片水印，位置、透明度、旋转、平铺；保存后打印/分享可见。
4. **M12 涂黑**：按页面/区域移除底层文本与图像内容；验收以“涂黑后复制/提取不再出现原文”为准。
5. **M8/M13 收尾**：提升文字重排稳定性；完善 docx/xlsx 版式与 OCR 兜底。
6. **M14 打磨**：本地化、无障碍、性能、完整回归；所有构建只走 GitHub Actions，本地不编译/不打包 IPA。

每项完成标准：设备侧可操作、保存后重新打开仍生效、有对应自动化/回归用例（能在 CI 跑的部分），并更新 HANDOFF。
