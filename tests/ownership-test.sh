#!/bin/bash
# StumpyWare 1.9.9 - the installer never deletes or overwrites what is not StumpyWare's (needs the fake node of the test harness; changes only that)
#   bash tests/ownership-test.sh INSTALLER
. /tmp/w/h/lib.sh
I=$1; pass=0; fail=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
wipe; rm -rf /usr/local/lib/stumpy-announce /usr/local/src/announce-trial
# A: folders of those names made by somebody else survive; ours (mention StumpyWare) go
mkdir -p /usr/local/lib/stumpy-announce /usr/local/src/announce-trial; echo "somebody else" > /usr/local/lib/stumpy-announce/x.txt; echo "also theirs" > /usr/local/src/announce-trial/y.txt
bash $I $N --yes > /tmp/w/own-1.txt 2>&1; ck "install ran" "[ $? = 0 ]"
ck "foreign /usr/local/lib/stumpy-announce left alone" "[ -f /usr/local/lib/stumpy-announce/x.txt ]"
ck "foreign /usr/local/src/announce-trial left alone" "[ -f /usr/local/src/announce-trial/y.txt ]"
echo "connect-lookup-installer-v1 trial leftover" > /usr/local/src/announce-trial/z.txt; echo "connect-lookup-installer-v1" > /usr/local/lib/stumpy-announce/z.txt; echo "stumpy notes of somebody else" > /usr/local/lib/stumpy-announce/w.txt
bash $I $N --yes > /tmp/w/own-2.txt 2>&1
ck "only the files that carry the installer marker are removed (a file that merely says stumpy stays); the others stay with their folders" "[ ! -e /usr/local/src/announce-trial/z.txt ] && [ ! -e /usr/local/lib/stumpy-announce/z.txt ] && [ -f /usr/local/lib/stumpy-announce/x.txt ] && [ -f /usr/local/lib/stumpy-announce/w.txt ] && [ -f /usr/local/src/announce-trial/y.txt ]"
# B: a hand-made file at a path the installer writes stops it, untouched
for f in /etc/asterisk/custom/macro.sh /etc/asterisk/custom/keyed-watch.py /etc/asterisk/custom/whokeyed.py /etc/asterisk/custom/announce.py /etc/systemd/system/connect-lookup-macro.service /etc/systemd/system/connect-lookup-keyed.service /etc/systemd/system/connect-lookup-announce.service; do
  wipe; mkdir -p /etc/asterisk/custom; echo "hand made" > $f; H=$(sha256sum $f | cut -c1-16)
  bash $I $N --yes > /tmp/w/own-b.txt 2>&1; rc=$?
  ck "hand-made $(basename $f): installer stops (exit $rc), file unchanged, nothing else written" "[ $rc != 0 ] && [ \$(sha256sum $f | cut -c1-16) = $H ] && [ ! -e /etc/asterisk/custom/live.sh ] && grep -q 'will not overwrite' /tmp/w/own-b.txt"
done
# C: uninstall leaves foreign files, and works after an install that stopped before live.sh
wipe; bash $I $N --yes > /tmp/w/own-c.txt 2>&1
echo "hand made" > /etc/asterisk/custom/live.sh
bash $I --uninstall --yes > /tmp/w/own-c2.txt 2>&1; rc=$?
ck "uninstall with a foreign live.sh: exit 0, foreign file kept, warning shown" "[ $rc = 0 ] && grep -qx 'hand made' /etc/asterisk/custom/live.sh && grep -q 'was not made by this installer' /tmp/w/own-c2.txt"
ck "...and our own files are gone" "[ ! -e /etc/asterisk/custom/conlog.sh ] && [ ! -e /var/www/html/connect-lookup/index.php ]"
wipe; bash $I $N --yes > /tmp/w/own-c.txt 2>&1; rm -f /etc/asterisk/custom/live.sh
bash $I --uninstall --yes > /tmp/w/own-c3.txt 2>&1; rc=$?
ck "an install that stopped before live.sh: uninstall still works (exit 0), page removed" "[ $rc = 0 ] && [ ! -e /var/www/html/connect-lookup/index.php ] && [ ! -e /etc/asterisk/custom/conlog.sh ]"
wipe; mkdir -p /etc/asterisk/custom; echo "hand made" > /etc/asterisk/custom/live.sh
bash $I --uninstall --yes > /tmp/w/own-c4.txt 2>&1; rc=$?
ck "nothing of ours present: uninstall refuses (exit $rc) and touches nothing" "[ $rc != 0 ] && grep -qx 'hand made' /etc/asterisk/custom/live.sh"
# E: a panel choice of the owner (panel.txt pointing somewhere else) survives an uninstall; the one the installer set is removed
wipe; bash $I $N --yes > /tmp/w/own-e1.txt 2>&1; echo "/my/own/panel/" > /var/www/html/connect-lookup/panel.txt
bash $I --uninstall --yes > /tmp/w/own-e2.txt 2>&1
ck "owner's own panel.txt survives uninstall (and so does its folder)" "grep -qx '/my/own/panel/' /var/www/html/connect-lookup/panel.txt"
wipe; bash $I $N --yes > /tmp/w/own-e3.txt 2>&1; bash $I --uninstall --yes > /tmp/w/own-e4.txt 2>&1
ck "the panel.txt the installer set is removed with the page" "[ ! -e /var/www/html/connect-lookup/panel.txt ] && [ ! -d /var/www/html/connect-lookup ]"
# D: every file the installer writes carries the marker (so the checks above can tell ours from theirs)
wipe; bash $I $N --yes > /tmp/w/own-d.txt 2>&1
NOM=""; for f in /etc/asterisk/custom/* /etc/systemd/system/connect-lookup-* /var/www/html/connect-lookup/index.php /etc/tmpfiles.d/connect-lookup.conf; do [ -f "$f" ] && ! grep -q connect-lookup-installer-v1 $f && NOM="$NOM $f"; done
ck "every script, unit and page the installer writes holds the marker" "[ -z '$NOM' ]" ; [ -n "$NOM" ] && echo "   without marker:$NOM"
wipe
echo "RESULT: $pass passed, $fail failed"; [ $fail = 0 ]
