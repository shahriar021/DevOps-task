#!/usr/bin/env bash
# Linux server health check. Exit codes: 0 healthy, 1 warning, 2 critical.
set -euo pipefail

CPU_T=90 MEM_T=85 DISK_T=80 JSON=0
LOG_FILE="${LOG_FILE:-health_log.txt}"
MAX_BYTES="${MAX_BYTES:-1048576}"
KEEP=3

usage() {
  cat <<EOF
Usage: ${0##*/} [--cpu N] [--mem N] [--disk N] [--json] [--help]
Thresholds are percentages (defaults: cpu $CPU_T, mem $MEM_T, disk $DISK_T).
Critical means 10 points above a threshold (at most 100).
Environment: LOG_FILE (default health_log.txt), MAX_BYTES (default 1048576).
EOF
}

die() { echo "error: $*" >&2; exit 2; }

while [[ $# -gt 0 ]]; do
  case $1 in
    --cpu | --mem | --disk)
      [[ ${2:-} =~ ^[0-9]{1,3}$ ]] || die "$1 needs a number"
      case $1 in
        --cpu) CPU_T=$2 ;;
        --mem) MEM_T=$2 ;;
        --disk) DISK_T=$2 ;;
      esac
      shift 2 ;;
    --json) JSON=1; shift ;;
    --help) usage; exit 0 ;;
    *) die "unknown option $1" ;;
  esac
done

[[ -r /proc/stat ]] || die "this script needs Linux (/proc)"

cpu_sample() { awk '/^cpu /{idle=$5+$6; t=0; for(i=2;i<=9;i++) t+=$i; print t, idle}' /proc/stat; }
read -r t1 i1 <<<"$(cpu_sample)"
sleep 1
read -r t2 i2 <<<"$(cpu_sample)"
cpu=$(((t2 > t1) ? 100 * ((t2 - t1) - (i2 - i1)) / (t2 - t1) : 0))
mem=$(awk '/^MemTotal/{t=$2} /^MemAvailable/{a=$2} END{printf "%d", (t-a)*100/t}' /proc/meminfo)
read -r l1 l5 l15 _ </proc/loadavg

status=0
warnings=()
check() { # name value threshold
  local crit=$(($3 + 10))
  ((crit > 100)) && crit=100
  if (($2 > $3)); then
    warnings+=("$1 is ${2}% (threshold ${3}%)")
    if (($2 >= crit)); then status=2; elif ((status < 1)); then status=1; fi
  fi
}
check CPU "$cpu" "$CPU_T"
check Memory "$mem" "$MEM_T"

# Skip pseudo filesystems. "mount percent" per line.
disks=$(df -P -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | awk 'NR>1{p=$5; sub("%","",p); print $6, p}') || true
[[ -n $disks ]] || disks=$(df -P / | awk 'NR==2{p=$5; sub("%","",p); print $6, p}')
while read -r mnt pct; do
  check "Disk $mnt" "$pct" "$DISK_T"
done <<<"$disks"

top=$(ps -eo pid=,comm=,%mem= --sort=-%mem | awk 'NR<=5')
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)

esc() { local s=${1//\\/\\\\}; printf '%s' "${s//\"/\\\"}"; }
json_list() { local IFS=,; printf '[%s]' "$*"; }

if ((JSON)); then
  d=() p=() w=()
  while read -r mnt pct; do d+=("{\"mount\":\"$(esc "$mnt")\",\"percent\":$pct}"); done <<<"$disks"
  while read -r pid name pmem; do p+=("{\"pid\":$pid,\"name\":\"$(esc "$name")\",\"mem\":$pmem}"); done <<<"$top"
  for m in "${warnings[@]+"${warnings[@]}"}"; do w+=("\"$(esc "$m")\""); done
  entry="{\"time\":\"$now\",\"status\":$status,\"cpu\":$cpu,\"mem\":$mem,\"load\":[$l1,$l5,$l15],\"disks\":$(json_list "${d[@]}"),\"top\":$(json_list "${p[@]}"),\"warnings\":$(json_list "${w[@]+"${w[@]}"}")}"
else
  entry="$now status=$status cpu=${cpu}% mem=${mem}% load=$l1,$l5,$l15
disks:
$disks
top processes by memory (pid name %mem):
$top"
fi

# Rotate by size, keeping KEEP old files.
if [[ -f $LOG_FILE ]] && (($(wc -c <"$LOG_FILE") >= MAX_BYTES)); then
  for ((n = KEEP - 1; n >= 1; n--)); do
    [[ -f $LOG_FILE.$n ]] && mv "$LOG_FILE.$n" "$LOG_FILE.$((n + 1))"
  done
  mv "$LOG_FILE" "$LOG_FILE.1"
fi
printf '%s\n' "$entry" >>"$LOG_FILE"
printf '%s\n' "$entry"
for m in "${warnings[@]+"${warnings[@]}"}"; do echo "[WARNING] $m" >&2; done
exit "$status"
