## Kindle 蓝牙连接向导 - KOReader 插件

[English](README_EN.md)

这是一个独立 KOReader 插件，用于把 Kindle 连接经典蓝牙 HID 设备（手柄、遥控器、键盘）的底层准备和配对流程做成菜单操作。

它和 `kindlebtcontroller.koplugin` 分工不同：

- `kindlebtsetup.koplugin`：系统准备、扫描、配对、发现输入设备、一键回滚。
- `kindlebtcontroller.koplugin`：读取 `/dev/input/eventX` 并把按键映射成 KOReader 动作。

### 重要风险说明

此插件会在用户确认后修改 Kindle 系统文件：

- `/usr/local/bin/dev_is_keyboard.sh`
- `/etc/udev/rules.d/99-bt-keyboard.rules`
- `/usr/bin/dmcc.sh`
- `/mnt/us/DISABLE_CORE_DUMP`
- `/mnt/us/DISABLE_CORE_DUMP_ALERT`

执行前会创建事务备份，并提供「一键回滚」。未知或未验证 Kindle 型号会要求二次确认。请不要在已知不兼容的旧 Kindle 上执行系统准备。

### 功能

- 环境检查：显示 Kindle 状态、蓝牙状态、系统文件状态和最近备份。
- 一键系统准备：写入蓝牙 HID 所需 udev 规则和辅助脚本。
- 设备连接：优先读取 Kindle 已配对设备，并查找对应 `/dev/input/eventX`。
- 蓝牙扫描：作为辅助入口，尝试 `ace_bt_cli` 的 `classic scan` 并合并到设备连接页。
- 手动 MAC 兜底：扫描不到 HID 设备时，仍可输入 MAC 配对。
- 写入控制器插件：确认后更新 `settings/kindlebtcontroller.lua` 的 `device_path`，保留按键映射。
- 一键回滚：还原系统文件、删除本插件创建的 CoreDump 标记、恢复旧 `device_path`。

### 限制

- 只面向经典 BR/EDR 蓝牙 HID。v1 不支持 BLE HID。
- Kindle 的 `classic scan` 可能过滤非音频 HID 设备，所以扫描结果为空不代表设备不可配对。
- 需要 PIN 或设备端确认的设备，插件只显示 `ace_bt_cli` 输出，不强行模拟认证。
- 插件不会删除 Kindle 已配对蓝牙设备记录，避免误删耳机等已有设备。

### 安装

复制插件目录到 KOReader 插件目录：

```sh
cp -r plugin/kindlebtsetup.koplugin /mnt/us/koreader/plugins/
```

重启 KOReader 后，在工具菜单中打开「蓝牙连接向导」。

### 推荐流程

1. 打开「环境检查」确认设备状态。
2. 执行「一键系统准备」。
3. 先在 Kindle 蓝牙设置中配对设备，或使用插件的「扫描蓝牙设备 / 手动输入 MAC 配对」。
4. 打开「设备连接」，刷新设备列表。
5. 如果设备显示「可用」，点击它并把输入设备路径写入控制器插件。
6. 如果设备显示「已配对，未发现输入设备」，打开蓝牙设备、等待连接后刷新。
7. 打开 `kindlebtcontroller.koplugin` 的按键检测或按键配置完成映射。

### 备份与回滚

每次系统准备都会创建：

```text
/mnt/us/kindlebtsetup-backups/<timestamp>/manifest.lua
/mnt/us/kindlebtsetup-backups/latest
```

「一键回滚」会读取最近备份：

- 原文件存在：恢复备份内容。
- 原文件不存在：删除本插件创建的文件。
- CoreDump 标记：只删除本插件创建的标记，原本存在的标记保留。
- 控制器设置：恢复执行系统准备前的 `device_path`。
- 已配对蓝牙设备：不会删除。

### 调试

插件会展示 `ace_bt_cli` 原始输出。KOReader 日志中可搜索：

```text
Kindle BT Setup
```

如果扫描不到设备，请优先确认：

- 设备是经典蓝牙 HID，不是 BLE-only。
- 设备处于配对模式。
- 设备没有被手机、电脑或其他主机占用。
- MAC 地址正确。
