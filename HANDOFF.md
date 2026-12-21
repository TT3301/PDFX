# PDFX 任务交接单

> 更新时间：2026-12-21
> App 名称：**PDFX**（Bundle ID 先用 `com.example.pdfx` 占位）
> 状态：M0–M7 核心功能已实现；文字编辑与纯本地 PDF→Word/Excel 已实现（文字重排实验性）；系统文件关联、文件管理补全、书签修复、本地化统一与 PDFXTests 单元测试已接入 CI；图片/链接/水印/涂黑编辑待开发
> 路线：B（全新开发，不复用旧 App 二进制/框架）
> 仓库：<https://github.com/TT3301/PDFX>（public）

## 1. 任务目标

做一个**无官方账号、无内购、无服务端订阅校验**的本地优先 PDF App；网络存储**只保留 WebDAV 协议**，不接任何第三方云盘 SDK。全部功能免费，不链接 StoreKit。

## 2. 最终边界（已与主人确认）

**保留**
- 本地 PDF 阅读、注释、表单、页面管理、导出、扫描/OCR、加密
- **完整本地编辑（2026-12-21 确认）**：
  - 文字：真文本对象改字、字号、重排（非覆盖式；自动重排为实验性）
  - 图片：替换、插入、删除、移动、缩放、旋转
  - 链接：新增、修改、删除 URL 链接与页内跳转链接
  - 水印：文字/图片水印，支持位置、透明度、旋转、平铺
  - 涂黑（Redaction）：按页面/区域真正移除底层文本与图片内容，不是白块遮挡
- **PDF → Word / Excel 转换（纯本地）**：文本层提取 + Vision OCR 兜底，生成 docx/xlsx；不上传、不调用云端
- 仅 WebDAV（RFC 4918，HTTP/HTTPS）：
  - 认证：Basic / Digest
  - 方法：`PROPFIND`、`GET`、`PUT`、`DELETE`、`MKCOL`、`MOVE`、`COPY`
  - 能力：配置服务器、浏览远端目录、打开远端 PDF（可先缓存本地）、上传/覆盖、删除、重命名、新建文件夹、复制/移动
  - 凭据只存本机 Keychain；默认 HTTPS；自签证书默认拒绝，需用户显式信任

**删除（7 类裁剪清单，2026-12-21 最终确认）**
1. 账号与登录：Readdle 个人/企业账号、Apple/Google 登录、Middleman 认证、首次启动登录引导、设置页账号入口与云端状态同步
2. 付费、订阅与营销：内购（StoreKit / StoreKit 2）、付费墙、试用/优惠券/回捞营销、收据与订阅服务端校验、恢复购买、评分弹窗、跨应用推广与营销推送、VPP
3. 第三方云盘与非 WebDAV 协议：Google Drive、Dropbox、OneDrive、SharePoint、Box、FTP/FTPS、SFTP、SMB/CIFS、专属 iCloud Drive 同步引擎（仅保留系统 Files 本地导入与打开）、自动后台同步/冲突合并/离线队列
4. 统计、埋点与遥测：行为统计、广告归因、营销分析、设备标识采集、远程配置与 A/B 实验
5. AI 与联网增值：AI Copilot / PDF 对话问答、AI 总结、在线翻译
6. 无关多媒体与冗余扩展：TTS 语音朗读、内置音视频/YouTube 播放、非 PDF 杂项文档与压缩包管理、桌面小组件与多余系统扩展（仅保留主 App 与系统「打开方式」）
7. 云端处理与协同：云端文件转换、云端电子签章认证与多人协同审阅

**范围确认记录（2026-12-21 更新）**
- 范围：保留全量本地 PDF 核心功能 + 完整本地编辑（文字/图片/链接/水印/涂黑）+ 扫描与本地 OCR + 纯本地 PDF→Word/Excel + 仅 WebDAV；彻底剔除上述 7 类功能
- 平台：iOS 26+、iPhone + iPad、Swift 6 + SwiftUI、XcodeGen；语言默认简体中文 + 英文
- WebDAV：完整 7 方法（PROPFIND/GET/PUT/DELETE/MKCOL/MOVE/COPY）
- 发布：先侧载（7 天证书）
- 转换实现：纯本地文本提取 + Vision OCR 兜底，不联网

