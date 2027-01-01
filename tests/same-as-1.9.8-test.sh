#!/bin/bash
# Everyday data must come out exactly as with 1.9.8: same files, owners, modes and contents in the favorites, Quick actions, switch,
# history and name-list folders. Usage: same-as-1.9.8-test.sh NEW.sh OLD-1.9.8.sh
. /tmp/w/h/lib.sh
NEWI=$1; OLDI=$2; pass=0; fail=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
snap() { { find /var/lib/connect-lookup/panel /var/lib/connect-lookup/macros /var/lib/connect-lookup/names /var/lib/connect-lookup/history /var/www/html/allscan /var/log/asterisk/node-history /var/lib/connect-lookup -maxdepth 1 2>/dev/null | sort -u | while read -r p; do
    [ -d "$p" ] && { stat -c '%n %F %U:%G %a' "$p"; continue; }
    [ "$(basename "$p")" = settings.db ] && { stat -c '%n %U:%G %a' "$p"; continue; }
    echo "$(stat -c '%n %U:%G %a' "$p") $(sha256sum < "$p" | cut -c1-12)"; done; } | grep -v -E '\.(tmp|before-copy)$|/\.status|/macro-q' | sed -E 's@(app-favorites-copy.ini|favorites-file.txt) root:root@\1 www-data:www-data@'; }   # the one intended difference: these two small files are now owned by the web user, not root
mkapp() { A=/var/www/html/allscan; mkdir -p $A/api $A/js $A/include /etc/allscan
  echo '<?php // getCpuTemp' > $A/api/index.php; echo '//js' > $A/js/main.js; echo '<?php' > $A/include/viewUtils.php
  echo "<?php define('publicPermission', 7);" > $A/include/CfgModel.php
  printf "<?php\ndefine('PERMISSION_FULL', 10);\ndefine('PERMISSION_READ_ONLY', 1);\n" > $A/include/UserModel.php
  rm -f /etc/allscan/allscan.db
  php -r '$p=new PDO("sqlite:/etc/allscan/allscan.db"); $p->exec("create table cfg (cfg_id integer, val text, updated int)"); $p->exec("create table user (user_id integer, name text)"); $p->exec("insert into cfg values (7,\"1\",0)");'
  chmod 664 /etc/allscan/allscan.db; printf '[general]\nlabel[] = "Jerry fav 1234"\ncmd[] = "rpt cmd %%node%% ilink 3 1234"\n' > $A/favorites.ini
  chown -R www-data:www-data /etc/allscan $A; }
scenario() { # name, app(0|1), mode: fresh|update
  local nm=$1 app=$2 mode=$3 i
  for i in old new; do
    wipe; rm -rf /var/www/html/allscan /etc/allscan; [ $app = 1 ] && mkapp
    mkdir -p /var/log/asterisk/node-history; printf '1798000000 2026-02-01_10:00:00 C %s 2001\n1798000100 2026-02-01_10:01:40 D %s 2001\n' $N $N > /var/log/asterisk/node-history/2026-02-01.log
    echo x > /var/log/asterisk/node-history/elnames.txt
    bash $OLDI $N --yes >/dev/null 2>&1
    if [ $mode = update ]; then
      # the owner's own changes after 1.9.8: a favorite, a button, a password
      F=/var/lib/connect-lookup/panel/favorites.ini; [ $app = 1 ] && F=/var/www/html/allscan/favorites.ini
      printf 'label[] = "Mine 55555"\ncmd[] = "rpt cmd %%node%% ilink 3 55555"\n' >> $F
      echo 'Test|dtmf|*71' >> /var/lib/connect-lookup/macros/macros-$N.txt
      runuser -u www-data -- php -r '$p=new PDO("sqlite:/var/lib/connect-lookup/panel/settings.db"); $p->exec("insert or replace into cfg values (1,\"2\",1)");'
    fi
    if [ $i = old ]; then bash $OLDI $N --yes >/dev/null 2>&1; else bash $NEWI $N --yes >/dev/null 2>&1; fi
    snap > /tmp/w/same-$nm-$i.txt
  done
  ck "$nm: same files, owners, modes and contents as running 1.9.8 again ($(wc -l < /tmp/w/same-$nm-old.txt) entries)" "diff -q /tmp/w/same-$nm-old.txt /tmp/w/same-$nm-new.txt >/dev/null"
  diff /tmp/w/same-$nm-old.txt /tmp/w/same-$nm-new.txt | head -10
}
scenario fresh-noapp 0 update
scenario fresh-app 1 update
scenario keep-noapp 0 fresh
scenario keep-app 1 fresh
wipe; rm -rf /var/www/html/allscan /etc/allscan
echo "RESULT: $pass passed, $fail failed"; [ $fail = 0 ]
