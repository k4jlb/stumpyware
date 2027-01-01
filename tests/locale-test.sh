#!/bin/bash
# An install or update run with a locale the node does not have (LC_ALL=en_US.UTF-8, common over ssh/sudo) must behave exactly as without it:
# on a node with the connect app the panel still shares the app's favorites, and a fresh install still gets the default favorites.
# Usage: locale-test.sh INSTALLER OLD-1.9.8-INSTALLER
. /tmp/w/h/lib.sh
I=$1; OLDI=$2; pass=0; fail=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
mk() { wipe; rm -rf /var/www/html/allscan /etc/allscan; A=/var/www/html/allscan; mkdir -p $A/api $A/js $A/include /etc/allscan
  echo '<?php // getCpuTemp' > $A/api/index.php; echo x > $A/js/main.js; echo '<?php' > $A/include/viewUtils.php
  echo "<?php define('publicPermission', 7);" > $A/include/CfgModel.php
  printf "<?php\ndefine('PERMISSION_FULL', 10);\ndefine('PERMISSION_READ_ONLY', 1);\n" > $A/include/UserModel.php
  printf '[general]\nlabel[] = "x 1234"\ncmd[] = "rpt cmd %%node%% ilink 3 1234"\n' > $A/favorites.ini; chown -R www-data:www-data $A /etc/allscan; }
mk; bash $OLDI $N --yes >/dev/null 2>&1; LC_ALL=en_US.UTF-8 bash $I $N --yes >/dev/null 2>&1
ck "update with a missing locale: panel still shares the app's favorites" "[ \"\$(cat /var/lib/connect-lookup/panel/favorites-file.txt 2>/dev/null)\" = /var/www/html/allscan/favorites.ini ]"
mk; printf '[general]\n' > /var/www/html/allscan/favorites.ini; LC_ALL=en_US.UTF-8 bash $I $N --yes >/dev/null 2>&1
ck "fresh install with a missing locale: default favorites added to the app's list" "grep -q 'ilink 3 675840' /var/www/html/allscan/favorites.ini"
ck "... and the panel shares it" "[ -s /var/lib/connect-lookup/panel/favorites-file.txt ]"
wipe; rm -rf /var/www/html/allscan /etc/allscan
echo "RESULT: $pass passed, $fail failed"; [ $fail = 0 ]
