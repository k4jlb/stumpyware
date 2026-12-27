#!/bin/bash
# StumpyWare - uninstall and rollback test on a FAKE node.
#
#   STUMPYWARE_TEST_CONTAINER=yes bash tests/uninstall-test.sh [OLD_INSTALLER.sh]
#
# Run it ONLY inside a throwaway Linux container or VM (Debian/Ubuntu, as root). It writes
# /usr/sbin/asterisk, /etc/asterisk/rpt.conf and the StumpyWare folders, and wipes them again.
# It refuses to run unless STUMPYWARE_TEST_CONTAINER=yes is set, and refuses if a real
# asterisk is already installed. Apache and PHP must be installed (apt-get install apache2
# libapache2-mod-php php-cli php-sqlite3 php-curl curl) and Apache running (apache2ctl start).
#
# What it proves (each line prints PASS or FAIL):
#   1. fresh install, then --uninstall / --uninstall --delete-history / --uninstall --everything:
#      what is removed and what is kept (the table in README.md "Remove"), and that --everything
#      leaves nothing behind in the places an install writes to;
#   2. with an OLD installer given: install old, customize, rollback --save, update to this
#      installer, rollback --restore (old version back, your data untouched), then uninstall.
# Not covered: real systemd (a stub only records calls), real AllStarLink, real hardware.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
NEW=$HERE/install-connect-lookup.sh; RB=$HERE/stumpyware-rollback.sh; OLD=${1:-}
[ "${STUMPYWARE_TEST_CONTAINER:-}" = yes ] || { echo "Refusing to run: this is only for a throwaway container. Set STUMPYWARE_TEST_CONTAINER=yes."; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 2; }
[ -x /usr/sbin/asterisk ] && ! grep -q 'fake asterisk for stumpyware tests' /usr/sbin/asterisk && { echo "A real asterisk is installed here. Not touching it."; exit 2; }
command -v php >/dev/null && command -v apache2ctl >/dev/null || { echo "install apache2 + php first (see the top of this file)"; exit 2; }
N=684973; ST=/tmp/stumpyware-test-stubs; mkdir -p $ST /var/log/asterisk /etc/asterisk /var/lib/asterisk
id asterisk >/dev/null 2>&1 || useradd -r -m -d /var/lib/asterisk -s /usr/sbin/nologin asterisk
cat > /usr/sbin/asterisk <<'A'
#!/bin/bash
# fake asterisk for stumpyware tests
[ "$1" = -rx ] || exit 1
case "$2" in
  "core show version") echo "Asterisk 20.9.0 built by fake" ;;
  "module reload"*) ;;
  "core show uptime seconds") printf 'System uptime: 86400\nLast reload: 86400\n' ;;
  "rpt show variables "*) printf 'Var: RPT_RXKEYED=0\nVar: RPT_TXKEYED=0\n' ;;
  "rpt nodes "*) echo "Node: 684973" ;;
  "rpt lstats "*) echo "NODE  PEER  RECONNECTS  DIRECTION  CONNECT TIME  CONNECT STATE" ;;
  *) echo "No such command '$2'" ;;
