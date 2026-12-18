# MuxPod（fred 的 fork）

在手机上通过 SSH 查看和控制服务器上 tmux 会话的 Android 客户端。

本仓库是 [moezakura/mux-pod](https://github.com/moezakura/mux-pod) 的 fork，在上游基础上加了简体中文、语音输入和更快的重连。上游的英文说明保留在 git 历史里（`git show 87a3d1c:README.md`），日文版见 [README.ja.md](README.ja.md)。

## 这个 fork 改了什么

1. **简体中文界面**：`lib/l10n/app_zh.arb` 翻译了全部 761 条文案。在"设置 → 显示 → 语言"里可选"简体中文"；选"跟随系统"且手机系统语言是中文时自动显示中文。
2. **终端输入框语音输入**：点终端底部的 Cmd 按钮，输入框右下角有麦克风图标。点一下说话，识别结果追加到已输入的文字后面，说完自动停止；识别期间手动改过输入框，识别结果不会覆盖；对话框关闭即停止监听。设备不支持或没给麦克风权限时，会提示改用输入法的麦克风。
3. **重连更快**：网络有任何变化（VPN 上下线、Wi-Fi 切移动网络）时，正在重连就立即重试；切回前台且已断开时立即重连；退避上限从 60 秒降到 30 秒，拨号超时从 30 秒降到 10 秒。断线后自动重连不限次数。

## 安装

- 从 [Releases](https://github.com/fox007xp/mux-pod-fred/releases) 页面下载 APK。
- 安装包用本 fork 自己的密钥签名，和官方版签名不同，安装前要先卸载官方版。
- 小米手机后台保活：给 MuxPod 开"自启动"、省电策略设"无限制"、在最近任务里给它上锁。

## 用法

1. 在"服务器"页点加号，填主机、端口、用户名，认证方式选密码或私钥，保存。
2. 点开服务器卡片，能看到这台机器上所有 tmux 会话，点哪个进哪个。手机上看到的是会话的当前画面，和电脑上挂的是同一个。
3. 语音：进终端后点底部 Cmd 按钮，再点输入框右下角的麦克风。
4. 看历史输出：点终端右上角的齿轮，切到"选择模式"再拖动；"滚动发送模式"是把滚轮发给程序本身；也可以按 PgUp / PgDn。

## 从源码构建

用 Flutter 3.44.9，这是上游 CI 固定的版本；3.50.3 下未改动的测试就会失败。

```bash
flutter pub get
flutter build apk --release --dart-define=UPDATE_REPO=fox007xp/mux-pod-fred
```

`UPDATE_REPO` 让 App 内更新只检查本仓库的 Releases。release 构建需要 `android/key.properties` 和对应的 keystore，这两个文件都在 `.gitignore` 里。

## 验证情况

- `flutter analyze` 无问题。
- `flutter test`：2625 个通过。3 个失败是上游遗留的复现用例（依赖 `/tmp/bugfix-repro-key`），未改动的上游代码同样失败。
- 在 Android 16 模拟器上端到端验证过中文界面、SSH 会话列表、麦克风按钮、权限弹窗和进入监听状态；之后的修复由单元测试和 widget 测试覆盖。

## 已知限制

- 语音识别用的是手机系统的语音识别服务，国行手机可能没有，这时用输入法的麦克风。
- 识别语言跟随手机系统语言，没有做应用内选择。
- 真机上的识别效果和重连耗时没有充分验证。

## 许可证

Apache License 2.0，和上游一致，见 [LICENSE](LICENSE)。
