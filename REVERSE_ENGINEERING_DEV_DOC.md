# PDF Expert 7.25.8 逆向开发文档

> 分析对象：`PDFExpert_7.25.8_Premium.ipa`（`com.readdle.PDFExpert5`，7.25.8.1308，arm64，min iOS 16.0，SDK 26.4）
> 目的：为新 App **PDFX**（无官方账号、无内购、仅 WebDAV）提供模块边界、调用链和行为依据。
> 说明：本文所有地址均为 VM 地址（基址 `0x100000000`）；文件偏移 = VM − `0x100000000`（`__TEXT` 段）。仅静态分析，未在真机运行验证。

---

## 1. 结论速览

1. **账号系统是独立的一层**：`RDPersonalAccountManager` 负责 Readdle 账号（邮箱/Google/Apple），与 PDF 引擎（PDFKit/自研渲染）没有耦合，可整体不实现。
2. **付费判定是「多源 OR」**：`+[RDPaidFeatureAvailabilityChecker isPaidFeatureAvailable:withSubscriptionManagerState:addGracePeriod:]` 依次检查免费白名单、4 个订阅状态源、若干兜底（含 `hasActiveSharedPDFSubscription`），任一为真即解锁。
3. **服务端订阅校验只是 4 个源之一**（`subscriptionServerState` ← `license.pdfexpert.com`），不是唯一判定；本地兜底可独立放行。
4. **官方账号登录入口共 4 类**：个人账号（邮箱/Google/Apple）、企业账号（business.pdfexpert.com）、Middleman 云认证、引导流程（IntroFlow）里的 SignInView；另有设置页入口。
5. **StoreKit 两条路径**：旧式 `SKReceiptRefreshRequest`（`RDInAppPurchaseManager`）和 StoreKit 2（`RDTransactionMonitor` → `AppTransaction.shared` / `Transaction.all`）。侧载无收据时两者都会触发系统「Sign in to Apple Account」弹窗。
6. **新 App PDFX 不需要任何官方账号/服务端/内购**：不链接 StoreKit，不做付费墙/收据/恢复购买；账号/订阅/营销/统计模块全部砍掉。**网络存储只保留 WebDAV**（RFC 4918），不接任何第三方云盘 SDK；凭据只存本机 Keychain。

---

## 2. 包结构与二进制

### 2.1 Bundle

```
Payload/PDFExpert.app/
  PDFExpert                 (48,136,192 B, arm64 主程序)
  Frameworks/
    PDFExpert.dylib         (crack 注入，1,402,048 B)
    blatantsPatch.dylib     (70,848 B，死代码：5 个 STRONG C++ 未定义符号)
    FilePickerFix.dylib     (76,432 B)
    libswiftCompatibilitySpan.dylib
    *.framework             (Amplitude、AppsFlyer、Braze、FBSDK、GTM、Lottie、
                             PDFExpertIntroFlow、PDFExpertPaywalls、RDNetworking、
                             RD2DesignLibrary、RDAppConfiguration、RDCopilotUI、
                             RDDatabase、RDDocumentConverter、RDFirebase 等)
  PlugIns/                  (16 个 appex：Share、Save to PDF Expert、ConvertToWord 等)
  Info.plist
```

### 2.2 Info.plist 关键项

| 键 | 值 |
|---|---|
| CFBundleIdentifier | `com.readdle.PDFExpert5` |
| CFBundleShortVersionString | `7.25.8` |
| CFBundleVersion | `7.25.8.1308` |
| MinimumOSVersion | `16.0` |
| DTPlatformVersion / DTSDKName | `26.4` / `iphoneos26.4` |
| UIDeviceFamily | `[1, 2]`（iPhone + iPad） |
| UIApplicationSupportsMultipleScenes | `true` |

### 2.3 Mach-O 结构（主程序）

