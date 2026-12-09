# ASUS Control macOS（个人修改汉化版）

基于开源项目 [ixboss/asus-control-macos](https://github.com/ixboss/asus-control-macos)（`v0.4.0`）的个人自用仓库，适配 **ASUS TUF A15 (FA507UV / Ryzen 7 8845H + RTX 4060)** 黑苹果（macOS x86_64）。

## 主要改动

- **全界面汉化**：菜单栏弹窗、控制台 6 个面板、状态提示栏及部分硬件文案已改为简体中文。
- **修复死循环与卡死**：
  - `SettingsStore` 改为仅在配置实际变化时发广播并过滤本进程事件，`asusctld` 避免重入覆写与重复电源日志；
  - `AsusBridgeClient` 复用 `IOUserClient` 连接，恢复内核端 `100 ms` 写入限流；
  - `AppViewModel` 将 IOKit/ACPI 读写移至后台串行队列，给滑块与调色盘增加防抖。
- **本机硬件适配**：补充识别 `FA507UV`、AMD CPU 拓扑以及 RTX 4060（`10DE:28E0`）等非 `FX707ZM` 硬件。
- **智能自动调节模式（Smart Mode）**：
  - 依据插电/电池状态、前台重载/游戏应用、CPU 持续负载与封装温度自动在「电池静音省电 / 插电轻载静音 / 插电重载加速 / 高温降功保护」之间切换；
  - 支持动态下发 `Silent`/`Balanced` 温控档与 `PL1/PL2` 功耗墙、CoreGraphics 自动切换内屏 `60Hz / 144Hz`、电池自动熄灭键盘背光并恢复，以及可选通过受限 `sudoers` 授权联动 NullMoth `GPU Boost` 与 `pmset` 低电量模式；
  - 新增 `asusctl smart <status|on|off|authorize|refresh <ac144|auto|manual>>` 终端控制命令。

## 组件说明

- `ASUSControl.app`：图形界面与菜单栏控制端（含内置 `asusctl` / `asusctld` / `asusctl-diag`）
- `AsusBridge.kext`：OpenCore / `/Library/Extensions` 使用的 ACPI/WMI 桥接驱动（`ATKD.WMNB`）
- `~/.config/asus-control/settings.json`：配置文件（充电上限、性能模式、风扇曲线、RGB 等）

## 本地编译与更新

仅更新 App / 守护进程（无需重启）：

```zsh
swift build -c release --disable-sandbox
```

将 `.build/release/` 中的 `ASUSControlApp`、`asusctl`、`asusctld`、`asusctl-diag` 打包进 `/Applications/ASUSControl.app/Contents/MacOS/` 并重新签名：

```zsh
codesign --force --deep --sign - /Applications/ASUSControl.app
launchctl bootout gui/$(id -u)/org.asuscontrol.daemon 2>/dev/null || true
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/org.asuscontrol.daemon.plist
```

常用终端命令：

```zsh
/Applications/ASUSControl.app/Contents/MacOS/asusctl status
/Applications/ASUSControl.app/Contents/MacOS/asusctl-diag
```

若需要从上游拉取更新：`git fetch upstream`。

## 许可

沿用原仓库 BSD-3-Clause-Clear 协议，详见 [LICENSE](LICENSE)。
