#!/bin/zsh
# Samples what Chorus actually costs: the app process plus only the WebKit
# helpers that belong to it. Helpers are XPC services parented to launchd, so
# ownership comes from lsof — a Chorus helper holds a file under the app's own
# Application Support directory. One CSV row per sample.
#
# Every row carries the app's pid. Without it, rows from two launches sit next
# to each other looking like one series, and a growth curve read across that
# seam is not a curve at all. `uptime` resets on relaunch and is the other tell,
# but only the pid is unambiguous.
#
# A second file, <out>-procs.csv, gets one row per Chorus helper per sample.
# The totals cannot show whether one page keeps growing while the others
# shrink; these rows can. Key a series on proc_pid plus proc_uptime: WebKit
# starts a new process when a page is reloaded or woken, and pids get reused.
OUT=${1:?usage: chorus-mem-sample.sh out.csv [interval_seconds]}
INTERVAL=${2:-300}
PROCS=${OUT:r}-procs.csv
[[ -f $OUT ]] || print "iso_time,pid,uptime,web_procs,main_mb,webcontent_mb,helpers_mb,total_mb" >> $OUT
[[ -f $PROCS ]] || print "iso_time,app_pid,proc_pid,kind,proc_uptime,rss_mb" >> $PROCS
while true; do
  MAIN_PID=$(pgrep -f '/Applications/Chorus.app/Contents/MacOS/Chorus' | head -1)
  if [[ -n $MAIN_PID ]]; then
    UP=$(ps -o etime= -p $MAIN_PID | tr -d ' ')
    MAIN_MB=$(( $(ps -o rss= -p $MAIN_PID | tr -d ' ') / 1024 ))
    NOW=$(date -u +%FT%TZ)
    wc_mb=0; wc_n=0; helper_mb=0
    for pid in $(ps -Ao pid,comm | grep -E 'WebKit.(WebContent|GPU|Networking)' | grep -v grep | awk '{print $1}'); do
      lsof -p $pid 2>/dev/null | grep -q 'com.nicojan.Chorus' || continue
      rss=$(( $(ps -o rss= -p $pid 2>/dev/null | tr -d ' ' || print 0) / 1024 ))
      kind=$(ps -o comm= -p $pid | sed -E 's/.*WebKit\.([A-Za-z]+).*/\1/')
      print "$NOW,$MAIN_PID,$pid,$kind,$(ps -o etime= -p $pid | tr -d ' '),$rss" >> $PROCS
      if [[ $kind == WebContent ]]; then
        wc_mb=$((wc_mb + rss)); wc_n=$((wc_n + 1))
      else
        helper_mb=$((helper_mb + rss))
      fi
    done
    print "$NOW,$MAIN_PID,$UP,$wc_n,$MAIN_MB,$wc_mb,$helper_mb,$((MAIN_MB + wc_mb + helper_mb))" >> $OUT
  fi
  sleep $INTERVAL
done
