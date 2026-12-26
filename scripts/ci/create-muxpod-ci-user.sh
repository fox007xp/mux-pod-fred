#!/bin/bash
#
# MuxPod CI 专用账户创建脚本
#
#   目标主机 : 192.168.10.2 (moxs-Mac-mini.local / macOS 15.6 / arm64)
#   创建用户 : muxpod-ci（标准用户 = 无管理员权限）
#   执行方法   : sudo bash create-muxpod-ci-user.sh
#
# 本脚本执行的操作：
#   1. 创建标准用户 muxpod-ci（UID 自动分配空闲值）
#   2. 将 muxpod-ci 加入 SSH 服务 ACL (com.apple.access_ssh)
#      ※ 此 Mac 的 SSH 仅限 admin 组使用，因此
#         否则标准用户无法通过 SSH 登录
#   3. 将工作用公钥放入 ~/.ssh/authorized_keys
#   4. 校验配置内容并显示结果
#
# 本脚本不做的事（无需 sudo，稍后通过 SSH 执行）：
#   - 安装 Flutter / CocoaPods / fastlane / GitHub Actions runner
#
set -euo pipefail

USERNAME="muxpod-ci"
FULLNAME="MuxPod CI"
HOMEDIR="/Users/${USERNAME}"
USERSHELL="/bin/zsh"
AUTHORIZED_KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAlbh2rEGIDVygR+y+/umdcv3y4ZXEK3zbL1aD8wZhHq mox@asu-win"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "ERROR: 请以 root 身份运行:  sudo bash $0" >&2
  exit 1
fi

if dscl . -read "/Users/${USERNAME}" >/dev/null 2>&1; then
  echo "ERROR: 用户 ${USERNAME} 已存在，中止执行。" >&2
  echo "       如需重新创建，请先删除已有用户:" >&2
  echo "       sudo sysadminctl -deleteUser ${USERNAME}" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 1. 输入密码
#    sysadminctl 必须提供密码。CI 场景虽然不做交互登录，
#    创建账户时需要密码，因此提示用户输入。
# ---------------------------------------------------------------------------
echo "== 正在设置 ${USERNAME} 的登录密码 =="
read -r -s -p "密码: " CI_PASSWORD; echo
read -r -s -p "密码（确认）: " CI_PASSWORD_CONFIRM; echo
if [[ "${CI_PASSWORD}" != "${CI_PASSWORD_CONFIRM}" ]]; then
  echo "ERROR: 两次输入的密码不一致。" >&2
  exit 1
fi
if [[ -z "${CI_PASSWORD}" ]]; then
  echo "ERROR: 不能设置空密码。" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 2. 创建标准用户
#    不加 -admin 参数即为标准用户
# ---------------------------------------------------------------------------
echo "== 正在创建用户 ${USERNAME} =="
sysadminctl -addUser "${USERNAME}" \
  -fullName "${FULLNAME}" \
  -password "${CI_PASSWORD}" \
  -home "${HOMEDIR}" \
  -shell "${USERSHELL}"

# sysadminctl 失败时也可能返回退出码 0，因此需检查账号是否真实存在
if ! dscl . -read "/Users/${USERNAME}" NFSHomeDirectory >/dev/null 2>&1; then
  echo "ERROR: 创建用户失败。" >&2
  exit 1
fi

# 家目录可能在首次登录时才创建，因此这里显式创建
if [[ ! -d "${HOMEDIR}" ]]; then
  echo "== 正在创建主目录 =="
  createhomedir -c -u "${USERNAME}" >/dev/null
fi

# ---------------------------------------------------------------------------
# 3. 添加到 SSH 服务 ACL
#    此 Mac 的 com.apple.access_ssh 仅允许 admin 组。
#    muxpod-ci 是标准用户，需要单独授予许可。
# ---------------------------------------------------------------------------
echo "== 正在授予 SSH 访问权限 (com.apple.access_ssh) =="
dseditgroup -o edit -a "${USERNAME}" -t user com.apple.access_ssh

# ---------------------------------------------------------------------------
# 4. authorized_keys 配置
# ---------------------------------------------------------------------------
echo "== 正在部署 SSH 公钥 =="
install -d -m 700 -o "${USERNAME}" -g staff "${HOMEDIR}/.ssh"
printf '%s\n' "${AUTHORIZED_KEY}" > "${HOMEDIR}/.ssh/authorized_keys"
chown "${USERNAME}":staff "${HOMEDIR}/.ssh/authorized_keys"
chmod 600 "${HOMEDIR}/.ssh/authorized_keys"

# ---------------------------------------------------------------------------
# 5. 验证
# ---------------------------------------------------------------------------
echo
echo "===== 验证结果 ====="
echo "-- 用户属性 --"
dscl . -read "/Users/${USERNAME}" UniqueID NFSHomeDirectory UserShell RealName

echo "-- 不在管理员组中（不在即为正常）--"
if dseditgroup -o checkmember -m "${USERNAME}" admin | grep -q "^yes"; then
  echo "警告: ${USERNAME} 属于 admin 组（不符合预期）"
else
  echo "OK: ${USERNAME} 是标准用户"
fi

echo "-- SSH 访问 ACL --"
if dseditgroup -o checkmember -m "${USERNAME}" com.apple.access_ssh | grep -q "^yes"; then
  echo "OK: 已允许 SSH 登录"
else
  echo "警告: 添加到 SSH ACL 失败"
fi

echo "-- 主目录 --"
ls -ld "${HOMEDIR}" "${HOMEDIR}/.ssh" "${HOMEDIR}/.ssh/authorized_keys"

echo
echo "===== 完了 ====="
echo "可用以下命令测试连通性（在操作机上执行）:"
echo "  ssh ${USERNAME}@192.168.10.2 'whoami; sw_vers -productVersion'"
