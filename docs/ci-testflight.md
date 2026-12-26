# TestFlight 自动部署

> 说明：fork 已关闭 `testflight.yml` 的 tag push 自动触发，现在仅保留 `workflow_dispatch` 手动触发。下图为原自动部署流程示意。

在手动触发（或原 tag push 流程）`testflight.yml` 时，会在 self-hosted runner 上构建带签名的 IPA 并上传到 TestFlight。

## 整体结构

```
git tag v0.2.2 && git push origin v0.2.2
        │
        ▼
.github/workflows/testflight.yml
        │  runs-on: [self-hosted, macOS, ARM64, muxpod]
        ▼
192.168.10.2 (moxs-Mac-mini) / 用户 muxpod-ci
        │
        ├─ fastlane match  ──> git@github.com:moezakura/muxpod-certificates
        │                      （AES 加密的证书与描述文件）
        ├─ flutter build ios --config-only
        ├─ fastlane gym    ──> MuxPod.ipa（手动签名）
        └─ fastlane pilot  ──> App Store Connect / TestFlight
```

## 构建机

| 项目 | 值 |
|---|---|
| 主机 | `192.168.10.2` (moxs-Mac-mini.local) |
| OS | macOS 15.6 / Apple Silicon |
| 运行用户 | `muxpod-ci`（标准用户，无管理员权限） |
| Xcode | 26.1.1 |
| Flutter | 3.44.9（mise 管理） |
| Ruby | 3.3.12（mise 管理） |
| fastlane / CocoaPods | 2.237.0 / 1.17.0 |
| runner | `muxpod-mac-mini` / labels `self-hosted,macOS,ARM64,xcode,muxpod` |

所有工具都安装在 `muxpod-ci` 的家目录下，CI 执行不需要 sudo。

### 注意事项

- **Flutter 版本指定**：仓库的 `.mise.toml` 指定了 `flutter = "3.44.9-stable"`，这是面向旧版 mise（asdf 插件方式）的写法。构建机的 mise 2026.7.x 在据此拼接下载 URL 时会把 `-stable` 重复拼两次，导致 404：

  ```
  flutter_macos_arm64_3.44.9-stable-stable.zip  ← 不存在
  ```

  由于本地开发环境（mise 2024.9.x）使用当前写法可以正常工作，因此不修改 `.mise.toml`，而是在 workflow 中用 `MISE_FLUTTER_VERSION: '3.44.9'` 仅在 CI 侧覆盖。环境变量优先级高于配置文件。

  将来本地 mise 升级后，可以把 `.mise.toml` 改为 `3.44.9` 并删掉这个覆盖。
- **libyaml**：macOS 没有 libyaml 头文件，直接构建 mise 的 Ruby 不会包含 psych。构建机自行编译了 libyaml 0.2.5 到 `~/.local`，并通过 `RUBY_CONFIGURE_OPTS=--with-libyaml-dir=$HOME/.local` 解决。
- **Locale**：fastlane 和 CocoaPods 要求 UTF-8 locale。workflow 和 LaunchDaemon 中都设置了 `LANG=en_US.UTF-8`。

## runner 常驻

runner 以 **LaunchDaemon**（而非 LaunchAgent）常驻运行。LaunchAgent 需要 GUI 登录会话，无法在无头运行或重启后自动恢复。通过 `UserName` 让进程以 `muxpod-ci` 运行，并通过 `SessionCreate` 建立 codesign / keychain 操作所需的安全会话。

```bash
# 查看状态
sudo launchctl print system/com.muxpod.actions-runner | grep -E 'state|pid'

# 查看日志
tail -f /Users/muxpod-ci/Library/Logs/com.muxpod.actions-runner/stdout.log

# 停止 / 启动
sudo launchctl bootout   system/com.muxpod.actions-runner
sudo launchctl bootstrap system /Library/LaunchDaemons/com.muxpod.actions-runner.plist
```

## 签名

使用 `fastlane match` 管理。证书私钥与描述文件使用 `MATCH_PASSWORD` 进行 AES 加密后，保存在私有仓库 `moezakura/muxpod-certificates` 中。

构建机通过 SSH deploy key（`~/.ssh/match_deploy_key`，写权限）访问该仓库，因此无需在 GitHub Secrets 中放置 PAT。

CI 每次执行都会创建一次性 keychain，导入证书后再构建，结束时删除（因为登录 keychain 未解锁）。

`ios/Runner.xcodeproj` 在仓库中保持自动签名设置。手动签名配置由 `update_code_signing_settings` **仅写入 Runner target 的 Release 配置**。CI 每次重新 checkout，因此对 pbxproj 的写入不会残留。

### 为什么不用 xcargs

`xcodebuild` 的命令行参数会应用到所有 target。如果通过它传 `PROVISIONING_PROFILE_SPECIFIER`，不接受描述文件的 Pods framework target 会批量失败：

