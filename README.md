# ASUS Control macOS（个人修改版）

Fork 自 [ixboss/asus-control-macos](https://github.com/ixboss/asus-control-macos)，仅做个人机型（**ASUS TUF A15 FA507UV**）自用修改：

- 界面简体中文化与 `FA507UV` 硬件识别适配
- 修复通知死循环、IOKit 写入冷却撞车（`0xE00002D5`）及滑动防抖
- 增加智能自动调节模式（联动功耗墙、超静音风扇曲线、刷新率、NullMoth GPU Boost 与低功耗开关）
- 状态栏与控制台实时监控（CPU / RTX 4060 / 内存 / 网速 / 充放电功率 W / Top 5 进程，电量与系统同步）
- 适配 `ITE5570` HID LampArray 键盘灯效/亮度调节、`Fn` 亮度快捷键（`0xC4`/`0xC5`）及锁屏自动熄灭键盘灯
- 支持登录静默后台自启动（`--background`）、系统级登录前充电上限预保护（`LaunchDaemon`）与定制极简应用图标

基于原仓库 `BSD-3-Clause-Clear` 协议，详见 [LICENSE](LICENSE)。
