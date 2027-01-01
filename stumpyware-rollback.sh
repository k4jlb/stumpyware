#!/bin/bash
# ======================================================================
#  StumpyWare - rollback helper (a separate small script; the installer does not include it)
#
#  Keeps ONE previous version of StumpyWare's program files on the node, and puts it back
#  if the new version does not suit you.
#
#    Before you update:   sudo bash stumpyware-rollback.sh --save
#    To go back:          sudo bash stumpyware-rollback.sh --restore
#    What is saved:       sudo bash stumpyware-rollback.sh --status
#
#  --save keeps a copy of the program files that are installed right now. It replaces any copy
#  saved before, so only one previous version is ever kept. --restore puts that copy back, then
#  restarts the StumpyWare services. Nothing else is touched: your favorites, your Quick actions
#  buttons, the connection history, the switch password and your node's own settings stay exactly
#  as they are. The saved copy is kept after a restore (restore again any time).
#
#  StumpyWare - Copyright (C) 2026 K4JLB. Free software under the GNU General Public License,
#  version 3 or (at your option) any later version, WITHOUT ANY WARRANTY.
# ======================================================================
set -u

SAVE=/var/backups/stumpyware-rollback          # where the one saved version lives
WEB=/var/www/html/connect-lookup
CUSTOM=/etc/asterisk/custom
UNITDIR=/etc/systemd/system
TMPF=/etc/tmpfiles.d/connect-lookup.conf

# the program files StumpyWare's installer writes (settings, favorites, buttons, history and the password hash are NOT in this list)
FILES="
$WEB/index.php
$WEB/panel.css
$WEB/panel.js
$WEB/panel-words.txt
$WEB/panel-remove.txt
$WEB/panel-macros.js
$WEB/panel/index.php
$CUSTOM/conlog.sh
$CUSTOM/live.sh
$CUSTOM/track.sh
$CUSTOM/names.sh
$CUSTOM/topology.php
$CUSTOM/checkver.sh
$CUSTOM/macro.sh
$CUSTOM/panel-ami.php
$CUSTOM/whokeyed.py
$CUSTOM/keyed-watch.py
$CUSTOM/announce.py
$UNITDIR/connect-lookup-keyed.service
$UNITDIR/connect-lookup-announce.service
$UNITDIR/connect-lookup-live.service
$UNITDIR/connect-lookup-clean.service
$UNITDIR/connect-lookup-clean.timer
$UNITDIR/connect-lookup-checkver.service
$UNITDIR/connect-lookup-checkver.timer
$UNITDIR/connect-lookup-macro.service
$UNITDIR/connect-lookup-panel.service
$TMPF
"
SERVICES="connect-lookup-live.service connect-lookup-macro.service connect-lookup-panel.service connect-lookup-keyed.service connect-lookup-announce.service"

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF_USAGE'
StumpyWare rollback helper

  sudo bash stumpyware-rollback.sh --save      keep a copy of the version installed now (replaces the copy kept before)
  sudo bash stumpyware-rollback.sh --restore   put the kept copy back and restart StumpyWare
  sudo bash stumpyware-rollback.sh --status    show which version is installed and which one is kept

Run --save BEFORE you update StumpyWare. Your favorites, buttons, history and password are never touched.
EOF_USAGE
}

# the version a program file set belongs to: the one written into index.php ("var VER = '1.7.3';")
ver_of() { [ -r "$1" ] && grep -m1 -o "var VER = '[^']*'" "$1" 2>/dev/null | sed "s/var VER = '//; s/'\$//"; }

need_root() { [ "$(id -u)" -eq 0 ] || die "run this with sudo:  sudo bash $0 $1"; }

do_status() {
  local cur kept when
  cur=$(ver_of "$WEB/index.php"); [ -n "$cur" ] || cur="not installed"
  say "Installed now : $cur"
  if [ -r "$SAVE/VERSION" ]; then
    kept=$(cat "$SAVE/VERSION"); when=$(cat "$SAVE/WHEN" 2>/dev/null)
    say "Kept copy     : $kept (saved $when)"
  else
    say "Kept copy     : none yet (run --save before you update)"
  fi
}