## 3. 资料清单

| 文件 | 说明 | SHA-256 |
|---|---|---|
| [NEW_APP_PLAN.md](NEW_APP_PLAN.md) | 新 App 方案：功能边界、架构、选型、里程碑 | `81cf56802312c72fd957de7e0a1c9d5ad8fe271496f3350445448a61a1d7c86d` |
| [REVERSE_ENGINEERING_DEV_DOC.md](REVERSE_ENGINEERING_DEV_DOC.md) | 原 App 7.25.8 逆向分析：模块边界、调用链、地址 | `7abbdbe9c5879b260148b5ae70bc5fa0ab00906661a346556862f6882061d4f3` |
| [samples/PDFExpert_7.25.8_Premium无弹窗.ipa](samples/PDFExpert_7.25.8_Premium无弹窗.ipa) | 原 App 样本（158,661,322 B），仅作行为对照 | `2e29894acf03cac353818cd848c3aa2c95299d8d46a309971ae549a4c8701a27` |

> 两份 Markdown 已按主人确认更新（PDFX 名称、完整本地编辑、纯本地转换、7 类裁剪清单、iOS 26+、TTS 不做）；原始附件哈希：`NEW_APP_PLAN.md` = `1346c2a2…`，`REVERSE_ENGINEERING_DEV_DOC.md` = `c90da7fd…`。

## 4. 关键结论（来自逆向文档）

1. 账号系统是独立一层，与 PDF 引擎无耦合，可整体不实现。
2. 原 App 付费判定是「多源 OR」，服务端校验只是其中一源。
3. 新 App 不链接 StoreKit，不做付费墙/收据/恢复购买。
4. 原 App 的 `RD2OnlineServerConfiguratorWebDAV` 是 WebDAV 唯一参考实现。
5. 新 App 用自己的 Bundle ID 与 App Group，不依赖旧容器。

## 5. 技术选型

| 模块 | 方案 |
|---|---|
| 语言/UI | Swift 6 + SwiftUI（**iOS 26+**），复杂页 UIKit 桥接 |
| PDF 渲染/阅读 | PDFKit |
| PDF 文字编辑 | 真文本对象编辑（改字 + 字号 + 重排，已接入 PDFium；重排实验性） |
| PDF 图片编辑 | PDFium 图片对象枚举/替换/插入/变换；PDFKit 渲染辅助 |
| PDF 链接编辑 | PDFKit `PDFAnnotation`（`.link`）/ PDFium 链接对象；URL 与页内跳转 |
| PDF 水印 | PDFium 内容对象 + PDFKit 注释层；位置/透明度/旋转/平铺 |
| PDF 涂黑 | PDFium 内容流/对象移除 + 页面重写；必须移除底层内容，非白块遮挡 |
| PDF → Word/Excel | 纯本地文本层提取（PDFKit/PDFium）+ Vision OCR 兜底，生成 docx/xlsx |
| 注释/表单 | PDFKit PDFAnnotation / PDFPage |
| OCR / 扫描 | Vision `VNRecognizeTextRequest` / VisionKit `VNDocumentCameraViewController` |
| 网络存储 | 自研 `WebDAVClient`（URLSession + XMLParser，PROPFIND 207） |
| 加密 | PDFKit 原生密码；Keychain 存 WebDAV 凭据 |
| 依赖管理 | Swift Package Manager |
| 工程 | XcodeGen（`project.yml`） |

## 6. 里程碑

