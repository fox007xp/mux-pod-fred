#!/usr/bin/env bash
# herdr mutation baseline 实测采集 + 本地验证编排脚本
# Usage: tool/herdr-mutation-baseline/capture_mutation_baseline.sh [SSH_TARGET]
#   SSH_TARGET: 默认 mox@192.168.10.132
set -u -o pipefail

repo_root=$(git rev-parse --show-toplevel)
cd "$repo_root"

ssh_target=${1:-mox@192.168.10.132}
run_id=$(date -u +%Y%m%dT%H%M%SZ)
base_dir="tool/herdr-mutation-baseline"
out_dir="$base_dir/results/t0-spike-$run_id"
mkdir -p "$out_dir"

echo "==> 传输 remote scripts"
scp -q "$base_dir"/scripts/*.sh "$ssh_target":/tmp/

echo "==> send-keys 受容性扫描"
ssh "$ssh_target" 'bash /tmp/remote_sendkeys_sweep.sh' > "$out_dir/sendkeys_sweep.tsv" 2>&1

echo "==> 转义传输扫描"
ssh "$ssh_target" 'bash /tmp/remote_transmission_sweep.sh' > "$out_dir/transmission_sweep.log" 2>&1

echo "==> 控制字符传输扫描"
ssh "$ssh_target" 'bash /tmp/remote_controlchars_sweep.sh' > "$out_dir/controlchars_sweep.log" 2>&1

echo "==> mutation 响应扫描"
ssh "$ssh_target" 'bash /tmp/remote_mutation_sweep.sh' > "$out_dir/mutation_sweep.log" 2>&1

echo "==> resize 精确实测"
ssh "$ssh_target" 'bash /tmp/remote_resize_precise.sh' > "$out_dir/resize_precise.log" 2>&1

echo "==> metadata"
{
  printf 'captured_at_utc=%s\n' "$(date -u +%FT%TZ)"
  printf 'host=%s\n' "$ssh_target"
  ssh "$ssh_target" 'uname -a; ~/.local/bin/herdr --version'
  printf 'repo_commit=%s\n' "$(git rev-parse HEAD)"
  printf 'git_status_porcelain:\n'
  git status --porcelain
} > "$out_dir/metadata.txt" 2>&1

echo "==> 本地验证: make analyze"
make analyze 2>&1 | tee "$out_dir/analyze.log"
analyze_rc=${PIPESTATUS[0]}

echo "==> 本地验证: make test"
make test 2>&1 | tee "$out_dir/test.log"
test_rc=${PIPESTATUS[0]}

printf 'analyze_exit_status=%s\ntest_exit_status=%s\n' "$analyze_rc" "$test_rc" \
  > "$out_dir/result.summary"

echo "==> 完成: $out_dir"
echo "analyze=$analyze_rc test=$test_rc"
exit $((analyze_rc != 0 || test_rc != 0))
