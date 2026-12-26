#!/bin/bash
# 只读指定进程的 CPU 和常驻内存，输出到终端，不需要管理员权限。
set -euo pipefail
export LC_ALL=C
pid=${1:-$(pgrep -x Dockling || true)}
samples=${2:-60}
if ! [[ "$pid" =~ ^[1-9][0-9]*$ && "$samples" =~ ^[1-9][0-9]*$ ]]; then
    echo "请仅打开一个版本，或指定进程号和采样次数。" >&2
    exit 2
fi
echo "sample,cpu_percent,rss_kib"
for ((i=1; i<=samples; i++)); do
    ps -p "$pid" -o %cpu= -o rss= | awk -v n="$i" 'NF == 2 {print n "," $1 "," $2}'
    if ((i < samples)); then sleep 1; fi
done