| 项 | 值 |
|---|---|
| `__TEXT` vmaddr | `0x100000000`，fileoff `0` |
| 段基址（image base） | `0x100000000`（`__PAGEZERO` 之后） |
| chained fixups | 数据指针按 `DYLD_CHAINED_PTR_64_OFFSET`（target = base + offset）解析 |
| `__DATA_CONST,__objc_classlist` | `0x1025f9ed8`，size `0xfee0` → **8,155 个类** |
| ObjC 方法 IMP 总数 | **68,540** |
| `__TEXT,__objc_stubs` | `0x101a42e40`，size `0x111ca0` → **35,044 个 msgSend stub** |
| `__TEXT,__objc_methname` | `0x101e26450`，size `0x1adfc3` |
| `__DATA,__objc_selrefs` | `0x102845fa8`，size `0x51b38` |
| `__TEXT,__cstring` | `0x101c428c0`，size `0x17f359` |
| `__DATA_CONST,__cfstring` | `0x102569718`，size `0x907c0` |
| `__TEXT,__stubs` | `0x101a38a48`，size `0xa3e0`（C/Swift 导入函数） |
| `__DATA_CONST,__got` | `0x102420000`，size `0xdb38` |

**解析要点**
- ObjC 64 位：`class_t.data` 在 `+32`（低 3 位为 flags）；`class_ro_t`：`name` @24，`baseMethods` @32；相对方法表 entsize=12，`name` 字段指向 **SEL-ref slot**（需再解一次）；`imp` 相对 `e+8`。
- 元类 = `class_t.isa` @0。
- ObjC 消息 stub 在 `__TEXT,__objc_stubs`（16 字节：adrp / ldr / br），**不是** `__TEXT,__stubs`（后者是 C++/Swift 导入）。
- stub → selector：adrp 页 + `ldr` imm12 **×8** → selref slot → 解析方法名。
- BL 扫描：`(w & 0xFC000000) == 0x94000000`，imm26 符号扩展，target = pc + imm26×4。
- 补丁只改 `__TEXT` 字节、保持长度/偏移不变 → chained fixups 仍有效；代码签名失效需重签。

---

## 3. 启动流程

```
main
 └─ RD2AppDelegate applicationWillEnterForegroundNotification:   @0x10001a390
      ├─ [RDSubscriptionManager refreshSubscriptionStateIfNeeded]  @0x10001a580 → @0x1006044d0
      │    └─ if hasActiveSharedPDFSubscription == YES → 直接 ret（跳过服务端同步）
      ├─ [RDAppleSignInController updateAccountStateIfNeeded]     @0x10001a5c4 → @0x100293b98
      │    └─ ASAuthorizationAppleIDProvider initWithKeychainApplicationId: → authorizationState:
      └─ [RDMiddlemanAuthentication updateAccountStateIfNeeded]   @0x100478e64（启动操作内）
 └─ RD2AppLauncher runLaunchOperationsWithContinuation:          @0x100478aa8
      ├─ [RDMiddlemanAuthentication updateAccountStateIfNeeded]   @0x100478e64
      ├─ [RDTransactionMonitor sendTransactionsToServerIfNeeded]  @0x100478f20 → @0x1007c8684
      │    └─ Task { fetchAppTransaction() }                      @0x1007c8814 → @0x1009d870c
      │         ├─ AppTransaction.shared                          @0x1009d896c（StoreKit 2）
      │         └─ Transaction.all                                @0x1009da554（StoreKit 2）
      └─ …（intro flow、统计、营销等其它启动操作）
```

**引导流程（Intro Flow）**
- 框架：`Frameworks/PDFExpertIntroFlow.framework`（SwiftUI）。
- 入口：`PDFExpertIntroFlowStrategy doRun` @`0x1008fa590`；主 App 侧 `RDIntroFlowStepSequenceViewController`、`RDIntroFlowStepStore`。
- 登录页：`SignInView` / `SignInViewModel` / `WelcomeView(shouldShowSignIn:...)`；标题 `"Sign in to PDF Expert"`；按钮 Apple / Google / Email；有 `skip`、`cancel`；主 App 侧还有 `signInUnskippable` 标记。
- 引导步骤持久化键：`introFlowCurrentStep`（UserDefaults）；`RDIntroFlowStepStore resetStoredValue` @`0x1009e7518`。

---

## 4. 账号系统

### 4.1 个人账号 `RDPersonalAccountManager`

