# DNDMyRecording

DNDMyRecording：录屏时自动开勿扰，停止后撤销并切回原专注模式（thin arm64e / RootHide）

## 基本信息

- 包名：`com.wkk.dndmyrecording`
- 当前版本：`1.3.10`
- 架构：`iphoneos-arm64e`
- 依赖：`mobilesubstrate, firmware (>= 14.0)`
- 构建：GitHub Actions，Intel 免 brew（macos-15-intel）

## 详细说明

录屏时自动开勿扰，停止后撤销勿扰并切回录屏前的专注模式。原包在 Dopamine / roothide 上装完直接安全模式，这个版本按原二进制逐指令还原后重编译，源码按职责拆成四层。

## 原包为什么安全模式

| 检查 | 原包 `com.wkk.dndmyrecording_1.3` |
|---|---|
| Mach-O | fat，两个**完全重复的 arm64e 切片**（subtype `0x0` + `0x2`），169,888 B 里约 100 KB 是冗余 |
| 代码签名 | `codeLimit` 内 **18/18 页哈希对不上**（sha256 / sha1 都不匹配）→ 改包后没重签 |
| 依赖声明 | `Pre-Depends: rootless-compat (>= 0.9)`，roothide 上无对应包 |
| 加载方式 | 在 SpringBoard 里直接 `-load` ControlCenter 的 `ReplayKitModule.bundle` |

签名失效是致命项：注入链在 dlopen 阶段就判非法，SpringBoard 被杀，随后进安全模式。

## 源码结构

```
DNDConstants.h/.m      固定字符串（客户端标识、断言标识、默认模式、重试参数）
DNDRuntime.h/.m        运行时层：SEL 表、消息发送、类缓存、服务获取
DNDNotDisturb.h/.m     勿扰服务层：读当前模式 / 取断言 / 撤断言 / 恢复模式
DNDRecordingHook.h/.m  录制状态层：setRecording: hook、录制周期状态机、装载重试
DNDEntry.m             入口：初始化 SEL、dlopen ReplayKit、主队列排队装 hook
```

分层原则：下层不知道上层的存在。`DNDRuntime` 只解决“怎么调”，`DNDNotDisturb` 只解决“调什么”，`DNDRecordingHook` 只解决“什么时候调”，`DNDEntry` 只做装配。

## 行为对照（与上游一致）

| 时机 | 动作 |
|---|---|
| 装载 | 主队列异步启动，最多 40 次 × 0.5s 等 `RPScreenRecorder` 出现，命中后 hook `-[RPScreenRecorder setRecording:]` |
| 开录 | 先调原实现 → 按 `activeModeIdentifier` → `activeModeIdentifiers.firstObject` → `activeModeAssertionMetadata` → `activeModeConfiguration.mode` 取当前模式存下 → 对 default 模式取一条断言 |
| 停录 | 先调原实现 → 若本插件取过断言则撤销 → 录前模式非空且非 default 时重新激活 |

字符串与上游逐字一致：客户端标识 `com.apple.donotdisturb.control-center.module`、断言标识 `com.apple.control-center.manual-toggle`、默认模式 `com.apple.donotdisturb.mode.default`。

## 相比上游的改动

1. 不 load ControlCenter 的 `ReplayKitModule.bundle`，改为 dlopen `ReplayKit.framework`，只取 `RPScreenRecorder`，不把 CC 模块塞进 SpringBoard。
2. SEL 在 constructor 里一次性取好，类解析成功后缓存，热路径零字符串解析。
3. service / class / method 一律判空，hook 主体加 `@autoreleasepool` 与 `@try`，异常只打日志。
4. 录制周期状态机：重复的开录信号不再覆盖已保存的录前模式（上游会把「工作」等模式冲成 default，停录后切不回去）。
5. 单切片 arm64e + 构建时 ldid 重签。

## 1.3.7 的性能取舍

| 项 | 1.3.6 | 1.3.7 |
|---|---|---|
| 执行线程 | 在 `setRecording:` 的调用线程上同步做 XPC（查询状态、取断言、撤断言） | 全部推到串行工作队列，录制路径只调原实现后立即返回，不等 XPC |
| 顺序保证 | —— | 串行队列天然按事件顺序处理“开录 → 停录” |
| 状态变量 | 多线程读写 | 只在工作队列内读写，无需加锁 |
| 冗余调用 | 录屏前已在勿扰也照样取断言、停录再撤 | 录前已是 default 直接跳过，省掉 2 次 XPC，也不会误撤用户自己开的勿扰 |
| 体积 | `-O2` | `-Os` |

工作队列是 utility QoS 的 `DISPATCH_QUEUE_SERIAL`，勿扰读写延迟几十毫秒不影响观感，但不会再卡 SpringBoard 的录制路径。

## 1.3.8 的清理项

行为与 1.3.7 完全等价，只做静态清理，不改钩子集合、不改匹配规则：

| 项 | 改动 |
|---|---|
| 最低系统版本 | `build.sh` 编译下限对齐 control 的 `firmware (>= 14.0)`（原为 13.0） |
| 死符号 | 删除全包未调用的 `DNDRecordingHookInstalled()` 导出函数 |
| 发布版探针 | 异常分支日志探针已移除（上一提交），私有调用异常静默吞掉、不逃逸进 hook 生命周期 |

## 关于 .roothidepatch 软链

这个包**不需要**，因为它是经典 bind 表（`LC_DYLD_INFO_ONLY`，无 `LC_DYLD_CHAINED_FIXUPS`），`__DATA` 指针由 dyld 正常绑定，rootful / rootless / roothide 通吃。

规则本身没变：**软链是否必须，只看二进制有没有 chained fixups**。带 chained fixups 就必须有同名软链 `xxx.dylib.roothidepatch -> /usr/lib/DynamicPatches/AutoPatches.dylib`，否则 roothide 不触发 AutoPatches 重定位，加载即崩；不带则完全不需要，rootful/rootless 上更是没人读它。

要产出经典 bind 表只能靠旧链接器：Xcode 26 的新链接器 ld-prime 对 iOS 13.4+ 默认强制 chained fixups，`-no_fixup_chains` 与调低 deployment target 都无效。`build.sh` 的取舍是优先 `-Wl,-ld_classic`，失败自动回退默认链接器；`otool` 实测有 chained fixups 才补软链。

## 编译

需要 macOS + Xcode（iphoneos SDK）+ `ldid` + `dpkg`：

```bash
bash build.sh
# 产物 com.wkk.dndmyrecording_<version>_iphoneos-arm64e.deb
```

CI：`.github/workflows/build.yml`（macos-latest，`brew install ldid dpkg` → `bash build.sh` → 上传 artifact）。

## 安装

直接装本 deb。包标识仍是 `com.wkk.dndmyrecording`，Sileo 会当作 1.3.x → 1.3.7 升级覆盖，不会和原包并存。
