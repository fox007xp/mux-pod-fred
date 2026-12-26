#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

cd "$PROJECT_DIR"

echo "=== MuxPod 图标生成 ==="

# Step 1: SVG → PNG 转换（前景层）
echo "[1/3] 生成前景 PNG..."
rsvg-convert -w 1024 -h 1024 \
  assets/icon/icon-foreground.svg \
  -o assets/icon/icon-foreground.png

# Step 2: 生成完整图标 PNG（带背景）
echo "[2/3] 生成完整图标 PNG..."
rsvg-convert -w 1024 -h 1024 \
  docs/logo/logo.svg \
  -o assets/icon/icon.png

# Step 3: 执行 flutter_launcher_icons
echo "[3/3] 执行 flutter_launcher_icons..."
dart run flutter_launcher_icons

echo "=== 完成 ==="