do_save() {
  local f n=0 cur tmp kept
  need_root --save
  cur=$(ver_of "$WEB/index.php"); [ -n "$cur" ] || die "StumpyWare does not look installed here ($WEB/index.php not found)."
  # a save run AFTER an update would replace the good old copy with the new version: say so, and ask for --force
  if [ -r "$SAVE/VERSION" ]; then
    kept=$(cat "$SAVE/VERSION")
    if [ "$kept" != "$cur" ]; then
      say "Kept copy is version $kept; installed now is $cur."
      if [ "$(printf '%s\n%s\n' "$kept" "$cur" | sort -V | tail -n1)" = "$cur" ] && [ "${2:-}" != "--force" ]; then
        die "the kept copy is OLDER than what is installed. If you already updated, saving now would throw the old version away. To replace it anyway:  sudo bash $0 --save --force"
      fi
    fi
  fi
  # build the new copy next to the old one, and swap only when it is complete, so a failed save never loses the old copy
  tmp="$SAVE.new"; rm -rf "$tmp"; install -d -m 700 "$tmp/files" || die "could not make $tmp"
  : > "$tmp/LIST"
  for f in $FILES; do
    [ -f "$f" ] || continue
    install -d -m 700 "$tmp/files$(dirname "$f")" && cp -p -- "$f" "$tmp/files$f" || { rm -rf "$tmp"; die "could not copy $f"; }
    printf '%s\n' "$f" >> "$tmp/LIST"; n=$((n + 1))
  done
  [ "$n" -gt 0 ] || { rm -rf "$tmp"; die "no StumpyWare files were found to save."; }
  printf '%s\n' "$cur" > "$tmp/VERSION"; date '+%Y-%m-%d %H:%M' > "$tmp/WHEN"
  rm -rf "$SAVE.old"; if [ -d "$SAVE" ]; then mv -T "$SAVE" "$SAVE.old" || { rm -rf "$tmp"; die "could not replace the kept copy; nothing was changed."; }; fi
  mv -T "$tmp" "$SAVE" || { [ -d "$SAVE.old" ] && mv "$SAVE.old" "$SAVE"; die "could not finish saving."; }
  rm -rf "$SAVE.old"
  say "Saved version $cur ($n files) in $SAVE."
  say "Now you can update. To come back to this version:  sudo bash $0 --restore"
}

do_restore() {
  local f n=0 kept cur
  need_root --restore
  [ -r "$SAVE/VERSION" ] && [ -r "$SAVE/LIST" ] || die "there is no saved version yet. (It is made by:  sudo bash $0 --save  before an update.)"
  kept=$(cat "$SAVE/VERSION"); cur=$(ver_of "$WEB/index.php")
  say "Putting back version $kept (installed now: ${cur:-none})."
  # check the whole copy is there before anything is replaced
  while IFS= read -r f; do [ -f "$SAVE/files$f" ] || die "the saved copy is incomplete ($f is missing); nothing was changed."; done < "$SAVE/LIST"
  while IFS= read -r f; do
    case "$f" in /var/www/html/connect-lookup/*|/etc/asterisk/custom/*|/etc/systemd/system/connect-lookup-*|/etc/tmpfiles.d/connect-lookup.conf) ;; *) continue ;; esac
    install -d "$(dirname "$f")" && cp -p -- "$SAVE/files$f" "$f.rb.tmp" && mv -f -- "$f.rb.tmp" "$f" || die "could not put back $f"
    n=$((n + 1))
  done < "$SAVE/LIST"
  # who-is-keyed came with 1.7.35: going back to anything older has to take its two services off again
  if [ "$(printf '%s\n' "$kept" 1.7.35 | sort -V | head -n1)" != "1.7.35" ]; then
    for s in connect-lookup-keyed.service connect-lookup-announce.service; do systemctl disable --now "$s" >/dev/null 2>&1; done
    # 1.9.9: only files that carry the installer's marker are removed (a file of the same name that somebody else made stays)
    for f in "$UNITDIR/connect-lookup-keyed.service" "$UNITDIR/connect-lookup-announce.service" "$CUSTOM/whokeyed.py" "$CUSTOM/keyed-watch.py" "$CUSTOM/announce.py"; do
      [ -e "$f" ] && grep -q "connect-lookup-installer-v1" "$f" 2>/dev/null && rm -f "$f"
    done
    rm -f /run/connect-lookup/talker.txt
  fi
  command -v systemd-tmpfiles >/dev/null 2>&1 && systemd-tmpfiles --create "$TMPF" >/dev/null 2>&1
  systemctl daemon-reload >/dev/null 2>&1
  for s in $SERVICES; do systemctl list-unit-files "$s" >/dev/null 2>&1 && systemctl restart "$s" >/dev/null 2>&1; done
  say "Done: $n files put back, services restarted. Version now: $(ver_of "$WEB/index.php")"
  say "Reload the StumpyWare page in your browser (Ctrl+F5). Your favorites, buttons, history and password were not touched."
}

case "${1:-}" in
  --save)    do_save "$@" ;;   # passes --force through (before 1.7.6 it was lost, so --save --force never worked)
  --restore) do_restore ;;
  --status)  do_status ;;
  *)         usage ;;
esac