| 方法 | 地址 | 作用 |
|---|---|---|
| `isSignedIn` | `0x1005919f0` | 是否已登录 |
| `email` / `sessionToken` | `0x100591a28` / `0x100591a68` | 账号信息 |
| `signInWithEmail:successHandler:errorHandler:` | `0x100591fac` | 邮箱登录 |
| `signInWithGoogleIdentityToken:successHandler:errorHandler:` | `0x100591c1c` | Google 登录 |
| `signInWithAppleIdentityToken:userNameComponents:successHandler:errorHandler:` | `0x100591d7c` | Apple 登录 |
| `isValidSignInURLComponents:` | `0x1005921c0` | 校验 `/ul/pdfexpert6/sign_in_email` |
| `refreshAccountStateIfNeededWithSuccessHandler:errorHandler:` | `0x1005933bc` | 刷新账号态 |
| `refreshAccountStateWithSuccessHandler:errorHandler:` | `0x1005937a8` | 强制刷新 |
| `initIfNeededUploadReceiptAndUpdateAccountState:successHandler:errorHandler:` | `0x100593c54` | 上传收据 + 更新账号态 |
| `uploadReceiptAndRefreshAccountStateWithSuccessHandler:errorHandler:` | `0x100593f84` | 上传收据 |
| `restorePurchasesWithSuccessHandler:errorHandler:` | `0x1005942ac` | 恢复购买 |
| `updateAccountStateIfNeeded:postNotification:completionHandler:` | `0x1005953b8` | 状态变更比较 |
| `attachReceipt:successHandler:errorHandler:` | `0x1005966d0` | 绑定收据 |
| `signOutWithSuccessHandler:errorHandler:` | `0x1005945d4` | 登出 |

### 4.2 Apple / Google 登录

| 类 | 方法 | 地址 |
|---|---|---|
| `RDAppleSignInController` | `signInWithPresentingViewController:successHandler:errorHandler:cancellationHandler:` | `0x1002936e0` |
| `RDAppleSignInController` | `updateAccountStateIfNeeded` | `0x100293b98` |
| `RDAppleSignInController` | `presentationAnchorForAppleSignInServiceProvider:` | `0x100294230` |
| `RDGoogleSignInController` | `showSignInScreenOnTopOfViewController:successHandler:errorHandler:cancellationHandler:` | `0x1003a46c4` |
| `RDGoogleSignInController` | `handleURL:` | `0x1003a4668` |

### 4.3 登录 UI 与入口

| 类/方法 | 地址 | 说明 |
|---|---|---|
| `RDAccountSignInController +viewControllerWithDelegate:currentPolicy:` | `0x10079bdf4` | 唯一调用点 `RDSettingsAccountViewController setSignInControllerAndPopToRootViewControllerIfNeeded:` @`0x1005fe2b4` |
| `RDSettingsAccountViewController` | — | 设置页账号入口；Google 登录回调 `signInControllerDidTapSignInWithGoogle:` @`0x1005fd13c` |
| `_TtC9PDFExpert20SignInViewController` | — | Swift 登录页 |
| `_TtC9PDFExpert30AccountSignInHostingController` | — | SwiftUI 宿主 |
| `PDFExpertIntroFlow.SignInView` | — | 引导流程登录页 |

### 4.4 企业账号 / Middleman

| 类 | 说明 |
|---|---|
| `RDBusinessAccountManager` | 企业账号（`business.pdfexpert.com`） |
| `BusinessAccountWebAuthenticationSession` / `BusinessAccountWebAuthenticationHandler` | Web 认证 |
| `RDMiddlemanAuthentication` | Middleman 云认证（`middleman.apps.readdle.com`），`updateAccountStateIfNeeded` @`0x10097de60` |
| `RDPersonalAccountManager signInWithGoogleIdentityToken:` 等 | 同时用于 Middleman 会话（`sessionToken`） |

---

## 5. 订阅与付费判定

### 5.1 状态模型 `RDSubscriptionManagerState`（ivar 偏移）

