# PDFX

本地优先的 iOS PDF 阅读/编辑 App：**无官方账号、无内购、无服务端订阅校验，网络存储只保留 WebDAV**。

- 平台：iOS 26+，iPhone + iPad
- 技术：Swift 6 + SwiftUI + PDFKit，XcodeGen 管理工程
- v1 范围：本地 PDF 阅读/注释/页面管理/表单/导出/加密/扫描 OCR，真文本对象编辑，PDF→Word/Excel（本地提取 + OCR 兜底），WebDAV
- 明确不做：账号、内购/StoreKit、统计/推送/营销、第三方云盘、自动同步、TTS

## 构建：只通过 GitHub Actions

本仓库**不在本地编译或打包 IPA**。所有构建由 [`.github/workflows/build-ipa.yml`](.github/workflows/build-ipa.yml) 在 GitHub 托管的 macOS runner 上完成。

触发方式：
- push 到 `main` 或开 PR
- 手动：Actions → **Build IPA** → Run workflow，或 `gh workflow run build-ipa.yml`

产物（每次运行）：
- `PDFX-unsigned-ipa` artifact
  - `PDFX-unsigned.ipa`（未签名）
  - `PDFX-unsigned.ipa.sha256`
  - `build.log`

下载：Actions → 对应 run → Artifacts → `PDFX-unsigned-ipa`。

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

## 目录

```
PDFX/           App 源码
project.yml     XcodeGen 工程定义
docs（根目录）   方案/交接/逆向文档
.github/        CI 工作流
samples/        本地样本（不入库）
```
