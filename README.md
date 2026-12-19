# DNDMyRecording 1.3.4（重编译修复版）

录屏时自动开勿扰，停止后撤销勿扰并切回录屏前的专注模式。原包在 Dopamine / roothide 上装完直接安全模式，这个版本按原二进制逐指令还原后重编译。

## 原包为什么安全模式

| 检查 | 原包 `com.wkk.dndmyrecording_1.3` |
|---|---|
| Mach-O | fat，两个**完全重复的 arm64e 切片**（subtype `0x0` + `0x2`），169,888 B 里约 100 KB 是冗余 |
| 代码签名 | `codeLimit` 内 **18/18 页哈希对不上**（sha256 / sha1 都不匹配）→ 签名在改包后被破坏且没重签 |
| 依赖声明 | `Pre-Depends: rootless-compat (>= 0.9)`，roothide 上无对应包 |
| 加载方式 | 在 SpringBoard 里直接 `-load` ControlCenter 的 `ReplayKitModule.bundle` |

签名失效是致命项：roothide 的注入链在 dlopen 阶段就会判非法，SpringBoard 随之被杀，Substrate 进安全模式。

## 这一版做了什么

1. **按反汇编还原逻辑**，不猜行为。所有 selector、私有类名、字符串常量与原包一致：
   - 客户端标识 `com.apple.donotdisturb.control-center.module`
   - 断言标识 `com.apple.control-center.manual-toggle`
   - 默认模式 `com.apple.donotdisturb.mode.default`
   - 服务类 `DNDStateService` / `DNDModeAssertionService` / `DNDModeSelectionService` / `DNDModeAssertionDetails`
2. **换掉 CC bundle 加载**：只 dlopen `ReplayKit.framework` 拿 `RPScreenRecorder`，不把 ControlCenter 模块塞进 SpringBoard。
3. **全部加防护**：`objc_getClass` / `class_getInstanceMethod` / service / details 一律判空，hook 主体与初始化各包一层 `@try`，异常只打日志。
4. **单切片 arm64e**，构建时 `ldid -S` 重签（本地核对 17/17 页签名有效），带 `.roothidepatch` 软链让 AutoPatches 重定位 chained fixups。
5. 去掉 `rootless-compat` 预依赖；包内路径只有 `Library/...`，不写死 `/var/jb`。

## 行为对照

| 时机 | 动作 |
|---|---|
| 装载 | 主队列异步启动，最多轮询 40 次 × 0.5s 等 `RPScreenRecorder` 出现，命中后 hook `-[RPScreenRecorder setRecording:]` |
| 开录 `recording = YES` | 先调原实现 → 按 `activeModeIdentifier` → `activeModeIdentifiers.firstObject` → `activeModeAssertionMetadata` → `activeModeConfiguration.mode` 顺序取当前模式存下 → 对 default 模式取一条断言 |
| 停录 `recording = NO` | 先调原实现 → 若本插件取过断言则 `invalidateAllActiveModeAssertionsWithError:` → 录前模式非空且不是 default 时重新激活它 |

## 1.3.5 的代码优化

| 项 | 1.3.4 | 1.3.5 |
|---|---|---|
| SEL | 每次调用 `NSSelectorFromString`（字符串解析） | constructor 里一次性取好，热路径直接用 |
| 类查找 | 每次 `objc_getClass` + `NSString.UTF8String` | 首次解析成功后缓存（未加载的类不缓存，下轮还会重试） |
| hook 主体 | 只有 `@try` | 加 `@autoreleasepool`，异常只取 `reason`，减少临时对象与日志开销 |
| 状态机 | 无 | `gCycleActive` 记录录制周期：重复的开录信号不再覆盖已保存的录前模式（上游会把「工作」冲成 default 导致停录切不回去）；停录用完即清 `gPreviousMode`，避免异常 stop 事件误激活旧模式 |
| 打包 | 固定带 `.roothidepatch` | 按 `otool` 实测结果决定是否加软链 |

## 关于 .roothidepatch 软链

**不是所有包都必须，取决于二进制里有没有 chained fixups。**

- 有 `LC_DYLD_CHAINED_FIXUPS`（本包就有）：roothide 上必须有同名软链 `DNDMyRecordingFix.dylib.roothidepatch -> /usr/lib/DynamicPatches/AutoPatches.dylib`，否则 `__DATA` 指针不会被重定位，加载即崩。这正是上游 Senri 那个 `Senri_CN.dylib` 一进设置就崩的原因。
- 经典 bind 表（无 chained fixups）：软链完全不需要，rootful / rootless / roothide 通吃。
- 在 rootful / rootless 上，这个软链不会被任何进程读取（Substrate 只扫 `*.dylib`），等于不存在。

想彻底去掉软链只能让链接器产出经典 bind 表。实测 Xcode 26 的新链接器（ld-prime）对 iOS 13.4+ 默认强制 chained fixups，`-Wl,-no_fixup_chains` 被忽略，把 deployment target 降到 13.0 也无效；只剩换回旧 ld64 一条路，为一个几十字节的软链换链接器不划算，所以保持“有 chained fixups 就自动附带软链”的做法。

## 编译

需要 macOS + Xcode（iphoneos SDK）+ `ldid` + `dpkg`：

```bash
bash build.sh
# 产物 com.wkk.dndmyrecording_<version>_iphoneos-arm64e.deb
```

CI：`.github/workflows/build.yml`（macos-latest，`brew install ldid dpkg` → `bash build.sh` → 上传 artifact）。

## 安装

直接装本 deb。包标识仍是 `com.wkk.dndmyrecording`，Sileo 会当作 1.3.3 → 1.3.4 升级覆盖，不会和原包并存。