esac
exit 0
A
chmod 755 /usr/sbin/asterisk
printf '#!/bin/bash\necho "$@" >> %s/systemctl.log; exit 0\n' $ST > $ST/systemctl; chmod 755 $ST/systemctl
export PATH=$ST:$PATH
pass=0; fail=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
wipe() {
  rm -rf /var/www/html/connect-lookup /etc/asterisk/custom /var/lib/connect-lookup /run/connect-lookup /run/connect-lookup-panel \
         /var/log/asterisk/* /var/backups/connect-lookup /var/backups/stumpyware-rollback* /var/lib/asterisk/connect-lookup*
  rm -f /etc/systemd/system/connect-lookup-* /etc/tmpfiles.d/connect-lookup.conf /etc/asterisk/rpt.conf.* $ST/systemctl.log
  printf '[general]\n\n[%s]\nrxchannel = SimpleUSB/%s\n' $N $N > /etc/asterisk/rpt.conf
  printf '684973|K4JLB|Test node|White Pine, TN\n' > /var/lib/asterisk/astdb.txt
}
snap() { find /var/www /etc/asterisk /var/lib/connect-lookup /run/connect-lookup /etc/systemd /etc/tmpfiles.d /var/backups /var/log/asterisk -xdev 2>/dev/null | grep -v '^/var/www/html/index.html' | sort > "$1"; }
left() { diff <(cat "$1") <(cat "$2") | grep '^>' | sed 's/^> //'; }
ver() { grep -m1 -o "var VER = '[^']*'" /var/www/html/connect-lookup/index.php 2>/dev/null | sed "s/var VER = '//; s/'\$//"; }
S=/tmp/stumpyware-test-snap; mkdir -p $S

echo "=== 1. fresh install and the three kinds of removal"
for mode in plain --delete-history --everything; do
  echo "--- uninstall mode: $mode"
  wipe; snap $S/0
  bash $NEW $N --yes >$S/inst.log 2>&1; ck "install exit 0" "[ \$? = 0 ]"
  ck "page answers 200" "[ \$(curl -s -o /dev/null -w %{http_code} http://localhost/connect-lookup/) = 200 ]"
  ck "rpt.conf has the two logging lines" "[ \$(grep -c conlog /etc/asterisk/rpt.conf) = 2 ]"
  echo "My macro|dtmf|*99" >> /var/lib/connect-lookup/macros/macros-$N.txt
  echo "1796000000 2026-11-30_10:00:00 C $N 2001" > /var/lib/connect-lookup/history/2026-11-30.log
  bash $RB --save >/dev/null 2>&1; ck "rollback --save works" "[ -r /var/backups/stumpyware-rollback/VERSION ]"
  if [ $mode = plain ]; then bash $NEW --uninstall --yes >$S/un.log 2>&1; else bash $NEW --uninstall $mode --yes >$S/un.log 2>&1; fi
  ck "uninstall exit 0" "[ \$? = 0 ]"; snap $S/2
  ck "web page, scripts, services, tmpfiles removed" "[ ! -e /var/www/html/connect-lookup ] && [ ! -e /etc/asterisk/custom ] && ! ls /etc/systemd/system/connect-lookup-* >/dev/null 2>&1 && [ ! -e /etc/tmpfiles.d/connect-lookup.conf ]"
  ck "rpt.conf lines gone, node section intact" "! grep -q conlog /etc/asterisk/rpt.conf && grep -q '^\[$N\]' /etc/asterisk/rpt.conf"
  case $mode in
    plain) ck "history kept" "grep -q 2001 /var/lib/connect-lookup/history/2026-11-30.log"
           ck "macros kept" "grep -q 'My macro' /var/lib/connect-lookup/macros/macros-$N.txt"
           ck "rollback copy kept" "[ -d /var/backups/stumpyware-rollback ]";;
    --delete-history) ck "history deleted" "[ ! -e /var/lib/connect-lookup/history/2026-11-30.log ]"
           ck "macros kept" "grep -q 'My macro' /var/lib/connect-lookup/macros/macros-$N.txt";;
    --everything) ck "nothing left in any place an install writes to" "[ -z \"\$(left $S/0 $S/2)\" ]"; left $S/0 $S/2 | sed 's/^/        left: /';;
  esac
done

echo "=== 2. nothing installed: refuses, changes nothing"
wipe; snap $S/0; bash $NEW --uninstall --yes >/dev/null 2>&1; rc=$?; snap $S/2
ck "uninstall on a node without StumpyWare exits non-zero and changes nothing" "[ $rc != 0 ] && [ -z \"\$(left $S/0 $S/2)\" ]"
ck "rollback --save refuses when not installed" "! bash $RB --save >/dev/null 2>&1"
ck "rollback --restore refuses when nothing is kept" "! bash $RB --restore >/dev/null 2>&1"

if [ -n "$OLD" ]; then
  echo "=== 3. update from $(basename "$OLD"), rollback, uninstall"
  wipe; snap $S/0
  bash "$OLD" $N --yes >$S/old.log 2>&1; ck "old installer ran" "[ \$? = 0 ]"; OV=$(ver)
  printf '[general]\nlabel[] = "My fav 9999"\ncmd[] = "rpt cmd %%node%% ilink 3 9999"\n' > /var/lib/connect-lookup/panel/favorites.ini
  echo "My macro|dtmf|*99" >> /var/lib/connect-lookup/macros/macros-$N.txt
  echo "1796000000 2026-11-30_10:00:00 C $N 2001" > /var/lib/connect-lookup/history/2026-11-30.log
  H=$(php -r 'echo password_hash("secret123", PASSWORD_BCRYPT);'); sed -i "s#'hash'\( *\)=>\( *\)'[^']*'#'hash'\1=>\2'$H'#" /var/www/html/connect-lookup/panel-access.php
  bash $RB --save >/dev/null 2>&1; ck "kept copy is $OV" "[ \"\$(cat /var/backups/stumpyware-rollback/VERSION)\" = \"$OV\" ]"
  bash $NEW $N --yes >$S/new.log 2>&1; ck "update exit 0" "[ \$? = 0 ]"; ck "page now $(grep -m1 '^VERSION=' $NEW | cut -d'"' -f2)" "[ \"\$(ver)\" = \"$(grep -m1 '^VERSION=' $NEW | cut -d'"' -f2)\" ]"
  bash $RB --restore >/dev/null 2>&1; ck "rollback --restore puts $OV back" "[ \"\$(ver)\" = \"$OV\" ]"
  ck "favorites, macros, history, password untouched by rollback" "grep -q 9999 /var/lib/connect-lookup/panel/favorites.ini && grep -q 'My macro' /var/lib/connect-lookup/macros/macros-$N.txt && grep -q 2001 /var/lib/connect-lookup/history/2026-11-30.log && grep -q '$H' /var/www/html/connect-lookup/panel-access.php"
  bash $NEW --uninstall --everything --yes >$S/un.log 2>&1; ck "uninstall --everything exit 0" "[ \$? = 0 ]"; snap $S/2
  ck "nothing left after update + rollback + --everything" "[ -z \"\$(left $S/0 $S/2)\" ]"; left $S/0 $S/2 | sed 's/^/        left: /'
fi
wipe; rm -rf $S
echo "RESULT: $pass passed, $fail failed"; [ $fail = 0 ]
