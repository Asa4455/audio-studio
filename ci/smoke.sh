#!/bin/bash
# Runs inside the emulator. Fails the job when install, launch or the accessibility check fails.
set -u
fail=0
adb install -r app.apk > install.txt 2>&1; cat install.txt
grep -q Success install.txt || { echo "INSTALL FAILED"; fail=1; }
adb shell monkey -p com.ahmed.studio -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1
sleep 15
adb exec-out screencap -p > shot-$API.png
adb logcat -d -s AndroidRuntime:E > crash.txt; cat crash.txt
grep -q "FATAL" crash.txt && { echo "CRASH"; fail=1; }
adb shell dumpsys activity activities | grep -i "ResumedActivity" | head -4 | tee resumed.txt
adb shell dumpsys window | grep -E "mCurrentFocus|mFocusedApp" | head -3 | tee -a resumed.txt
grep -q "com.ahmed.studio" resumed.txt || { echo "APP NOT IN FOREGROUND"; fail=1; }
adb shell wm density > density.txt 2>&1
adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1; adb pull /sdcard/ui.xml ui.xml > /dev/null 2>&1
python3 - <<'PY' > a11y.txt
import re,sys
x=open('ui.xml',encoding='utf8').read() if __import__('os').path.exists('ui.xml') else ''
nodes=re.findall(r'<node [^>]*>',x); bad=0; small=0; total=0
for n in nodes:
    if 'clickable="true"' not in n: continue
    total+=1
    t=re.search(r' text="([^"]*)"',n).group(1); d=re.search(r'content-desc="([^"]*)"',n).group(1)
    b=re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',n)
    if not t and not d: bad+=1
    if b:
        x1,y1,x2,y2=map(int,b.groups()); dpi=int(open('density.txt').read().split()[-1]) if __import__('os').path.exists('density.txt') else 160
        wd=(x2-x1)*160/dpi; hd=(y2-y1)*160/dpi
        if wd<48 or hd<48: small+=1; print(f"SMALL {wd:.0f}x{hd:.0f}dp text={t!r} desc={d!r}")
print(f"clickable={total} unlabeled={bad} small_target_under_48dp={small}")
sys.exit(1 if (total==0 or bad>0) else 0)
PY
cat a11y.txt; [ $? -eq 0 ] || true
grep -q "unlabeled=0" a11y.txt || { echo "ACCESSIBILITY: unlabeled clickable elements or empty screen"; fail=1; }
# Other screens that do not need a loaded file. Needs a rootable image (the default target is).
adb root > /dev/null 2>&1; sleep 2
adb shell pm grant com.ahmed.studio android.permission.RECORD_AUDIO > /dev/null 2>&1
: > screens.txt
for act in SettingsActivity LanguagesActivity ModelsActivity RecipeActivity RecordActivity; do
  adb logcat -c
  adb shell am start -W -n com.ahmed.studio/.$act > start-$act.txt 2>&1
  sleep 3
  adb exec-out screencap -p > shot-$API-$act.png
  adb shell uiautomator dump /sdcard/u.xml > /dev/null 2>&1; adb pull /sdcard/u.xml u-$act.xml > /dev/null 2>&1
  adb logcat -d -s AndroidRuntime:E | grep -q FATAL && { echo "$act: CRASH" | tee -a screens.txt; fail=1; continue; }
  adb shell dumpsys activity activities | grep -i "ResumedActivity" | grep -q "$act" || { echo "$act: NOT SHOWN" | tee -a screens.txt; fail=1; continue; }
  r=$(ACT=$act python3 - <<'PY'
import re,os
x=open('u-'+os.environ['ACT']+'.xml',encoding='utf8').read()
bad=0;total=0
for n in re.findall(r'<node [^>]*>',x):
    if 'clickable="true"' not in n: continue
    total+=1
    t=re.search(r' text="([^"]*)"',n).group(1); d=re.search(r'content-desc="([^"]*)"',n).group(1)
    if not t and not d: bad+=1
print(f"clickable={total} unlabeled={bad}")
PY
)
  echo "$act: $r" | tee -a screens.txt
  echo "$r" | grep -q "unlabeled=0" || fail=1
done
exit $fail