| 偏移 | 字段 | 说明 |
|---|---|---|
| `+0x08` | `sharedPDFSubscriptionInfos` | 共享订阅信息 |
| `+0x10` | `supportEmailSubject` | 支持邮件主题 |
| `+0x18` | `localSubscriptionInfo` | 本地缓存 |
| `+0x20` | `subscriptionServerState` | **服务端状态**（license.pdfexpert.com） |
| `+0x28` | `vppSubscriptionState` | VPP |
| `+0x30` | `businessAccountState` | 企业账号 |
| `+0x38` | `accountState` | Readdle 账号 |

### 5.2 付费判定（核心）

```
+[RDPaidFeatureAvailabilityChecker isPaidFeatureAvailable:withSubscriptionManagerState:addGracePeriod:]
    @0x1002aad04

  1. overridesPaidFeature:(feature)                      → YES 则放行（免费白名单）
  2. 遍历 feature.entitlements:
       [state hasActivePurchaseContainingEntitlement:ent addGracePeriod:grace]   @0x10006bc18
         ├─ subscriptionServerState.hasActivePurchaseContainingEntitlement:withAdditionalGracePeriodDays:
         ├─ vppSubscriptionState.hasActivePurchaseContainingEntitlement:withAdditionalGracePeriodDays:
         ├─ businessAccountState.hasActivePurchaseContainingEntitlement:withAdditionalGracePeriodDays:
         └─ accountState.hasActivePurchaseContainingEntitlement:withAdditionalGracePeriodDays:
       任一为真 → 放行
  3. 兜底链：
       pdfExpert6UserWithEditInAppFeatures ∋ feature        @0x101ad7140
       pdfSubscriptionFeatures ∋ feature                    @0x101ad7480
       doesNotSyncedSubscriptionUnlockingAnyEntitlementExist:subscriptionManagerState: @0x100a79a60
       state.hasActiveSharedPDFSubscription                 @0x1002aafa8
       → YES 则放行
  4. isBetaWithUnlockedPaidFeatures                         @0x100aacaa0
```

**其他相关方法**
- `-[RDSubscriptionManagerState hasServerState]` @`0x10006a840`：4 源任一非 nil 即 YES。
- `-[RDSubscriptionManagerState hasActivePurchasesContainingAllEntitlements:addGracePeriod:]` @`0x10006bd18`。
- `-[RDSubscriptionManagerState hasActiveSharedPDFSubscription]` @`0x10006ab68`。
- `-[RDSubscriptionManagerState subscriptionStateForSubscriptionsGroupId:includeSharedViaICloudSubscription:isAutoRenewOn:isInGracePeiod:]` @`0x10006c250`（调 `hasActiveSharedPDFSubscription` @`0x10006c2b8`）。
- `+[RDCopilotAccessController canOpen]` @`0x100a2d7e8`：走 `isPaidFeatureAvailable:withSubscriptionManagerState:` @`0x100a2d8a0`，失败分支再做直接 entitlement 检查 @`0x100a2d994`。

### 5.3 订阅刷新

| 方法 | 地址 | 行为 |
|---|---|---|
| `-[RDSubscriptionManager refreshSubscriptionStateIfNeeded]` | `0x1006044d0` | 调 `hasActiveSharedPDFSubscription` @`0x10060456c`，为 YES 直接 ret @`0x100604728` |
| `-[RDSubscriptionManager refreshSubscriptionStateWithSuccessHandler:errorHandler:]` | `0x100604a34` | 内部调 `RDReceiptPurchasesManager refreshStateWithSuccessHandler:` @`0x100604d0c` |
| `-[RDSubscriptionManagerStateController refreshWithSubscriptionServerState:]` | `0x1003ba184` | 应用服务端状态 |
| `-[RDSubscriptionManagerStateController refreshWithPurchasedProductId:isRestore:]` | `0x1003baf4c` | 购买后刷新 |
| `-[RDSubscriptionManagerStateController refreshWithBusinessAccountState:]` | `0x1003bab58` | 企业账号 |
| `-[RDSubscriptionManagerStateController refreshWithAccountState:]` | `0x1003bad10` | 账号态 |
| `+[RDSubscriptionManagerStateController saveLocalSubscriptionInfo:]` | `0x1003bba00` | 保存本地缓存 |

**本地缓存键**：`subscription.localSubscriptionInfo`、`subscription.lastSyncWithServerDate`。

### 5.4 直接 entitlement 检查的 10 个调用点

