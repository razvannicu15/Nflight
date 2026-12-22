#!/bin/bash
# Real run of the background check on an emulator: seed a flight from Cluj,
# kill the app, let Android run the job, look at the notification.
set -x
P=ro.noraz.nflight; D=/data/data/$P/app_flutter
adb root; sleep 5; adb wait-for-device
adb install -r app-x64.apk
adb shell pm grant $P android.permission.POST_NOTIFICATIONS
adb shell monkey -p $P -c android.intent.category.LAUNCHER 1; sleep 25
adb shell am force-stop $P
python3 tool/ci/seed.py REAL > seed1.json; cat seed1.json
OWN=$(adb shell stat -c %u:%g /data/data/$P | tr -d '\r')
put() { adb push "$1" /data/local/tmp/s.json; adb shell "mkdir -p $D; cp /data/local/tmp/s.json $D/nflight.json; chown -R $OWN $D; restorecon -R $D"; }
put seed1.json
adb shell monkey -p $P -c android.intent.category.LAUNCHER 1; sleep 40
adb exec-out screencap -p > app.png
adb shell input keyevent HOME; sleep 5
adb shell am kill $P; sleep 3
echo "PID after kill: [$(adb shell pidof $P)]"
python3 tool/ci/seed.py ZZ9 > seed2.json; put seed2.json
adb shell dumpsys jobscheduler | grep -A25 "JOB.*$P" | head -60
LINE=$(adb shell dumpsys jobscheduler | grep "JOB.*$P\|JOB.*/.*SystemJobService" | grep $P | head -1); echo "$LINE"
ID=$(echo "$LINE" | sed -E 's/.*#[^ ]*\/([0-9]+).*/\1/')
adb logcat -c
adb shell cmd jobscheduler run -f -n androidx.work.systemjobscheduler $P $ID || true
adb shell cmd jobscheduler run -f $P $ID || true
sleep 60
adb logcat -d | grep -iE "WM-|flutter|workmanager|nflight" | tail -60
echo "=== LIVE FILE"; adb shell cat $D/nflight.json.live; echo
echo "=== MAIN FILE UNCHANGED"; adb shell cat $D/nflight.json | cmp - seed2.json && echo same
echo "=== NOTIFICATION"; adb shell dumpsys notification --noredact | grep -E "pkg=$P|android.title=|android.text=" | head -20
echo "=== NEXT JOB"; adb shell dumpsys jobscheduler | grep "JOB.*$P"
adb shell dumpsys jobscheduler | grep -A40 "JOB.*$P" | grep -iE "minimum latency|TIMING_DELAY|Earliest|Run time" | head
adb shell cmd statusbar expand-notifications; sleep 3; adb exec-out screencap -p > shade.png
adb shell cmd statusbar collapse; adb shell monkey -p $P -c android.intent.category.LAUNCHER 1; sleep 20
adb exec-out screencap -p > reopened.png
echo "=== MAIN AFTER REOPEN"; adb shell cat $D/nflight.json | head -c 700; echo
exit 0