| 阶段 | 内容 | 状态 |
|---|---|---|
| M0 | 工程骨架：SwiftUI App、文件导入、本地列表 | 已完成 |
| M1 | PDF 阅读器：翻页/缩放/目录/搜索/书签 | 已完成 |
| M2 | 注释：高亮/下划线/文字/手写/签名 | 已完成 |
| M3 | 页面管理：旋转/删除/插入/提取/合并/拆分/重排 | 已完成 |
| M4 | 导出/分享/打印；加密与密码 | 已完成 |
| M5 | 扫描 + OCR | 已完成 |
| M6 | 打磨：最近文件、设置、无障碍、本地化 | 已完成 |
| M7 | WebDAV：服务器配置、目录浏览、下载/打开、上传/覆盖、删除/重命名/新建文件夹 | 已完成 |
| M8 | 文字编辑：真文本对象改字、字号、重排 | 已完成（重排实验性） |
| M9 | 图片编辑：替换、插入、删除、移动、缩放、旋转图片对象 | 待开发 |
| M10 | 链接编辑：新增、修改、删除 URL 与页内跳转链接 | 待开发 |
| M11 | 水印：文字/图片水印，位置、透明度、旋转、平铺 | 待开发 |
| M12 | 涂黑（Redaction）：真正移除底层文本/图像内容 | 待开发 |
| M13 | 纯本地 PDF→Word/Excel：文本层提取 + OCR 兜底，生成 docx/xlsx | 已完成（基础版） |
| M14 | 打磨与回归：本地化、无障碍、性能、完整回归测试 | 进行中 |

## 7. 当前状态与下一步

已实现（见 [README.md](README.md) 功能清单）：
- 文件导入/扫描/最近/搜索/重命名/复制/删除、本地文件夹（新建/重命名/删除）
- 系统文件关联：`UIFileSharingEnabled`、`LSSupportsOpeningDocumentsInPlace`、`CFBundleDocumentTypes`（PDF Document）；外部「用 PDFX 打开」经 `.onOpenURL` 导入并打开
- 文档「移动到…」（根目录与文件夹视图均支持）、重名不覆盖；`duplicate` 保留在原目录；搜索覆盖全部子文件夹
- 书签按相对文库路径隔离存储，兼容旧 `lastPathComponent` 键一次性迁移；重命名/移动/文件夹重命名同步迁移书签与最近记录
- 页面拆分/提取输出：源在文库内写源目录，否则写文库根目录
- 阅读、目录、搜索、书签、夜间模式、密码解锁
- 注释（高亮/下划线/删除线/便签/文本框/手写/矩形/椭圆/直线/签名；颜色/线宽预设、跨页定位、单条删除、工具状态条）
- 页面管理（旋转/删除/复制/移动/插页/提取/合并/拆分，缩略图异步懒加载）
- 导出文本/图片、分享、打印、加密
- OCR、PDF→Word/Excel（转换/OCR/搜索均后台执行，不阻塞主线程）
- WebDAV（浏览/上传/下载/删除/重命名/新建/复制，Basic/Digest，自签证书指纹）
- 文本对象编辑（PDFium，修改原文本对象；仅替换 / 自动缩小字号 / 自动重排（实验性））

- 扫描前检查 `VNDocumentCameraViewController.isSupported`，不支持设备给出提示
- 设置页与核心界面文案统一中文/本地化，清理过时占位文案
- 单元测试 `PDFXTests`（ZipWriter / OOXMLWriters / WebDAVClient / DocumentStore / PDFCore），CI 中 `xcodebuild test` 执行

待继续（按 NEW_APP_PLAN M9–M12、M14）：
- M9 图片编辑：替换/插入/删除/移动/缩放/旋转
- M10 链接编辑：URL 与页内跳转新增/修改/删除
- M11 水印：文字/图片水印，位置/透明度/旋转/平铺
- M12 涂黑：真正移除底层文本/图像内容，复制/提取后不可见
- M8/M13 收尾：文字重排稳定性、docx/xlsx 版式与 OCR 兜底
- M14 打磨：本地化、无障碍、性能、回归测试
- 自动重排为实验性：按原宽度换行并下移同列下方对象，复杂版式可能变形；不是全文排版引擎级别

## 8. 目录约定