| 地址 | 所属 |
|---|---|
| `0x10006be8c` | `-[RDSubscriptionManagerState hasExpiredPurchaseContainingEntitlement:]` |
| `0x1003bad98` / `0x1003badd8` | `-[RDSubscriptionManagerStateController refreshWithAccountState:]` |
| `0x1004212d4` | `-[RDSupportEmailSender emailSubjectFromSubscriptionState]` |
| `0x1007d5920` | `RDConvertImagesToPDFFileOperation .cxx_destruct` |
| `0x1007f94c8` | `RDLinkFileController .cxx_destruct` |
| `0x100a2d994` | `+[RDCopilotAccessController canOpen]` |
| `0x100a95e70` | `-[RDPDFExpertUser hasOneTimeMacPurchase]` |
| `0x100e25780` | `-[RDSubscriptionServerState hasActivePurchaseContainingEntitlement:]` |

---

## 6. 内购与 StoreKit

### 6.1 旧式 StoreKit 路径

```
RDAppStoreReceiptController ensureReceiptIsLoadedAndRefreshIt:successHandler:errorHandler:   @0x10054fe84
  ├─ appStoreReceiptData                                   @0x101ae0e80
  ├─ isReceiptAvailable                                    @0x101ab80c0
  ├─ productionAppStoreReceiptDataIfNeeded                 @0x101a50600
  └─ RDInAppPurchaseManager refreshReceiptWithCompletionHandler:   @0x100b40c30
        ├─ [[SKReceiptRefreshRequest alloc] initWithReceiptProperties:]
        ├─ [request setDelegate:self]
        └─ [request start]        ← 触发系统「Sign in to Apple Account」
             回调：requestDidFinish: @0x100b40c8c
                   request:didFailWithError: @0x100b40ce4
```

- `SKReceiptRefreshRequest` 类引用槽：`0x10289c738`（bind ordinal 6656，`_OBJC_CLASS_$_SKReceiptRefreshRequest`）。
- `RDAppStoreReceiptController` 方法：`appStoreReceiptData` @`0x10054fdf0`、`ensureReceiptIsLoadedAndRefreshIt:...` @`0x10054fe84`、`isReceiptAvailable` @`0x10055025c`、`productionAppStoreReceiptDataIfNeeded` @`0x100550290`、`appStoreReceiptDataForReceiptAtURL:` @`0x100550298`。
- `RDInAppPurchaseManager`：`priceForProductWithID:completionHandler:` @`0x100b3eed0`、`purchaseProductWithID:completionHandler:` @`0x100b3f234`、`restorePurchasesWithCompletionHandler:progressHandler:` @`0x100b40310`、`refreshReceiptWithCompletionHandler:` @`0x100b40c30`。

### 6.2 StoreKit 2 路径

| 符号 | GOT 槽 | stub |
|---|---|---|
| `AppStore.showManageSubscriptions` | `0x102427258` | `0x101a3cc90` |
| `Storefront.countryCode` | `0x102427268` | `0x101a3cc9c` |
| `Storefront.current` | `0x102427270` | `0x101a3cca8` |
| `Transaction.all` | `0x1024272d0` | `0x101a3cd14` |
| `Transaction.updates` | `0x1024272d8` | `0x101a3cd20` |
| `AppTransaction.shared` | `0x1024272f0` | `0x101a3cd38` |
| `Transaction.expirationDate` | `0x1024272b8` | `0x101a3ccf0` |
| `Transaction.jsonRepresentation` | `0x1024272c0` | `0x101a3ccfc` |
| `VerificationResult.jwsRepresentation` | `0x102427310` / `0x102427318` | `0x101a3cd44` / `0x101a3cd50` |

**调用链**
```
RDTransactionMonitor sendTransactionsToServerIfNeeded   @0x1007c8684（调用点 0x100478f20、0x10060c060）
  └─ Task { fetchAppTransaction() }                      @0x1007c8814 → @0x1009d870c
       ├─ AppTransaction.shared                          @0x1009d896c
       └─ Transaction.all                                @0x1009da554
```
- 日志字符串：`fetchAppTransaction()`、`sendTransactionsIfNeeded(transactions:)`、`logPendingTransactions(_:)`、`StoreKit 2 transaction data successfully sent to the server!`、`App store receipt data not found!`。
- `RDTransactionMonitor` 方法：`shared` @`0x1007c8644`、`sendTransactionsToServerIfNeeded` @`0x1007c8684`、`init` @`0x1007c8788`。