```
error: Pods-Runner does not support provisioning profiles, but provisioning
profile match AppStore si.mox.mux-pod has been manually specified.
```

### 为什么写两次 CODE_SIGN_IDENTITY

项目级配置中有 `"CODE_SIGN_IDENTITY[sdk=iphoneos*]" = "iPhone Developer"`，只写不带条件的裸键无法覆盖这个条件指定，仍会去查找开发用证书：

```
error: No signing certificate "iOS Development" found:
No "iOS Development" signing certificate matching team ID "MUBKJR7U7A"
with a private key was found. (in target 'Runner' from project 'Runner')
```

因此调用两次 `update_code_signing_settings`，分别以 `sdk: nil` 和 `sdk: "iphoneos*"` 写入两种形式。

证书名称使用 match 写入的环境变量 `sigh_<bundle-id>_appstore_certificate-name`。

## GitHub Secrets

| Secret | 内容 |
|---|---|
| `ASC_ISSUER_ID` | App Store Connect API 的 Issuer ID |
| `ASC_KEY_ID` | API 密钥 ID |
| `ASC_KEY_P8_BASE64` | `.p8` 文件的 base64 编码 |
| `MATCH_PASSWORD` | match 的加密口令 |

ASC API 密钥权限需要 **Admin**。`App Manager` 权限无法调用 match 创建证书的 API。

在 macOS 上将 `.p8` 做 base64 编码（不能使用 `-w0`）：

```bash
base64 -i AuthKey_XXXXXXXXXX.p8 | tr -d '\n' | gh secret set ASC_KEY_P8_BASE64 -R moezakura/mux-pod
```

## 版本号与构建号

从标签 `vX.Y.Z[-suffix]` 计算：

```
build_name   = 去掉标签的 v 前缀和 -suffix 后的 X.Y.Z
build_number = GitHub Actions 的 run_number（全仓库单调递增的序号）
```

- 提交给 Apple 的版本（CFBundleShortVersionString）始终是 `X.Y.Z`。预发布标签的 `-suffix`（如 `v0.7.0-pre1` 的 `-pre1`）会被去掉。
- 预发布与正式版通过构建号（run_number）区分。因为构建号不重复，相同 `0.7.0` 的不同构建可以在 TestFlight 上共存。

例：标签 `v0.7.0-pre1` / run_number `350` → build_name `0.7.0` / build_number `350`。

## 手动执行

支持 `workflow_dispatch`。省略 `version` 时使用 `pubspec.yaml` 中的值。指定预发布格式的 `version`（例如 `0.8.0-rc1`）时也会去掉 `-suffix`。

```bash
gh workflow run testflight.yml -R moezakura/mux-pod -f version=0.2.2
```

## 机器重建

```bash
# 1. 创建 CI 专用账号（在 Mac mini 上以 root 执行）
sudo bash scripts/ci/create-muxpod-ci-user.sh

# 2. 工具链（以 muxpod-ci 执行）
curl -fsSL https://mise.run | sh
export PATH=$HOME/.local/bin:$PATH
mise use -g flutter@3.44.9

#    必须先准备好 libyaml，否则 Ruby 构建不会包含 psych
curl -fsSL -o yaml.tar.gz https://github.com/yaml/libyaml/releases/download/0.2.5/yaml-0.2.5.tar.gz
tar xzf yaml.tar.gz && cd yaml-0.2.5
./configure --prefix=$HOME/.local && make -j8 && make install && cd ..
RUBY_CONFIGURE_OPTS="--with-libyaml-dir=$HOME/.local" mise use -g ruby@3.3

export PATH=$HOME/.local/share/mise/shims:$PATH
gem install --no-document fastlane cocoapods

# 3. 获取并注册 runner
mkdir -p ~/actions-runner && cd ~/actions-runner
curl -fsSL -o runner.tar.gz \
  https://github.com/actions/runner/releases/download/v2.336.0/actions-runner-osx-arm64-2.336.0.tar.gz
tar xzf runner.tar.gz && rm runner.tar.gz
./config.sh --url https://github.com/moezakura/mux-pod \
  --token "$(gh api -X POST repos/moezakura/mux-pod/actions/runners/registration-token --jq .token)" \
  --name muxpod-mac-mini --labels self-hosted,macOS,ARM64,xcode,muxpod \
  --work _work --unattended --replace

#    设置 runsvc.sh 读取的 PATH
printf '%s\n' "$HOME/.local/share/mise/shims:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
  > ~/actions-runner/.path

# 4. match 用 deploy key
ssh-keygen -t ed25519 -N "" -C "muxpod-ci@mac-mini match" -f ~/.ssh/match_deploy_key
#    将输出的公钥以 write 权限注册到 muxpod-certificates 的 Deploy keys，
#    并在 ~/.ssh/config 中让 github.com 使用该密钥

# 5. 作为 LaunchDaemon 常驻（在 Mac mini 上以 root 执行）
sudo bash scripts/ci/install-runner-daemon.sh
```
