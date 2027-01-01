#!/bin/bash
# StumpyWare 1.9.9 - the installer (root) must not open, change or create anything INSIDE a folder the web user or asterisk can write:
# that work is done as the folder's own user (so a link or a race there gains nothing). strace follows every process of install, update,
# uninstall and the password/QRZ helpers; every file call made with uid 0 inside those folders is an offence.
#   bash tests/root-touch-test.sh INSTALLER
. /tmp/w/h/lib.sh
I=$1; H=$(dirname "$(readlink -f "$0")"); pass=0; fail=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
command -v strace >/dev/null || { echo "strace is needed"; exit 2; }
run() { # label, args...
  local lab=$1; shift
  strace -f -qq -e trace=%file,%process,setuid,setresuid,setreuid -o /tmp/w/st-$lab.log bash $I "$@" > /tmp/w/st-$lab.out 2>&1; echo $? > /tmp/w/st-$lab.rc
}
wipe; mkdir -p /var/log/asterisk/node-history; echo "1798000000 2026-02-01_10:00:00 C $N 2001" > /var/log/asterisk/node-history/2026-02-01.log
run fresh $N --yes
DIRS=$(find /var/lib/connect-lookup /run/connect-lookup /run/connect-lookup-panel /var/log/asterisk /var/www/html/connect-lookup -type d \( -user www-data -o -user asterisk -o -perm -g+w \) 2>/dev/null | sort -u | tr '\n' ' ')
echo "  (web/asterisk-writable folders found: $DIRS)"
# a node with an AllScan-style app folder owned by the web user: favorites and settings live there
mkdir -p /var/www/html/allscan/include /var/www/html/allscan/api /etc/allscan; chown -R www-data:www-data /var/www/html/allscan
DIRS="$DIRS /var/www/html/allscan"
run update $N --yes
run uninst --uninstall --yes --everything
run fresh2 $N --yes
# an older version (1.9.8) already installed on a node WITH the connect app (AllScan style: favorites + settings file owned by the web user), then this version updates it
OLDI=${OLD198:-/tmp/w/old/1.9.8.sh}
if [ -f "$OLDI" ]; then
  wipe; rm -rf /var/www/html/allscan /etc/allscan; OLD=x
  A=/var/www/html/allscan; mkdir -p $A/api $A/js $A/include /etc/allscan
  echo '<?php // getCpuTemp' > $A/api/index.php; echo '//js' > $A/js/main.js; echo '<?php' > $A/include/viewUtils.php
  printf "<?php\ndefine('publicPermission', 7);\n" > $A/include/CfgModel.php
  printf "<?php\ndefine('PERMISSION_FULL', 10);\ndefine('PERMISSION_READ_ONLY', 1);\n" > $A/include/UserModel.php
  php -r '$p=new PDO("sqlite:/etc/allscan/allscan.db"); $p->exec("create table cfg (cfg_id integer, val text, updated int)"); $p->exec("create table user (user_id integer, name text)"); $p->exec("insert into cfg values (7,\"1\",0)");'
  chmod 664 /etc/allscan/allscan.db; printf '[general]\nlabel[] = "Jerry test fav 1234"\ncmd[] = "rpt cmd %%node%% ilink 3 1234"\n' > $A/favorites.ini
  chown -R www-data:www-data /etc/allscan $A; chmod 664 $A/favorites.ini
  mkdir -p /var/log/asterisk/node-history; echo "1798000000 2026-02-01_10:00:00 C $N 2001" > /var/log/asterisk/node-history/2026-02-01.log
  bash "$OLDI" $N --yes > /tmp/w/st-old.out 2>&1
  DIRS="$DIRS /etc/allscan"
  run upas $N --yes
  # a node that comes from the app's own panel layout (the switch file points at the app's settings database): the branch that reads the app's level
  sed -i "s#^\([[:space:]]*'db' => '\)[^']*'#\1/etc/allscan/allscan.db'#" /var/www/html/connect-lookup/panel-access.php
  grep -q "/etc/allscan/allscan.db" /var/www/html/connect-lookup/panel-access.php || echo "  (could not plant the app-layout switch file)"
  mkdir -p /var/log/asterisk/node-history; echo "1.9.9" > /var/log/asterisk/node-history/latest-version.txt; chown asterisk:asterisk /var/log/asterisk/node-history/latest-version.txt
  run upas2 $N --yes
fi
run password $N --password
for r in fresh update uninst fresh2 upas upas2; do
  python3 -I $H/root-touch-parse.py /tmp/w/st-$r.log $DIRS > /tmp/w/st-$r.bad 2>&1; rc=$?
  ck "$r: root touches nothing inside the web/asterisk-writable folders" "[ $rc = 0 ]"; [ $rc != 0 ] && sed 's/^/      /' /tmp/w/st-$r.bad | head -40
done
ck "the traced runs themselves worked" "[ \$(cat /tmp/w/st-fresh.rc) = 0 ] && [ \$(cat /tmp/w/st-update.rc) = 0 ] && [ \$(cat /tmp/w/st-uninst.rc) = 0 ]"
wipe; rm -rf /var/www/html/allscan /etc/allscan
echo "RESULT: $pass passed, $fail failed"; [ $fail = 0 ]