---

## 7. 网络端点

| 域名/路径 | 用途 | 证据 |
|---|---|---|
| `https://license.pdfexpert.com/api/2.0/pdfexpert6/` | 订阅/收据服务端 API | cstring `0x101cad370`，引用 pc `0x100657b04` |
| `https://license.pdfexpert.com` | host 常量 | cstring `0x101c8bf12`（CFString `0x102599af8`） |
| `license.pdfexpert.com` | host | cstring `0x101cad350` |
| `/ul/pdfexpert6/sign_in_email` | 邮箱登录/绑定 | CFString `0x1025a9e58`，pc `0x100592250` |
| `https://license.pdfexpert.com/getLatestBetaVersion/pdfexpert6` | Beta 版本检查 | CFString `0x1025ab338`，pc `0x1005b0a8c` |
| `business.pdfexpert.com` | 企业账号 | 字符串 |
| `middleman.apps.readdle.com` | Middleman 云认证/收据认证 | 字符串 |
| `gw.apps.readdle.com/currency` | 币种/定价 | 字符串 |
| `buy.itunes.apple.com/verifyReceipt` | Apple 收据校验 | 字符串 |
| `license-server-qa.apps.readdle.com` / `license-server-dev.apps.readdle.com` / `license-dev.pdfexpert.com` | QA/开发环境 | 字符串 |
| `pdfexpert.com/downloads`、`support.readdle.com`、`readdle.typeform.com` | 官网/支持/问卷 | 字符串 |

**配置键/调试开关**
- `useQALicenseServerKey`、`disableClientIDForLicenseServerKey`、`--set-use-qa-license-server=1`
- `subscription.localSubscriptionInfo`、`subscription.lastSyncWithServerDate`
- `introFlowCurrentStep`

---

## 8. 破解 dylib 分析（`Frameworks/PDFExpert.dylib`）

- 大小 1,402,048 B，41 个类；字符串用 AES-256-CBC（key = SHA256(password)）+ base64 加密，解密后为类名/selector。
- 有效 hook：

| 目标 | 行为 |
|---|---|
| `RDInAppKeychainStorage isProductPurchased:` | 返回 YES |
| `RDInAppUrlenceManager isProductPurchased:` | 空操作（类不存在） |
| `RDSubscriptionManagerState hasActiveSharedPDFSubscription` | 返回 YES |
| `FLEXManager` | 禁用 FLEX（`Disable FLEXing for this app`） |
| UI 弹窗 | SCLAlert：`Cracked by blatant` / `Enjoy` / `Try Free` / `Lifetime` / `Free Period Available` / `iPhone, iPad Only` |
| 推广窗 | `setHidden:NO` @`0x5ec0`（已 NOP） |
| 震动 | `impactOccurred` @`0x6f14`（已 ret） |

- `blatantsPatch.dylib`：5 个 STRONG 未定义 C++ 符号，加载失败，死代码。

---

## 9. 已应用补丁表（v4）

| 文件 | 文件偏移 | 原字节 | 新字节 | 目标 | 作用 |
|---|---|---|---|---|---|
| `PDFExpert` | `0x5b115c` | `ff4302d1` | `c0035fd6` | `+[RD2Beta showUpdateMessageWithUpdateURL:force:]` | 屏蔽更新弹窗 |
| `PDFExpert` | `0x5b0df4` | `ff8302d1` | `c0035fd6` | `+[RD2Beta updateAvalible:withURLString:forced:]` | 屏蔽更新弹窗 |
| `PDFExpert.dylib` | `0x5ec0` | `a0d80194` | `1f2003d5` | 推广窗 `setHidden:NO` | 去 Telegram 推广 |
| `PDFExpert.dylib` | `0x6f14` | `53d30114` | `c0035fd6` | `impactOccurred` | 去震动 |
| `PDFExpert` | `0xb40c30` | `f44fbea9…` | `a10000b4 280840f9 e00301aa e1031faa 00013fd6 c0035fd6` | `-[RDInAppPurchaseManager refreshReceiptWithCompletionHandler:]` | 短路 `SKReceiptRefreshRequest` |
| `PDFExpert` | `0x7c8684` | `f657bda9` | `c0035fd6` | `-[RDTransactionMonitor sendTransactionsToServerIfNeeded]` | 短路 StoreKit 2 交易拉取 |