```
/Volumes/T7/dsh/DevSoft-workspace/pdfx/
├── AGENTS.md                  # 项目工作规范（Agent 必读）
├── README.md
├── HANDOFF.md
├── NEW_APP_PLAN.md
├── REVERSE_ENGINEERING_DEV_DOC.md
├── project.yml                # XcodeGen 工程定义
├── PDFX/                      # App 源码
├── PDFXTests/                 # 单元测试（XCTest，iOS Simulator）
├── .github/workflows/build-ipa.yml
├── .github/workflows/smoke.yml
└── samples/                   # 本地样本（.gitignore，不入库）
```

> 备注：原会话中的文档路径在 Windows 机器（`C:\Users\...\pdfexpert\`）；本目录是当前 Mac 工作区内的同步副本，并已按主人确认更新为 **PDFX** 名称与 v1 边界（完整本地编辑、纯本地转换、7 类裁剪清单、iOS 26+、TTS 不做）。

## 9. 仓库与 CI

- 仓库：<https://github.com/TT3301/PDFX>（**public**，`main` 分支）
- 工作流：`.github/workflows/build-ipa.yml`（名称 `Build IPA`）
- 触发：push 到 `main`、PR、手动 `workflow_dispatch`
- Runner：`macos-26`，Xcode 26.6（构建实测）
- 构建命令：XcodeGen 生成工程 → `xcodebuild -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO` → 打包 `Payload/PDFX.app` → `PDFX-unsigned.ipa`
- 产物：artifact `PDFX-unsigned-ipa`（`PDFX-unsigned.ipa`、`PDFX-unsigned.ipa.sha256`、`build.log`），保留 14 天
- Release：`main` 构建成功后自动更新滚动 Release `ci-latest`（<https://github.com/TT3301/PDFX/releases/tag/ci-latest>），资产为 `PDFX-unsigned.ipa`、`PDFX-unsigned.ipa.sha256`
- 首次成功 run：<https://github.com/TT3301/PDFX/actions/runs/50459785957>
- 最新构建 run：<https://github.com/TT3301/PDFX/actions/runs/50478483449>
- 模拟器冒烟：`.github/workflows/smoke.yml`（下载 iOS Simulator arm64 PDFium → 构建 → 启动 → 5 秒后检查进程 + 截图 → 在已启动模拟器上 `xcodebuild test` 运行 `PDFXTests`）；最新通过 run：<https://github.com/TT3301/PDFX/actions/runs/50478483419>
- 单元测试：`PDFXTests` target（`project.yml`），Debug 配置启用 `ENABLE_TESTABILITY`，不改变 Release `Build IPA`；Smoke Test 中测试失败即阻断 CI
- 最新 Release IPA SHA-256：`e1b7f92e74bfa580ba96106934ef469ded9b68319671027fdeff2ef45afd97bc`
- 文档类改动（`**.md`、`.gitignore`）不会触发重建；以 Release 的 `.sha256` 资产为准
- **硬性规则：本地不编译、不打包 IPA；所有构建只走 GitHub Actions。**

主要源码：
- 阅读/注释/页面/导出：`PDFX/PDFViewerView.swift`、`PDFViewerModel.swift`、`PDFAnnotationService.swift`、`PageManagerView.swift`、`ViewerSheets.swift`
- 文本对象编辑：`PDFX/PDFiumTextEditor.swift`、`PDFX/pdfx_pdfium.c/.h`、`PDFX/PDFX-Bridging-Header.h`
- 转换：`PDFX/ConversionService.swift`、`PDFX/OOXMLWriters.swift`、`PDFX/ZipWriter.swift`、`PDFX/OCRService.swift`
- WebDAV：`PDFX/WebDAVClient.swift`、`WebDAVModels.swift`、`WebDAVViews.swift`、`PDFX/KeychainStore.swift`
- 构建：`.github/workflows/build-ipa.yml`、`scripts/install-pdfium.sh`（CI 下载 PDFium 到 `vendor/pdfium/`，不入库）
