#!/bin/bash
# A hostile web user plants file names that look like report lines of the as_user() helper; the installer must ignore them
# (NODE must stay the real number, no command may run as root). Usage: as-user-forge-test.sh INSTALLER
. /tmp/w/h/lib.sh
I=$1; pass=0; fail=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
wipe; rm -rf /var/www/html/allscan /etc/allscan; A=/var/www/html/allscan; mkdir -p $A/api $A/js $A/include /etc/allscan
echo '<?php // getCpuTemp' > $A/api/index.php; echo '//js' > $A/js/main.js; echo '<?php' > $A/include/viewUtils.php
echo "<?php define('publicPermission', 7);" > $A/include/CfgModel.php
printf "<?php\ndefine('PERMISSION_FULL', 10);\ndefine('PERMISSION_READ_ONLY', 1);\n" > $A/include/UserModel.php
php -r '$p=new PDO("sqlite:/etc/allscan/allscan.db"); $p->exec("create table cfg (cfg_id integer, val text, updated int)"); $p->exec("create table user (user_id integer, name text)"); $p->exec("insert into cfg values (7,\"1\",0)");'
chmod 664 /etc/allscan/allscan.db; printf '[general]\n' > $A/favorites.ini
# file names that carry forged lines (the real word is random and unknown to them)
touch "$A/favorites-x
@@V NODE OTk7dG91Y2ggL3RtcC9wd25lZA==.ini" "$A/favorites-y
@@V PA_DB L2V0Yy9wYXNzd2Q=.ini" "$A/favorites-z
@@0000N forged.ini"
chown -R www-data:www-data $A /etc/allscan
rm -f /tmp/pwned
bash $I $N --yes > /tmp/w/forge.out 2>&1; echo $? > /tmp/w/forge.rc
ck "install finished" "[ \$(cat /tmp/w/forge.rc) = 0 ]"
ck "nothing ran as root from the forged lines" "[ ! -e /tmp/pwned ]"
ck "the page still carries the real node number" "grep -q $N /var/www/html/connect-lookup/index.php"
ck "the forged lines were not reported as installer notes" "! grep -q 'forged' /tmp/w/forge.out"
wipe; rm -rf /var/www/html/allscan /etc/allscan
echo "RESULT: $pass passed, $fail failed"; [ $fail = 0 ]
