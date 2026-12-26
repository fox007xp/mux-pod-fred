#!/bin/bash
#
# 将 GitHub Actions self-hosted runner 作为 LaunchDaemon 常驻运行
#
#   目标主机 : 192.168.10.2 (moxs-Mac-mini.local)
#   运行用户 : muxpod-ci（由 LaunchDaemon 的 UserName 指定）
#   执行方法   : sudo bash install-runner-daemon.sh
#
# 使用 LaunchDaemon 而不是 LaunchAgent 的理由：
#   LaunchAgent 需要 GUI 登录会话，不适合无头运行或
#   无法在重启后自动恢复。而 LaunchDaemon + UserName + SessionCreate
#   无需登录即可常驻，通过 SessionCreate 可创建安全会话
#   得以创建，因此 codesign / keychain 操作也能正常执行。
#
set -euo pipefail

CI_USER="muxpod-ci"
CI_HOME="/Users/${CI_USER}"
RUNNER_ROOT="${CI_HOME}/actions-runner"
SVC_NAME="com.muxpod.actions-runner"
PLIST="/Library/LaunchDaemons/${SVC_NAME}.plist"
LOG_DIR="${CI_HOME}/Library/Logs/${SVC_NAME}"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "ERROR: 请以 root 身份运行:  sudo bash $0" >&2
  exit 1
fi

# --- 前提确认 -------------------------------------------------------------
if ! dscl . -read "/Users/${CI_USER}" >/dev/null 2>&1; then
  echo "ERROR: 用户 ${CI_USER} 不存在，请先运行 create-muxpod-ci-user.sh。" >&2
  exit 1
fi
for f in "${RUNNER_ROOT}/bin/runsvc.sh" "${RUNNER_ROOT}/.runner" "${RUNNER_ROOT}/.credentials"; do
  if [[ ! -e "$f" ]]; then
    echo "ERROR: 找不到 ${f}，runner 尚未完成配置。" >&2
    exit 1
  fi
done

# --- 停止已有服务 -------------------------------------------------------
if launchctl print "system/${SVC_NAME}" >/dev/null 2>&1; then
  echo "== 正在停止现有的 ${SVC_NAME} =="
  launchctl bootout "system/${SVC_NAME}" || true
fi

# --- 日志目录 -----------------------------------------------------------
install -d -o "${CI_USER}" -g staff -m 755 "${LOG_DIR}"

# --- plist 生成 -----------------------------------------------------------
# PATH 由 runsvc.sh 从 ${RUNNER_ROOT}/.path 读取，
# 作为 .path 缺失时的保险，在此处也进行设置。
# LANG 必须设置，因为 fastlane / CocoaPods 要求 UTF-8 locale。
echo "== 正在创建 ${PLIST} =="
cat > "${PLIST}" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
  <dict>
    <key>Label</key>
    <string>${SVC_NAME}</string>

    <key>ProgramArguments</key>
    <array>
      <string>${RUNNER_ROOT}/bin/runsvc.sh</string>
    </array>

    <key>UserName</key>
    <string>${CI_USER}</string>

    <key>WorkingDirectory</key>
    <string>${RUNNER_ROOT}</string>

    <key>RunAtLoad</key>
    <true/>

    <key>KeepAlive</key>
    <true/>

    <!-- 使其创建安全会话（keychain / codesign 操作需要） -->
    <key>SessionCreate</key>
    <true/>

    <key>ProcessType</key>
    <string>Interactive</string>

    <key>StandardOutPath</key>
    <string>${LOG_DIR}/stdout.log</string>
    <key>StandardErrorPath</key>
    <string>${LOG_DIR}/stderr.log</string>

    <key>EnvironmentVariables</key>
    <dict>
      <key>ACTIONS_RUNNER_SVC</key>
      <string>1</string>
      <key>HOME</key>
      <string>${CI_HOME}</string>
      <key>USER</key>
      <string>${CI_USER}</string>
      <key>LANG</key>
      <string>en_US.UTF-8</string>
      <key>LC_ALL</key>
      <string>en_US.UTF-8</string>
      <key>PATH</key>
      <string>${CI_HOME}/.local/share/mise/shims:${CI_HOME}/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    </dict>
  </dict>
</plist>
PLIST_EOF

chown root:wheel "${PLIST}"
chmod 644 "${PLIST}"
plutil -lint "${PLIST}"

# --- 启动 -----------------------------------------------------------------
echo "== 正在启动服务 =="
launchctl bootstrap system "${PLIST}"
launchctl enable "system/${SVC_NAME}"
launchctl kickstart -p "system/${SVC_NAME}" || true

# --- 验证 -----------------------------------------------------------------
echo
echo "===== 验证结果 ====="
sleep 5
launchctl print "system/${SVC_NAME}" 2>/dev/null | grep -E "^\s+(state|pid|last exit code) " || \
  echo "警告: 无法获取服务信息"

echo
echo "-- 近期日志 --"
tail -n 20 "${LOG_DIR}/stdout.log" 2>/dev/null || echo "(stdout.log 尚不存在)"
tail -n 20 "${LOG_DIR}/stderr.log" 2>/dev/null || echo "(stderr.log 尚不存在)"

echo
echo "===== 完了 ====="
echo "GitHub 上该 runner 显示为 Idle 即表示成功:"
echo "  https://github.com/moezakura/mux-pod/settings/actions/runners"
echo
echo "操作命令:"
echo "  停止 : sudo launchctl bootout system/${SVC_NAME}"
echo "  启动 : sudo launchctl bootstrap system ${PLIST}"
echo "  日志 : tail -f ${LOG_DIR}/stdout.log"
