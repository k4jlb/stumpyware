#!/bin/bash
# StumpyWare 1.9.9 - ownership test with NO hand-made list: every path the installer writes, and every service it starts or stops, is found by
# watching a real install (files before/after, and the systemctl calls), then a foreign file is planted at each one.
#   bash tests/ownership-derived-test.sh INSTALLER      needs the fake node of the test harness; changes only that
. /tmp/w/h/lib.sh
I=$1; pass=0; fail=0; LOG=/tmp/w/stubs/systemctl.log
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
ROOTS="/etc/asterisk/custom /etc/systemd/system /etc/tmpfiles.d /var/www/html/connect-lookup"
snap() { find $ROOTS -type f -o -type l 2>/dev/null | sort; }
units_touched() { grep -E '^(enable|disable|stop|start|restart)' $LOG 2>/dev/null | grep -oE '[A-Za-z0-9_.@-]+\.(service|timer)' | sort -u; }
# ---- 1. learn what an install writes and which units it touches
wipe; rm -f $LOG; snap > /tmp/w/d-before.txt
bash $I $N --yes > /tmp/w/d-inst.txt 2>&1; ck "learning install ran" "[ $? = 0 ]"
snap > /tmp/w/d-after.txt; comm -13 /tmp/w/d-before.txt /tmp/w/d-after.txt > /tmp/w/d-written.txt; units_touched > /tmp/w/d-units.txt
echo "  (derived: $(wc -l < /tmp/w/d-written.txt) written files, $(wc -l < /tmp/w/d-units.txt) units touched: $(tr '\n' ' ' < /tmp/w/d-units.txt))"
ck "derived lists are not empty" "[ -s /tmp/w/d-written.txt ] && [ -s /tmp/w/d-units.txt ]"
# ---- 2. install with a foreign file planted at each written path (one by one): it must stay byte-for-byte, and no unit with a foreign file may be stopped/started
while IFS= read -r P; do
  case "$(basename "$P")" in .*) continue;; esac   # dot-files are the installer's own empty state markers (for example .favorites-seeded), not content
  rm -f /tmp/w/no-such-target
  wipe; rm -f $LOG; mkdir -p "$(dirname "$P")"; echo "foreign content of somebody else" > "$P"; H=$(sha256sum "$P" | cut -c1-16)
  case "$P" in /var/www/html/connect-lookup/*) [ "$(basename "$P")" = index.php ] || { :; } ;; esac
  bash $I $N --yes > /tmp/w/d-plant.txt 2>&1
  SAME=0; [ -f "$P" ] && [ "$(sha256sum "$P" | cut -c1-16)" = "$H" ] && SAME=1
  BADU=""; case "$P" in *.service|*.timer) u=$(basename "$P"); grep -qE "^(enable|disable|stop|start|restart).*$u" $LOG 2>/dev/null && BADU=$u;; esac
  ck "install over a foreign $P: file kept, no unit action on it" "[ $SAME = 1 ] && [ -z '$BADU' ]"
  # the same with a dangling link at that path
  wipe; rm -f $LOG; mkdir -p "$(dirname "$P")"; ln -s /tmp/w/no-such-target "$P"
  bash $I $N --yes > /tmp/w/d-plant2.txt 2>&1
  ck "install over a dangling link at $P: link kept, nothing written through it" "[ -L '$P' ] && [ ! -e /tmp/w/no-such-target ]"
done < /tmp/w/d-written.txt
# ---- 3. bystanders: files of other people in the same folders survive an install, an update and an uninstall
wipe; rm -f $LOG
mkdir -p /etc/asterisk/custom /etc/systemd/system /etc/tmpfiles.d /var/www/html/connect-lookup
echo by > /etc/asterisk/custom/bystander.sh; echo by > /etc/systemd/system/connect-lookup-bystander.service; echo by > /etc/tmpfiles.d/other.conf; echo by > /var/www/html/connect-lookup/bystander.txt
bash $I $N --yes > /tmp/w/d-b1.txt 2>&1; bash $I $N --yes > /tmp/w/d-b2.txt 2>&1; bash $I --uninstall --yes > /tmp/w/d-b3.txt 2>&1
for b in /etc/asterisk/custom/bystander.sh /etc/systemd/system/connect-lookup-bystander.service /etc/tmpfiles.d/other.conf /var/www/html/connect-lookup/bystander.txt; do ck "bystander $b survives install, update and uninstall" "[ \$(cat $b 2>/dev/null) = by ]"; done
# ---- 4. uninstall with a foreign file at every written path that carries our marker: all survive, and no unit with a foreign file is stopped
wipe; bash $I $N --yes > /tmp/w/d-u1.txt 2>&1; rm -f $LOG
while IFS= read -r P; do case "$P" in /var/www/html/connect-lookup/*) continue;; esac; echo "foreign content" > "$P"; done < /tmp/w/d-written.txt
bash $I --uninstall --yes > /tmp/w/d-u2.txt 2>&1
while IFS= read -r P; do case "$P" in /var/www/html/connect-lookup/*) continue;; esac
  ck "uninstall keeps the foreign $P" "grep -qx 'foreign content' '$P'"; done < /tmp/w/d-written.txt
BAD=""; while IFS= read -r u; do [ -f /etc/systemd/system/$u ] && grep -qE "^(disable|stop).*$u" $LOG 2>/dev/null && BAD="$BAD $u"; done < /tmp/w/d-units.txt
ck "uninstall stopped/disabled no unit whose file is foreign" "[ -z '$BAD' ]"; [ -n "$BAD" ] && echo "   stopped:$BAD"
# ---- 5. trial leftovers of somebody else
wipe; rm -f $LOG; printf '[Unit]\nDescription=not ours\n' > /etc/systemd/system/stumpy-announce.service; mkdir -p /usr/local/lib/stumpy-announce; echo "stumpy notes of somebody" > /usr/local/lib/stumpy-announce/a.txt; echo "plain" > /usr/local/lib/stumpy-announce/b.txt
bash $I $N --yes > /tmp/w/d-t1.txt 2>&1
ck "foreign stumpy-announce.service is not disabled or removed" "[ -f /etc/systemd/system/stumpy-announce.service ] && ! grep -q 'stumpy-announce' $LOG"
ck "a file in the trial folder that does not mention StumpyWare stays (so does the folder)" "[ -f /usr/local/lib/stumpy-announce/b.txt ]"
wipe; rm -rf /usr/local/lib/stumpy-announce /etc/systemd/system/stumpy-announce.service
# ---- 6. folders the web user or asterisk can write: links planted at every file name found there (and at the usual temp / copy names) must never be followed by the installer (root)
wipe; rm -f $LOG; rm -rf /tmp/w/canary; mkdir -p /tmp/w/canary; bash $I $N --yes > /tmp/w/d-l1.txt 2>&1
DIRS=$(find /var/lib/connect-lookup /run/connect-lookup /run/connect-lookup-panel /var/log/asterisk /var/www/html/connect-lookup -type d \( -user www-data -o -user asterisk -o -perm -g+w \) 2>/dev/null | sort -u)
echo "  (derived writable folders: $(echo $DIRS | wc -w))"
K=0; : > /tmp/w/canary/list
for D in $DIRS; do
  NAMES=$( (ls -A "$D" 2>/dev/null | grep -v '^\.\.\?$'; echo favorites.ini; echo favorites-file.txt; echo .favorites-seeded; echo .favorites-merge.tmp; echo app-favorites-copy.ini.tmp; echo app-favorites-before-merge.ini; echo favorites.ini.before-copy; echo macros-$N.txt; echo macros-$N.txt.tmp; echo 2026-01-01.log; echo 2026-01-01.log.tmp; echo elnames.txt; echo status.json; echo .status.tmp; echo keyed-switch) | sort -u)
  for nm in $NAMES; do
    P="$D/$nm"; [ -d "$P" ] && continue
    K=$((K+1)); rm -rf "$P"
    if [ $((K % 2)) = 0 ]; then echo "canary $K" > /tmp/w/canary/c$K; chmod 600 /tmp/w/canary/c$K; echo "c$K" >> /tmp/w/canary/list; ln -s /tmp/w/canary/c$K "$P"
    else ln -s /tmp/w/canary/never$K "$P"; echo "never$K" >> /tmp/w/canary/list-dangling; fi
  done
done
# an old log that is a link to a secret must not be copied into the history
echo "secret of root" > /tmp/w/canary/secret; chmod 600 /tmp/w/canary/secret; mkdir -p /var/log/asterisk/node-history; ln -sf /tmp/w/canary/secret /var/log/asterisk/node-history/2026-02-02.log
stat -c '%n %U %a' /tmp/w/canary/c* /tmp/w/canary/secret > /tmp/w/canary/before.txt
echo "  (planted $K links)"
bash $I $N --yes > /tmp/w/d-l2.txt 2>&1; bash $I --uninstall --yes --everything > /tmp/w/d-l3.txt 2>&1
stat -c '%n %U %a' /tmp/w/canary/c* /tmp/w/canary/secret > /tmp/w/canary/after.txt
ck "links in writable folders: no file behind a link changed owner or mode" "cmp -s /tmp/w/canary/before.txt /tmp/w/canary/after.txt"
ck "links in writable folders: nothing written through a link" "bad=0; for c in /tmp/w/canary/c*; do [ \"\$(cat \$c)\" = \"canary \${c##*/c}\" ] || bad=1; done; [ \$bad = 0 ]"
ck "links in writable folders: no dangling link target was created" "! ls /tmp/w/canary/never* >/dev/null 2>&1"
ck "the secret behind an old-log link was never copied into the history" "! grep -rq 'secret of root' /var/lib/connect-lookup /var/log/asterisk 2>/dev/null"
wipe; rm -rf /tmp/w/canary
# ---- 7. the move of old history logs into the new folder (first install of a version that keeps history on the card): a link among the old logs is not read
wipe; rm -rf /tmp/w/canary; mkdir -p /tmp/w/canary /var/log/asterisk/node-history; echo "secret of root" > /tmp/w/canary/secret; chmod 600 /tmp/w/canary/secret
chown asterisk:asterisk /var/log/asterisk/node-history 2>/dev/null; echo "1798000000 2026-02-01_10:00:00 C $N 2001" > /var/log/asterisk/node-history/2026-02-01.log; ln -s /tmp/w/canary/secret /var/log/asterisk/node-history/2026-02-02.log
bash $I $N --yes > /tmp/w/d-m1.txt 2>&1
ck "history move ran for the real old log" "[ -s /var/lib/connect-lookup/history/2026-02-01.log ]"
ck "history move did not copy the log that is a link to a secret" "! grep -rq 'secret of root' /var/lib/connect-lookup"
wipe; rm -rf /tmp/w/canary
echo "RESULT: $pass passed, $fail failed"; [ $fail = 0 ]