补丁校验：IPA 2649 条目与原始一致；`testzip` 通过；逐文件 CRC 仅 `PDFExpert` 与 `PDFExpert.dylib` 变化。

---

## 10. 对新 App 的开发映射

### 10.1 模块划分（无账号版）

| 原 App 模块 | 新 App 对应 | 处理 |
|---|---|---|
| 账号（个人/企业/Middleman） | — | 不实现 |
| 引导登录页 | 引导页（无登录） | 去掉 SignInView |
| 订阅/服务端校验 | — | 不实现 |
| 内购/收据 | — | 不实现（不链接 StoreKit） |
| 营销/试用/统计 | — | 不实现 |
| 文件管理 | `DocumentStore` | 重写 |
| 阅读器 | `PDFKit` PDFView | 重写 |
| 注释/表单 | PDFKit PDFAnnotation / PDFPage | 重写 |
| 页面管理 | PDFKit 页面操作 | 重写 |
| 文字编辑 | `TextEditService`（PDFium/MuPDF 或自研；真文本对象编辑 + 重排） | 重写（v1 纳入） |
| PDF → Word/Excel | `ConvertService`（本地文本提取 + Vision OCR 兜底） | 重写（v1 纳入） |
| 扫描/OCR | VisionKit + Vision | 重写 |
| 导出 | PDFKit / UIGraphicsPDFRenderer | 重写 |
| 云存储 | `WebDAVClient`（RFC 4918，URLSession + XMLParser） | **唯一保留**（用户自有服务器/凭据，存 Keychain） |

### 10.2 数据模型（建议）

```swift
struct Document: Identifiable {
    let id: UUID
    var url: URL              // 本地文件
    var title: String
    var lastOpened: Date
    var bookmarks: [Bookmark]
}

struct Bookmark { let page: Int; let title: String }
struct AnnotationRecord { let page: Int; let type: AnnotationType; let bounds: CGRect }
```

### 10.3 启动流程（新 App）

```
App 启动
 └─ 加载本地文件列表（Files / App Documents）
      ├─ 无登录、无网络、无弹窗、无内购
      └─ 不调用 StoreKit（不链接 StoreKit / StoreKit 2）
```

> 新 App 不链接 StoreKit，不调用 `AppTransaction.shared` / `Transaction.all` / `SKReceiptRefreshRequest`，不做付费墙、收据、恢复购买；全部功能免费。用户主动添加 WebDAV 服务器时才发起网络请求；不接任何第三方云盘 SDK。

### 10.4 功能优先级

| 优先级 | 功能 |
|---|---|
| P0 | 本地文件导入/打开、PDF 阅读（翻页/缩放/目录/搜索） |
| P1 | 高亮/下划线/批注/文字框/签名、页面管理（旋转/删除/插入/合并/拆分） |
| P2 | 导出 PDF/图片、打印、密码加密 |
| P3 | 扫描 + OCR、表单填写 |
| P4 | WebDAV（RFC 4918）：服务器配置、目录浏览、下载/打开、上传/覆盖、删除/重命名/新建文件夹/复制/移动 |
| P5 | 真文本对象编辑：修改原有文字、字体/字号、重排 |
| P6 | PDF → Word/Excel 转换：本地文本提取 + Vision OCR 兜底，生成 docx/xlsx |

---

## 11. 验证方法

**静态**
1. 字节比对：`0x5b115c`、`0x5b0df4`、`0xb40c30`、`0x7c8684` 为 `ret`/stub；dylib `0x5ec0`、`0x6f14`。
2. IPA 条目数 2649，`testzip` 无错，逐文件 CRC 仅 2 个文件变化。

