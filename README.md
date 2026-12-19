# PDFX

本地优先的 iOS PDF 阅读/编辑 App：**无官方账号、无内购、无服务端订阅校验，网络存储只保留 WebDAV**。

- 平台：iOS 26+，iPhone + iPad
- 技术：Swift 6 + SwiftUI + PDFKit + PDFium（文本对象编辑），XcodeGen 管理工程
- 版本：0.1.0

## 已实现功能

### 本地文件与阅读
- 导入 PDF（Files / 分享 / 拖拽）、最近文件、搜索、重命名、复制、删除
- 系统文件关联：`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`，Files 中可见并支持「用 PDFX 打开」；外部 PDF 经 `.onOpenURL` 自动导入文库并打开，导入失败给出提示
- 本地文件夹：新建、重命名、删除（二次确认）、进入文件夹、向文件夹导入 PDF
- 文档「移动到…」：可移入任意文件夹或移回文库根目录，重名自动改名不覆盖
- 搜索检索整个文库（含子文件夹内 PDF），结果行显示所属文件夹
- 书签按相对文库路径隔离存储，重命名 / 移动 / 文件夹重命名后书签与最近记录自动跟随
- PDF 阅读：翻页、缩放、目录、书签、全文搜索、夜间模式
- 密码保护的 PDF 解锁

### 注释
- 高亮、下划线、删除线（基于文本选择）
- 便签、文本框
- 手写（自由绘制）
- 矩形、椭圆、直线
- 签名板（手写签名插入页面）
- 颜色预设（黄 / 红 / 蓝 / 绿 / 黑）与线宽（1.5 / 2.5 / 4.0）
- 当前工具状态条（一键「完成」退回滚动）
- 单条注释删除（橡皮工具，仅删除用户注释，不动链接与表单控件）
- 清除当前页注释

### 页面管理
- 页面缩略图网格（异步懒加载）、多选
- 左旋 / 右旋、删除、复制、上移 / 下移、插入空白页
- 提取所选页面为新 PDF、合并其他 PDF
- 拆分：按每 N 页或自定义页码区间拆成多份 PDF

### 导出、分享与安全
- 分享 PDF
- 导出文本（.txt）
- 导出当前页图片（PNG）
- 打印
- 加密保存 / 移除密码

### 扫描与 OCR
- VisionKit 文档扫描 → 生成 PDF；进入扫描前检查 `VNDocumentCameraViewController.isSupported`，不支持的设备给出「当前设备不支持文档扫描。」提示
- 当前页 OCR（Vision，本地离线，中英文）

### 文本编辑与转换
- 文本对象编辑：通过 PDFium 修改原文本对象（不是覆盖式注释）
  - 修改方式：仅替换 / 自动缩小字号 / **自动重排（实验性）**
  - 自动重排会按原宽度换行，并把同列下方对象下移；复杂版式可能变形
  - **已知限制**：不是全文排版引擎级别的重排，页脚、图片等下方对象可能一起移动
- PDF → Word（.docx）
- PDF → Excel（.xlsx）
  - 本地文本层提取 + Vision OCR 兜底；无文本层时自动 OCR
  - 生成最小 OOXML 包，不联网

### WebDAV（唯一网络存储）
- 服务器配置（Basic / Digest 认证）
- 凭据只存本机 Keychain
- 默认 HTTPS；自签证书默认拒绝，需手动填写并匹配 SHA-256 指纹
- 浏览目录、新建文件夹、上传 PDF、下载并打开、删除、重命名、复制
- 支持 `PROPFIND` / `GET` / `PUT` / `DELETE` / `MKCOL` / `MOVE` / `COPY`

### 单元测试（PDFXTests）

`PDFXTests/` 为 iOS Simulator 单元测试 target（XCTest，全部离线），覆盖：

- `ZipWriterTests`：ZIP 签名、UTF-8 标志位 `0x0800`、CRC32、空/多文件写入
- `OOXMLWritersTests`：XML 1.0 非法控制符过滤、`DocxWriter` / `XlsxWriter` XML 可解析性、`splitColumns` 分列规则
- `WebDAVClientTests`：207 Multi-Status 解析、`normalizedPath`、`childHref` 单段编码
- `DocumentStoreTests`：路径穿越/非法名称校验、`uniqueURL`、`duplicate`、`moveDocument`、书签/最近记录隔离与迁移
- `PDFCoreTests`：直线注释局部坐标、`SplitSheet.parseRanges`、空数据 PDFium 安全抛错

`.github/workflows/smoke.yml` 会在已启动的 iOS Simulator 上执行 `xcodebuild test`，测试失败即阻断 CI。

### 明确不做
- 账号、登录、订阅、内购（不链接 StoreKit）、收据、恢复购买
- 营销、推送、统计上报
- 第三方云盘（Google Drive、Dropbox、OneDrive、SharePoint、Box、FTP/FTPS、SFTP、SMB/CIFS）
- iCloud Drive 专属集成
- 自动同步、后台同步、冲突合并、离线队列
- TTS 朗读

## 构建：只通过 GitHub Actions

本仓库**不在本地编译或打包 IPA**。所有构建由 [`.github/workflows/build-ipa.yml`](.github/workflows/build-ipa.yml) 在 GitHub 托管的 macOS runner 上完成。

触发方式：
- push 到 `main` 或开 PR
- 手动：Actions → **Build IPA** → Run workflow，或 `gh workflow run build-ipa.yml`

构建流程：
1. 下载预编译 PDFium（iOS device arm64）到 `vendor/pdfium/`
2. XcodeGen 生成工程
3. `xcodebuild` 未签名 Release 构建
4. 打包 `Payload/PDFX.app` 为 `PDFX-unsigned.ipa`
5. 上传 artifact，并在 `main` 上更新滚动 Release

产物（每次运行）：
- `PDFX-unsigned-ipa` artifact
  - `PDFX-unsigned.ipa`（未签名）
  - `PDFX-unsigned.ipa.sha256`
  - `build.log`

## Release（直接下载 IPA）

`main` 每次构建成功后，会自动更新滚动 Release：

- 页面：<https://github.com/TT3301/PDFX/releases/tag/ci-latest>
- 资产：`PDFX-unsigned.ipa`、`PDFX-unsigned.ipa.sha256`

也可以直接命令下载：

```bash
gh release download ci-latest -R TT3301/PDFX -p 'PDFX-unsigned.ipa*'
```

## 签名

CI 只产出 **unsigned IPA**。签名按主人现有的 7 天证书流程在设备侧完成（SideStore / AltStore 等），证书与描述文件不进仓库。

## 文档

- [AGENTS.md](AGENTS.md)：项目工作规范与硬性约束（Agent 必读）
- [HANDOFF.md](HANDOFF.md)：任务交接单
- [NEW_APP_PLAN.md](NEW_APP_PLAN.md)：方案与里程碑
- [REVERSE_ENGINEERING_DEV_DOC.md](REVERSE_ENGINEERING_DEV_DOC.md)：原 App 逆向分析（仅行为对照）