**动态（设备）**
1. 冷启动、切后台再回：无更新弹窗、无 Telegram 推广、无震动、无 Apple Account 登录框。
2. 付费功能可用。
3. 设置 → 订阅信息为空/离线（预期）。
4. 登录 Google 账号 + Google Drive 正常。
5. 回滚：用 `backup/PDFExpert.v2` / `v3` 重打包。

---

## 12. 附录：地址速查

| 符号 | 地址 |
|---|---|
| `+[RDPaidFeatureAvailabilityChecker isPaidFeatureAvailable:withSubscriptionManagerState:addGracePeriod:]` | `0x1002aad04` |
| `-[RDSubscriptionManagerState hasActivePurchaseContainingEntitlement:addGracePeriod:]` | `0x10006bc18` |
| `-[RDSubscriptionManagerState hasActivePurchasesContainingAllEntitlements:addGracePeriod:]` | `0x10006bd18` |
| `-[RDSubscriptionManagerState hasServerState]` | `0x10006a840` |
| `-[RDSubscriptionManagerState hasActiveSharedPDFSubscription]` | `0x10006ab68` |
| `-[RDSubscriptionManagerState subscriptionStateForSubscriptionsGroupId:includeSharedViaICloudSubscription:isAutoRenewOn:isInGracePeiod:]` | `0x10006c250` |
| `-[RDSubscriptionManager refreshSubscriptionStateIfNeeded]` | `0x1006044d0` |
| `-[RDSubscriptionManager refreshSubscriptionStateWithSuccessHandler:errorHandler:]` | `0x100604a34` |
| `-[RDSubscriptionManagerStateController refreshWithSubscriptionServerState:]` | `0x1003ba184` |
| `-[RDSubscriptionManagerStateController refreshWithPurchasedProductId:isRestore:]` | `0x1003baf4c` |
| `-[RDSubscriptionManagerStateController refreshWithBusinessAccountState:]` | `0x1003bab58` |
| `-[RDSubscriptionManagerStateController refreshWithAccountState:]` | `0x1003bad10` |
| `+[RDSubscriptionManagerStateController saveLocalSubscriptionInfo:]` | `0x1003bba00` |
| `+[RDCopilotAccessController canOpen]` | `0x100a2d7e8` |
| `-[RDAppStoreReceiptController ensureReceiptIsLoadedAndRefreshIt:successHandler:errorHandler:]` | `0x10054fe84` |
| `-[RDInAppPurchaseManager refreshReceiptWithCompletionHandler:]` | `0x100b40c30` |
| `-[RDTransactionMonitor sendTransactionsToServerIfNeeded]` | `0x1007c8684` |
| `-[RDPersonalAccountManager isSignedIn]` | `0x1005919f0` |
| `-[RDPersonalAccountManager updateAccountStateIfNeeded:postNotification:completionHandler:]` | `0x1005953b8` |
| `-[RDPersonalAccountManager initIfNeededUploadReceiptAndUpdateAccountState:successHandler:errorHandler:]` | `0x100593c54` |
| `-[RDAppleSignInController updateAccountStateIfNeeded]` | `0x100293b98` |
| `+[RDMiddlemanAuthentication updateAccountStateIfNeeded]` | `0x10097de60` |
| `-[RD2AppDelegate applicationWillEnterForegroundNotification:]` | `0x10001a390` |
| `-[RD2AppLauncher runLaunchOperationsWithContinuation:]` | `0x100478aa8` |
| `+[RD2Beta showUpdateMessageWithUpdateURL:force:]` | `0x1005b115c` |
| `+[RD2Beta updateAvalible:withURLString:forced:]` | `0x1005b0df4` |
| `+[RD2Beta checkForPublicBetaUpdateAndForceUpdateDialog:]` | `0x1005b0a60` |

---

## 13. 局限

- 仅静态分析；无真机运行时验证（未在 iOS 设备上跑）。
- Swift-only 类型（如 `SignInViewModel`、`PDFExpertIntroFlow` 内部函数）未逐一反编译，只定位了符号/字符串/调用点。
- 地址仅对 7.25.8（1308）有效，其它版本需重新定位。
- 新 App 不复用旧二进制/框架；本文地址只用于对照行为。
