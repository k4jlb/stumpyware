#!/bin/bash
# ======================================================================
#  StumpyWare - installer for AllStarLink 3 (ASL3) nodes
#
#  Adds a web page to your node that shows who is connected right now
#  and who connected during the last 24 hours (callsign, name, QRZ link,
#  how they connect, how long). Built by K4JLB.
#
#  Install:     sudo bash install-connect-lookup.sh YOURNODE
#  Check only:  sudo bash install-connect-lookup.sh YOURNODE --check
#  Remove:      sudo bash install-connect-lookup.sh --uninstall
#
#  Run it with --help for the options.
#
#  StumpyWare - Copyright (C) 2026 K4JLB
#  This program is free software: you can redistribute it and/or modify it
#  under the terms of the GNU General Public License as published by the Free
#  Software Foundation, either version 3 of the License, or (at your option)
#  any later version. It is distributed in the hope that it will be useful,
#  but WITHOUT ANY WARRANTY; without even the implied warranty of
#  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General
#  Public License for details: the LICENSE file, or https://www.gnu.org/licenses/
# ======================================================================
case "$(head -c 3000 "$0" 2>/dev/null)" in *$'\r'*) echo "This file was saved with Windows line endings. Fix it with:  sed -i 's/\r\$//' $0   and run it again."; exit 1;; esac # windows-line-ending guard

VERSION="1.9.10-rc2"
KEYED_FEATURE=yes   # "who is keyed": set to no (and raise VERSION) to take it off every node that installs that version
MARK="connect-lookup-installer-v1"
ACCESS="panel-access.php"   # the switch's settings and password hash, next to index.php (never published, never contains the plain password)
CUSTOM=/etc/asterisk/custom
LOGDIR=/var/log/asterisk/node-history
CARDDIR=/var/lib/connect-lookup   # on the SD card / disk, never in RAM: kept across reboots even where /var/log/asterisk is a RAM disk (tmpfs)
HIST=$CARDDIR/history             # the daily connection logs (YYYY-MM-DD.log); LOGDIR is used instead if this folder cannot be written
RUNDIR=/run/connect-lookup   # small folder in RAM for the fast-changing "right now" files (made again at every boot by TMPF)
TMPF=/etc/tmpfiles.d/connect-lookup.conf
KEPT=$CARDDIR/kept   # after a normal removal: the switch password's hash and the QRZ login, used again by a reinstall (only root can read them)
MACRODIR=$CARDDIR/macros   # the Quick actions lists (on the SD card), owned by the web server so the Edit macros screen can save them
MACROS=$MACRODIR/macros-   # the list of each node: $MACROS<node>.txt (never overwritten by an update)
MACROQ=$RUNDIR/macro-q   # a button press from the page waits here (in RAM) until the quick-actions service runs it
WEB=/var/www/html/connect-lookup
FBWEB=$WEB/panel   # the built-in panel page: used ONLY on a node without the connect app
FBRUN=/run/connect-lookup-panel   # the built-in panel's status file (in RAM), made by its service
FBDATA=$CARDDIR/panel   # the built-in panel's own Full control / Read-only setting, owned by the web server
FBDB=$FBDATA/settings.db
FBPATH=/connect-lookup/panel/   # what panel.txt holds while the built-in panel is used
RPT=/etc/asterisk/rpt.conf
UNITDIR=/etc/systemd/system
BK=/var/backups/connect-lookup
STAMP=$(date +%Y%m%d-%H%M%S)

NODE=""
YES=0
QRZ=0
PWSET=0
VERCHK=
DELALL=0
DELHIST=0
MODE=install
CHANGED=0
RPT_DONE=0; RPT_NEED_C=1; RPT_NEED_D=1

# ----------------------------------------------------------------------
#  Small helpers
# ----------------------------------------------------------------------
say()  { printf '%s\n' "$*"; }
note() { printf '  - %s\n' "$*"; }
warn() { printf '  WARNING: %s\n' "$*"; }

die() {
  printf '\nERROR: %s\n' "$*" >&2
  if [ "$CHANGED" = 1 ] && [ "$MODE" = uninstall ]; then
    printf '\nThe removal stopped part-way. Fix the problem above and run the uninstall again:\n  sudo bash %s --uninstall\n' "$0" >&2
  elif [ "$CHANGED" = 1 ]; then
    printf '\nThe install stopped part-way. To remove what was added, run:\n  sudo bash %s --uninstall\n' "$0" >&2
  else
    printf 'Nothing on this node was changed.\n' >&2
  fi
  exit 1
}

cancelled() {
  if [ "$CHANGED" = 1 ] && [ "$MODE" != uninstall ]; then say "Cancelled. Only the missing web server / PHP / curl packages were installed; nothing else was changed."
  else say "Cancelled. Nothing was changed."; fi
  exit 0
}

ask() {
  [ "$YES" = 1 ] && return 0
  local a
  printf '\n  %s\n  Type  y  and press Enter to go ahead, or just press Enter to cancel: ' "$1"
  read -r a </dev/tty 2>/dev/null || { printf '\n'; return 1; }
  case "$a" in y|Y|yes|YES|Yes) return 0 ;; *) return 1 ;; esac
}

usage() {
  cat <<'EOF_USAGE'
StumpyWare installer

  Install:     sudo bash install-connect-lookup.sh YOURNODE
  Check only:  sudo bash install-connect-lookup.sh YOURNODE --check
               (looks at your node and changes nothing)
  Remove:      sudo bash install-connect-lookup.sh --uninstall

Options:
  --check            run the checks only, change nothing
  --qrz              also ask for your own free QRZ.com login, so names can be
                     found for callsigns outside the US (optional)
  --password         set or change the password for the panel's Full control /
                     Read-only switch (the switch is at the top of the panel).
                     Needs StumpyWare to be
                     installed already.
  --no-version-check install with the daily "is there a newer version" look at
                     GitHub switched off (stays off through later updates)
  --version-check    switch that daily look on again
  --yes              do not ask for confirmation
  --uninstall        remove everything this installer added
  --delete-history   with --uninstall: also delete the saved connection history
  --everything       with --uninstall: leave nothing behind (history, buttons, favorites, settings and the saved old copies too)
  --help             show this text
EOF_USAGE
}

# ----------------------------------------------------------------------
#  The files this installer writes. They are stored here exactly as they
#  run on K4JLB's node; @NODE@ is replaced by your node number.
# ----------------------------------------------------------------------
emit_conlog() { cat <<'CL_EOF_CONLOG'
#!/bin/bash
# connect-lookup-installer-v1
# the daily history logs are kept on the SD card (HIST), not in /var/log/asterisk, which can be a RAM disk emptied at every boot;
# if HIST is missing or cannot be written, the old log folder is used instead (as before)
HIST=/var/lib/connect-lookup/history
H=/var/log/asterisk/node-history; [ -d $HIST ] && [ -w $HIST ] && H=$HIST
echo "$(date +%s) $(date +%F_%T) $1 $2 $3" >> $H/$(date +%F).log
# 1.7.27: wake the live loop (live.sh) so the page sees this connect / disconnect at once: one empty line into its small pipe. The pipe is opened read-write,
# which never waits for a reader, so this cannot hold Asterisk up; if the pipe is missing or cannot be written, nothing happens.
if [ -p /run/connect-lookup/live.wake ]; then ( exec 7<>/run/connect-lookup/live.wake && echo >&7 ) 2>/dev/null; fi
exit 0
CL_EOF_CONLOG
}

emit_live() { cat <<'CL_EOF_LIVE'
#!/bin/bash
# connect-lookup-installer-v1
D=/var/log/asterisk/node-history
# the fast-changing "right now" files (keyed, live, monitor, direct) go in a small folder in RAM, so the SD card is not written every few seconds;
# the daily history logs go in HIST, on the SD card, so they survive a reboot even where /var/log/asterisk is a RAM disk.
# If the RAM folder or HIST is missing or cannot be written, D is used instead (as before). Checked every round.
RUN=/run/connect-lookup
HIST=/var/lib/connect-lookup/history
R=$D; [ -d $RUN ] && [ -w $RUN ] && R=$RUN
H=$D; [ -d $HIST ] && [ -w $HIST ] && H=$HIST
# D may be on a RAM disk that is emptied at every boot: make it again if it is missing (the boot setup normally does this already)
[ -d $D ] || mkdir -p $D 2>/dev/null
URL=https://www.echolink.org/validation/node_lookup.jsp
declare -A OLD
LAST=0
LASTSCAN=0
IVL=120
declare -A PREV MISS WASDIR CUR BACK LE
. /etc/asterisk/custom/track.sh
LASTN=0
LASTP=0
# 1.7.8: the name lists (EchoLink callsigns, names, towns) are also kept on the card, because /var/log/asterisk can be a RAM disk that is
# emptied at every boot. After a boot a missing list is put back from there; anything still missing is looked up again from the source.
PC=/var/lib/connect-lookup/names
for f in elnames.txt elnum.txt aslnames.txt people.txt peopleloc.txt; do [ -s $PC/$f ] && [ ! -e $D/$f ] && cp -p $PC/$f $D/$f 2>/dev/null; done
# keyed.txt: which directly linked stations are transmitting right now (checked about five times a second; used by the page's red outline)
# plus a line RX while this node's own receiver is keyed (someone talking into this node's own radio or microphone)
# when no page has been open for 30 seconds (the page refreshes $RUN/viewed while it is open), this check slows to once every 3 seconds; the history logging below is not affected
# 1.7.1: the answer is read with bash's own string tools (no grep, tr, tail or sed started five times a second), "exec" saves a second
# process for asterisk and stat, and the pause uses bash's read with a time limit on an empty pipe instead of starting the sleep program
# (if that pipe cannot be made, sleep is used as before)
( /usr/bin/python3 -I /etc/asterisk/custom/keyed-watch.py @NODE@   # 1.7.35: lighter check, one open connection; the loop below runs only if this ends
  CK=0; SLOW=0; SFD=; LKP=
  { exec {SFD}<> <(:); } 2>/dev/null || SFD=
  nap() { if [ -n "$SFD" ]; then read -r -t "$1" -u "$SFD" _; [ $? -gt 128 ] && return; SFD=; fi; sleep "$1"; }
  while true; do
    R=$D; [ -d $RUN ] && [ -w $RUN ] && R=$RUN
    v=$(exec /usr/sbin/asterisk -rx "rpt show variables @NODE@" 2>/dev/null)
    k=
    case $v in *RPT_ALINKS=*) a=${v%%RPT_ALINKS=*}; b=${v#*RPT_ALINKS=}; k=${a##*$'\n'}RPT_ALINKS=${b%%$'\n'*};; esac
    if [ -n "$k" ]; then
      # the same lines as before: every link after the count that ends in TK or RK (without those two letters), then RX if this node's receiver is keyed
      o=; a=${k#*=}
      if [[ $a == *,* ]]; then
        a=${a#*,},
        while [[ $a == *,* ]]; do b=${a%%,*}; a=${a#*,}; [[ $b == *[TR]K ]] && o+=${b%??}$'\n'; done
      fi
      [[ $v == *RPT_RXKEYED=1* ]] && o+=RX$'\n'
      printf '%s' "$o" > $R/keyed.tmp
      mv -f $R/keyed.tmp $R/keyed.txt
      # 1.7.27-rc3: the node's own list of its links WITH the stations behind each link (RPT_LINKS, one line such as 3,T684972,T684971,TKV4NI: every direct link is followed
      # by the list its neighbour sent), and the names of the direct links in the same order (from RPT_ALINKS, to know where each group starts). Kept in links.txt (two lines)
      # only when it changed (no extra program started). The page reads it to show "via <link>" for stations behind a link.
      lk=
      case $v in *RPT_LINKS=*) b=${v#*RPT_LINKS=}; lk=${b%%$'\n'*}; lk=${lk%$'\r'};; esac
      hd=; a=${k#*=}
      if [[ $a == *,* ]]; then
        a=${a#*,},
        while [[ $a == *,* ]]; do b=${a%%,*}; a=${a#*,}; [[ $b == 000000?? ]] || hd+=${hd:+,}${b%??}; done
      fi
      [[ $lk =~ ^[0-9]+(,[A-Za-z][A-Za-z0-9-]*)*$ && $hd =~ ^[A-Za-z0-9,-]*$ ]] || { lk=; hd=; }
      if [ "$lk|$hd" != "$LKP" ]; then LKP="$lk|$hd"; printf '%s\n%s\n' "$lk" "$hd" > $R/links.tmp && mv -f $R/links.tmp $R/links.txt; fi
    fi
    printf -v t '%(%s)T' -1
    if [ "$t" -ge "$CK" ]; then
      CK=$((t + 1)); SLOW=0
      m=$(exec stat -c %Y $RUN/viewed 2>/dev/null)
      [[ $m =~ ^[0-9]+$ ]] && [ $((t - m)) -ge 30 ] && SLOW=1
    fi
    if [ "$SLOW" = 1 ]; then nap 3; else nap 0.2; fi
  done ) &
# 1.7.1: the history loop below (every 3 seconds) reads Asterisk's answers and the small "right now" files with bash's own tools
# (cl_* functions here and in track.sh) instead of starting grep, tr, cut, awk, cat, date and sleep every round. The files it writes
# are byte-for-byte the same as before. Anything unusual (an answer or file that is not plain ASCII text, a file that cannot be read
# the normal way, two or more listen-only links whose order the old awk decided) is handed to the same commands as before.
# the live and monitor lists from $raw ("rpt nodes"), as the old grep/tr/cut/awk pipelines made them: CL_LV = the live list,
# CL_MI = the lines the old monitor awk read, CL_MC = how many listen-only names there are, CL_MN = that name when there is one
cl_nodes() {
  local a l f x
  local -A seen=() tt=() rr=()
  CL_LV=; CL_MI=; CL_MN=; CL_MC=0
  a=$raw$'\n'
  while [[ $a == *$'\n'* ]]; do
    l=${a%%$'\n'*}; a=${a#*$'\n'}
    [[ $l == *'*'* ]] && continue
    l+=,
    while [[ $l == *,* ]]; do
      f=${l%%,*}; l=${l#*,}; f=${f//[$' \t']/}
      [[ $f == [TR]?* ]] && cl_an "${f:1}" || continue
      x=${f:1}
      [ "$x" = "@NODE@" ] && continue
      [ -n "${seen[$x]}" ] || { seen[$x]=1; CL_LV+=$x$'\n'; }
      CL_MI+=$f$'\n'
      if [[ $f == T* ]]; then tt[$x]=1; else rr[$x]=1; fi
    done
  done
  for x in "${!rr[@]}"; do [ -n "${tt[$x]}" ] && continue; CL_MC=$((CL_MC + 1)); CL_MN=$x$'\n'; done
}
# true when every start time kept in OLD is a plain number, so the time arithmetic in cl_direct cannot fail
cl_oldok() { local o; for o in "${OLD[@]}"; do [[ $o =~ ^(0|-?[123456789][0123456789]{0,17})$ ]] || return 1; done; }
# direct.txt lines from $LST ("rpt lstats"): the body of the old grep | while loop, without the grep and the subshell
cl_direct() {
  local a l n ct h m s ms t o d
  local -a f
  a=$LST$'\n'
  while [[ $a == *$'\n'* ]]; do
    l=${a%%$'\n'*}; a=${a#*$'\n'}
    [[ $l == *' IN '* || $l == *' OUT '* ]] || continue
    read -r -a f <<< "$l"
    n=${f[0]}; ct=${f[${#f[@]}-2]}
    [[ $ct =~ ^[0-9]+:[0-9]+:[0-9]+:[0-9]+$ ]] || continue
    IFS=: read -r h m s ms <<< "$ct"
    t=$((now - 10#$h*3600 - 10#$m*60 - 10#$s))
    o=${OLD[$n]:-0}; d=$((t-o)); if [ ${d#-} -le 3 ]; then t=$o; fi
    echo "$n $t"
  done
  return 0
}
# direct-starts.txt as text (CL_DS) when it can be read plainly (CL_DSOK=1), so "is this line already in it" needs no grep
cl_ds_load() {
  local f=$D/direct-starts.txt
  CL_DS=; CL_DSOK=0
  if [ ! -e "$f" ] && [ ! -L "$f" ]; then CL_DSOK=1
  elif [ -f "$f" ] && [ -r "$f" ]; then
    IFS= read -r -d '' CL_DS < "$f" && { CL_DS=; return; }
    if cl_txt "$CL_DS"; then CL_DSOK=1; else CL_DS=; fi
  fi
}
# lm: the listen-only links found only in lstats, as the old grep | awk | grep | grep | grep -f live.txt pipeline made it;
# CL_LVF = live.txt as read (CL_LVOK=1), used instead of cat when lm is added to it
cl_lm() {
  local a l x
  local -A have=()
  CL_LVOK=0; CL_LVF=; lm=
  [[ $LST != *$'\r'* ]] || return 1
  [ -f $R/live.txt ] && [ -r $R/live.txt ] || return 1
  IFS= read -r -d '' CL_LVF < $R/live.txt && return 1
  cl_txt "$CL_LVF" || return 1
  a=$CL_LVF$'\n'
  while [[ $a == *$'\n'* ]]; do l=${a%%$'\n'*}; a=${a#*$'\n'}; have[x$l]=1; done
  a=$LST$'\n'
  while [[ $a == *$'\n'* ]]; do
    l=${a%%$'\n'*}; a=${a#*$'\n'}
    [[ $l == *' IN '*ESTABLISHED* || $l == *' OUT '*ESTABLISHED* ]] || continue
    x=${l#"${l%%[!$' \t']*}"}; x=${x%%[$' \t']*}
    cl_an "$x" && [ "$x" != "@NODE@" ] && [ -z "${have[x$x]}" ] || continue
    lm+=$x$'\n'
  done
  lm=${lm%$'\n'}; CL_LVOK=1
}
# the pause between rounds: bash's read with a time limit on an empty pipe instead of the sleep program (as in the keyed loop);
# if that pipe cannot be made, or the read ever ends early, sleep is used for good
CL_SFD=
{ exec {CL_SFD}<> <(:); } 2>/dev/null || CL_SFD=
# 1.7.27: the pause between rounds waits on a small named pipe (live.wake in the RAM folder) instead of an empty pipe. conlog.sh (the connect / disconnect
# hook of Asterisk) writes one empty line into it the moment a link is made or dropped, the pause then ends at once and the list is read again, so a new
# or dropped link shows without waiting out the 3 seconds. Without that line the pause is exactly as before (3 seconds). If the pipe cannot be made, the old
# empty pipe is used, and if that cannot be made either, sleep.
CL_SFD=
if [ -d $RUN ] && [ -w $RUN ]; then
  [ -p $RUN/live.wake ] || { rm -f $RUN/live.wake; mkfifo -m 660 $RUN/live.wake; } 2>/dev/null
  { exec {CL_SFD}<> $RUN/live.wake; } 2>/dev/null || CL_SFD=
fi
if [ -z "$CL_SFD" ]; then { exec {CL_SFD}<> <(:); } 2>/dev/null || CL_SFD=; fi
# 1.9.4: the callsign of an EchoLink station as the hub it is linked to gives it (elown.txt: stations linked to this node; eltold.txt: behind other hubs that run
# StumpyWare). Asterisk picks an EchoLink number by the caller's internet address, so the number alone can be somebody else's. One line per visit in elcalls.txt, beside
# the history logs: "time number callsign". Only a callsign heard after the last round in which that number was NOT connected is used: the number may have had
# another owner before (Asterisk's list can be some 10 seconds late, so one that was heard for the first time just before that round is used as well). "-" instead of a callsign: that station left (told by the two programs above, or seen here), so the callsign before that line is over.
# rc3: when another callsign follows (or the same one, after its hub said that it had left) and Asterisk's list never showed the gap, a "D" and a "C" are logged: a new visit.
# elold.txt: the EchoLink numbers that have been connected for 30 seconds: the page may look those up by number.
declare -A ELSEEN ELCALL ELAT ELOFF ELWAS ELNEW
ELPRUNE=0
ELOLD=-
printf -v ELABS '%(%s)T' -1   # the last round with a real answer of Asterisk, before this one (for a station that is new now: it was not connected then)
el_calls() {
  local a n c t f x
  local -A here=() say=() first=()
  [ -f $R/live.txt ] || return 0
  while read -r n; do [[ $n == 3?????? && $n != *[!0-9]* ]] && { here[$n]=1; [ -n "${ELSEEN[$n]}" ] || ELSEEN[$n]=$ELABS; }; done < $R/live.txt
  for n in "${!ELSEEN[@]}"; do [ -n "${here[$n]}" ] || { [ -z "${ELCALL[$n]}" ] || echo "$now $n -" >> $H/elcalls.txt; [ -z "${ELCALL[$n]}" ] || { ELOFF[$n]=$now; ELWAS[$n]=${ELCALL[$n]}; }; unset "ELSEEN[$n]" "ELCALL[$n]" "ELAT[$n]" "ELNEW[$n]"; } 2>/dev/null; done
  x=; for n in "${!here[@]}"; do [ -n "${ELNEW[$n]}" ] || ELNEW[$n]=$now; [ $((now - ELNEW[$n])) -ge 30 ] && x+=$n$'\n'; done
  [ "$x" = "$ELOLD" ] || { ELOLD=$x; printf '%s' "$x" > $R/elold.tmp && mv -f $R/elold.tmp $R/elold.txt; } 2>/dev/null
  [ "$OKLIVE" = 1 ] && ELABS=$now
  [ ${#here[@]} -gt 0 ] || return 0
  for f in $RUN/eltold.txt $RUN/elown.txt; do
    [ -f $f ] && [ -r $f ] || continue
    while read -r n c t x; do
      [ "$c" = - ] && [ -n "${here[$n]}" ] && [ -z "${say[$n]}" ] && say[$n]=-
      [[ -n ${here[$n]} && $c =~ ^[A-Z0-9]+(/[A-Z0-9]+)?(-[A-Z])?$ && $t =~ ^[1-9][0-9]{8,10}$ ]] || continue
      [[ $x =~ ^[1-9][0-9]{8,10}$ ]] || x=0
      { [ $t -gt ${ELSEEN[$n]} ] || [ $x -ge $((ELSEEN[$n] - 12)) ]; } && [ $((now - t)) -lt 1200 ] || continue
      say[$n]=$c; first[$n]=$x
    done < $f
  done
  for n in "${!say[@]}"; do
    if [ "${say[$n]}" = - ]; then [ -z "${ELCALL[$n]}" ] || { echo "$now $n -" >> $H/elcalls.txt; ELOFF[$n]=$now; ELWAS[$n]=-; } 2>/dev/null; unset "ELCALL[$n]" "ELAT[$n]"; continue; fi
    [ -z "${ELOFF[$n]}" ] && [ -n "${ELCALL[$n]}" ] && [ "${ELCALL[$n]}" != "${say[$n]}" ] && { ELOFF[$n]=$((now - 1)); ELWAS[$n]=-; }
    if [ -n "${ELOFF[$n]}" ]; then
      if [ "${ELWAS[$n]}" != "${say[$n]}" ]; then
        read -r a f c < <(grep -h " [CD] @NODE@ $n\$" $(ls $H/20??-??-??.log 2>/dev/null | tail -n 3) /dev/null 2>/dev/null | tail -n 1)
        x=${first[$n]}; [ $x -ge ${ELOFF[$n]} ] && [ $x -lt $now ] || x=$((now - 1))
        [[ $c == C* ]] && [ "$a" -lt "${ELOFF[$n]}" ] && printf '%s %(%F_%T)T %s @NODE@ %s\n' "$x" "$x" D "$n" "$x" "$x" C "$n" >> $H/$(date +%F).log
      fi
      unset "ELOFF[$n]" "ELWAS[$n]"
    fi
    [ "${ELCALL[$n]}" = "${say[$n]}" ] && [ $((now - ELAT[$n])) -lt 86400 ] && continue   # noted again once a day: old lines are dropped after 3 days, and a station can stay for weeks
    echo "$now $n ${say[$n]}" >> $H/elcalls.txt 2>/dev/null && { ELCALL[$n]=${say[$n]}; ELAT[$n]=$now; LASTN=0; }   # LASTN=0: its name and town are looked up right away
  done
  if [ $((now - ELPRUNE)) -ge 3600 ]; then ELPRUNE=$now
    [ -s $H/elcalls.txt ] && awk -v c=$((now - 259200)) '$1 >= c' $H/elcalls.txt > $H/elcalls.tmp 2>/dev/null && mv -f $H/elcalls.tmp $H/elcalls.txt; fi
  return 0
}
cl_nap() {
  local s
  if [ -n "$CL_SFD" ]; then
    read -r -t "$1" -u "$CL_SFD" _; s=$?
    if [ $s -eq 0 ]; then while read -r -t 0 -u "$CL_SFD" _; do read -r -t 1 -u "$CL_SFD" _ || break; done; return; fi   # woken: read the list now (extra wake-ups that piled up are dropped)
    [ $s -gt 128 ] && return
    CL_SFD=
  fi
  sleep "$1"
}
while true; do
  R=$D; [ -d $RUN ] && [ -w $RUN ] && R=$RUN
  H=$D; [ -d $HIST ] && [ -w $HIST ] && H=$HIST
  # OKLIVE=1 only when Asterisk really answered (the answer has its CONNECTED NODES heading, even if it says <NONE>)
  OKLIVE=0
  raw=$(exec /usr/sbin/asterisk -rx "rpt nodes @NODE@" 2>/dev/null); rc=$?
  CL_RAW=0; cl_txt "$raw" && CL_RAW=1
  if [ $rc -eq 0 ] && if [ $CL_RAW = 1 ]; then [[ $raw == *'CONNECTED NODES'* ]]; else grep -q 'CONNECTED NODES' <<< "$raw"; fi; then
    OKLIVE=1
    if [ $CL_RAW = 1 ]; then cl_nodes; printf '%s' "$CL_LV" > $R/live.tmp
    else grep -v '\*' <<< "$raw" | tr ',' '\n' | tr -d ' \t' | grep -E '^[TR][0-9A-Za-z-]+$' | cut -c2- | grep -vx @NODE@ | awk '!seen[$0]++' > $R/live.tmp; fi
    mv -f $R/live.tmp $R/live.txt
    # monitor.txt: stations connected listen-only (shown R, never also T), for the (M) mark beside the node number on the page
    # (with two or more of them the old awk still writes the list, so their order stays the same)
    if [ $CL_RAW = 1 ] && [ $CL_MC -le 1 ]; then printf '%s' "$CL_MN" > $R/monitor.tmp
    elif [ $CL_RAW = 1 ]; then printf '%s' "$CL_MI" | awk '{m=substr($0,1,1); n=substr($0,2); if (m=="T") t[n]=1; else r[n]=1} END {for (n in r) if (!(n in t)) print n}' > $R/monitor.tmp
    else grep -v '\*' <<< "$raw" | tr ',' '\n' | tr -d ' \t' | grep -E '^[TR][0-9A-Za-z-]+$' | grep -vx '[TR]@NODE@' | awk '{m=substr($0,1,1); n=substr($0,2); if (m=="T") t[n]=1; else r[n]=1} END {for (n in r) if (!(n in t)) print n}' > $R/monitor.tmp; fi
    mv -f $R/monitor.tmp $R/monitor.txt
  fi
  printf -v now '%(%s)T' -1
  OLD=()
  if [ -e $R/direct.txt ]; then CL_F=$R/direct.txt; else CL_F=$D/direct.txt; fi
  if [ -f "$CL_F" ] && [ -r "$CL_F" ]; then while read -r n s; do OLD[$n]=$s; done < "$CL_F"
  elif [ ! -e "$CL_F" ] && [ ! -L "$CL_F" ]; then :
  else while read -r n s; do OLD[$n]=$s; done < <(if [ -e $R/direct.txt ]; then cat $R/direct.txt; else cat $D/direct.txt; fi 2>/dev/null); fi
  LST=$(exec /usr/sbin/asterisk -rx "rpt lstats @NODE@" 2>/dev/null) || LST=FAIL
  : > $R/direct.tmp
  CL_LS=0; [ "$LST" != FAIL ] && cl_txt "$LST" && CL_LS=1
  if [ $CL_LS = 1 ] && cl_oldok && cl_direct > $R/direct.tmp; then :
  else
  : > $R/direct.tmp
  [ "$LST" != FAIL ] && grep -E " (IN|OUT) " <<< "$LST" | while read -r -a f; do
    n=${f[0]}; ct=${f[${#f[@]}-2]}
    [[ $ct =~ ^[0-9]+:[0-9]+:[0-9]+:[0-9]+$ ]] || continue
    IFS=: read -r h m s ms <<< "$ct"
    t=$((now - 10#$h*3600 - 10#$m*60 - 10#$s))
    o=${OLD[$n]:-0}; d=$((t-o)); if [ ${d#-} -le 3 ]; then t=$o; fi
    echo "$n $t"
  done > $R/direct.tmp
  fi
  cl_ds_load
  while read -r n t; do
    if [ "$CL_DSOK" = 1 ] && [[ $n != -* ]] && cl_an "$n" && [[ $t =~ ^-?[0123456789]+$ ]]; then
      [[ $'\n'$CL_DS$'\n' == *$'\n'"$n $t"$'\n'* ]] || { echo "$n $t" >> $D/direct-starts.txt && CL_DS+="$n $t"$'\n' || CL_DSOK=0; }
    else CL_DSOK=0; grep -qx "$n $t" $D/direct-starts.txt 2>/dev/null || echo "$n $t" >> $D/direct-starts.txt; fi
  done < $R/direct.tmp
  if [ "$LST" != FAIL ]; then mv -f $R/direct.tmp $R/direct.txt; else [ -e $R/direct.txt ] || cp -p $D/direct.txt $R/direct.txt 2>/dev/null; touch $R/direct.txt; OKLIVE=0; fi
  # a listen-only link (local monitor) is left out of "rpt nodes" by Asterisk but is in lstats: add every fully connected link from lstats to the live list
  if [ "$OKLIVE" = 1 ]; then
    if [ $CL_LS = 1 ] && cl_lm; then :
    else CL_LVOK=0; lm=$(grep -E " (IN|OUT) .*ESTABLISHED" <<< "$LST" | awk '{print $1}' | grep -E '^[0-9A-Za-z-]+$' | grep -vx @NODE@ | grep -vxF -f $R/live.txt); fi
    if [ -n "$lm" ]; then { if [ "$CL_LVOK" = 1 ]; then printf '%s' "$CL_LVF"; else cat $R/live.txt; fi; echo "$lm"; } > $R/live.tmp && mv -f $R/live.tmp $R/live.txt; echo "$lm" >> $R/monitor.txt; fi
  fi
  if [ $((now - LAST)) -ge 60 ]; then
    LAST=$now
    ( /usr/bin/flock -n 9 || exit 0
    # 1.7.8: every EchoLink station that is connected now OR shown in the 24-hour history (today and yesterday logs) and has no callsign
    # yet is looked up straight on echolink.org (the node list of Asterisk first), whether or not it was ever seen connected here.
    # Connected ones come first. At most 8 web lookups per minute, 1 s apart. A lookup that could not reach the site (no internet, error
    # answer) is tried again in 5 minutes and is never counted as "not found"; a real "not found" is tried again after 1 hour, then 6 hours,
    # then every 24 hours (elmiss.txt: station, time, number of misses).
    EDB=; ELMOD=1; NW=0
    for n in $( { grep -E "^3[0-9]{6}$" $R/live.txt | cut -c2-; cat ${H:-$D}/$(date +%F).log ${H:-$D}/$(date -d yesterday +%F).log 2>/dev/null | awk '{print $5}' | grep -E "^3[0-9]{6}$" | cut -c2-; } | awk '!s[$0]++' ); do
      q=$((10#$n))
      grep -q "^$n|" $D/elnames.txt 2>/dev/null && continue
      grep -q "^3$n|" /var/www/html/connect-lookup/names.txt 2>/dev/null && continue
      mm=$(grep "^$n " $D/elmiss.txt 2>/dev/null | head -n1)
      m=$(echo "$mm" | cut -d" " -f2); k=$(echo "$mm" | cut -d" " -f3)
      [[ $k =~ ^[0-9]+$ ]] || k=0
      wt=3600; [ $k -ge 2 ] && wt=21600; [ $k -ge 3 ] && wt=86400
      if [[ $m =~ ^[0-9]+$ ]] && [ $((now - m)) -lt $wt ]; then continue; fi
      # 1.7.27-rc3: this one station is asked from Asterisk's own EchoLink list ("echolink dbget nodename N", N without the leading 3), not the whole list ("dbdump") every run.
      # A node without the EchoLink module answers "No such command": it is not asked again in this run, and echolink.org (below) stays the fallback, as it is when dbget has nothing
      c=
      if [ $ELMOD = 1 ]; then
        EDB=$(/usr/sbin/asterisk -rx "echolink dbget nodename $q" 2>/dev/null)
        case $EDB in *"No such command"*|*"nknown command"*) ELMOD=0;; esac
        c=$(printf '%s\n' "$EDB" | grep -E "^$q\|" | head -n1 | cut -d"|" -f2)
      fi
      net=1
      if [ -z "$c" ]; then
        [ $NW -ge 8 ] && break
        NW=$((NW + 1)); sleep 1
        curl -s -m 10 -c $D/el.jar $URL > /dev/null
        r=$(curl -s -m 10 -b $D/el.jar -d "call=$q" -w '\n%{http_code}' $URL)
        [ "${r##*$'\n'}" = 200 ] && net=0
        c=$(printf '%s' "${r%$'\n'*}" | tr -d "\r\n" | grep -oE "<td>[^<]+</td><td align=\"right\">$q</td>" | sed "s/<td>\([^<]*\)<\/td>.*/\1/" | head -n1)
      fi
      if [ -n "$c" ]; then
        echo "$n|$c|" >> $D/elnames.txt
        sed -i "/^$n /d" $D/elmiss.txt 2>/dev/null
      elif [ $net = 1 ]; then
        # the site could not be reached: not a miss, try again in 5 minutes
        sed -i "/^$n /d" $D/elmiss.txt 2>/dev/null
        echo "$n $((now - wt + 300)) $k" >> $D/elmiss.txt
      else
        sed -i "/^$n /d" $D/elmiss.txt 2>/dev/null
        echo "$n $now $((k + 1))" >> $D/elmiss.txt
      fi
    done
    # 1.7.8: the same for an AllStarLink node (connected now or in the 24-hour history) that has no callsign in this node's own node list
    # (astdb.txt) yet: its record is asked from the AllStarLink stats site, and its callsign is saved in aslnames.txt (node|callsign|).
    # The callsign is the node's label if that is a callsign, else a callsign at the start of the label, else the owner's login callsign.
    # Same limits as above (aslmiss.txt: node, time, number of misses). At most 5 stats lookups per minute, 1 s apart.
    ASAST=/var/lib/asterisk/astdb.txt; ACSRE="^([A-Z][A-Z0-9]{0,2}|[0-9][A-Z][A-Z0-9]?|[0-9]{2}[A-Z])[0-9][A-Z]{1,4}$"
    ASJ='$j = json_decode(stream_get_contents(STDIN), true); if (!is_array($j)) { echo "BAD"; exit; }
      foreach ([$j["stats"]["user_node"] ?? null, $j["node"] ?? null, $j["stats"]["node"] ?? null, $j["user_node"] ?? null] as $u) {
        if (!is_array($u) || !is_scalar($u["User_ID"] ?? null)) continue;
        if (isset($u["name"]) && trim((string)$u["name"]) !== $argv[1]) continue;
        echo "OK|" . preg_replace("/[^A-Za-z0-9 .\/-]/", "", is_scalar($u["callsign"] ?? null) ? trim((string)$u["callsign"]) : "") . "|" . preg_replace("/[^A-Za-z0-9-]/", "", trim((string)$u["User_ID"])); exit; }
      echo "NONE";'
    # 1.8.8: before the one-at-a-time questions below: ONE question for up to 40 nodes (topology.php --names: the multi-nodes call). A node whose label is (or starts with) a callsign is
    # saved at once; a node the site says does not exist is put in the misses list; the rest (a label that is not a callsign, where the owner's login is needed) is asked one at a time below as before.
    BL=$( { grep -E "^[0-9]+$" $R/live.txt; cat ${H:-$D}/$(date +%F).log ${H:-$D}/$(date -d yesterday +%F).log 2>/dev/null | awk '{print $5}' | grep -E "^[0-9]+$"; } | grep -vE "^3[0-9]{6}$" | grep -vx @NODE@ | awk '!s[$0]++' | while read -r n; do
      awk -F"|" -v n="$n" '$1 == n && $2 != "" {f = 1} END {exit !f}' $ASAST 2>/dev/null && continue
      grep -q "^$n|" $D/aslnames.txt 2>/dev/null && continue
      mm=$(grep "^$n " $D/aslmiss.txt 2>/dev/null | head -n1); m=$(echo "$mm" | cut -d" " -f2); k=$(echo "$mm" | cut -d" " -f3)
      [[ $k =~ ^[0-9]+$ ]] || k=0; wt=3600; [ $k -ge 2 ] && wt=21600; [ $k -ge 3 ] && wt=86400
      if [[ $m =~ ^[0-9]+$ ]] && [ $((now - m)) -lt $wt ]; then continue; fi
      echo "$n"
    done | head -n 40 | tr '\n' ' ')
    if [ -n "$BL" ]; then
      /usr/bin/php /etc/asterisk/custom/topology.php --names $BL 2>/dev/null | while IFS='|' read -r n st lab; do
        if [ "$st" = NONE ]; then
          mm=$(grep "^$n " $D/aslmiss.txt 2>/dev/null | head -n1); k=$(echo "$mm" | cut -d" " -f3); [[ $k =~ ^[0-9]+$ ]] || k=0
          sed -i "/^$n /d" $D/aslmiss.txt 2>/dev/null; echo "$n $now $((k + 1))" >> $D/aslmiss.txt
        elif [ "$st" = OK ]; then
          lb=$(echo "${lab%%-*}" | tr a-z A-Z); fw=$(echo "${lab%% *}" | tr a-z A-Z); fw=${fw%%-*}; c=
          if echo "$lb" | grep -qE "$ACSRE"; then c=$lb; elif echo "$fw" | grep -qE "$ACSRE"; then c=$fw; fi
          # a callsign-looking label with a digit and four letters (P0WELL) may give way to a different owner callsign: left to the one-at-a-time question
          [ -n "$c" ] && ! [[ "$c" =~ [0-9][A-Z]{4}$ ]] && { echo "$n|$c|" >> $D/aslnames.txt; sed -i "/^$n /d" $D/aslmiss.txt 2>/dev/null; }
        fi
      done
    fi
    NA=0
    for n in $( { grep -E "^[0-9]+$" $R/live.txt; cat ${H:-$D}/$(date +%F).log ${H:-$D}/$(date -d yesterday +%F).log 2>/dev/null | awk '{print $5}' | grep -E "^[0-9]+$"; } | grep -vE "^3[0-9]{6}$" | grep -vx @NODE@ | awk '!s[$0]++' ); do
      awk -F"|" -v n="$n" '$1 == n && $2 != "" {f = 1} END {exit !f}' $ASAST 2>/dev/null && continue
      grep -q "^$n|" $D/aslnames.txt 2>/dev/null && continue
      mm=$(grep "^$n " $D/aslmiss.txt 2>/dev/null | head -n1)
      m=$(echo "$mm" | cut -d" " -f2); k=$(echo "$mm" | cut -d" " -f3)
      [[ $k =~ ^[0-9]+$ ]] || k=0
      wt=3600; [ $k -ge 2 ] && wt=21600; [ $k -ge 3 ] && wt=86400
      if [[ $m =~ ^[0-9]+$ ]] && [ $((now - m)) -lt $wt ]; then continue; fi
      m429=$(stat -c %Y $R/stats-429 2>/dev/null) || m429=0; [ $((now - m429)) -lt 300 ] && break   # 1.7.27: the stats site said "slow down" a moment ago; 1.7.39: now 5 minutes for every kind of question
      [ $NA -ge 5 ] && break
      /usr/bin/php /etc/asterisk/custom/topology.php --slot; [ $? = 1 ] && break   # 1.7.34: out of questions for this minute; asked again on a later pass
      NA=$((NA + 1)); sleep 1
      # 1.8.7: AllStarLink's new address first (api.allstarlink.org/v1/stats/NODE, same answer), the old one (stats.allstarlink.org/api/stats/NODE) only when the new one gives no
      # answer at all or a server error (5xx). Every try counts against the same limit (the second asks for its own slot); a 429 from either one pauses everything (below).
      r=; hc=0; SBN=0
      for SB in https://api.allstarlink.org/v1/stats/ https://stats.allstarlink.org/api/stats/; do
        if [ $SBN -gt 0 ]; then /usr/bin/php /etc/asterisk/custom/topology.php --slot; [ $? = 1 ] && break; sleep 1; fi
        SBN=$((SBN + 1))
        r=$(curl -s -m 8 --compressed -A ConnectLookup/1 -H "Accept: application/json" -w '\n%{http_code}' "$SB$n")
        hc=${r##*$'\n'}
        [[ $hc =~ ^[1-4][0-9][0-9]$ ]] && break
      done
      res=NONE; c=
      [ "$hc" = 429 ] && { : > $R/stats-429 2>/dev/null; break; }   # 1.7.27: one pause of 60 s for everything that asks the stats site; this node is asked again later
      if [ "$hc" = 200 ]; then res=$(printf '%s' "${r%$'\n'*}" | /usr/bin/php -r "$ASJ" "$n" 2>/dev/null)
      elif [ "$hc" = 404 ]; then res=NONE; else res=BAD; fi
      case "$res" in
        OK\|*) lab=${res#OK|}; own=${lab#*|}; lab=${lab%%|*}
          lb=$(echo "${lab%%-*}" | tr a-z A-Z); ob=$(echo "${own%%-*}" | tr a-z A-Z)
          echo "$ob" | grep -qE "$ACSRE" || ob=
          fw=$(echo "${lab%% *}" | tr a-z A-Z); fw=${fw%%-*}
          if echo "$lb" | grep -qE "$ACSRE"; then c=$lb
          elif echo "$fw" | grep -qE "$ACSRE"; then c=$fw; lb=$fw
          else c=$ob; lb=; fi
          # a callsign-looking label with a digit and four letters (P0WELL) gives way to a different owner callsign
          [ -n "$lb" ] && [ -n "$ob" ] && [ "$lb" != "$ob" ] && [[ "$lb" =~ [0-9][A-Z]{4}$ ]] && c=$ob ;;
        BAD) c=; ;;
      esac
      if [ -n "$c" ]; then
        echo "$n|$c|" >> $D/aslnames.txt
        sed -i "/^$n /d" $D/aslmiss.txt 2>/dev/null
      elif [ "$res" = BAD ] || [ "$hc" != 200 -a "$hc" != 404 ]; then
        sed -i "/^$n /d" $D/aslmiss.txt 2>/dev/null
        echo "$n $((now - wt + 300)) $k" >> $D/aslmiss.txt
      else
        sed -i "/^$n /d" $D/aslmiss.txt 2>/dev/null
        echo "$n $now $((k + 1))" >> $D/aslmiss.txt
      fi
    done
    # 1.7.8: keep a copy of the name lists on the card (only when they changed and are not shorter than the copy); 1.7.39: written to a .tmp file first, then renamed, so a power cut cannot leave a half-written list
    PC=/var/lib/connect-lookup/names
    if [ -d $PC ] && [ -w $PC ]; then for f in elnames.txt elnum.txt aslnames.txt people.txt peopleloc.txt; do
      [ -s $D/$f ] && ! cmp -s $D/$f $PC/$f 2>/dev/null && [ "$(wc -l < $D/$f)" -ge "$(wc -l < $PC/$f 2>/dev/null || echo 0)" ] && cp -p $D/$f $PC/$f.tmp 2>/dev/null && mv -f $PC/$f.tmp $PC/$f 2>/dev/null
    done; fi
 ) 9>$D/names.lock </dev/null >/dev/null 2>&1 &
  fi
  if [ $((now - LASTP)) -ge 3600 ] && [ -f $D/direct-starts.txt ]; then LASTP=$now; awk -v c=$((now - 259200)) '$2 >= c' $D/direct-starts.txt > $D/direct-starts.tmp && mv -f $D/direct-starts.tmp $D/direct-starts.txt; fi
  if [ $((now - LASTN)) -ge 60 ]; then LASTN=$now; /usr/bin/flock -n $D/names.lock /etc/asterisk/custom/names.sh >/dev/null 2>&1 & fi
  track
  el_calls
  if [ "${NEWC:-0}" = 1 ]; then NEWC=0; LASTSCAN=0; LAST=0; /usr/bin/flock $D/names.lock /etc/asterisk/custom/names.sh >/dev/null 2>&1 & fi
  if [ "${SCANUNTIL:-0}" -gt "$now" ]; then IVL=15; else IVL=120; fi
  if [ $((now - LASTSCAN)) -ge $IVL ]; then LASTSCAN=$now; /usr/bin/php /etc/asterisk/custom/topology.php @NODE@ >/dev/null 2>&1 & fi
  cl_nap 3
done
CL_EOF_LIVE
}

emit_track() { cat <<'CL_EOF_TRACK'
# connect-lookup-installer-v1
declare -A LT
# 1.7.1: helpers so the history loop (live.sh, every 3 seconds) and track() below need no grep, cut, tr, ls, tail, cat, awk or date
# each round. Every one of them gives exactly what the old commands gave; when they cannot be sure (text that is not plain ASCII,
# a file that cannot be read the normal way) they say so and the old commands are used.
# CL_TXT: plain printable ASCII, tab, CR and LF only (every character written out, so the locale does not matter)
CL_TXT=$'^[] !"#$%&\'()*+,./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\^_`abcdefghijklmnopqrstuvwxyz{|}~\t\r\n-]*$'
CL_AN=0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-
cl_txt() { [ -n "$CL_TXT" ] && [[ $1 =~ $CL_TXT ]]; }
# true for a name made only of letters, digits and dashes (what the old grep -E '[0-9A-Za-z-]+' allowed)
cl_an() { [ -n "$1" ] && [[ $1 != *[!$CL_AN]* ]]; }
# start time (epoch) of the running Asterisk, taken from Asterisk itself (the process start time shown by ps can be several seconds off), or nothing if it is not running; every link dies with the process
ast_start() {
  local u
  u=$(${CL_ASTERISK:-/usr/sbin/asterisk} -rx "core show uptime seconds" 2>/dev/null | awk '/^System uptime:/ {print $3; exit}')
  [[ $u =~ ^[0-9]+$ ]] && echo $((now - u))
}
# 1.7.1: sets AST to what $(ast_start) gave, without the extra processes (the answer is read by awk only if it is not plain text;
# an answer with a NUL byte in it, which "read" stops at, is asked for again and read by awk exactly as before)
cl_ast() {
  local x a l u
  local -a w
  local - IFS=$' \t\n'
  x=
  if IFS= read -r -d '' x < <(exec ${CL_ASTERISK:-/usr/sbin/asterisk} -rx "core show uptime seconds" 2>/dev/null); then
    u=$(${CL_ASTERISK:-/usr/sbin/asterisk} -rx "core show uptime seconds" 2>/dev/null | awk '/^System uptime:/ {print $3; exit}')
  elif cl_txt "$x" && [[ $x != *$'\r'* ]]; then
    a=$x$'\n'
    while [[ $a == *$'\n'* ]]; do
      l=${a%%$'\n'*}; a=${a#*$'\n'}
      [[ $l == 'System uptime:'* ]] || continue
      set -f; IFS=$' \t'; w=( $l ); u=${w[2]}; break
    done
  else
    u=$(awk '/^System uptime:/ {print $3; exit}' <<< "$x")
  fi
  AST=
  if [ -z "$u" ]; then :
  elif [[ $u =~ ^(0|[123456789][0123456789]{0,17})$ ]]; then AST=$((now - u))
  else AST=$([[ $u =~ ^[0-9]+$ ]] && echo $((now - u))); fi
}
# 1.7.1: DIR as the old cut | tr made it from direct.txt (false: use the old way)
cl_dir() {
  local x l f=${R:-$D}/direct.txt
  if [ ! -e "$f" ] && [ ! -L "$f" ]; then DIR="  "; return 0; fi
  [ -f "$f" ] && [ -r "$f" ] || return 1
  IFS= read -r -d '' x < "$f" && return 1
  cl_txt "$x" || return 1
  DIR=" "
  [[ -n $x && $x != *$'\n' ]] && x+=$'\n'
  while [[ $x == *$'\n'* ]]; do l=${x%%$'\n'*}; x=${x#*$'\n'}; DIR+="${l%% *} "; done
  DIR+=" "
}
# 1.7.1: LE and LT as the old ls | tail | cat | awk pipeline made them (the last logged C or D event of every node and its time,
# from the newest three daily logs). The logs only grow during a day, so the text already read is kept (CL_LA, CL_LE, CL_LT) and
# only lines added since are read; any other change reads all three again. False: use the old way. Inside it the C locale is used
# (only byte-for-byte string work and names of the form 20YY-MM-DD.log, so nothing changes but speed: big strings are not decoded).
# Big logs (more than 128 KB in the three, a very busy node): there the old awk is cheaper than reading them in bash every round, so
# the old way is used until the set of the three newest log files changes (CL_BIG holds their names).
declare -A CL_LE CL_LT
CL_LA=; CL_BIG=
cl_lreset() { CL_LA=; CL_LE=(); CL_LT=(); }
cl_last() {
  local f x k all new l
  local -a fs w L
  local - IFS=$' \t\n' LC_ALL=C
  fs=( ${H:-$D}/20??-??-??.log )
  if [ ${#fs[@]} = 1 ] && [ "${fs[0]}" = "${H:-$D}/20??-??-??.log" ]; then
    if [ -e "${fs[0]}" ] || [ -L "${fs[0]}" ]; then cl_lreset; return 1; fi
    fs=()
  fi
  for f in "${fs[@]}"; do
    [[ ${f##*/} =~ ^20[0123456789]{2}-[0123456789]{2}-[0123456789]{2}\.log$ ]] && [ -f "$f" ] || { cl_lreset; return 1; }
  done
  [ ${#fs[@]} -gt 3 ] && fs=( "${fs[@]: -3}" )
  [ -n "$CL_BIG" ] && [ "$CL_BIG" = "${fs[*]}" ] && return 1
  all=
  for f in "${fs[@]}"; do
    x=
    if [ -r "$f" ]; then IFS= read -r -d '' x < "$f" && { cl_lreset; return 1; }; fi
    all+=$x
  done
  if [ ${#all} -gt 131072 ]; then cl_lreset; CL_BIG=${fs[*]}; return 1; fi
  CL_BIG=
  if [ -n "$CL_LA" ] && [[ $all == "$CL_LA"* ]]; then new=${all:${#CL_LA}}; else cl_lreset; new=$all; fi
  if [ -n "$new" ]; then
    cl_txt "$new" && [[ $new != *$'\r'* ]] || { cl_lreset; return 1; }
    set -f; IFS=$'\n'; L=( $new ); IFS=$' \t'
    for l in "${L[@]}"; do
      w=( $l )
      [ "${w[3]}" = "@NODE@" ] && { [ "${w[2]}" = C ] || [ "${w[2]}" = D ]; } || continue
      cl_an "${w[4]}" || { cl_lreset; return 1; }
      CL_LE[${w[4]}]=${w[2]}; CL_LT[${w[4]}]=${w[0]}
    done
  fi
  if [[ -z $all || ${all: -1} == $'\n' ]]; then CL_LA=$all; else CL_LA=; fi
  for k in "${!CL_LE[@]}"; do LE[$k]=${CL_LE[$k]}; LT[$k]=${CL_LT[$k]}; done
}
track() {
  local n ts LOG DIR t
  # skip this round if Asterisk did not give a real answer (it may be restarting); an empty list with a real answer is fine
  [ "${OKLIVE:-1}" = 1 ] || return
  CUR=()
  while read -r n; do [ -n "$n" ] && CUR[$n]=1; done < ${R:-$D}/live.txt
  cl_dir || DIR=" $(cut -d" " -f1 ${R:-$D}/direct.txt | tr "\n" " ") "
  printf -v LOG '%s/%(%F)T.log' "${H:-$D}" -1
  printf -v ts '%s %(%F_%T)T' "$now" -1
  # last logged event (C or D) of every node, read once per round from the newest three daily logs (the page reads the same three)
  LE=(); LT=()
  cl_last || while read -r n e t; do LE[$n]=$e; LT[$n]=$t; done < <(cat $(ls ${H:-$D}/20??-??-??.log 2>/dev/null | tail -n 3) /dev/null 2>/dev/null | awk '$4=="@NODE@" && ($3=="C" || $3=="D") {l[$5]=$3; t[$5]=$1} END {for (k in l) print k, l[k], t[k]}')
  if [ -z "$PINIT" ]; then
    PINIT=1
    for n in "${!CUR[@]}"; do PREV[$n]=1; done
    # stations the log still shows as connected from before a restart, but that are gone now: close them
    for n in $(cat $(ls ${H:-$D}/20??-??-??.log 2>/dev/null | tail -n 3) /dev/null 2>/dev/null | awk '{print $5}' | sort -u); do
      [ -n "${CUR[$n]}" ] && continue
      lastd "$n" || echo "$ts D @NODE@ $n" >> $LOG
    done
  fi
  # a visit still open in the log from before Asterisk (re)started cannot be real: all links died with the old process (reboot, Asterisk restart).
  # End it when Asterisk started and open a new one now, so a station that came back without a logged D/C does not keep its old start time.
  cl_ast
  if [[ $AST =~ ^[0-9]+$ ]]; then
    for n in "${!CUR[@]}"; do
      t=${LT[$n]}
      [ "${LE[$n]}" = C ] && [[ $t =~ ^[0-9]+$ ]] && [ $((t + 10)) -lt "$AST" ] || continue
      echo "$AST $(date -d @$AST +%F_%T) D @NODE@ $n" >> $LOG
      echo "$ts C @NODE@ $n" >> $LOG
      LE[$n]=C; LT[$n]=$now
    done
  fi
  for n in "${!CUR[@]}"; do
    unset "MISS[$n]"
    case "$DIR" in *" $n "*) WASDIR[$n]=1; unset "BACK[$n]" ;; *) unset "WASDIR[$n]"
      if [ -n "${PREV[$n]}" ] && [ "${LE[$n]}" = D ]; then BACK[$n]=$(( ${BACK[$n]:-0} + 1 ))
        [ ${BACK[$n]} -ge 2 ] && { echo "$ts C @NODE@ $n" >> $LOG; LE[$n]=C; unset "BACK[$n]"; }
      else unset "BACK[$n]"; fi ;; esac
    if [ -z "${PREV[$n]}" ]; then
      PREV[$n]=1; NEWC=1
      case "$DIR" in *" $n "*) ;; *) lastc "$n" || echo "$ts C @NODE@ $n" >> $LOG; LE[$n]=C; SCANUNTIL=$((now + 300)) ;; esac
    fi
  done
  for n in "${!PREV[@]}"; do
    [ -n "${CUR[$n]}" ] && continue
    MISS[$n]=$(( ${MISS[$n]:-0} + 1 ))
    if [ ${MISS[$n]} -ge 2 ]; then
      lastd "$n" || echo "$ts D @NODE@ $n" >> $LOG
      unset "PREV[$n]" "MISS[$n]" "WASDIR[$n]" "BACK[$n]"
    fi
  done
}
# the daily logs are read from ${H:-$D}: H (the history folder on the SD card) is set by live.sh every round, D is the old log folder
# true if the last logged event for node $1 (yesterday or today) is already a D
lastd() { [ "$(grep -h " [CD] @NODE@ $1\$" $(ls ${H:-$D}/20??-??-??.log 2>/dev/null | tail -n 3) /dev/null 2>/dev/null | tail -n1 | cut -d" " -f3)" = "D" ]; }
# true if the last logged event for node $1 is a C written in the last 5 seconds (the connect program of Asterisk already logged this connect)
lastc() { local l e; l=$(grep -h " [CD] @NODE@ $1\$" $(ls ${H:-$D}/20??-??-??.log 2>/dev/null | tail -n 3) /dev/null 2>/dev/null | tail -n1); e=$(cut -d" " -f1 <<< "$l"); [[ $e =~ ^[0-9]+$ ]] && [ "$(cut -d" " -f3 <<< "$l")" = C ] && [ $((now - e)) -le 5 ]; }
CL_EOF_TRACK
}

emit_names() { cat <<'CL_EOF_NAMES'
#!/bin/bash
# connect-lookup-installer-v1
D=/var/log/asterisk/node-history
# the daily history logs are on the SD card; the old log folder is used if that folder is missing or cannot be written (as live.sh does)
HIST=/var/lib/connect-lookup/history
H=$D; [ -d $HIST ] && [ -w $HIST ] && H=$HIST
now=$(date +%s)
# the live list is in the RAM folder (or here, if that folder could not be used): read the newer of the two
L=/run/connect-lookup/live.txt; [ $L -nt $D/live.txt ] || L=$D/live.txt
# a value made safe to put between double quotes in a curl config (backslash and double quote escaped)
cq() { local s=${1//\\/\\\\}; printf '%s' "${s//\"/\\\"}"; }
# Callsigns callook.info does not know (outside the US, or not found) are looked up on HamDB (api.hamdb.org) and then RadioID
# (radioid.net, DMR then NXDN user lists): public lookups, no login. Only the name and the town / state / country are kept (never a
# street address). Gentle: at most NMAX such callsigns per run, 1 s before every request, and a service that answers with an error
# (rate limit 429, server error, timeout, unreadable answer) is not asked again in this run. A callsign that could not be asked
# because of that (or the limit) is asked again in about an hour, not in 7 days; QRZ is still asked as before. The answers are read by /usr/bin/php (as topology.php);
# without it these two lookups are skipped and everything works as before. Towns go to peopleloc.txt (CALL|Town, State, Country).
UA="StumpyWare-names/1.7 (AllStarLink node tool; https://github.com/k4jlb/stumpyware)"
NMAX=6; NL=0; HOFF=0; ROFF=0; [ -x /usr/bin/php ] || { HOFF=2; ROFF=2; }
# 1.7.27: keep the AllStarLink node list (/var/lib/asterisk/astdb.txt: node|callsign|description|location) fresh when nothing else does.
# AllStarLink's own updater (asl3-update-astdb) renews it every 6 hours, but it is switched off in the standard package. Only if the file is
# missing or older than 12 hours (so a working updater is never doubled), and only if the folder can be written, it is downloaded here from
# AllStarLink's node directory (allmondb.allstarlink.org, compressed, about 0.5 MB; they ask for no more than one download per 15 minutes).
# One try per hour at most (the time of the last try is kept in astdb-try.txt, also after a failure). The same checks and clean-up as their updater:
# a download of fewer than 25 lines, or a web page, is thrown away; the file is replaced only whole (written aside, then moved); the private-node list
# /etc/asterisk/privatenodes.txt is put in front as they do. Nothing is changed when the file is fresh. Every lookup below (and the pages) then
# finds the names, descriptions and towns of all AllStarLink nodes in this one local file instead of asking a web site for each blank.
astdb_refresh() {
  local f=/var/lib/asterisk/astdb.txt s=$D/astdb-try.txt m t tmp tmp2 n
  m=$(stat -c %Y $f 2>/dev/null) || m=0; [[ $m =~ ^[0-9]+$ ]] || m=0
  [ $((now - m)) -lt 43200 ] && return 0
  [ -d /var/lib/asterisk ] && [ -w /var/lib/asterisk ] || return 0
  [ -e $f ] && [ ! -w $f ] && return 0
  t=$(cat $s 2>/dev/null); [[ $t =~ ^[0-9]+$ ]] || t=0
  [ $((now - t)) -lt 3600 ] && return 0
  echo "$now" > $s 2>/dev/null
  command -v curl >/dev/null 2>&1 || return 0
  tmp=$(mktemp /var/lib/asterisk/.astdb-dl.XXXXXX 2>/dev/null) || return 0
  tmp2=$(mktemp /var/lib/asterisk/.astdb-new.XXXXXX 2>/dev/null) || { rm -f $tmp; return 0; }
  if curl -sS --fail --compressed --location --retry 2 -m 60 -A "$UA" -o $tmp "${CL_ASTDB_URL:-https://allmondb.allstarlink.org/allmondb.php}" 2>/dev/null; then
    n=$(grep -c '^[0-9][0-9]*|' $tmp 2>/dev/null); [[ $n =~ ^[0-9]+$ ]] || n=0
    if [ "$n" -ge 25 ] && ! grep -qi '<html' $tmp; then
      { [ -r /etc/asterisk/privatenodes.txt ] && cat /etc/asterisk/privatenodes.txt; cat $tmp; } | LC_ALL=C tr -d '\000-\010\013\014\016-\037\177-\377' > $tmp2
      if [ -s $tmp2 ]; then chmod 644 $tmp2; mv -f $tmp2 $f; tmp2=; fi
    fi
  fi
  rm -f $tmp $tmp2
  return 0
}
astdb_refresh
# fetch URL: waits 1 s, then j = the answer, hc = its HTTP code (000 if there was no answer)
fetch() { sleep 1; j=$(curl -s -L --max-redirs 3 -m 10 -A "$UA" -w '\n%{http_code}' "$1" 2>/dev/null); hc=${j##*$'\n'}; j=${j%$'\n'*}; [[ $hc =~ ^[0-9]{3}$ ]] || hc=000; }
# reads one answer (stdin) of HamDB (hamdb) or RadioID (radioid) for callsign $2; prints HIT|Name|Place, MISS or BAD.
# Everything is cleaned: valid UTF-8 only, letters / digits / space . , ' - ( ) / only (no | < > & " or control characters), short.
PJ='$m = $argv[1]; $cs = strtoupper($argv[2]); $j = json_decode(stream_get_contents(STDIN), true);
function cl($v, $max) { if (!is_string($v) && !is_int($v)) return ""; $v = (string)$v; if (!preg_match("//u", $v)) $v = preg_replace("/[\\x80-\\xff]/", "", $v);
  $v = trim(preg_replace("/\\s+/u", " ", preg_replace("/[^\\p{L}\\p{M}\\p{N} .,\x27()\\/-]/u", " ", $v)));
  if (preg_match("/^.{" . ($max + 1) . "}/us", $v)) { preg_match("/^.{0," . $max . "}/us", $v, $q); $v = rtrim($q[0]); } return $v; }
function lo($s) { return function_exists("mb_strtolower") ? mb_strtolower($s, "UTF-8") : strtolower($s); }
function up($s) { return function_exists("mb_strtoupper") ? mb_strtoupper($s, "UTF-8") : strtoupper($s); }
function tc($s) { if (!function_exists("mb_strtolower") && preg_match("/[\\x80-\\xff]/", $s)) return $s; return preg_replace_callback("/(?<![\\p{L}\\p{M}\\p{N}_])\\p{L}/u", fn($x) => up($x[0]), lo($s)); }
function pick($a, $ks) { foreach ($ks as $k) if (isset($a[$k]) && cl($a[$k], 60) !== "") return $a[$k]; return ""; }
function place($a) { $o = []; foreach ([pick($a, ["addr2", "city"]), pick($a, ["state"]), pick($a, ["country"])] as $p) { $p = cl($p, 40);
  if (preg_match("/^[^\\p{Ll}]{4,}$/u", $p)) $p = tc($p); if ($p !== "" && !in_array(lo($p), array_map("lo", $o))) $o[] = $p; } return cl(implode(", ", $o), 60); }
function out($a, $lk) { $n = tc(cl(trim(pick($a, ["fname", "first_name", "firstname"]) . " " . pick($a, $lk)), 40)); if ($n === "") $n = tc(cl(pick($a, ["name"]), 40));
  echo $n === "" ? "MISS" : "HIT|" . $n . "|" . place($a), "\n"; exit; }
if (!is_array($j)) { echo "BAD\n"; exit; }
if ($m === "hamdb") {
  $h = $j["hamdb"] ?? null; if (!is_array($h)) { echo "BAD\n"; exit; }
  $st = strtoupper((string)($h["messages"]["status"] ?? "")); $c = $h["callsign"] ?? null;
  if ($st === "NOT_FOUND" || !is_array($c) || strtoupper((string)($c["call"] ?? "")) !== $cs) { echo $st === "NOT_FOUND" || $st === "OK" ? "MISS\n" : "BAD\n"; exit; }
  out($c, ["name", "lname", "last_name", "surname"]);
}
$r = $j["results"] ?? null; if (!is_array($r)) { echo isset($j["count"]) && (int)$j["count"] === 0 ? "MISS\n" : "BAD\n"; exit; }
foreach ($r as $x) if (is_array($x) && strtoupper(trim((string)($x["callsign"] ?? ""))) === $cs) out($x, ["surname", "last_name", "lname"]);
echo "MISS\n";'
# asks one service: $1 = hamdb or radioid, $2 = URL; sets p (name) and q (place) on a hit; on an error answer the service is off for this run
ask() { local r; fetch "$2"
  if [ "$hc" = 404 ]; then r=MISS; elif [[ $hc =~ ^2 ]]; then r=$(printf '%s' "$j" | /usr/bin/php -r "$PJ" "$1" "$b" 2>/dev/null); else r=BAD; fi
  case "$r" in
    # 1.7.12: a one-word answer (RadioID gives a first name only) never replaces a fuller name already found
    HIT\|*) r=${r#HIT|}; n1=${r%%|*}; q1=${r#*|}; if [ -z "$p" ] || [ "$(wc -w <<< "$n1")" -gt "$(wc -w <<< "$p")" ]; then p=$n1; q=$q1; fi ;;
    MISS) ;;
    *) [ "$1" = hamdb ] && HOFF=1 || ROFF=1; inc=1 ;;
  esac; }
# 1.7.1: node -> its owner's callsign, where the node's label is a frequency or a place (topology.php keeps them as "owners" in
# topology.json, from the AllStarLink stats records it already reads; one grep, no php). Used only when the label is not callsign-shaped.
# Lines NODE|CALL|LABEL (the label as topology.php saw it, JSON-escaped). An entry is used only while the node's label is still that label
# (case-insensitive), so a node whose label changed (for example a new owner) never gets the old owner's callsign.
OW=$(grep -oE '"[0-9]+":\{"call":"[A-Z0-9]+","label":"([^"\\]|\\.)*"' $D/topology.json 2>/dev/null | sed 's/^"\([0-9]*\)":{"call":"\([A-Z0-9]*\)","label":"\(.*\)"$/\1|\2|\3/')
# callsign shape: a prefix of 1 to 3 letters/digits with at least one letter, a digit, then 1 to 4 letters (so 70CM, 146RPT, 10M are not callsigns)
CSRE="^([A-Z][A-Z0-9]{0,2}|[0-9][A-Z][A-Z0-9]?|[0-9]{2}[A-Z])[0-9][A-Z]{1,4}$"
# the owner's callsign of node $1 while its label is still $2 (a node not in astdb, $2 empty, shows the stats label on the page, which is
# the label topology.php saved: accepted as it is)
owner_of() { printf '%s\n' "$OW" | awk -F"|" -v n="$1" -v c="$2" 'function t(x) { gsub(/^[ \t]+|[ \t]+$/, "", x); return tolower(x) }
  $1 == n { l = substr($0, length($1) + length($2) + 3); if (c == "" || t(l) == t(c)) print $2; exit }'; }
# rc11 tie-break (as the page's cs_swap4 and topology.php): label base $1 gives way to owner $2 only when both are callsign-shaped, they
# differ, and $1 ends in a digit and exactly four letters (P0WELL, N0NAME)
# 1.7.25: a callsign with a slash. NX3F/L (/R /P /M /QRP /MM /AM, a letter or a digit after the slash) is looked up and saved as NX3F; VE3/NX3F (a prefix
# that is not a callsign by itself, then one callsign) as NX3F. Anything else with a slash (W1AW/VE3: two readings) gives nothing, so nothing is looked up or saved.
slashbase() { local s=$1 p1 p2; case "$s" in */*/*) echo ""; return;; */*) ;; *) echo "$s"; return;; esac
  p1=${s%%/*}; p2=${s#*/}
  if echo "$p1" | grep -qE "$CSRE"; then if [[ "$p2" =~ ^([A-Z]|QRP|MM|AM|[0-9])$ ]]; then echo "$p1"; else echo ""; fi
  elif [[ "$p1" =~ ^[A-Z0-9]{1,4}$ ]] && echo "$p2" | grep -qE "$CSRE"; then echo "$p2"
  else echo ""; fi; }
sw4() { [ -n "$2" ] && [ "$1" != "$2" ] && [[ "$1" =~ [0-9][A-Z]{4}$ ]] && echo "$1" | grep -qE "$CSRE" && echo "$2" | grep -qE "$CSRE"; }
# 1.7.12: QRZ is the authority for the name where this node has a QRZ login (--qrz): the name is saved exactly as QRZ gives it, one word or
# four, and replaces a name any other source gave. The login goes to curl through its standard input, not its command line, so the password
# never shows in the list of running programs. At most 10 QRZ lookups per run; a callsign QRZ does not know is asked again in 6 hours.
QN=0
qrzname() {
  . /etc/asterisk/custom/qrz.conf
  k=$(printf 'data-urlencode = "username=%s"\ndata-urlencode = "password=%s"\ndata-urlencode = "agent=connectlookup"\n' "$(cq "$QU")" "$(cq "$QP")" | curl -s -m 10 -G -K - https://xmldata.qrz.com/xml/current/ | grep -oP '(?<=<Key>)[^<]+')
  x=$(curl -s -m 10 -G --data-urlencode "s=$k" --data-urlencode "callsign=$1" https://xmldata.qrz.com/xml/current/)
  f=$(echo "$x" | grep -oP '(?<=<fname>)[^<]+')
  l=$(echo "$x" | grep -oP '(?<=<name>)[^<]+')
  qp=$(echo "$f $l" | sed 's/^ *//; s/ *$//')
  # the place exactly as QRZ gives it: town, state, country, each as QRZ writes it (never the street address)
  qq=
  for t in addr2 state country; do
    v=$(echo "$x" | grep -oP "(?<=<$t>)[^<]+" | head -n1 | tr -d '|<>"&\\\r' | sed 's/^ *//; s/ *$//')
    [ "$t" = country ] && case "$v" in "United States"|"United States of America"|USA|US) v= ;; esac   # 1.7.12: the United States is left off (a state beside the town already says it)
    [ -n "$v" ] && qq=${qq:+$qq, }$v
  done
}
# 1.7.17-rc2: the nodes in this node's Favorites list are looked up too (their callsign's name and town fill the Favorites Location column
# where the node gives none). Only the ones not already connected / in the 24-hour history are "favorites only" (fo=1): at most 6 of those
# are asked on callook.info per run (20), the rest wait for the next run.
FF=$(cat /var/lib/connect-lookup/panel/favorites-file.txt 2>/dev/null); [ -r "$FF" ] || FF=/var/lib/connect-lookup/panel/favorites.ini
FAVN=$(grep -oE 'ilink [0-9]+ [0-9]{3,7}' "$FF" 2>/dev/null | awk '{print $3}' | sort -u | head -n 120)
# rc3: the callsign written in a favorite's label ("KD4PBH-R 3530247"): used only where no other source gives the node's callsign (node|CALL)
FAVL=$(awk -F'"' '/^label\[\]/ {lab=$2} /^cmd\[\]/ { if (match($0, /ilink [0-9]+ [0-9][0-9][0-9]+/)) { split(substr($0, RSTART, RLENGTH), a, " "); print a[3] "|" lab } }' "$FF" 2>/dev/null | while IFS='|' read -r fn fl; do fl=${fl^^}; [[ $fl =~ ([A-Z0-9]{1,3}[0-9][A-Z]{1,4}) ]] && echo "$fn|${BASH_REMATCH[1]}"; done)
BASEN=$( { cat $L; cat $H/$(date +%F).log $H/$(date -d yesterday +%F).log 2>/dev/null | awk '{print $5}'; } | sort -u )
# 1.9.4: the callsigns hubs gave for their EchoLink stations (elcalls.txt) get a name and town as well
ELC=$(awk -v c=$(($(date +%s) - 172800)) '$1 >= c {print $3}' $H/elcalls.txt 2>/dev/null | grep -E '^[A-Z0-9/-]{3,16}$' | sort -u | head -n 60)
[ -n "$ELC" ] && BASEN=$(printf '%s\n%s\n' "$ELC" "$BASEN")
# 1.9.5: the EchoLink number that belongs to a callsign (elnum.txt: CALL|number|when|misses), asked from echolink.org by callsign and kept: Asterisk picks a
# station's number by its internet address, so the number a station is connected under can be somebody else's. Only the exact callsign counts (W1ABC is not W1ABC-L). The callsigns
# given by hubs come first (the newest first), then those of the other EchoLink stations in the two lists. At most 8 a run, 1 s apart; asked again after 7 days; one that was not found the last time (a number from before stays) after 1 hour, 6 hours,
# then daily; when the site does not answer, nothing more is asked for 5 minutes (elnumtry.txt).
EU=https://www.echolink.org/validation/node_lookup.jsp
ent=$(cat $D/elnumtry.txt 2>/dev/null); [[ $ent =~ ^[0-9]{9,11}$ ]] || ent=0
if [ $((now - ent)) -ge 300 ] || [ $ent -gt $now ]; then
  EJ=; EC=0
  for c in $( { tac $H/elcalls.txt 2>/dev/null | awk '$3 != "-" {print $3}' | awk '!s[$0]++' | grep -xF -f <(printf '%s\n' "${ELC:--}"); printf '%s\n' "$BASEN" | grep -E '^3[0-9]{6}$' | cut -c2- | awk -F'|' 'NR == FNR {w[$1] = 1; next} ($1 in w) {print toupper($2)}' - $D/elnames.txt 2>/dev/null; } | grep -E '^[A-Z0-9]{3,9}(/[A-Z0-9]{1,4})?(-[A-Z])?$' | awk '!s[$0]++' ); do
    IFS='|' read -r x en et ek < <(grep -m1 "^$c|" $D/elnum.txt 2>/dev/null)
    [[ $et =~ ^[0-9]{9,11}$ ]] || et=0; [[ $ek =~ ^[0-9]{1,4}$ ]] || ek=0
    [[ $en =~ ^[0-9]{6}$ ]] || en=-
    ew=604800; [ $en = - ] || [ $ek -gt 0 ] && { ew=3600; [ $ek -ge 2 ] && ew=21600; [ $ek -ge 3 ] && ew=86400; }   # not found the last time: the shorter waits, also when a number from before is kept
    [ $et -gt 0 ] && [ $et -le $now ] && [ $((now - et)) -lt $ew ] && continue
    [ $EC -ge 8 ] && break
    EC=$((EC + 1))
    if [ -z "$EJ" ]; then EJ=1; curl -s -m 10 -c $D/eln.jar $EU > /dev/null 2>&1; else sleep 1; fi
    er=$(curl -s -m 10 -b $D/eln.jar --data-urlencode "call=$c" -w '\n%{http_code}' $EU 2>/dev/null)
    # an answer without the page's own form is not an answer (an error page, a login page of some network)
    if [ "${er##*$'\n'}" != 200 ] || [[ $er != *"Node Number Lookup"* ]]; then echo $now > $D/elnumtry.txt; break; fi
    eq=$(printf '%s' "${er%$'\n'*}" | tr -d "\r\n" | grep -oE '<td>[^<]+</td><td align="right">[0-9]{1,6}</td>' | sed -E 's/<td>([^<]*)<\/td><td align="right">([0-9]+)<\/td>/\1 \2/' | awk -v c="$c" 'toupper($1) == c {printf "%06d", $2; exit}')
    if [[ $eq =~ ^[0-9]{6}$ ]]; then en=$eq; ek=0; else ek=$((ek + 1)); fi
    { grep -v "^$c|" $D/elnum.txt 2>/dev/null; echo "$c|$en|$now|$ek"; } > $D/elnum.tmp && mv -f $D/elnum.tmp $D/elnum.txt
  done
fi
FAVONLY=$(printf '%s\n' "$FAVN" | grep -vxF -f <(printf '%s\n' "$BASEN") 2>/dev/null)
FK=0
for n in $( { printf '%s\n' "$BASEN"; printf '%s\n' "$FAVONLY"; } | awk 'NF && !s[$0]++' ); do
  fo=; [ -n "$FAVONLY" ] && printf '%s\n' "$FAVONLY" | grep -qxF "$n" && fo=1
  c=$(grep -m1 "^$n|" /var/lib/asterisk/astdb.txt | cut -d"|" -f2)
  [ -z "$c" ] && c=$(grep -m1 "^${n#3}|" $D/elnames.txt 2>/dev/null | cut -d"|" -f2)
  [ -z "$c" ] && c=$(grep -m1 "^$n|" $D/aslnames.txt 2>/dev/null | cut -d"|" -f2)
  # 1.7.17-rc2: the callsign of an EchoLink favorite as the panel found it (echolink.json: node => callsign or "-")
  [ -z "$c" ] && [[ "$n" =~ ^3[0-9]{6}$ ]] && c=$(grep -oE "\"$n\":\"[^\"]+\"" /run/connect-lookup-panel/echolink.json 2>/dev/null | cut -d'"' -f4)
  [ "$c" = "-" ] && c=
  [ -z "$c" ] && [ -n "$FAVL" ] && c=$(printf '%s\n' "$FAVL" | grep -m1 "^$n|" | cut -d"|" -f2)
  # rc4: an EchoLink favorite whose callsign is nowhere on this node (the page's own lookup finds it in the browser but never saves it): ask
  # echolink.org for it here, without the leading 3, and keep it in elnames.txt (as live.sh does for stations that connect). At most 8 per run;
  # a miss is asked again after 1 hour, 6 hours, then daily (elmiss.txt); a site that did not answer in 5 minutes.
  if [ -z "$c" ] && [ -n "$fo" ] && [[ "$n" =~ ^3[0-9]{6}$ ]] && [ ${EK:-0} -lt 8 ]; then
    en=${n#3}; emm=$(grep "^$en " $D/elmiss.txt 2>/dev/null | head -n1); em=$(cut -d" " -f2 <<< "$emm"); ek=$(cut -d" " -f3 <<< "$emm"); [[ $ek =~ ^[0-9]+$ ]] || ek=0
    ew=3600; [ $ek -ge 2 ] && ew=21600; [ $ek -ge 3 ] && ew=86400
    if ! { [[ $em =~ ^[0-9]+$ ]] && [ $((now - em)) -lt $ew ]; }; then
      EK=$((${EK:-0} + 1)); eq=$((10#$en)); sleep 1
      curl -s -m 10 -c $D/elf.jar https://www.echolink.org/validation/node_lookup.jsp > /dev/null 2>&1
      er=$(curl -s -m 10 -b $D/elf.jar -d "call=$eq" -w '\n%{http_code}' https://www.echolink.org/validation/node_lookup.jsp 2>/dev/null)
      enet=1; [ "${er##*$'\n'}" = 200 ] && enet=0
      c=$(printf '%s' "${er%$'\n'*}" | tr -d "\r\n" | grep -oE "<td>[^<]+</td><td align=\"right\">$eq</td>" | sed "s/<td>\([^<]*\)<\/td>.*/\1/" | head -n1)
      sed -i "/^$en /d" $D/elmiss.txt 2>/dev/null
      if [ -n "$c" ]; then echo "$en|$c|" >> $D/elnames.txt
      elif [ $enet = 1 ]; then echo "$en $((now - ew + 300)) $ek" >> $D/elmiss.txt
      else echo "$en $now $((ek + 1))" >> $D/elmiss.txt; fi
    fi
  fi
[ -z "$c" ] && [[ ! "$n" =~ ^[0-9]+$ ]] && c=$n
  b=$(slashbase "$(echo "${c%%-*}" | tr a-z A-Z)")
  asl=0; [[ "$n" =~ ^[0-9]+$ ]] && [[ ! "$n" =~ ^3[0-9]{6}$ ]] && asl=1
  # not callsign-shaped (as the page): a first word that is a callsign ("KN4TRV HUB2"), else the owner's callsign from the stats record
  if ! echo "$b" | grep -qE "$CSRE"; then
    w=""; case "$c" in *" "*) w=${c%% *}; w=$(slashbase "$(echo "${w%%-*}" | tr a-z A-Z)") ;; esac
    if echo "$w" | grep -qE "$CSRE"; then b=$w
      if [ $asl = 1 ] && [[ "$b" =~ [0-9][A-Z]{4}$ ]]; then o=$(owner_of "$n" "$c"); sw4 "$b" "$o" && b=$o; fi
    elif [ $asl = 1 ]; then
      b=$(owner_of "$n" "$c")
    fi
  # rc11: a callsign-shaped label ending in a digit and four letters ("P0WELL", a zero) that differs from the owner's callsign gives way to it
  elif [ $asl = 1 ] && [[ "$b" =~ [0-9][A-Z]{4}$ ]]; then
    o=$(owner_of "$n" "$c"); sw4 "$b" "$o" && b=$o
  fi
  echo "$b" | grep -qE "$CSRE" || continue
  # 1.7.12: with a QRZ login the name is whatever QRZ says (see qrzname). Without one: a callsign saved with a full name (two or more words)
  # is never asked again; one saved with a ONE-word name ("David") is asked again about once a day (stamp in peopleshort.txt) so a fuller
  # name from another source can replace it.
  ex=$(grep -m1 "^$b|" $D/people.txt 2>/dev/null | cut -d"|" -f2)
  QRZON=0; [ -r /etc/asterisk/custom/qrz.conf ] && QRZON=1
  # 1.7.17: a callsign whose NAME is saved but whose TOWN is not (the name came from an older version, which kept no town, or the source had
  # no town that day) gets its town looked up now, on its own: callook.info, then HamDB, then RadioID, then QRZ where this node has a login.
  # Every real callsign has a town somewhere, so a blank town is never accepted as final: it is asked again, first after 1 hour, then 6 hours,
  # then every 24 hours for as long as it is blank (peoplelocmiss.txt: callsign, time, misses). A site that did not answer is asked again in
  # 1 hour. Only the town is written (peopleloc.txt); the name is never touched. At most 20 such callsigns per run.
  if [ -n "$ex" ] && [ ${LQ:-0} -lt 20 ] && { [ -z "$fo" ] || [ $FK -lt 20 ]; } && ! grep -q "^$b|." $D/peopleloc.txt 2>/dev/null; then
    lmm=$(grep "^$b " $D/peoplelocmiss.txt 2>/dev/null | head -n1); lm=$(cut -d" " -f2 <<< "$lmm"); lk=$(cut -d" " -f3 <<< "$lmm"); [[ $lk =~ ^[0-9]+$ ]] || lk=0
    lw=3600; [ $lk -ge 2 ] && lw=21600; [ $lk -ge 3 ] && lw=86400
    if ! { [[ $lm =~ ^[0-9]+$ ]] && [ $((now - lm)) -lt $lw ]; }; then
      LQ=$((${LQ:-0} + 1)); [ -n "$fo" ] && FK=$((FK + 1)); sleep 1
      j=$(curl -s -m 10 -A "$UA" -w '\n%{http_code}' "https://callook.info/$b/json" 2>/dev/null); ch=${j##*$'\n'}; j=$(printf '%s' "${j%$'\n'*}" | tr -d "\n")
      lq=""; linc=0; [ "$ch" = 200 ] || linc=1
      if echo "$j" | grep -q '"status": "VALID"'; then
        lq=$(echo "$j" | grep -oE '"line2": "[^"]+"' | tail -1 | cut -d'"' -f4 | sed -E 's/ +[0-9]{5}(-[0-9]{4})?$//; s/.*/\L&/; s/\b(.)/\u\1/g; s/, ([A-Za-z]{2})$/, \U\1/' | tr -d '|<>"&')
      fi
      op=$p; oq=$q; p=""; q=""; inc=0
      if [ -z "$lq" ] && [ $HOFF = 0 ] && [ $NL -lt $NMAX ]; then NL=$((NL + 1)); ask hamdb "https://api.hamdb.org/$b/json/stumpyware"; lq=$q; q=""; fi
      if [ -z "$lq" ] && [ $ROFF = 0 ] && [ $NL -lt $NMAX ]; then NL=$((NL + 1)); ask radioid "https://radioid.net/api/dmr/user/?callsign=$b"; lq=$q; q=""; fi
      [ $inc = 1 ] && linc=1
      if [ -z "$lq" ] && [ $QRZON = 1 ] && [ $QN -lt 10 ]; then QN=$((QN + 1)); qrzname "$b"; lq=$qq; fi
      p=$op; q=$oq
      sed -i "/^$b /d" $D/peoplelocmiss.txt 2>/dev/null
      if [ -n "$lq" ]; then sed -i "/^$b|/d" $D/peopleloc.txt 2>/dev/null; echo "$b|$lq" >> $D/peopleloc.txt
      elif [ $linc = 1 ]; then echo "$b $((now - lw + 3600)) $lk" >> $D/peoplelocmiss.txt
      else echo "$b $now $((lk + 1))" >> $D/peoplelocmiss.txt; fi
    fi
  fi
  QT=0; QRZON=0; [ -r /etc/asterisk/custom/qrz.conf ] && QRZON=1
  if [ -n "$ex" ]; then
    if [ $QRZON = 1 ]; then
      grep -qx "$b" $D/peopleqrz.txt 2>/dev/null && continue
      qm=$(grep "^$b " $D/peopleqrzmiss.txt 2>/dev/null | cut -d" " -f2); [[ $qm =~ ^[0-9]+$ ]] && [ $((now - qm)) -lt 21600 ] && continue
    else
      [[ $ex == *" "* ]] && continue
      sh=$(grep "^$b " $D/peopleshort.txt 2>/dev/null | cut -d" " -f2); [[ $sh =~ ^[0-9]+$ ]] || sh=0
      [ $((now - sh)) -lt 86400 ] && continue
    fi
  fi
  # 1.7.17-rc2: a callsign no source knows is asked again after 1 hour, then 6 hours, then every day (was 7 days): peoplemiss.txt = callsign, time, misses
  m=""; nk=0; if [ -z "$ex" ]; then nmm=$(grep "^$b " $D/peoplemiss.txt 2>/dev/null | head -n1); m=$(cut -d" " -f2 <<< "$nmm"); nk=$(cut -d" " -f3 <<< "$nmm"); fi
  [[ $nk =~ ^[0-9]+$ ]] || nk=0
  nw=3600; [ $nk -ge 2 ] && nw=21600; [ $nk -ge 3 ] && nw=86400
  if [[ $m =~ ^[0-9]+$ ]] && [ $((now - m)) -lt $nw ]; then continue; fi
  if [ $QRZON = 1 ] && [ $QN -lt 10 ]; then
    QN=$((QN + 1)); QT=1; qrzname "$b"
    if [ -n "$qp" ]; then
      sed -i "/^$b|/d" $D/people.txt 2>/dev/null; echo "$b|$qp" >> $D/people.txt
      sed -i "/^$b /d" $D/peopleshort.txt $D/peopleqrzmiss.txt $D/peoplemiss.txt 2>/dev/null
      echo "$b" >> $D/peopleqrz.txt
      if [ -n "$qq" ]; then sed -i "/^$b|/d" $D/peopleloc.txt 2>/dev/null; echo "$b|$qq" >> $D/peopleloc.txt; fi
      continue
    fi
    sed -i "/^$b /d" $D/peopleqrzmiss.txt 2>/dev/null; echo "$b $now" >> $D/peopleqrzmiss.txt
    [ -n "$ex" ] && continue
  elif [ $QRZON = 1 ] && [ -n "$ex" ]; then continue
  fi
  # w=1: HamDB / RadioID cannot be asked any more in this run (limit reached, or both answered with an error). When the limit is reached
  # a callsign that does not look like a US one waits for the next run (nothing asked, nothing written). Otherwise callook.info and QRZ
  # are asked as before; if they do not know it, it is asked again in about an hour (not in 7 days), with HamDB / RadioID then.
  w=0; if [ $HOFF$ROFF != 22 ] && { [ $NL -ge $NMAX ] || { [ $HOFF != 0 ] && [ $ROFF != 0 ]; }; }; then w=1; fi
  [ $w = 1 ] && [ $NL -ge $NMAX ] && ! echo "$b" | grep -qE "^([KNW][A-Z]?|A[A-L])[0-9][A-Z]{1,3}$" && continue
  [ -n "$fo" ] && { [ $FK -ge 20 ] && continue; FK=$((FK + 1)); sleep 0.3; }   # 1.7.17-rc2: favorites only: at most 6 asked per run
  # 1.7.8: if callook.info did not answer normally (no internet, error), that is not "unknown": inc=1 asks again in about an hour
  j=$(curl -s -m 10 -w '\n%{http_code}' "https://callook.info/$b/json"); ch=${j##*$'\n'}; j=$(printf '%s' "${j%$'\n'*}" | tr -d "\n")
  p=""; q=""; inc=0
  [ "$ch" = 200 ] || inc=1
  if echo "$j" | grep -q '"status": "VALID"'; then
    p=$(echo "$j" | grep -oE '"name": "[^"]+"' | tail -1 | cut -d'"' -f4 | sed 's/.*/\L&/; s/\b\(.\)/\u\1/g')
    # 1.7.12: the town and state of the FCC address (line2 is "TOWN, ST ZIP"; the ZIP and the street line are never used) go to peopleloc.txt
    q=$(echo "$j" | grep -oE '"line2": "[^"]+"' | tail -1 | cut -d'"' -f4 | sed -E 's/ +[0-9]{5}(-[0-9]{4})?$//; s/.*/\L&/; s/\b(.)/\u\1/g; s/, ([A-Za-z]{2})$/, \U\1/' | tr -d '|<>"&')
  fi
  if { [ -z "$p" ] || [[ $p != *" "* ]]; } && [ $HOFF$ROFF != 22 ]; then
    if [ $w = 1 ]; then inc=1; else
      NL=$((NL + 1))
      [ $HOFF = 0 ] && ask hamdb "https://api.hamdb.org/$b/json/stumpyware"
      { [ -z "$p" ] || [[ $p != *" "* ]]; } && [ $ROFF = 0 ] && ask radioid "https://radioid.net/api/dmr/user/?callsign=$b"
      { [ -z "$p" ] || [[ $p != *" "* ]]; } && [ $ROFF = 0 ] && ask radioid "https://radioid.net/api/nxdn/user/?callsign=$b"
      { [ $HOFF = 1 ] || [ $ROFF = 1 ]; } && inc=1
    fi
  fi
  if [ -z "$p" ] && [ "$QT" != 1 ] && [ -r /etc/asterisk/custom/qrz.conf ]; then
    . /etc/asterisk/custom/qrz.conf
    # the login goes to curl through its standard input, not its command line, so the password never shows in the list of running programs
    k=$(printf 'data-urlencode = "username=%s"\ndata-urlencode = "password=%s"\ndata-urlencode = "agent=connectlookup"\n' "$(cq "$QU")" "$(cq "$QP")" | curl -s -m 10 -G -K - https://xmldata.qrz.com/xml/current/ | grep -oP '(?<=<Key>)[^<]+')
    x=$(curl -s -m 10 -G --data-urlencode "s=$k" --data-urlencode "callsign=$b" https://xmldata.qrz.com/xml/current/)
    f=$(echo "$x" | grep -oP '(?<=<fname>)[^<]+')
    l=$(echo "$x" | grep -oP '(?<=<name>)[^<]+')
    p=$(echo "$f $l" | sed 's/^ *//; s/ *$//')
    q=""
  fi
  if [ -n "$ex" ]; then
    # 1.7.12 (no QRZ login): a one-word name was saved before: replaced only by a name with more words; asked again in a day if still one word
    if [ -n "$p" ] && [ "$(wc -w <<< "$p")" -gt "$(wc -w <<< "$ex")" ]; then
      sed -i "/^$b|/d" $D/people.txt; echo "$b|$p" >> $D/people.txt; sed -i "/^$b /d" $D/peopleshort.txt 2>/dev/null
      if [ -n "$q" ]; then sed -i "/^$b|/d" $D/peopleloc.txt 2>/dev/null; echo "$b|$q" >> $D/peopleloc.txt; fi
      [[ $p == *" "* ]] || echo "$b $now" >> $D/peopleshort.txt
    else
      sed -i "/^$b /d" $D/peopleshort.txt 2>/dev/null; echo "$b $now" >> $D/peopleshort.txt
    fi
    continue
  fi
  if [ -n "$p" ]; then
    echo "$b|$p" >> $D/people.txt
    [[ $p == *" "* ]] || echo "$b $((now - 86400 + 3600))" >> $D/peopleshort.txt
    if [ -n "$q" ]; then sed -i "/^$b|/d" $D/peopleloc.txt 2>/dev/null; echo "$b|$q" >> $D/peopleloc.txt; fi
  else
    sed -i "/^$b /d" $D/peoplemiss.txt 2>/dev/null
    # inc=1: HamDB or RadioID was not (fully) asked: the miss is dated so that it is asked again in about an hour instead of 7 days
    if [ $inc = 0 ]; then echo "$b $now $((nk + 1))"; else echo "$b $((now - nw + 3600)) $nk"; fi >> $D/peoplemiss.txt
  fi
done
# 1.7.8: keep a copy of the name lists on the card (only when they changed and are not shorter than the copy); 1.7.39: written to a .tmp file first, then renamed, so a power cut cannot leave a half-written list
PC=/var/lib/connect-lookup/names
if [ -d $PC ] && [ -w $PC ]; then for f in elnames.txt elnum.txt aslnames.txt people.txt peopleloc.txt; do
  [ -s $D/$f ] && ! cmp -s $D/$f $PC/$f 2>/dev/null && [ "$(wc -l < $D/$f)" -ge "$(wc -l < $PC/$f 2>/dev/null || echo 0)" ] && cp -p $D/$f $PC/$f.tmp 2>/dev/null && mv -f $PC/$f.tmp $PC/$f 2>/dev/null
done; fi
CL_EOF_NAMES
}

emit_topology() { cat <<'CL_EOF_TOPO'
#!/usr/bin/php
<?php
// connect-lookup-installer-v1
// Works out which direct link each connected node comes through, using the
// public AllStarLink stats feed. Output: /var/log/asterisk/node-history/topology.json
// Usage: topology.php <your node number>
declare(strict_types=1);

$LOCAL = preg_replace('/\D/', '', $argv[1] ?? '');
$D = '/var/log/asterisk/node-history';
$OUT = "$D/topology.json";
// the live and direct lists, and the saved stats answers, are in a small folder in RAM (or in $D if that folder cannot be used)
$RUN = '/run/connect-lookup';
$CACHE = (is_dir($RUN) && is_writable($RUN)) ? "$RUN/stats-cache" : "$D/stats-cache";
$CACHE_MAX_FILES = 300;        // saved answers kept at most (the oldest go first) ...
$CACHE_MAX_BYTES = 5000000;    // ... and at most about 5 MB in all
// 1.8.7: AllStarLink's new address first (api.allstarlink.org/v1/stats/NODE), the old one as the fallback (CL_STATS_BASE, for tests, names one address only)
$BASES = getenv('CL_STATS_BASE') ? [getenv('CL_STATS_BASE')] : ['https://api.allstarlink.org/v1/stats/', 'https://stats.allstarlink.org/api/stats/'];
$OK_TTL = 120;        // a good answer older than this is refreshed, after everything not known yet has been asked
$USE_TTL = 300;       // ... and until then it is still used (the limit is small, so stations not known yet come first)
$NONE_TTL = 600;      // a node the stats site has nothing on is asked again after this long
$FAIL_TTL = 45;       // do not retry a failed lookup for this long
$MAX_FETCH = 12;      // network lookups per run (the feed allows 30 a minute; 1.7.7: was 8, too few to reach stations several hops out)
$PAUSE_US = 2200000;  // pause between lookups
$MAX_DEPTH = 8;
$REMEMBER_FOR = 900;  // a route is remembered this many seconds after the stats feed last showed it (15 minutes) ...
$REMEMBER_MAX = 100;  // ... for at most this many stations

// 1.7.34: the stats site allows about 30 questions a minute from one internet address, for every node behind it together. Each side of StumpyWare keeps its own
// count of the last minute (the page: asks-fav, written by the web user; topology.php and live.sh: asks-topo, written by the asterisk user) and its own limit.
// Limits: 6 for the page and 4 for the rest (rc13; were 10 and 5), or the two numbers in /var/lib/connect-lookup/stats-rate.txt (for example "20 6") on a node that has an internet
// address to itself. If the count file cannot be used, the question is allowed, as before 1.7.34 (a refusal from the site still pauses everything for a minute).
function stats_rate(int $which): int {
    $r = [6, 4];   // rc13: was 10 and 5 (several nodes can share one home address)
    if (preg_match('/^\s*(\d{1,2})[\s,]+(\d{1,2})\s*$/', (string)@file_get_contents(getenv('CL_STATSRATE') ?: '/var/lib/connect-lookup/stats-rate.txt', false, null, 0, 40), $m)
        && $m[1] >= 1 && $m[2] >= 1 && $m[1] + $m[2] <= 28) $r = [(int)$m[1], (int)$m[2]];
    return $r[$which];
}
function stats_slot(string $f, int $max): bool {
    $h = @fopen($f, 'c+');
    if (!$h || !flock($h, LOCK_EX)) return true;
    $now = microtime(true);
    $a = array_filter(array_map('floatval', explode(' ', (string)stream_get_contents($h))), fn($t) => $t > $now - 61 && $t <= $now + 1);
    $ok = count($a) < $max;
    if ($ok) { $a[] = $now; ftruncate($h, 0); rewind($h); fwrite($h, implode(' ', array_map(fn($t) => sprintf('%.2F', $t), $a))); }
    fclose($h);
    return $ok;
}
function topo_slot(): bool {
    global $CACHE;
    $R = dirname($CACHE);
    clearstatcache();
    // either side's refusal pauses both (fstats-pause is the page's mark, stats-429 is ours)
    foreach (["$R/stats-429", getenv('CL_FSPAUSE') ?: '/run/connect-lookup-panel/fstats-pause'] as $p) if (time() - (int)@filemtime($p) < 300) return false;   // 1.7.39: 5 minutes
    return stats_slot("$R/asks-topo", stats_rate(1));
}
// live.sh asks this before each of its own lookups, so they come out of the same limit: exit code 0 = go ahead
if (($argv[1] ?? '') === '--slot') exit(topo_slot() ? 0 : 1);
// 1.8.8: --names N1 N2 ... : one question (POST api.allstarlink.org/v1/stats/multi-nodes, up to 100 nodes) for the callsign labels of AllStar nodes that live.sh does not know yet,
// instead of one question each (4 a minute). Prints one line per node: "N|OK|label" or "N|NONE" (the site says the node does not exist). Exit 1 and no output when it may not ask now
// (a refusal less than 5 minutes ago, or more than 4 such questions this minute); a refusal (429) from the site sets the same 5 minute pause as every other question here.
if (($argv[1] ?? '') === '--names') {
    $R0 = '/run/connect-lookup'; $ns = [];
    foreach (array_slice($argv, 2) as $x) if (ctype_digit($x) && (int)$x >= 2000 && (int)$x < 2000000) $ns[$x] = true;
    $ns = array_slice(array_map('intval', array_keys($ns)), 0, 100);
    if (!$ns || getenv('CL_NO_MULTI')) exit(1);
    foreach (["$R0/stats-429", getenv('CL_FSPAUSE') ?: '/run/connect-lookup-panel/fstats-pause'] as $p) { clearstatcache(true, $p); if (time() - (int)@filemtime($p) < 300) exit(1); }
    if (!stats_slot("$R0/asks-names", 4)) exit(1);
    $t12 = is_file("$R0/stats-tls12") && time() - (int)@filemtime("$R0/stats-tls12") < 21600;
    $cmd = 'curl -s -m 10' . ($t12 ? ' --tls-max 1.2' : '') . ' --compressed -A ConnectLookup/1 -H "Accept: application/json" -H "Content-Type: application/json" -w "\n%{http_code}" -d '
         . escapeshellarg(json_encode(['nodes' => $ns])) . ' ' . escapeshellarg(getenv('CL_BATCHURL') ?: 'https://api.allstarlink.org/v1/stats/multi-nodes') . ' 2>/dev/null';
    $raw = (string)shell_exec($cmd);
    $i = strrpos($raw, "\n"); $code = $i === false ? 0 : (int)substr($raw, $i + 1);
    if ($code === 429) { @touch("$R0/stats-429"); exit(1); }
    $j = $code === 200 ? json_decode(substr($raw, 0, $i), true) : null;
    if (!is_array($j) || !is_array($j['nodes'] ?? null)) exit(1);
    foreach ($ns as $n) {
        if (!array_key_exists((string)$n, $j['nodes'])) continue;
        $e = $j['nodes'][(string)$n];
        if ($e === null) { echo "$n|NONE\n"; continue; }
        if (!is_array($e) || (int)($e['node'] ?? 0) !== $n) continue;
        $lab = is_scalar($e['callsign'] ?? null) ? preg_replace('/[^A-Za-z0-9 .\/-]/', '', trim((string)$e['callsign'])) : '';
        echo "$n|OK|$lab\n";
    }
    exit(0);
}

if ($LOCAL === '') { fwrite(STDERR, "usage: topology.php <node>\n"); exit(1); }

$lock = @fopen("$D/topology.lock", 'c');
if ($lock === false || !flock($lock, LOCK_EX | LOCK_NB)) exit(0);
if (!is_dir($CACHE)) @mkdir($CACHE, 0755);

function lines(string $f): array {
    return is_readable($f) ? (file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: []) : [];
}
// the newer copy of a "right now" file: the RAM folder's, or the one in the log folder
function fresh(string $n): string {
    global $D, $RUN;
    $a = "$RUN/$n"; $b = "$D/$n";
    $ma = @filemtime($a); $mb = @filemtime($b);
    return ($ma !== false && ($mb === false || $ma >= $mb)) ? $a : $b;
}

$direct = [];
foreach (lines(fresh('direct.txt')) as $l) {
    $p = preg_split('/\s+/', trim($l));
    if (($p[0] ?? '') !== '') $direct[$p[0]] = true;
}
$wanted = [];
foreach (lines(fresh('live.txt')) as $l) {
    $n = trim($l);
    if ($n !== '' && $n !== $LOCAL && !isset($direct[$n])) $wanted[$n] = true;
}

// when each node first showed up (new ones get quick, uncached lookups)
$old = is_readable($OUT) ? json_decode((string)@file_get_contents($OUT), true) : null;
$seenAt = [];
foreach (array_keys($wanted) as $n) {
    $seenAt[(string)$n] = (int)(($old['seen_at'] ?? [])[(string)$n] ?? time());
}

// rows found on the previous run, kept when a lookup cannot be made right now
$prev = [];
foreach (($old['display_nodes'] ?? []) as $r) {
    if (!empty($r['inferred'])) continue;   // worked out again each time (below)
    if (isset($r['node'], $r['direct_node']) && isset($wanted[(string)$r['node']]) && isset($direct[(string)$r['direct_node']])) {
        $prev[(string)$r['node']] = $r;
    }
}

// a public AllStarLink node: the only kind the stats site can answer about (not EchoLink, apps or phones, or private nodes)
function public_node(string $n): bool { return ctype_digit($n) && (int)$n >= 2000 && (int)$n < 2000000; }
// who is behind which direct link by this node's own list (links.txt): the same rules as own_groups() on the page
function own_groups(array $direct): array {
    $k = fresh('keyed.txt'); $f = fresh('links.txt');
    clearstatcache();
    if (!$direct || time() - (int)@filemtime($k) > 10) return [];
    $ln = is_readable($f) ? (file($f, FILE_IGNORE_NEW_LINES) ?: []) : [];
    if (count($ln) < 2 || !preg_match('/^[0-9]+(,[A-Za-z][A-Za-z0-9-]*)+$/', $ln[0]) || !preg_match('/^[A-Za-z0-9-]+(,[A-Za-z0-9-]+)*$/', $ln[1])) return [];
    $exp = explode(',', $ln[1]); $names = [];
    foreach (array_slice(explode(',', $ln[0]), 1) as $t) { $n = substr($t, 1); if ($n !== '' && !preg_match('/^0+$/', $n)) $names[] = $n; }
    $cnt = array_count_values($names);
    foreach ($exp as $h) { if (!isset($direct[$h]) || ($cnt[$h] ?? 0) !== 1) return []; }
    $p = 0; $g = null; $res = []; $dup = [];
    foreach ($names as $n) {
        $i = array_search($n, $exp, true);
        if ($i !== false) { if ($i < $p) return []; $p = $i + 1; $g = $n; continue; }
        if ($g === null) continue;
        if (isset($res[$n]) && $res[$n] !== $g) $dup[$n] = true; else $res[$n] = $g;
    }
    return array_diff_key($res, $dup);
}
$group = own_groups($direct);
// stations that just appeared and that neither our own list nor an earlier run places: asked about first, and again every 30 seconds for 5 minutes
$newcomers = [];
foreach (array_keys($wanted) as $n) {
    $n = (string)$n;
    if (public_node($n) && !isset($prev[$n]) && !isset($group[$n]) && time() - $seenAt[$n] < 300) $newcomers[] = $n;
}

$fetches = 0;
$got = [];   // the stats answers used in this run (from the cache or the feed), by node: read again for the owners' callsigns below
function get_stats(string $node, int $ttl = 0): ?array {
    $c = get_stats1($node, $ttl ?: $GLOBALS['USE_TTL']);
    if ($c !== null) $GLOBALS['got'][$node] = $c;
    return $c;
}
function get_stats1(string $node, int $ttl): ?array {
    global $CACHE, $BASES, $FAIL_TTL, $NONE_TTL, $MAX_FETCH, $PAUSE_US, $fetches;
    if (!public_node($node)) return null;   // 1.7.34: never asked
    $cf = "$CACHE/" . preg_replace('/[^0-9A-Za-z_-]/', '_', $node) . '.json';
    $c = is_readable($cf) ? json_decode((string)@file_get_contents($cf), true) : null;
    if (is_array($c)) {
        $age = time() - (int)($c['ts'] ?? 0);
        if (!empty($c['ok']) && $age < $ttl) return $c;
        if (empty($c['ok']) && $age < (empty($c['none']) ? $FAIL_TTL : $NONE_TTL)) return null;
    }
    // 1.7.27: when the stats site has said "slow down" (429), nothing on this node asks it for 60 seconds (one pause, instead of trying again every 45 seconds); the older good answer is used meanwhile
    $p429 = dirname($CACHE) . '/stats-429';
    clearstatcache(true, $p429);
    if (time() - (int)@filemtime($p429) < 300) return is_array($c) && !empty($c['ok']) ? $c : null;
    if ($fetches >= $MAX_FETCH) return is_array($c) && !empty($c['ok']) ? $c : null;  // out of budget: use older answer if any
    if (!topo_slot()) return is_array($c) && !empty($c['ok']) ? $c : null;            // 1.7.34: out of questions for this minute
    if ($fetches > 0) usleep($PAUSE_US);
    $fetches++;
    // 1.7.17-rc2: some nodes (a USB network adapter, for example) can finish an old-style (TLS 1.2) secure connection to the stats site but stall
    // on the new-style (TLS 1.3) one that curl tries first: no answer at all (code 0). Then the request is made again at once with TLS 1.2, and the
    // node remembers it (stats-tls12 in the same RAM folder) for 6 hours, so it starts with TLS 1.2 and does not wait for a time-out every time.
    $mark = dirname($CACHE) . '/stats-tls12';
    $t12 = is_file($mark) && time() - (int)@filemtime($mark) < 21600;
    $code = 0; $body = '';
    foreach ($BASES as $bi => $BASE) {
    // 1.8.7: the second address is tried only when the first gave no answer at all or a server error (5xx), and it takes its own place in the limit (a slot, and one of this run's lookups)
    if ($bi > 0) {
        clearstatcache(true, $p429);
        if (time() - (int)@filemtime($p429) < 300 || $fetches >= $MAX_FETCH || !topo_slot()) break;
        usleep($PAUSE_US); $fetches++;
    }
    for ($try = 0; $try < 2; $try++) {
        $t1 = microtime(true);
        $cmd = 'curl -s -m ' . ($t12 ? 8 : 6) . ($t12 ? ' --tls-max 1.2' : '') . ' --compressed -A ConnectLookup/1 -H "Accept: application/json" -w "\n%{http_code}" '
             . escapeshellarg($BASE . rawurlencode($node)) . ' 2>/dev/null';
        $raw = (string)shell_exec($cmd);
        $i = strrpos($raw, "\n");
        $code = $i === false ? 0 : (int)substr($raw, $i + 1);
        $body = $i === false ? '' : substr($raw, 0, $i);
        if ($code === 200 && $t12) @touch($mark);
        // only a stall (no answer after several seconds) is tried the other way, and only once per run: a node with no internet at all
        // (fast failure, or every try stalling) is not made to wait twice for every lookup
        if ($code === 0 && $try === 1) @touch(dirname($CACHE) . '/stats-t12fail');   // both ways stalled: the site (or the connection) is just slow or down, do not double the requests for 10 minutes
        if ($code !== 0 || $try === 1 || microtime(true) - $t1 < 4 || !empty($GLOBALS['t12tried'])
            || (is_file(dirname($CACHE) . '/stats-t12fail') && time() - (int)@filemtime(dirname($CACHE) . '/stats-t12fail') < 600)) break;
        $GLOBALS['t12tried'] = true;
        $t12 = !$t12;   // once more the other way (TLS 1.2 first time round, TLS 1.3 if the mark was old)
    }
    if ($code > 0 && $code < 500) break;   // 1.8.7: the site answered (good, not found, or "slow down"): the other address is not asked
    }
    if ($code === 200 && $t12 && !is_file($mark)) @touch($mark);
    if ($code === 429) { @touch($p429); return is_array($c) && !empty($c['ok']) ? $c : null; }   // 1.7.27: a good older answer is kept (it used to be overwritten by "failed")
    $j = $code === 200 ? json_decode($body, true) : null;
    $data = is_array($j) ? ($j['stats']['data'] ?? null) : null;
    if (!is_array($data)) {
        @file_put_contents($cf, json_encode(['ts' => time(), 'ok' => false, 'none' => $code === 404 || ($code === 200 && is_array($j))]));
        return null;
    }
    $entries = [];
    foreach (($data['linkedNodes'] ?? []) as $e) {
        if (!is_array($e)) continue;
        $srv = is_array($e['server'] ?? null) ? $e['server'] : [];
        $entries[] = [
            'name' => trim((string)($e['name'] ?? '')),
            'call' => trim((string)($e['callsign'] ?? ($e['User_ID'] ?? ''))),
            'uid'  => is_scalar($e['User_ID'] ?? null) ? trim((string)$e['User_ID']) : '',
            'desc' => trim((string)($e['node_frequency'] ?? '')),
            // rc11: a Location made only of dots, dashes, commas, slashes and spaces (for example ".") is stored as no location
            'loc'  => preg_replace('#^[\s.,/-]+$#u', '', trim((string)($srv['Location'] ?? ($srv['SiteName'] ?? '')))),
        ];
    }
    // the node's own record (its label 'callsign' and its owner's login 'User_ID'), if the answer has one for this node
    $self = null;
    foreach ([$j['stats']['user_node'] ?? null, $j['node'] ?? null, $j['stats']['node'] ?? null, $j['user_node'] ?? null] as $u) {
        if (!is_array($u) || !is_scalar($u['User_ID'] ?? null)) continue;
        if (isset($u['name']) && trim((string)$u['name']) !== $node) continue;
        $self = ['call' => is_scalar($u['callsign'] ?? null) ? trim((string)$u['callsign']) : '', 'uid' => trim((string)$u['User_ID'])];
        break;
    }
    $links = [];
    foreach (($data['links'] ?? []) as $l) $links[] = trim((string)$l);
    // each link with its mode letter as that node reports it (T = full, R = listen-only), and when it reported
    $modes = is_string($data['nodes'] ?? null) ? trim($data['nodes']) : '';
    $c = ['ts' => time(), 'ok' => true, 'hv' => stripos((string)(is_scalar($data['apprptvers'] ?? null) ? $data['apprptvers'] : ''), 'hamvoip') !== false, 'entries' => $entries, 'links' => $links, 'modes' => $modes, 'posted' => (int)($data['time'] ?? 0), 'self' => $self];
    @file_put_contents($cf, json_encode($c));
    return $c;
}

// 1.7.34: a newcomer is asked about itself: its own record says who it is linked to (one question, instead of walking out from every link). It is placed only when
// everything it names that we can place is behind the same direct link; a report older than 3 minutes is not used.
$placed = [];
foreach ($newcomers as $n) {
    $s = get_stats($n, 30);
    if ($s === null || abs(time() - (int)($s['posted'] ?? 0)) > 180) continue;
    $to = [];
    foreach ($s['links'] as $l) {
        $d = isset($direct[$l]) ? $l : ($group[$l] ?? ($prev[$l]['direct_node'] ?? null));
        if ($d !== null && isset($direct[$d])) $to[(string)$d] = $to[(string)$d] ?? (string)$l;
    }
    if (count($to) !== 1) continue;
    $d = (string)array_key_first($to);
    $placed[$n] = ['node' => $n, 'direct_node' => $d, 'parent_node' => $to[$d], 'depth' => $to[$d] === $d ? 1 : 2,
        'callsign' => (string)($s['self']['call'] ?? ''), 'description' => '', 'location' => '', 'confirmed_at' => (int)$s['ts']];
}

$rows = [];
$queue = [];
foreach (array_keys($direct) as $d) $queue[] = [(string)$d, (string)$d, 1];
$seen = $direct;
$seen[$LOCAL] = true;
$failed = [];
while ($queue && count($rows) < count($wanted)) {
    [$src, $dn, $depth] = array_shift($queue);
    $s = get_stats($src);
    if ($s === null) { $failed[$src] = true; continue; }
    $found = [];
    foreach ($s['entries'] as $e) { if ($e['name'] !== '') $found[$e['name']] = $e; }
    foreach ($s['links'] as $l) { if ($l !== '' && !isset($found[$l])) $found[$l] = ['name' => $l, 'call' => '', 'desc' => '', 'loc' => '']; }
    foreach ($found as $name => $e) {
        $name = (string)$name;
        if (isset($seen[$name]) || !isset($wanted[$name])) continue;
        $seen[$name] = true;
        $rows[$name] = [
            'node' => $name, 'direct_node' => $dn, 'parent_node' => $src, 'depth' => $depth,
            'callsign' => $e['call'], 'description' => $e['desc'], 'location' => $e['loc'],
            'confirmed_at' => (int)($s['ts'] ?? 0),   // when the stats feed gave this answer (kept as it is when the row is carried over)
        ];
        if ($depth < $MAX_DEPTH && ctype_digit($name)) $queue[] = [$name, $dn, $depth + 1];
    }
}

// stations that are only listening (monitor) to the node they connect to: that station's own report lists its
// link as R<that node>. The node being listened to shows every incoming link as a full link, so this is the only
// way to tell. Direct links (listening to us) are checked first, then stations further out (listening to the node
// they come through). Reports older than 15 minutes are not used.
$monitoring = [];
$listenTo = [];
foreach (array_keys($direct) as $d) $listenTo[(string)$d] = $LOCAL;
foreach ($rows as $n => $r) { if (!isset($listenTo[(string)$n]) && (string)($r['parent_node'] ?? '') !== '') $listenTo[(string)$n] = (string)$r['parent_node']; }
foreach ($listenTo as $d => $to) {
    $d = (string)$d;
    if (!ctype_digit($d)) continue;
    $s = get_stats($d);
    if ($s === null || abs(time() - (int)($s['posted'] ?? 0)) > 900) continue;
    $m = array_map('trim', explode(',', (string)($s['modes'] ?? '')));
    if (in_array('R' . $to, $m, true) && !in_array('T' . $to, $m, true)) $monitoring[] = $d;
}

// keep the previous answer for anything we could not look up this time
$unresolved = [];
foreach (array_keys($wanted) as $n) {
    if (isset($rows[$n])) continue;
    if (isset($placed[$n])) { $rows[$n] = $placed[$n]; continue; }
    if (isset($prev[$n])) { $rows[$n] = $prev[$n]; continue; }
    $unresolved[] = (string)$n;
}
// 1.7.34: with exactly one direct link, every station behind us comes through it (EchoLink and app users too). No question needed. Only while both lists are fresh.
clearstatcache();
if (count($direct) === 1 && time() - (int)@filemtime(fresh('direct.txt')) < 15 && time() - (int)@filemtime(fresh('live.txt')) < 15) {
    $d = (string)array_key_first($direct);
    foreach ($unresolved as $n) $rows[$n] = ['node' => $n, 'direct_node' => $d, 'parent_node' => $d, 'depth' => 1, 'callsign' => '', 'description' => '', 'location' => '',
        'confirmed_at' => time(), 'inferred' => true];
    $unresolved = [];
}
// 1.7.35: which stations run HamVoIP (node => [1 or 0, when seen]), for the -H after the callsign. Only from answers this run already used:
// never one question more to the stats site. Kept for 7 days.
$soft = [];
foreach ((is_array($old['soft'] ?? null) ? $old['soft'] : []) as $n => $v) if (is_array($v) && time() - (int)($v[1] ?? 0) < 604800) $soft[(string)$n] = $v;
foreach ($got as $n => $c) if (isset($c['hv'])) $soft[(string)$n] = [$c['hv'] ? 1 : 0, time()];
uasort($soft, fn($a, $b) => (int)($b[1] ?? 0) <=> (int)($a[1] ?? 0));
$soft = array_slice($soft, 0, 1000, true);

// questions left over this minute refresh the oldest answers used above, for the next run
$ages = [];
foreach ($got as $n => $c) if (time() - (int)$c['ts'] >= $OK_TTL) $ages[(string)$n] = (int)$c['ts'];
asort($ages);
foreach (array_keys($ages) as $n) { $f0 = $fetches; get_stats((string)$n, $OK_TTL); if ($fetches === $f0) break; }

// routes remembered for a short while, for stations that are not placed this time: for example just after this node
// restarts, while the live and direct lists fill up again. They are kept apart from the rows above, only to show the
// "Connected through" route on the page, and the page uses one only while its direct link is connected again.
// They never count for the listen-only check, the unresolved list, the connected list or names.
$remembered = [];
foreach ([$old['display_nodes'] ?? [], $old['remembered_routes'] ?? []] as $list) {
    foreach ((is_array($list) ? $list : []) as $r) {
        if (!is_array($r) || !isset($r['node'], $r['direct_node']) || !empty($r['inferred'])) continue;
        $n = (string)$r['node'];
        $age = time() - (int)($r['confirmed_at'] ?? 0);
        if (isset($rows[$n]) || isset($direct[$n]) || $n === $LOCAL || isset($remembered[$n]) || $age > $REMEMBER_FOR || $age < -60) continue;
        $r['remembered'] = true;
        $remembered[$n] = $r;
    }
}
uasort($remembered, fn($a, $b) => (int)$b['confirmed_at'] <=> (int)$a['confirmed_at']);
$remembered = array_slice(array_values($remembered), 0, $REMEMBER_MAX);

// 1.7.1: the node owner's real callsign. Many hubs and repeaters have a frequency or a place as their 'callsign' label (for example
// "147.375/Blk Mtn"); the stats record also carries the owner's login, User_ID, which is the callsign. Only from the answers this run
// already used (no extra lookups): a direct link's own record, and the linkedNodes entries of each node looked at. Kept only where the
// label is not callsign-shaped and User_ID is (the same test as names.sh). names.sh and the page use it only where the label they show
// is not callsign-shaped. Entries are kept for 3 days (for the "Last 24 hours" list), at most 1000.
function cs_base(string $s): string { return strtoupper(preg_replace('/-.*/s', '', trim($s))); }
function cs_shaped(string $s): bool { return preg_match('/^([A-Z][A-Z0-9]{0,2}|[0-9][A-Z][A-Z0-9]?|[0-9]{2}[A-Z])[0-9][A-Z]{1,4}$/', cs_base($s)) === 1; }
// rc11 tie-break (as the page's cs_swap4 and names.sh): a callsign-shaped label that differs from a callsign-shaped User_ID and ends in a
// digit and exactly four letters ("P0WELL", a zero) only looks like a callsign: the owner is kept for it too (with that label)
function cs_swap4(string $lab, string $uid): bool { return cs_shaped($lab) && cs_shaped($uid) && cs_base($lab) !== cs_base($uid) && preg_match('/[0-9][A-Z]{4}$/', cs_base($lab)) === 1; }
$cand = [];
foreach ($got as $src => $c) {
    foreach (($c['entries'] ?? []) as $e) { if (is_array($e) && ($e['name'] ?? '') !== '' && !isset($cand[(string)$e['name']])) $cand[(string)$e['name']] = [(string)($e['call'] ?? ''), (string)($e['uid'] ?? '')]; }
}
foreach ($got as $src => $c) { if (is_array($c['self'] ?? null)) $cand[(string)$src] = [(string)($c['self']['call'] ?? ''), (string)($c['self']['uid'] ?? '')]; }
$owners = []; $noOwner = [];
foreach ($cand as $n => [$lab, $uid]) {
    $n = (string)$n;
    if ((!isset($wanted[$n]) && !isset($direct[$n])) || $n === $LOCAL || !ctype_digit($n) || preg_match('/^3[0-9]{6}$/', $n)) continue;
    if ($uid !== '' && cs_shaped($uid) && (!cs_shaped($lab) || cs_swap4($lab, $uid))) {
        $lab = trim(preg_replace('/\s+/u', ' ', preg_replace('/[\x00-\x1f\x7f]/', ' ', $lab)));
        if (!preg_match('//u', $lab)) $lab = preg_replace('/[\x80-\xff]/', '', $lab);
        if (strlen($lab) > 60) $lab = rtrim(preg_match('/^.{0,60}/us', $lab, $q) ? $q[0] : substr($lab, 0, 60));
        $owners[$n] = ['call' => cs_base($uid), 'label' => $lab, 'seen' => time()];
    } else {
        $noOwner[$n] = true;   // the stats data says this node has a callsign label, or no callsign-shaped owner: an older entry is dropped
    }
}
foreach ((is_array($old['owners'] ?? null) ? $old['owners'] : []) as $n => $o) {
    $n = (string)$n; $age = time() - (int)($o['seen'] ?? 0);
    if (isset($owners[$n]) || isset($noOwner[$n]) || !is_array($o) || !cs_shaped((string)($o['call'] ?? '')) || $age > 259200 || $age < -60) continue;
    $owners[$n] = ['call' => cs_base((string)$o['call']), 'label' => (string)($o['label'] ?? ''), 'seen' => (int)$o['seen']];
}
uasort($owners, fn($a, $b) => $b['seen'] <=> $a['seen']);
$owners = array_slice($owners, 0, 1000, true);

$out = [
    'updated' => time(),
    'source' => 'stats.allstarlink.org',
    'direct' => array_map(fn($n) => ['node' => (string)$n], array_keys($direct)),
    'display_nodes' => array_values($rows),
    'unresolved' => $unresolved,
    'seen_at' => $seenAt,
    'monitoring' => $monitoring,
    'remembered_routes' => $remembered,
    'owners' => (object)$owners,
    'soft' => (object)$soft,
];
$tmp = "$OUT.tmp";
if (@file_put_contents($tmp, json_encode($out, JSON_UNESCAPED_SLASHES)) !== false) {
    @chmod($tmp, 0644);
    @rename($tmp, $OUT);
}
// tidy cache files older than a day, then keep at most $CACHE_MAX_FILES of them and about $CACHE_MAX_BYTES in all (newest kept)
foreach (glob("$CACHE/*.json") ?: [] as $f) { if (time() - (int)@filemtime($f) > 86400) @unlink($f); }
clearstatcache();
$cf = [];
foreach (glob("$CACHE/*.json") ?: [] as $f) $cf[$f] = (int)@filemtime($f);
arsort($cf);
$keep = 0; $bytes = 0;
foreach ($cf as $f => $t) {
    $bytes += (int)@filesize($f);
    if (++$keep > $CACHE_MAX_FILES || $bytes > $CACHE_MAX_BYTES) @unlink($f);
}
CL_EOF_TOPO
}

emit_checkver() { cat <<'CL_EOF_CHECKVER'
#!/bin/bash
# connect-lookup-installer-v1
# Once a day: read the newest published version number from GitHub (a one-line file)
# and save it for the page. Read-only notice: nothing is downloaded or installed.
OUT="${CL_VEROUT:-/var/log/asterisk/node-history/latest-version.txt}"
URL="${CL_VERURL:-https://raw.githubusercontent.com/k4jlb/stumpyware/main/VERSION}"
# 1.8.1: the check can be switched off: while the file /var/lib/connect-lookup/no-version-check exists, nothing is asked from GitHub and no
# "newer version" notice is shown (an update of StumpyWare never removes that file). Switch it on again by deleting the file.
if [ -e "${CL_VEROFF:-/var/lib/connect-lookup/no-version-check}" ]; then
  rm -f "$OUT" 2>/dev/null
  echo "The daily version check is switched off (no-version-check file)."
  exit 0
fi
# the project's GitHub address before the StumpyWare name; asked only if the new address gives no answer
OLDURL=""; [ -z "$CL_VERURL" ] && OLDURL="https://raw.githubusercontent.com/k4jlb/connect-lookup/main/VERSION"
getv() { ${CL_CURL:-curl} -fsSL -m 20 -A ConnectLookup-versioncheck "$1" 2>/dev/null | head -c 64 | head -n 1 | tr -d '\r[:space:]'; }
re='^[0-9]+(\.[0-9]+){1,3}$'
v=$(getv "$URL")
if ! [[ $v =~ $re ]] && [ -n "$OLDURL" ]; then v=$(getv "$OLDURL"); fi
if [[ $v =~ $re ]]; then
  printf '%s\n' "$v" > "$OUT.tmp" && chmod 644 "$OUT.tmp" && mv -f "$OUT.tmp" "$OUT"
  echo "Newest published version: $v"
else
  echo "Could not read a version number from GitHub; keeping the previous answer."
fi
exit 0
CL_EOF_CHECKVER
}

emit_unit_live() { cat <<'CL_EOF_UNIT1'
# connect-lookup-installer-v1
[Unit]
Description=StumpyWare live connected-node list
After=asterisk.service

[Service]
User=asterisk
# make the folders again first (as root) in case a RAM disk for /var/log/asterisk was mounted after the boot setup ran
ExecStartPre=-+/usr/bin/systemd-tmpfiles --create /etc/tmpfiles.d/connect-lookup.conf
ExecStart=/etc/asterisk/custom/live.sh
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
CL_EOF_UNIT1
}

emit_unit_clean_service() { cat <<'CL_EOF_UNIT2'
# connect-lookup-installer-v1
[Unit]
Description=StumpyWare - delete connection logs older than 30 days

[Service]
Type=oneshot
User=asterisk
# the history folder on the SD card, then the old log folder (used when the history folder cannot be written);
# the leading - lets a missing folder pass without failing the job
ExecStart=-/usr/bin/find /var/lib/connect-lookup/history -name "20??-??-??.log" -mtime +30 -delete
ExecStart=-/usr/bin/find /var/log/asterisk/node-history -name "20??-??-??.log" -mtime +30 -delete
CL_EOF_UNIT2
}

emit_unit_clean_timer() { cat <<'CL_EOF_UNIT3'
# connect-lookup-installer-v1
[Unit]
Description=Daily cleanup of old StumpyWare logs

[Timer]
OnCalendar=daily
Persistent=true

[Install]
WantedBy=timers.target
CL_EOF_UNIT3
}

emit_unit_ver_service() { cat <<'CL_EOF_UNIT4'
# connect-lookup-installer-v1
[Unit]
Description=StumpyWare - check for a newer published version

[Service]
Type=oneshot
User=asterisk
ExecStart=/etc/asterisk/custom/checkver.sh
CL_EOF_UNIT4
}

emit_unit_ver_timer() { cat <<'CL_EOF_UNIT5'
# connect-lookup-installer-v1
[Unit]
Description=Daily check for a newer StumpyWare version

[Timer]
OnCalendar=daily
RandomizedDelaySec=6h
Persistent=true

[Install]
WantedBy=timers.target
CL_EOF_UNIT5
}

emit_whokeyed() { cat <<'CL_EOF_WHO'
#!/usr/bin/python3
# connect-lookup-installer-v1
"""StumpyWare "who is keyed": names the station that is really keyed behind a direct link.

When a direct link starts talking it asks down that one link, quietly ("K?", AMI SendText: nothing is spoken),
listens for the answers, and writes the numbers that say "keyed" to /run/connect-lookup/talker.txt
(one per line; rewritten every second, empty when nobody is named). Runs as the asterisk user with the one extra
right to read network packets: python3 -I whokeyed.py <our node>

While somebody is named it asks only that station, by number, every few seconds ("still keyed?"); as soon as the
answer is no (or none comes) it asks the others again, so the next talker is found even without a pause.

EchoLink stations never answer. "?<number>" (probably): two questions in a row were answered, nobody said "keyed",
and the one station behind the link that did not answer is an EchoLink station.

It also ANSWERS for its own: when a "K?" comes in over a link and a station that has no way to answer (EchoLink,
phone, web) is transmitting into this node, it sends "K <asker> <that station> 1 0" back the same way.

It only believes packets that belong to one of this node's own link calls (address, port and call number).
The box at the top of the page is the switch: when it is off (or the page no longer has the box, after going back to
an older version), nothing is asked or answered. It asks only while somebody has the page open.
1.9.4: a hub sends the callsign of each EchoLink station linked to it along with the number ("K * 3123456 0 0 W1ABC").
That is kept in /run/connect-lookup/eltold.txt (number, callsign, when) and the page shows it instead of looking the
number up. This works with the box off too: then the kernel hands over text messages only, no sound packets.
It never records sound.

It also believes a station that says so itself, unasked: "K * <station> <1|0> 0".
It never asks everybody at once: that many answers in the same instant can choke a hub. It asks one station after the
other, those that talked lately first. While nobody talks it asks each station once when it last talked. When several
stations have the page open they divide the list, and the first to find the talker tells the others.
"""
import ctypes
import os
import random
import re
import select
import socket
import struct
import json
import subprocess
import sys
import time
import zlib

OWN = sys.argv[1]
RUN = "/run/connect-lookup"
OUT = RUN + "/talker.txt"
SWITCH = "/var/lib/connect-lookup/keyed-switch"     # "1" = on; the page writes it
PAGE = "/var/www/html/connect-lookup/index.php"
PORTS = {4569, 4573}
FIRST = 4        # so many stations are asked together when somebody starts to talk (more answers at once are never asked for)
GAP = 0.05       # never two questions closer than this
BIGGAP = 2.0     # ... or than this once more than TOOMANY stations have been asked in one over
CONFIRM = 1.0    # somebody is named: ask that station "still keyed?" this often
FINDER = 0.6     # ... this often by the one that told the others: they rely on it
ALONE = 1.0      # ... this often when no other station is asking (3.0 kept an old name up to 2.8 s when two talk back to back)
AGAIN = 8.0      # nobody is named although the link is talking: ask again this often
RETRY = 2.5      # one quick second try when nobody said "keyed"
HOLD = 12.0      # forget a name that was not confirmed for this long
QUIET = 3.0      # after an "unkey", ask again after this long even if no audio was noticed
SETTLE = 0.25    # audio this soon after an "unkey" is the tail of the same over
BLIP = 0.6       # a name stays this long after an "unkey": a weak signal flickers off and on many times a second
LINGER = 2.0     # a link that stops talking is still remembered this long, so a late answer to our question counts
QUICK = 0.4      # everybody else has said "not keyed" this long after the last question: name the one left
RECHECK = 0.5    # a name we only worked out: ask the others again after this long, somebody may have taken over (small groups only)
LISTEN = 2.2     # answers to a question are all in after this long (under RETRY)
TOOMANY = 60     # stations behind a link: above this, ask recent talkers first
BIG = 500         # above this, never ask everybody
REPEAT_WAIT = 3.5  # an announcement waits this long for its link to light up
SMALL = 4        # never put one question that more than this many stations answer at once (a burst can choke a hub)
ONEGAP = 0.06    # one station by number at a time, this far apart (one answer each, no burst)
TOGETHER = 100   # all stations that have the page open together: at most this many questions a second
TOP = 12         # at most this many of the likely ones first
LATELY = 3600    # talked this short ago: asked first
SURVEY = 0.5     # nobody talks: ask those we know nothing about this often when they last talked, one at a time
NOBODY = 40      # this many questions without one answer: the hub does not pass them on
MUTE = 3         # a station known to run HamVoIP that left this many questions unanswered is not asked any more
HUBMUTE = 10     # ... and a HamVoIP hub gets only this many before we take it that it does not pass questions on (others: NOBODY)
TOPO = "/var/log/asterisk/node-history/topology.json"      # its "soft" list says who runs HamVoIP (from the stats site, never asked for here)
SPILL = 12       # a question to a station behind a second hub goes out over every link of the first one: when so many of them come by in a second, all pages together ask no faster than this
CROWDED = 6      # this many announcements within a second: ask and tell nothing just now
SHARE = 0.6      # tell the others whom we found within this
BIGGROUP = 8     # more stations than this behind a link: those that have the page open tell each other, and take turns asking
WATCHING = 900   # ... this often: "K? 1 <we> 0 0", a question to nobody (no node has the number 1). Nodes pass it on to all, none answers
STUCK = 45       # "keyed" for this much longer than the link has been talking = a stuck node, not the talker
ECHOLINK = r"3\d{6}"
ECHOCALL = r"(?=[A-Z0-9]*[A-Z])(?=[A-Z0-9]*[0-9])[A-Z0-9]{3,9}(?:/[A-Z0-9]{1,4})?(?:-[A-Z])?"
TOLD = "eltold.txt"
NOAPP = r"3\d{6}|(?=[A-Z0-9-]*[A-Z])[A-Z0-9]{3,8}(-[PW])?"     # EchoLink numbers and phone / web names: they never answer


def log(*a):
    print(*a, flush=True)


_page = [None, False]


def page_has_box():
    """False after going back to a version without the box: then this program does nothing."""
    try:
        seen = os.stat(PAGE).st_mtime
        if seen != _page[0]:
            with open(PAGE, "rb") as f:
                _page[0], _page[1] = seen, b"function who_on()" in f.read()
    except OSError:
        return False
    return _page[1]


def switched_on():
    try:
        with open(SWITCH) as f:
            return f.read(8).strip() == "1" and page_has_box()
    except OSError:
        return False


def page_open():
    """Is somebody looking at the page (it touches "viewed" while open)?"""
    try:
        return time.time() - os.stat(RUN + "/viewed").st_mtime < 30
    except OSError:
        return False


def ami_login():
    """(host, port, user, secret) from manager.conf (and its #include files), or None.
    1.8: skips templates ([name](!)), follows #include and template inheritance, and prefers a login that may run
    commands (admin first); if none lists such rights it falls back to the first login with a secret, as before."""
    import glob, os
    host, port = "127.0.0.1", 5038
    secs, order, state = {}, [], {"sec": None}

    def read(path, depth):
        try:
            with open(path, errors="replace") as f:
                lines = f.read().splitlines()
        except OSError:
            return
        for line in lines:
            line = line.split(";")[0].strip()
            if line.startswith("#"):
                m = re.match(r"#(?:try)?include\s+(.+)$", line)
                if m and depth < 4:
                    arg = m.group(1).strip().strip('"<>')
                    if not os.path.isabs(arg):
                        arg = os.path.join("/etc/asterisk", arg)
                    for p in sorted(glob.glob(arg)):
                        read(p, depth + 1)
                continue
            m = re.match(r"\[([^\]]+)\]\s*(?:\(([^)]*)\))?", line)
            if m:
                name, mods = m.group(1).strip(), (m.group(2) or "")
                s = secs.get(name)
                if s is None:
                    s = secs[name] = {"tmpl": False, "uses": [], "v": {}}
                    order.append(name)
                for t in [x.strip() for x in mods.split(",") if x.strip()]:
                    if t == "!":
                        s["tmpl"] = True
                    elif t != "+":
                        s["uses"].append(t)
                state["sec"] = name
                continue
            key, eq, value = line.partition("=")
            if not eq or state["sec"] is None:
                continue
            key, value = key.strip().lower(), value.lstrip(">").strip()
            secs[state["sec"]]["v"][key] = value

    read("/etc/asterisk/manager.conf", 0)

    def val(name, key, depth=0):
        s = secs.get(name)
        if s is None or depth > 5:
            return ""
        if key in s["v"]:
            return s["v"][key]
        for t in reversed(s["uses"]):
            r = val(t, key, depth + 1)
            if r:
                return r
        return ""

    g = secs.get("general", {"v": {}})["v"]
    if g.get("port", "").isdigit():
        port = int(g["port"])
    if g.get("bindaddr", "") not in ("", "0.0.0.0", "::"):
        host = g["bindaddr"]
    cands = []
    for i, name in enumerate(order):
        if name == "general" or secs[name]["tmpl"]:
            continue
        sec = val(name, "secret")
        if not sec:
            continue
        rights = [x.strip().lower() for x in val(name, "write").split(",")]
        ok = "all" in rights or "command" in rights
        cands.append((0 if ok else 1, 0 if name == "admin" else 1, i, name, sec))
    if not cands:
        return None
    best = sorted(cands)[0]
    return host, port, best[3], best[4]


class Ami:
    def __init__(self):
        self.s = None
        self.complained = False
        self.failed = False
        self.refused = -60.0        # when Asterisk last refused our login: not tried again for 10 s

    def send(self, *lines):
        self.s.sendall(("\r\n".join(lines) + "\r\n\r\n").encode())

    def drain(self):
        # read only what is already waiting: on a socket with a timeout, recv() would wait for it even with MSG_DONTWAIT
        try:
            while self.s and select.select([self.s], [], [], 0)[0]:
                data = self.s.recv(4096)
                if not data:
                    self.close()
                elif b"Response: Error" in data:
                    self.failed = self.failed or b"No such channel" in data     # the link has called again: look it up
                    log("AMI error:", " ".join(data.decode("ascii", "replace").split()))
        except OSError:
            self.close()

    def close(self):
        if self.s:
            self.s.close()
        self.s = None

    def logged_in(self):
        """Wait (at most 3 s, only when connecting) for Asterisk's answer to the login."""
        got, end = b"", time.monotonic() + 3
        while time.monotonic() < end:
            if not select.select([self.s], [], [], 0.2)[0]:
                continue
            data = self.s.recv(4096)
            if not data:
                return False
            got += data
            at = got.find(b"Response:")
            if at >= 0 and b"\r\n\r\n" in got[at:]:
                return got[at:].startswith(b"Response: Success")
        return False

    def ask(self, chan, message=None):
        for _ in range(2):
            try:
                if not self.s:
                    if time.monotonic() - self.refused < 10:
                        return False
                    found = ami_login()
                    if not found:
                        if not self.complained:
                            log("no AMI user in manager.conf: cannot ask who is keyed")
                            self.complained = True
                        return False
                    self.s = socket.create_connection((found[0], found[1]), 3)
                    self.send("Action: Login", "Username: " + found[2], "Secret: " + found[3], "Events: off")
                    if not self.logged_in():
                        if not self.complained:
                            log("Asterisk refused the AMI login: cannot ask who is keyed")
                            self.complained = True
                        self.refused = time.monotonic()
                        self.close()
                        return False
                    self.complained = False
                self.drain()
                self.send("Action: SendText", "Channel: " + chan, "Message: " + (message or "K? * %s 0 0" % OWN))
                return True
            except (OSError, AttributeError):
                self.close()
        return False


def asterisk(command):
    try:
        return subprocess.run(["/usr/sbin/asterisk", "-rx", command], capture_output=True, text=True, errors="replace", timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def note_ports(chans):
    """Links may use any port (not only 4569): learn them from the channel names, "IAX2/<address>:<port>-n"."""
    for c in chans:
        m = re.search(r":(\d+)-", c)
        if m:
            PORTS.add(int(m.group(1)))


def link_chans():
    """{linked station: its IAX2 channel}, all links with one command."""
    chans = {}
    for line in asterisk("core show channels concise").splitlines():
        f = line.split("!")
        if len(f) > 7 and f[0].startswith("IAX2/") and f[5] == "Rpt":
            node = f[7] if f[6] == OWN else f[2]        # incoming : outgoing
            if node != OWN and re.fullmatch(NOAPP + r"|\d{4,7}", node):
                chans[node] = f[0]
    note_ports(chans.values())
    return chans


class Lines:
    """Which of our link calls a packet belongs to. Anything else is a stranger and is ignored."""

    def __init__(self):
        self.set({})

    def set(self, chans):
        self.chans = chans
        self.call, self.addr, self.named = {}, {}, {}
        self.learned = {k: v for k, v in getattr(self, "learned", {}).items() if v in chans}   # the other end's call numbers
        for node, c in chans.items():
            m = re.match(r"IAX2/\[?([0-9A-Fa-f.:]+?)\]?:(\d+)-(\d+)$", c)
            if m:
                a = (m.group(1).lower().replace("::ffff:", ""), int(m.group(2)))
                self.call[a + (int(m.group(3)),)] = node
                self.addr.setdefault(a, []).append(node)
            else:                                           # a peer known by name: only our call number to go by
                m = re.search(r"-(\d+)$", c)
                if m:
                    self.named[int(m.group(1))] = node

    def of(self, src, sp, p):
        if len(p) < 4:
            return None
        a = (src.lower().replace("::ffff:", ""), sp)
        scall = ((p[0] & 0x7F) << 8) | p[1]
        if p[0] & 0x80:                                     # full frame: it carries OUR call number
            if len(p) < 12 or not scall:
                return None
            ours = ((p[2] & 0x7F) << 8) | p[3]
            n = self.call.get(a + (ours,)) or self.named.get(ours)
            if n:
                if len(self.learned) > 4000:
                    for k in list(self.learned)[:2000]:     # the oldest half; the ones in use stay
                        del self.learned[k]
                self.learned[a + (scall,)] = n
            return n
        if not scall:
            return None
        n = self.learned.get(a + (scall,))                  # audio-only frame: only the other end's call number
        if n in self.chans:
            return n
        only = self.addr.get(a, ())
        return only[0] if len(only) == 1 else None


def udp_of(d):
    """(source address, source port, destination port, payload) of an IPv4 or IPv6 UDP packet, else None."""
    if len(d) >= 28 and d[0] >> 4 == 4 and d[9] == 17:
        if d[6] & 0x3F or d[7]:
            return None             # a piece of a split packet (first or later): not a whole datagram
        start, src = (d[0] & 15) * 4, socket.inet_ntop(socket.AF_INET, d[12:16])
    elif len(d) >= 48 and d[0] >> 4 == 6 and d[6] == 17:
        start, src = 40, socket.inet_ntop(socket.AF_INET6, d[8:24])
    else:
        return None
    if len(d) < start + 8:
        return None
    sp, dp = struct.unpack("!HH", d[start:start + 4])
    return src, sp, dp, d[start + 8:]


def kernel_filter(sock, code):
    buf = ctypes.create_string_buffer(b"".join(struct.pack("HBBI", *c) for c in code))
    sock.setsockopt(socket.SOL_SOCKET, 26, struct.pack("HL", len(code), ctypes.addressof(buf)))      # SO_ATTACH_FILTER


def text_only(sock):
    """Box off: have the kernel hand over arriving IAX2 text messages only (full frame, type 7), nothing else."""
    kernel_filter(sock, [
        (0x20, 0, 0, 0xFFFFF004),   # 0 packet type
        (0x15, 16, 0, 4),           # 1 one we are sending: drop
        (0x30, 0, 0, 0),            # 2 first byte
        (0x54, 0, 0, 0xF0),         # 3 its version half
        (0x15, 0, 7, 0x40),         # 4 IPv4? else 12
        (0x30, 0, 0, 9),            # 5 protocol
        (0x15, 0, 11, 17),          # 6 UDP, else drop
        (0xB1, 0, 0, 0),            # 7 X = length of the IPv4 header
        (0x50, 0, 0, 8),            # 8 first byte of the message
        (0x45, 0, 8, 0x80),         # 9 a full frame, else drop
        (0x50, 0, 0, 18),           # 10 its type
        (0x05, 0, 0, 5),            # 11 go to 17
        (0x15, 0, 5, 0x60),         # 12 IPv6? else drop
        (0x30, 0, 0, 6),            # 13 next header
        (0x15, 0, 3, 17),           # 14 UDP, else drop
        (0x30, 0, 0, 58),           # 15 type (IPv6 header is always 40 long)
        (0x05, 0, 0, 0),            # 16
        (0x15, 1, 0, 7),            # 17 text: keep
        (0x06, 0, 0, 0),            # 18 drop
        (0x06, 0, 0, 0x40000)])     # 19 keep


def echo_word(f):
    """(number, callsign) when a hub's message carries the callsign of an EchoLink station, else None."""
    if len(f) >= 6 and f[0] == "K" and f[1] == "*" and f[3] in ("0", "1") and f[4] == "0" and re.fullmatch(ECHOLINK, f[2]) and (re.fullmatch(ECHOCALL, f[5]) or f[3] + f[5] == "0-"):
        return f[2], f[5]
    return None


class Told:
    """What the hubs say EchoLink stations are called: number -> (callsign, when, link). Kept in RAM for the page."""

    def __init__(self):
        self.calls, self.kept_at, self.looked_at = {}, -999.0, -999.0
        self.early = {}             # number -> (callsign, link, when): heard before the station was in Asterisk's lists

    def hear(self, number, call, link):
        """Believed only from the link that station is behind (and never about one linked to this node itself)."""
        old = self.calls.get(number)
        if call == "-":             # the hub: it left
            self.early.pop(number, None)
            if old and old[0] != "-" and old[2] == link:
                self.over([number])
            return True
        if not here(number, link):
            if number in self.early or len(self.early) < 100:
                self.early[number] = (call, link, time.monotonic())
            return False
        self.early.pop(number, None)
        if not old or old[0] != call:
            log("EchoLink", number, "is", call, "says the hub, via", link)
        self.calls[number] = (call, time.time(), link, old[3] if old and old[0] == call else time.time())
        now = time.monotonic()
        if (not old or old[0] != call) or now - self.kept_at >= 15 or time.time() - old[1] > 30:
            self.keep(now)
        if not old or old[0] != call:
            wake()
        return True

    def left(self, now):
        """Stations that are no longer behind their link (it dropped, say): their callsign is over as well.
        And those whose callsign came too early: used as soon as they are there, forgotten after two minutes."""
        if now - self.looked_at < 0.2 or not (self.calls or self.early):
            return
        self.looked_at = now
        for n, (call, link, at) in list(self.early.items()):
            if now - at > 130:
                del self.early[n]
            elif here(n, link):
                self.hear(n, call, link)
        txt = links_now()
        out = [n for n, v in self.calls.items() if v[0] != "-" and n not in behind(txt, v[2]) and not here(n, v[2])] if txt else []
        if out:
            self.over(out)

    def over(self, numbers):
        """That callsign is over ("-"), whoever comes back under that number. live.sh is woken, so the page knows at once."""
        for n in numbers:
            self.calls[n] = ("-", time.time(), self.calls[n][2], 0)
        self.keep(time.monotonic())
        wake()

    def keep(self, now):
        self.calls = {n: v for n, v in self.calls.items() if time.time() - v[1] < 3600}
        while len(self.calls) > 300:
            del self.calls[min(self.calls, key=lambda n: self.calls[n][1])]
        self.kept_at = now
        put(TOLD, "".join("%s %s %d %d\n" % (n, v[0], v[1], v[3]) for n, v in sorted(self.calls.items())))


def text_words(p):
    """The words of an IAX2 text message that starts with K, else None."""
    if len(p) < 14 or not p[0] & 0x80 or p[10] != 7 or p[12:14] not in (b"K ", b"K?"):
        return None
    return p[12:].split(b"\0")[0].decode("ascii", "replace").split()


def udp_only(sock):
    """Have the kernel hand over arriving UDP packets only: not our own, not the rest of the node's traffic."""
    code = [(0x20, 0, 0, 0xFFFFF004),   # packet type
            (0x15, 9, 0, 4),            # one we are sending: drop
            (0x30, 0, 0, 0),            # first byte
            (0x54, 0, 0, 0xF0),         # its version half
            (0x15, 0, 2, 0x40),         # IPv4?
            (0x30, 0, 0, 9),            # protocol
            (0x15, 3, 4, 17),           # UDP: keep, else drop
            (0x15, 0, 3, 0x60),         # IPv6?
            (0x30, 0, 0, 6),            # next header
            (0x15, 0, 1, 17),
            (0x06, 0, 0, 0x40000),      # keep
            (0x06, 0, 0, 0)]            # drop
    kernel_filter(sock, code)


def audio_event(p):
    """"unkey" (the other end stopped talking), "voice" (audio is arriving), or None."""
    if len(p) >= 12 and p[0] & 0x80 and not (p[0] == 0x80 and p[1] == 0):
        if p[10] == 4 and p[11] == 13:
            return "unkey"
        return "voice" if p[10] == 2 else None
    if len(p) > 30 and not p[0] & 0x80 and (p[0] or p[1]):      # mini frame: audio
        return "voice"
    return None


def own_talkers(variables):
    """Stations without app_rpt that are transmitting into this node, from "rpt show variables"."""
    m = re.search(r"RPT_ALINKS=(\S+)", variables)
    if not m:
        return []
    return [t[:-2] for t in m.group(1).split(",")[1:] if t.endswith("K") and re.fullmatch(NOAPP, t[:-2])]


def answer(ami, asker, chan):
    for name in own_talkers(asterisk("rpt show variables " + OWN)):
        if ami.ask(chan, "K %s %s 1 0" % (asker, name)):
            log("answered", asker, "for", name)


def talking_links():
    try:
        if time.time() - os.stat(RUN + "/keyed.txt").st_mtime > 5:
            return set()
        with open(RUN + "/keyed.txt") as f:
            return {x.strip() for x in f if re.fullmatch(r"\d{4,7}", x.strip()) and x.strip() != OWN}
    except OSError:
        return set()


def behind(links_txt, link):
    """{station: mode letter} behind one direct link. Line 1 is RPT_LINKS, line 2 the direct links; in line 1 every
    direct link is followed by the list its neighbour sent."""
    ln = links_txt.split("\n")
    if len(ln) < 2:
        return {}
    direct = set(ln[1].split(","))
    group, out, seen = None, {}, set()
    for tok in ln[0].split(",")[1:]:
        mode, name = tok[:1], tok[1:]
        if name in direct and name not in seen:
            seen.add(name)
            group = name
        elif group == link and name:
            out[name] = mode
    return out


def links_now():
    try:
        if time.time() - os.stat(RUN + "/keyed.txt").st_mtime > 5:
            return ""
        with open(RUN + "/links.txt") as f:
            return f.read()
    except OSError:
        return ""


def here(number, link):
    """Is that EchoLink station behind that link? RPT_LINKS (links.txt) is only renewed when something happens on the node, so on
    a quiet one a new station can be missing in it. The list live.sh reads every 3 seconds has it: good enough when the station is
    in no other place, because the word about it came in over this link."""
    txt = links_now()
    if number in behind(txt, link):
        return True
    ln = txt.split("\n")
    if len(ln) < 2 or link not in ln[1].split(",") or number in ln[1].split(",") or number in [t[1:] for t in ln[0].split(",")[1:]]:
        return False
    try:
        if time.time() - os.stat(RUN + "/live.txt").st_mtime > 15:
            return False
        with open(RUN + "/live.txt") as f:
            return number in f.read().split()
    except OSError:
        return False


def wake():
    """live.sh looks at once instead of within 3 seconds."""
    try:
        fd = os.open(RUN + "/live.wake", os.O_WRONLY | os.O_NONBLOCK)
        os.write(fd, b"\n")
        os.close(fd)
    except OSError:
        pass


def probable(stations, link, answered):
    """The EchoLink, phone or web station that is the only one left when everybody else said "not keyed", or None."""
    if link not in answered or any(answered.values()):
        return None
    left = [n for n in stations if n not in answered and n != OWN]
    if len(left) == 1 and re.fullmatch(NOAPP, left[0]) and stations[left[0]] != "R":
        return left[0]
    return None


def quick(st, stations, link, mine, now):
    """The one station left, as soon as every other one behind the link has said "not keyed" (no second round)."""
    if mine or st["quiet"] or not st["asked"] or now - st["asked"] < QUICK:
        return None
    return probable(stations, link, st["answered"])


def guessable(spoke, station, link, now):
    """May this name be worked out? Not when its own node has announced it over this link lately: then we would have been told."""
    t, n = spoke.get(station, (-1e9, None))
    return n != link or now - t > LATELY


def whom(st, pool, link, size, keyed_at, deaf, now, turn=(), silent=(), far=()):
    """Whom to ask behind one link: never everybody (all would answer in the same instant, and just after linking we may not
    know yet how many they are), one station by number at a time, so only one answer ever comes back per question. Best guess first: every answer also says how long
    ago that station talked last, so those that talked in the last hour come first, latest first; then those we know
    nothing about, then the ones that have been silent for long, last those that never answer."""
    lately = sorted((x for x in pool if now - keyed_at.get(x, -1e9) < LATELY), key=lambda x: -keyed_at[x])
    # Conversations take turns: the next voice is usually the one BEFORE the last one (80% on the first try in real talk)
    top = (lately[1:2] + lately[:1] + lately[2:])[:TOP]
    if link in pool and link not in keyed_at:
        top.append(link)                # the hub's own radio
    rest = sorted((x for x in pool if x not in top), key=lambda x: (deaf.get(x, 0) >= 3, x))
    at = st["at"] % len(rest) if rest else 0
    # Many pages open: they know of each other, so each takes its own part of the list; the first to find the talker tells
    # all. rank = how many of the others come before us for that station; the same sum gives the same answer on every node.
    rank = shares(pool, turn)
    first = [x for x in top if rank[x] < (1 if len(turn) < 6 else 2)]
    rest = [x for _, x in sorted(((deaf.get(x, 0) >= 3, rank[x], x in far, -int(keyed_at.get(x, now - 86400) / 600), k), x) for k, x in enumerate(rest[at:] + rest[:at]))]
    mine = [x for x in rest if rank[x] == 0 and deaf.get(x, 0) < 3]
    done = st.setdefault("done", set())
    for x in first + mine + top + rest:
        if x not in done and x not in silent:
            done.add(x)
            st["at"] += 1
            return [x]
    if len(done) >= len(pool):
        done.clear()                    # once round: again from the best guess
        st["round"] = st.get("round", 0) + 1
    return []


def turn_of(askers, now):
    """The other stations that have the page open."""
    return sorted(a for a, t in askers.items() if now - t < 2.5 * WATCHING)[:100]


_shares = [None, {}]


def shares(pool, others_):
    key = (tuple(pool), tuple(others_))
    if _shares[0] != key:
        def draw(who, x):
            return zlib.crc32((who + " " + x).encode())
        _shares[:] = [key, {x: sum(draw(o, x) < draw(OWN, x) for o in others_) for x in pool}]
    return _shares[1]


def remembered(save=None):
    """The recent talkers, kept in RAM beside the other right-now files, so a restart does not forget them."""
    path = RUN + "/recent.txt"
    try:
        if save is None:
            with open(path) as f:
                return [x for x in f.read().split() if re.fullmatch(r"\d{4,7}", x)][:40]
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | getattr(os, "O_NOFOLLOW", 0), 0o644)
        with os.fdopen(fd, "w") as f:
            f.write("\n".join(save))
    except OSError:
        pass
    return []


def put(name, text):
    try:
        fd = os.open(RUN + "/" + name, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | getattr(os, "O_NOFOLLOW", 0), 0o644)
        with os.fdopen(fd, "w") as f:
            f.write(text)
    except OSError:
        pass


def numbered(name):
    """A station that answers a question put to it by number."""
    return bool(re.fullmatch(r"\d{4,7}", name)) and not re.fullmatch(ECHOLINK, name)


_hv = [0.0, 0.0, frozenset()]


def hamvoip(now):
    """The stations known to run HamVoIP. Looked at once a minute, and read only when the file has changed."""
    if now - _hv[0] >= 60 or not _hv[0]:
        _hv[0] = now
        try:
            at = os.stat(TOPO).st_mtime
            if at != _hv[1]:
                with open(TOPO) as f:
                    soft = json.load(f).get("soft")
                _hv[1], _hv[2] = at, frozenset(k for k, v in soft.items() if v[0] == 1) if isinstance(soft, dict) else frozenset()
        except (OSError, ValueError, TypeError, KeyError, IndexError, AttributeError):
            pass                    # no list: everybody is asked, as before
    return _hv[2]


def write(names):
    tmp = OUT + ".tmp"
    try:
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o644)
        os.write(fd, "".join(n + "\n" for n in names).encode())
        os.close(fd)
        os.chmod(tmp, 0o644)
        os.replace(tmp, OUT)
    except OSError:
        pass


def others(askers, now):
    """How many other stations have been asking (they have the page open too). A question to one station reaches only
    that station, so in a big group each of them also says so to all now and then (see WATCHING)."""
    return sum(1 for t in askers.values() if now - t < 2.5 * WATCHING)


def spread(askers, now):
    """Many stations with the page open want to ask at the same instant. The more of them there are, the wider
    everybody's first question is spread, so they never arrive as one burst. Alone, nothing waits."""
    return random.random() * min(1.5, 0.02 * others(askers, now))


def first_wait(askers, now, size):
    """The first question of an over, or after somebody stopped: every station with the page open asks the same station at
    that moment. 20 of them together put 19 messages at once on one link of a hub, and that choked it in a test. So it is
    spread over a tenth of a second for each of them. With up to 3 others nothing waits (in a big group: up to 0.4 s,
    because we may not know yet of the others)."""
    return random.random() * max(min(0.3, 0.01 * others(askers, now)), min(0.2, 0.02 * size) if size > BIGGROUP else 0)


def new_over(st, now):
    st.pop("hold", None)
    st.pop("later", None)
    st["quiet"], st["tries"], st["asked"], st["since"], st["all_at"], st["check"], st["done"], st["round"] = 0.0, 0, 0.0, now, 0.0, [], set(), 0


def main():
    sock = socket.socket(socket.AF_PACKET, socket.SOCK_DGRAM, socket.htons(0x0003))
    sock.settimeout(0.2)
    filtered = True                   # does the kernel take this program's filters? (without them: no reading while the box is off)
    to_now = 0.2                      # the wait of one recvfrom; follows the link state below (1.7.39: it used to be set only right after links.clear(), so it was always 0.2)
    try:
        udp_only(sock)
    except OSError as e:
        log("no packet filter:", e)
        filtered = False
    ami = Ami()
    lines = Lines()
    echo = Told()
    names = {}                      # station -> (when it last said "keyed", the link it is behind)
    spoke = {}                      # EchoLink, phone or web station -> (when its own node last announced it, link): it is never guessed
    maybe = {}                      # EchoLink station -> (when it was last the only one left, link)
    links = {}                      # talking link -> what we know about this over
    stations = {}                   # talking link -> the stations behind it
    hello, hello_at = 0.0, -1e9     # when to say next that we have the page open, when we said it last
    recent = remembered()           # stations that answered "keyed", latest first (kept over a restart)
    keyed_at = {x: time.monotonic() - 600 - k for k, x in enumerate(recent)}     # station -> when it last talked, from the seconds in its answers
    deaf = {}                       # station -> how many questions in a row it did not answer
    hunt = {}                       # link -> (began, ended) of an over that ended without a name: who was it? (asked first next time)
    spill = []                      # when questions of others to one station came by here as well, in the last second (see SPILL)
    far = {}                        # those stations: they are behind a second hub
    unheard = {}                    # link -> questions in a row without any answer from there
    crowd = []                      # when we heard stations announce, in the last second
    stopping = {}                   # ... and that has stopped: station -> (when to tell the others, link)
    mine_found = {}                 # station we found by asking -> (link, when to tell the others, last told)
    survey_at = hello_look = 0.0
    askers = {}                     # other stations that ask who is keyed -> when we last noticed it
    seen = {}
    own_word = {}                   # station -> when it last announced it is talking
    newest = {}                     # (link, station) -> (call, time stamp) of the last word about it
    news = {}                       # station -> (when it last announced, "1" talking or "0" stopped)
    told = {}                       # announced "talking" but its link is not lit yet: station -> (when, link)
    answered_at = {}                # link -> when we last answered a question from it
    chans_at = 0.0
    alive = {}                      # link -> when a packet of it was last recognised
    tried = {}                      # link -> (when, how often) its channel was looked up because nothing was recognised
    heard = {}                      # direct link -> when its audio was last noticed (faster than keyed.txt)
    walk = {}                       # link -> how far down its list we had got
    last_look = last_ask = last_write = 0.0
    shown = None
    said = set()
    on = were = None
    log("watching", OWN)

    def tell(station, keyed, link):
        """Say for a station that has no StumpyWare that it talks (or stopped). A hub tells its other links; everybody else
        tells the link it came from, whose hub passes it on."""
        to = [c for n, c in lines.chans.items() if n != link and n != station] if len(lines.chans) > 2 else [lines.chans.get(link)]
        for c in to:
            if c:
                ami.ask(c, "K * %s %d 0" % (station, keyed))
        log("told the others:", station, "talking" if keyed else "stopped")

    def asks_for_others(link):
        """This node is a hub, nobody has its page open, but others do: it is nearest, so it asks for all of them."""
        return len(lines.chans) > 2 and others(askers, time.monotonic()) > 0 and bool(stations.get(link))

    while True:
        now = time.monotonic()
        looked = now - last_look >= (0.02 if links else 0.2)
        if looked:
            last_look = now
            echo.left(now)
            want = 0.05 if links else 0.2      # a short wait while there are links to watch, the long one while there are none
            if want != to_now:
                sock.settimeout(want)
                to_now = want
            state = switched_on()
            if state != on:
                on = state
                log("switch", "on" if on else "off")
                names.clear()
                maybe.clear()
                links.clear()
                heard.clear()
                lines.set({})
                chans_at, shown = 0.0, None
                write([])
                if filtered:
                    try:
                        (udp_only if on else text_only)(sock)
                    except OSError as e:
                        log("no packet filter:", e)
                        filtered = False
                if on:                                  # throw away what piled up while off
                    sock.settimeout(0.0)
                    try:
                        for _ in range(5000):
                            sock.recvfrom(4096)
                    except OSError:
                        pass
                    sock.settimeout(0.2)
                    to_now = 0.2
        if not on:
            if not filtered or not page_has_box():
                time.sleep(0.5)
                continue
            # box off: only the callsigns hubs send for their EchoLink stations are read (see the top)
            near = links_now().split("\n")[1:2]     # our direct links; looked up every 30 seconds, and at once (and 2 seconds later) when they changed
            if now - chans_at >= 30 or near != were:
                chans_at, were = now if near == were else now - 28, near
                lines.set(link_chans() if near and near[0].strip() else {})
            sock.settimeout(0.5)
            to_now = 0.5
            try:
                u = udp_of(sock.recvfrom(4096)[0])
            except OSError:
                continue
            link = lines.of(u[0], u[1], u[3]) if u else None
            w = echo_word(text_words(u[3]) or []) if link else None
            if w:
                echo.hear(w[0], w[1], link)
            continue
        if looked:
            cur = talking_links() | {n for n, t in heard.items() if now - t < 1.0}
            # a link that called again has a new channel: its audio is then not recognised, although keyed.txt says it talks
            lost = [n for n in cur if n in lines.chans and now - alive.get(n, 0) > 0.4 and now - tried.get(n, (0, 0))[0] >= (1 if tried.get(n, (0, 0))[1] < 5 else 10)]
            if now - chans_at >= 10 or (now - chans_at >= 1 and (lost or ami.failed or any(n not in lines.chans for n in cur))):
                chans_at, before = now, lines.chans
                ami.failed = False
                for n in lost:
                    tried[n] = (now, tried.get(n, (0, 0))[1] + 1)
                lines.set(link_chans())
                for n in list(unheard):
                    if lines.chans.get(n) != before.get(n):
                        del unheard[n]                      # linked again: perhaps it answers now
                for n in links:
                    if lines.chans.get(n) != before.get(n) and not any(v[1] == n for v in names.values()):
                        links[n]["tries"], links[n]["asked"] = 0, 0.0       # what was asked went to the old channel: ask now
            for n in list(links):
                st = links[n]
                if n in cur:
                    if st.pop("gone", None) and not st["quiet"]:
                        new_over(st, now)
                elif now - st.setdefault("gone", now) > LINGER:
                    for k in [k for k, v in names.items() if v[1] == n and now - own_word.get(k, 0) < REPEAT_WAIT]:
                        told[k] = names[k]          # it has just said it is talking: its audio is still on the way
                    if not st.get("known") and now - st["since"] > 1:
                        hunt[n] = (st["since"], st["gone"], st["done"], st["at"])
                    del links[n]
                    said.discard(n)
            for n in cur:
                if n not in links:
                    links[n] = {"judged": True, "empty": 0, "who": None, "answered": {}, "at": walk.get(n, random.randrange(1000)), "no": {}}
                    new_over(links[n], now)
                    hunt.pop(n, None)
            lt = links_now()
            stations = {n: behind(lt, n) for n in links}
            for k, (t, n) in list(told.items()):
                if now - t > REPEAT_WAIT:
                    del told[k]
                elif n in links and (k == n or k in stations.get(n, {})):
                    log("announced:", k, "now shown via", n)
                    names[k] = (now, n)
                    del told[k]
            for d in (names, maybe):
                for k, (t, n) in list(d.items()):
                    if n not in links or now - t > HOLD:
                        del d[k]
            hv = hamvoip(now)
            for n, st in sorted(links.items(), key=lambda x: x[1]["asked"]):      # busy links take turns
                if st["check"] and now - st["asked"] >= LISTEN:      # "still keyed?" not confirmed: drop, ask everybody
                    for k in st["check"]:
                        if k in names and names[k][1] == n and names[k][0] < st["asked"] and now - own_word.get(k, 0) > 2 * REPEAT_WAIT:
                            del names[k]
                    st["check"] = []
                    if not any(v[1] == n for v in names.values()):
                        st.pop("hold", None)
                        st["tries"], st["asked"], st["all_at"], st["done"], st["round"] = 1, 0.0, 0.0, set(), 0    # ask the others now
                mine = [k for k, v in names.items() if v[1] == n]
                if mine:
                    st["known"] = True
                who = quick(st, stations[n], n, mine, now)
                if who and not guessable(spoke, who, n, now):
                    who = None                  # its node says so itself whenever it talks: silence means somebody else, or a recording
                if who:
                    st["judged"], st["empty"], st["who"] = True, 2, who
                    if who not in maybe:
                        log("probably", who, "behind", n, "- quick,", round(now - st["since"], 1), "s after the start")
                    maybe[who] = (now, n)
                if not st["judged"] and now - st["asked"] >= LISTEN:
                    st["judged"] = True
                    who = None if mine else probable(stations[n], n, st["answered"])
                    if who and not guessable(spoke, who, n, now):
                        who = None
                    st["empty"] = st["empty"] + 1 if who and who == st["who"] else (1 if who else 0)
                    st["who"] = who
                    if st["empty"] >= 2:
                        maybe[who] = (now, n)
                        log("probably", who, "behind", n)
                if st["quiet"] and now - st["quiet"] >= BLIP:        # really stopped, not a flicker
                    for dd in (names, maybe):
                        for k in [k for k, v in dd.items() if v[1] == n and own_word.get(k, 0) <= st["quiet"]]:
                            del dd[k]           # one that announced itself after the link fell quiet is the next talker
                if "gone" in st or (st["quiet"] and now - st["quiet"] < QUIET):
                    continue
                if (mine and not any(k in mine_found for k in mine) and all(now - own_word.get(k, 0) < 2 * REPEAT_WAIT for k in mine)) or any(v[1] == n for v in told.values()):
                    st.pop("hold", None)    # once it stops, everybody wants to ask at that moment: wait for our turn again
                    continue                # it says so itself: no need to ask
                here = [n] + [x for x in stations[n] if x != n]     # the linked station's own radio counts too
                size = sum(1 for x in here if numbered(x))         # how many would answer a question to everybody
                if unheard.get(n, 0) >= (HUBMUTE if n in hv else NOBODY) and now - last_ask < (300 if n in hv else 20):
                    continue                                # this hub does not pass questions on (HamVoIP): do not bother it
                if len(spill) >= SPILL + 3:
                    if now - st["asked"] >= 0.3:
                        st["asked"] = now + random.random() * 0.3 - 0.3
                    continue                                # so do the questions to stations behind a second hub
                if len(crowd) >= CROWDED:
                    continue                                # many words are going round just now: do not add to them
                if now - last_ask < GAP or not (page_open() or asks_for_others(n)):
                    continue
                if mine:
                    st.pop("hold", None)
                    if askers and not any(k in mine_found for k in mine) and now - min(names[k][0] for k in mine) < CONFIRM + st.setdefault("later", 4 * spread(askers, now)):
                        continue            # many are asking: it has just been confirmed, perhaps to somebody else
                    by_number = all(numbered(k) for k in mine)
                    wait = (FINDER if any(mine_found.get(k, (0, 0, 0))[2] for k in mine) else CONFIRM if others(askers, now) else ALONE) + st.setdefault("own", random.random() * 0.3) if by_number or size <= SMALL else AGAIN
                    if now - st["asked"] < wait:
                        continue
                    one = [mine[st["tries"] % len(mine)]]           # one question a turn, so each is paced
                    targets = one if by_number else []
                else:
                    if st["asked"] == 0.0:                  # first question of an over, or since the last one stopped
                        if "hold" not in st:
                            st["hold"], st["no"] = now + first_wait(askers, now, size), {}
                        if now < st["hold"]:
                            continue
                    pool = [x for x in here if numbered(x) and not (x in hv and deaf.get(x, 0) >= MUTE)]
                    if st["round"] < 1:                     # one at a time; slower while many others ask too
                        wait = max(ONEGAP, others(askers, now) / (SPILL if len(far) >= 3 else TOGETHER)) if st["tries"] else 0
                    elif not st["done"]:
                        wait = RECHECK if size <= BIGGROUP and not far and not others(askers, now) and any(v[1] == n for v in maybe.values()) else RETRY    # once round and nobody said "keyed": a pause, then slower
                    else:
                        wait = BIGGAP if size > TOOMANY else max(0.3, others(askers, now) / (SPILL if len(far) >= 3 else TOGETHER))
                    if now - st["asked"] < wait:
                        continue
                    silent = {x for x, t in st["no"].items() if now - t < 2}    # just told somebody else "not keyed"
                    targets = whom(st, pool, n, size, keyed_at, deaf, now, turn_of(askers, now), silent, far)
                    if unheard.get(n, 0) >= (HUBMUTE if n in hv else NOBODY):
                        targets = [n]                       # now and then one question to the hub itself: does it answer now?
                    elif targets and len(st["done"]) == 1 and size <= 50 and not far and not others(askers, now):
                        for _ in range(FIRST - 1):          # the first question goes to the likeliest few together
                            targets += whom(st, pool, n, size, keyed_at, deaf, now, turn_of(askers, now), silent, far)
                    walk[n] = st.get("at", 0)
                    if not targets and st["done"] == set():
                        st["judged"], st["asked"] = False, now      # everybody has been asked: "probably" can be judged
                chan = lines.chans.get(n)
                if not targets or not chan:
                    continue
                st["asked"] = now
                st["tries"] += 1
                if any([ami.ask(chan, "K? %s %s 0 0" % (t, OWN)) for t in targets]):
                    last_ask = now
                    unheard[n] = unheard.get(n, 0) + len(targets)
                    if unheard[n] >= (HUBMUTE if n in hv else NOBODY) > unheard[n] - len(targets):
                        log("nobody behind", n, "answers: asking stopped")
                    for t in targets:
                        deaf[t] = deaf.get(t, 0) + 1
                    if len(st["done"]) <= len(targets):
                        st["answered"] = {}
                    st["check"] = [t for t in targets if t in mine]
                    if not mine:
                        log("asked behind", n, "(only " + " ".join(targets) + ")")
            while crowd and now - crowd[0] > 1.0:
                crowd.pop(0)
            while spill and now - spill[0] > 1.0:
                spill.pop(0)
            for k in [k for k, t in far.items() if now - t > 900]:
                del far[k]
            # tell the others whom we found, so that they need not ask (and see the name as soon as one of us finds it)
            for k, (n, at, last) in list(mine_found.items()):
                if k not in names or n not in links:
                    del mine_found[k]
                elif now - own_word.get(k, 0) < REPEAT_WAIT:
                    if last:
                        continue                            # we told it as well: we keep asking that station, for all
                    del mine_found[k]                       # it says so itself, or somebody else has told already
                if k in mine_found and not last and now >= at and (len(crowd) >= CROWDED or any(v[1] == n and x != k and now - own_word.get(x, 0) < 2 * REPEAT_WAIT for x, v in names.items())):
                    del mine_found[k]                       # the others know of somebody already: one name is enough, every word goes out to all
                    continue
                if k in mine_found and not last and now >= at and crowd:
                    mine_found[k] = (n, now + 0.5 + random.random() * 0.5, 0.0)     # others are telling just now: later, if still needed
                    continue
                if k in mine_found and now >= at and now - last >= 3.0:
                    mine_found[k] = (n, at, now)
                    tell(k, 1, n)
            for k, (at, n) in list(stopping.items()):
                if now >= at:
                    del stopping[k]
                    if k not in names:
                        tell(k, 0, n)
            # In a big group: tell the others that this page is open. At its own random moment, talk or no talk: waiting for
            # somebody to key would make all pages say it in the same instant.
            if now - hello_look >= 1 and page_open():
                hello_look, big = now, [n for n in lines.chans if len(behind(lt, n)) >= BIGGROUP]
                if not big or hello and now > hello + 3:
                    hello = 0.0
                if big and not hello and now - hello_at >= WATCHING:
                    hello = now + random.random() * 20
                if hello and now >= hello:
                    hello, hello_at, last_ask = 0.0, now, now
                    for n in big:
                        ami.ask(lines.chans[n], "K? 1 %s 0 0" % OWN)
                    log("told the others behind", *big, "that this page is open;", others(askers, now), "others known")
            if now - survey_at >= (SURVEY * (1 + others(askers, now) / 12) if len(far) < 3 else max(1, others(askers, now) / 3)) and not spill and now - last_ask >= SURVEY and not any("gone" not in st and not st["quiet"] for st in links.values()) and page_open():
                lt = links_now()
                for n, chan in lines.chans.items():
                    pool = [x for x in [n] + list(behind(lt, n)) if numbered(x)]
                    if not SMALL < len(pool) <= BIG or unheard.get(n, 0) >= (HUBMUTE if n in hv else NOBODY):
                        continue
                    ask = [x for x in pool if x not in keyed_at and deaf.get(x, 0) < 2]
                    if n in hunt:
                        began, ended, done, at = hunt[n]
                        ask = [x for x in pool if x not in done and deaf.get(x, 0) < 3] if now - ended < 60 else []
                        if not ask:
                            del hunt[n]
                            continue
                    if ask:
                        x = random.choice(ask)
                        if n in hunt:
                            hunt[n][2].add(x)
                        deaf[x] = deaf.get(x, 0) + 1
                        survey_at = last_ask = now
                        unheard[n] = unheard.get(n, 0) + 1
                        ami.ask(chan, "K? %s %s 0 0" % (x, OWN))
                        break
            ami.drain()
        # names shown: who said "keyed"; "probably" only where nothing surer is known
        named = {v[1] for v in names.values()}
        first = {}                  # one line per link: two radios often hear the same transmission; the first to answer stays lit
        for k, v in names.items():
            first.setdefault(v[1], k)
        current = sorted(first.values()) + ["?" + k for k in sorted(maybe) if maybe[k][1] not in named]
        if current != shown or now - last_write >= 1.0:
            write(current)
            if current != shown:
                log("keyed:", " ".join(current) or "-")
            shown, last_write = current, now
        try:
            d, addr = sock.recvfrom(4096)
        except socket.timeout:
            continue
        u = udp_of(d)
        if not u or addr[2] == 4:          # 4 = a packet we sent ourselves
            continue
        src, sp, dp, p = u
        if sp not in PORTS and dp not in PORTS:
            continue
        link = lines.of(src, sp, p)
        if link is None:
            continue
        alive[link] = time.monotonic()
        tried.pop(link, None)
        ev = audio_event(p)
        if ev:
            st = links.get(link)
            now = time.monotonic()
            if ev == "unkey":
                heard.pop(link, None)
                if st:
                    st["quiet"] = now
                    st["empty"], st["who"], st["judged"], st["check"] = 0, None, True, []
            elif st and st["quiet"]:
                if now - st["quiet"] >= SETTLE:      # audio again: somebody new (or the same one) started
                    new_over(st, now)
                    heard[link] = now
                    last_look = 0.0                  # ask right now
            else:
                heard[link] = now
                if not st:
                    last_look = 0.0                  # start of an over: ask right now
            continue
        # full IAX2 text frames only
        f = text_words(p)
        if not f or len(f) < 5:
            continue
        now = time.monotonic()
        key = (link, p[4:9])           # time stamp and number sent: the same on a resend (the "received" count after them can move on)
        if now - seen.get(key, 0) < 30:
            continue
        seen[key] = now
        if len(seen) > 2000:
            seen = {k: t for k, t in seen.items() if now - t < 30}
        if len(news) > 2000:           # stations not heard of for 10 minutes: their old word no longer matters
            for k in [k for k, v in news.items() if now - v[0] > 600]:
                del news[k]
                own_word.pop(k, None)
        if f[0] == "K?" and f[2] != OWN and f[1] not in ("*", "0", "1", OWN):
            spill.append(now)               # a question to one station that is not ours: its hub sent it to everybody
            far[f[1]] = now
            if len(far) > 5000:
                far.clear()
        if f[0] == "K?" and f[2] != OWN:
            if len(askers) > 500:
                askers.clear()
            if now - askers.get(f[2], -1e9) > 2.5 * WATCHING and not hello:
                hello = max(now, hello_at + 60) + 1 + random.random() * 60      # a new one: it may not know about us yet
            askers[f[2]] = now
        if f[0] == "K" and f[3] in ("0", "1"):      # a lost "talking" can arrive after the newer "stopped": the older one is void
            call, stamp = p[0:2], int.from_bytes(p[4:8], "big")
            was = newest.get((link, f[2]))
            if was and was[0] == call and 0 < was[1] - stamp < 60000:
                continue
            if len(newest) > 2000:
                newest.clear()
            newest[(link, f[2])] = (call, stamp)
        if f[0] == "K?":
            # somebody linked to us asks who is keyed
            if (f[1] in ("*", "0", OWN) and re.fullmatch(r"\d{4,7}", f[2]) and f[2] != OWN
                    and now - answered_at.get(link, 0) >= 2.0 and link in lines.chans):
                answered_at[link] = now
                answer(ami, f[2], lines.chans[link])
            continue
        if f[0] == "K" and f[1] == "*" and f[2] == OWN and f[3] == "1":     # our hub says it for us: the announcer need not
            put("spoken.txt", "%s %.2f" % (link, time.time()))
            continue
        if f[0] == "K" and f[1] == "*" and f[3] in ("0", "1") and re.fullmatch(NOAPP + r"|\d{4,7}", f[2]) and f[2] != OWN:
            station, st = f[2], links.get(link)
            w = echo_word(f)
            if w:
                echo.hear(w[0], w[1], link)
                if f[3] == "0" and station not in names and station not in told and not own_word.get(station):
                    continue        # only its callsign: it was not talking
            crowd.append(now)
            if f[3] == "1":
                put("others.txt", "1 %.2f" % time.time())       # our own announcer waits while another station is announced
            elif not any(k != station and t and now - t < REPEAT_WAIT for k, t in own_word.items()):
                put("others.txt", "0 %.2f" % time.time())
            if station != link and station not in behind(links_now(), link):
                if f[3] == "1":                 # just connected: the link list may not show it yet
                    log("announced:", station, "via", link, "- not in the link list yet, waiting")
                    told[station] = (now, link)
                    own_word[station], news[station] = now, (now, "1")
                else:
                    log("announced:", station, "stopped via", link, "- not in the link list")
                    told.pop(station, None)
                    own_word[station], news[station] = 0, (now, "0")
                    if names.get(station, (0, None))[1] == link:
                        del names[station]      # named over this link before its list fell behind: clear it now
                continue
            if f[3] == "0" or now - own_word.get(station, 0) > 2 * REPEAT_WAIT:    # the repeats are not logged (spares the SD card)
                log("announced:", station, "talking" if f[3] == "1" else "stopped", "via", link)
            if re.fullmatch(NOAPP, station):
                spoke[station] = (now, link)
                if len(spoke) > 500:
                    del spoke[min(spoke, key=lambda k: spoke[k][0])]
            own_word[station] = now if f[3] == "1" else 0
            keyed_at[station] = now
            news[station] = (now, f[3])
            if f[3] == "0":
                told.pop(station, None)
                mine_found.pop(station, None)
                stopping.pop(station, None)
                if names.get(station, (0, None))[1] == link:
                    del names[station]
                    if st and not any(v[1] == link for v in names.values()):
                        st.pop("hold", None)
                        st["tries"], st["asked"], st["all_at"], st["check"], st["done"], st["round"] = 1, 0.0, 0.0, [], set(), 0
            elif st:
                for k in [k for k, v in names.items() if v[1] == link and k != station and now - own_word.get(k, 0) > REPEAT_WAIT]:
                    del names[k]        # a name we only got by asking gives way to a station that says so itself
                st["check"] = []
                names[station] = (now, link)
                for k, v in list(maybe.items()):
                    if v[1] == link:
                        del maybe[k]
            else:
                told[station] = (now, link)
                last_look = 0.0
            continue
        if f[0] != "K" or not re.fullmatch(NOAPP + r"|\d{4,7}", f[2]) or f[2] == OWN or not f[4].isdigit():
            continue
        if f[2] in news and news[f[2]][1] != f[3] and now - news[f[2]][0] < 1.0:
            continue            # it crossed on the way with the station's own newer word, which stands
        if f[1] != OWN:
            # An answer to somebody else's question, passing by: it costs nothing to believe it, and then we need not ask
            st = links.get(link)
            if st is None or f[1] == "*" or (f[2] != link and f[2] not in stations.get(link, {})):
                continue
            if f[2] in news and news[f[2]][1] != f[3] and now - news[f[2]][0] < 1.0:
                continue                # crossed on the way: the station's own newer word stands
            if f[3] == "1" and int(f[4]) <= now - st["since"] + STUCK:
                if f[2] not in names:
                    log("overheard keyed:", f[2])
                    st["asked"] = now
                names[f[2]] = (now, link)
            elif f[3] == "0":
                if names.get(f[2], (0, None))[1] == link:
                    del names[f[2]]
                elif askers and f[2] not in st["no"] and len(stations.get(link, {})) >= SMALL:
                    st["tries"] += 1            # one less for us to ask
                st["no"][f[2]] = now
            continue
        deaf.pop(f[2], None)
        unheard.pop(link, None)
        if len(keyed_at) > 5000:
            keyed_at.clear()
        keyed_at[f[2]] = now if f[3] == "1" else now - int(f[4])
        if link in hunt and f[3] == "0" and hunt[link][0] - 2 <= now - int(f[4]) <= hunt[link][1] + 2:
            log("the one before was", f[2])
            del hunt[link]
        st = links.get(link)
        if st is None or (f[2] != link and f[2] not in stations.get(link, {})):
            if st and f[3] == "1" and int(f[4]) <= now - st["since"] + STUCK:
                log("says keyed:", f[2], "via", link, "- not in the link list yet, waiting")
                told[f[2]] = (now, link)        # it joined lately: shown as soon as the link list has it
            continue
        if f[3] == "1":
            if int(f[4]) > now - st["since"] + STUCK:
                if f[2] not in said:
                    said.add(f[2])
                    log("ignored", f[2], "- keyed for", f[4], "s, much longer than this link has been talking")
                continue
            st["answered"][f[2]] = True
            if f[2] not in names:          # the station's own words: keyed, and the seconds its answer carries
                log("says keyed:", f[2], "-", f[4], "s; asked", round(now - st["asked"], 2), "s ago; over began", round(now - st["since"], 1), "s ago")
            names[f[2]] = (now, link)
            if f[2] not in mine_found and (others(askers, now) or len(lines.chans) > 2) and len(stations.get(link, {})) > (0 if len(lines.chans) > 2 else BIGGROUP):
                mine_found[f[2]] = (link, now + random.random() * min(SHARE, 0.04 * others(askers, now)), 0.0)
            if recent[:1] != [f[2]]:
                recent[:] = [f[2]] + [x for x in recent if x != f[2]][:39]
                remembered(recent)
            for k, v in list(maybe.items()):
                if v[1] == link:
                    del maybe[k]
        elif f[3] == "0":
            st["answered"].setdefault(f[2], False)
            if names.get(f[2], (0, None))[1] == link:
                del names[f[2]]
                if mine_found.pop(f[2], (0, 0, 0))[2]:
                    stopping[f[2]] = (now + random.random() * min(0.2, 0.01 * others(askers, now)), link)
                if not any(v[1] == link for v in names.values()):   # the named one stopped: ask everybody now
                    st.pop("hold", None)
                    st["tries"], st["asked"], st["all_at"], st["check"], st["done"], st["round"] = 1, 0.0, 0.0, [], set(), 0


if __name__ == "__main__":
    main()
CL_EOF_WHO
}

emit_unit_who() { cat <<'CL_EOF_UNIT8'
# connect-lookup-installer-v1
[Unit]
Description=StumpyWare - who is keyed behind a link
After=asterisk.service

[Service]
User=asterisk
# the one extra right it needs: reading the answers as they arrive (no full system rights)
AmbientCapabilities=CAP_NET_RAW
CapabilityBoundingSet=CAP_NET_RAW
NoNewPrivileges=true
ProtectHome=true
PrivateTmp=true
ProtectSystem=strict
ReadWritePaths=/run/connect-lookup
ExecStartPre=-+/usr/bin/systemd-tmpfiles --create /etc/tmpfiles.d/connect-lookup.conf
ExecStart=/usr/bin/python3 -I -u /etc/asterisk/custom/whokeyed.py @NODE@
Restart=always
RestartSec=5
Nice=5

[Install]
WantedBy=multi-user.target
CL_EOF_UNIT8
}

emit_announce() { cat <<'CL_EOF_ANN'
#!/usr/bin/python3
# connect-lookup-installer-v1
"""StumpyWare: tells the linked nodes "this station is talking" the moment it keys, and "stopped" when it unkeys.

Sends the app_rpt text  K * <station> <1|0> 0  over each link (AMI SendText: nothing is spoken, nothing is put on
the air). AllStar nodes pass it along and ignore it; only StumpyWare reads it.
<station> is this node (its own receiver) or an EchoLink / phone / web station transmitting into this node.
1.9.4: for an EchoLink station the message ends with the callsign that station itself signed in with, as Asterisk has it:
K * 3123456 <1|0> 0 W1ABC. The number alone can belong to somebody else: Asterisk picks it by the caller's internet
address. The same words are also sent, quietly, when an EchoLink station connects and every two minutes after that, so
the other pages can show the right callsign although nobody talks. Older versions ignore the extra word.
Runs as the asterisk user: python3 -I stumpy-announce.py <our node>
"""
import os
import random
import re
import select
import socket
import subprocess
import sys
import time

OWN = sys.argv[1]
REPEAT = 3.0        # said again this often while still talking
PAGE = "/var/www/html/connect-lookup/index.php"
SWITCH = "/var/lib/connect-lookup/keyed-switch"
FLAPS = 2           # a signal that came back within a second this many times in FLAPTIME seconds is flickering
FLAPTIME = 10.0     # a clean signal is told at once, both ways. For a flickering one:
HANG = 0.6          # off this long before "stopped" is said
LISTEN = 0.22       # in a group of more than 4: this long we listen first whether somebody else talks as well
CROWD = 2.0         # ... then the messages are spread over this long (longer in a bigger group: each one goes out to every station)
MOSTCROWD = 8.0
OTHERS = "/run/connect-lookup/others.txt"   # was the last word we heard from another station "talking" (1) or "stopped" (0)?
SPOKEN = "/run/connect-lookup/spoken.txt"   # links whose hub has just said for us that we talk: no need to say it there too
HUBHANG = 0.25      # a hub says "stopped" when that station has been quiet this long
GAP = 1.0           # never two messages about that station closer than this
ECHOTELL = 120.0    # the callsign of each EchoLink station linked here is said again this often (and twice just after it connected)
ECHOFILE = "/run/connect-lookup/elown.txt"  # ... and kept here for this node's own page: number, callsign, when
LIVEFILE = "/run/connect-lookup/live.txt"   # all linked nodes, near and far (live.sh, every 3 seconds)
CAP = 3             # never more than this many messages a second from this node, all stations together
ECHOCALL = r"(?=[A-Z0-9]*[A-Z])(?=[A-Z0-9]*[0-9])[A-Z0-9]{3,9}(?:/[A-Z0-9]{1,4})?(?:-[A-Z])?"
NOAPP = r"3\d{6}|(?=[A-Z0-9-]*[A-Z])[A-Z0-9]{3,8}(-[PW])?"


def log(*a):
    print(*a, flush=True)


def ami_login():
    """(host, port, user, secret) from manager.conf (and its #include files), or None.
    1.8: skips templates ([name](!)), follows #include and template inheritance, and prefers a login that may run
    commands (admin first); if none lists such rights it falls back to the first login with a secret, as before."""
    import glob, os
    host, port = "127.0.0.1", 5038
    secs, order, state = {}, [], {"sec": None}

    def read(path, depth):
        try:
            with open(path, errors="replace") as f:
                lines = f.read().splitlines()
        except OSError:
            return
        for line in lines:
            line = line.split(";")[0].strip()
            if line.startswith("#"):
                m = re.match(r"#(?:try)?include\s+(.+)$", line)
                if m and depth < 4:
                    arg = m.group(1).strip().strip('"<>')
                    if not os.path.isabs(arg):
                        arg = os.path.join("/etc/asterisk", arg)
                    for p in sorted(glob.glob(arg)):
                        read(p, depth + 1)
                continue
            m = re.match(r"\[([^\]]+)\]\s*(?:\(([^)]*)\))?", line)
            if m:
                name, mods = m.group(1).strip(), (m.group(2) or "")
                s = secs.get(name)
                if s is None:
                    s = secs[name] = {"tmpl": False, "uses": [], "v": {}}
                    order.append(name)
                for t in [x.strip() for x in mods.split(",") if x.strip()]:
                    if t == "!":
                        s["tmpl"] = True
                    elif t != "+":
                        s["uses"].append(t)
                state["sec"] = name
                continue
            key, eq, value = line.partition("=")
            if not eq or state["sec"] is None:
                continue
            key, value = key.strip().lower(), value.lstrip(">").strip()
            secs[state["sec"]]["v"][key] = value

    read("/etc/asterisk/manager.conf", 0)

    def val(name, key, depth=0):
        s = secs.get(name)
        if s is None or depth > 5:
            return ""
        if key in s["v"]:
            return s["v"][key]
        for t in reversed(s["uses"]):
            r = val(t, key, depth + 1)
            if r:
                return r
        return ""

    g = secs.get("general", {"v": {}})["v"]
    if g.get("port", "").isdigit():
        port = int(g["port"])
    if g.get("bindaddr", "") not in ("", "0.0.0.0", "::"):
        host = g["bindaddr"]
    cands = []
    for i, name in enumerate(order):
        if name == "general" or secs[name]["tmpl"]:
            continue
        sec = val(name, "secret")
        if not sec:
            continue
        rights = [x.strip().lower() for x in val(name, "write").split(",")]
        ok = "all" in rights or "command" in rights
        cands.append((0 if ok else 1, 0 if name == "admin" else 1, i, name, sec))
    if not cands:
        return None
    best = sorted(cands)[0]
    return host, port, best[3], best[4]


def cli(command):
    try:
        return subprocess.run(["/usr/sbin/asterisk", "-rx", command], capture_output=True, text=True, errors="replace", timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def links():
    """[(linked station, its IAX2 channel)]"""
    found = []
    for line in cli("core show channels concise").splitlines():
        f = line.split("!")
        if len(f) > 7 and f[0].startswith("IAX2/") and f[5] == "Rpt":
            node = f[7] if f[6] == OWN else f[2]
            if node != OWN and re.fullmatch(r"\d{4,7}", node) and not re.fullmatch(r"3\d{6}", node):
                found.append((node, f[0]))
    return found


def event(block):
    return dict(line.split(": ", 1) for line in block.split("\r\n") if ": " in line)


def logged_in(s):
    """Wait (at most 5 s) for Asterisk's answer to the login: (accepted?, what came after the answer)."""
    got, end = b"", time.monotonic() + 5
    while time.monotonic() < end:
        if not select.select([s], [], [], 0.5)[0]:
            continue
        data = s.recv(65536)
        if not data:
            break
        got += data
        at = got.find(b"Response:")
        stop = got.find(b"\r\n\r\n", at) if at >= 0 else -1
        if stop >= 0:
            return got[at:].startswith(b"Response: Success"), got[stop + 4:].decode("utf-8", "replace")
    raise OSError("no answer to the login")     # Asterisk is still starting, or went away: tried again soon


def echo_calls(text):
    """{link name: the callsign that station signed in with}, from "echolink show nodes" (number, callsign, address, name).
    Two stations under one number: which is which cannot be told, so neither is named."""
    got, two = {}, set()
    for line in text.splitlines():
        m = re.match(r"\s*(\d{1,6})\s+(\S+)\s+\d{1,3}(?:\.\d{1,3}){3}(?:\s|$)", line)
        if not m:
            continue
        n, c = "3%06d" % int(m.group(1)), m.group(2).upper()
        if not re.fullmatch(ECHOCALL, c):
            continue
        if got.get(n, c) != c:
            two.add(n)
        got[n] = c
    return {n: c for n, c in got.items() if n not in two}


class Echo:
    """The callsigns of the EchoLink stations linked to this node, and when to tell the others."""

    def __init__(self):
        self.calls = {}             # link name -> callsign
        self.next = {}              # link name -> when it is said next
        self.times = {}             # link name -> how often it was said
        self.look_at = 0.0
        self.said_at = -9.0
        self.left = {}              # link name -> when it left ("-" in the file: the callsign it had is over)
        self.since = {}             # link name -> since when its callsign is known
        self.bye = {}               # stations that left -> when to tell the others (again) that this callsign is over
        self.bye_at = -9.0
        self.kept = None
        self.kept_at = -999.0
        self.nodes = None           # every node linked, near and far (from live.sh) -> when it was seen in that list last
        self.nodes_at = self.came_at = -99.0
        self.came = 0               # so many more rounds of all callsigns are owed to a node that is new in that list

    def news(self, now):
        """A node that has just been linked, here or further back, has not heard the callsigns of the EchoLink stations that
        were here before it: all are said about 1 and 11 seconds later. For all that come within 20 seconds together, still
        one a second at most. True when a round starts (the list of links is read again then)."""
        if now - self.nodes_at >= 1:
            self.nodes_at = now
            try:
                with open(LIVEFILE) as f:
                    nodes = set(re.findall(r"^(?!3\d{6}$)\d{4,7}$", f.read(), re.M))
            except (OSError, ValueError):
                nodes = None
            if nodes is not None:
                if self.nodes is not None and any(now - self.nodes.get(n, -9.0) > 2.5 for n in nodes):
                    self.came = 2
                self.nodes = {**{n: t for n, t in (self.nodes or {}).items() if now - t < 9}, **dict.fromkeys(nodes, now)}
        if not self.came or now - self.came_at < (10 if self.came == 1 else 20):
            return False
        self.came, self.came_at = self.came - 1, now
        for n in self.calls:
            self.next[n] = min(self.next[n], now + 1)
        return bool(self.calls)

    def look(self, linked, now, gone=()):
        """Which are linked, and what are they called? Asked when one connected, and once a minute. gone: those that left
        since the last look, also when that number is linked again already: it can be somebody else now."""
        for n in [n for n in self.next if n not in linked or n in gone]:
            del self.next[n], self.times[n]
            if self.calls.pop(n, None):
                self.bye[n] = [now, now + 1, now + 5]
            self.left[n] = now
        new = [n for n in linked if n not in self.next]
        for n in new:
            self.next[n], self.times[n] = now + 1 + random.random(), 0
        if new:
            self.look_at = min(self.look_at, now + 0.5)
        if linked and now >= self.look_at:
            self.look_at = now + (3 if any(n not in self.calls for n in linked) and min(self.times.values()) < 3 else 60)
            calls = echo_calls(cli("echolink show nodes"))
            for n in linked:
                if n in calls and calls[n] != self.calls.get(n):
                    self.calls[n], self.since[n] = calls[n], int(time.time())
                    self.next[n], self.times[n] = min(self.next[n], now + random.random()), 0
                    log("EchoLink", n, "is", calls[n])
        self.left = {n: t for n, t in self.left.items() if now - t < 600 and n not in self.calls}
        text = "".join("%s %s\n" % (n, self.calls.get(n, "-")) for n in sorted({**self.left, **self.calls}))
        if text != self.kept or self.calls and now - self.kept_at >= 60:
            self.kept, self.kept_at = text, now
            try:
                with open(ECHOFILE + ".tmp", "w") as f:
                    f.write("".join("%s %d %d\n" % (line, time.time(), self.since.get(line.split()[0], 0)) for line in text.splitlines()))
                os.replace(ECHOFILE + ".tmp", ECHOFILE)
            except OSError:
                pass

    def due(self, now, busy):
        """The one station whose callsign is said now, or None: never two in the same second, and never while somebody
        keys or unkeys (busy). With many stations each one is said less often, so it stays a trickle."""
        if busy or now - self.said_at < 1.0:
            return None
        for n, t in sorted(self.next.items(), key=lambda x: x[1]):
            if t > now:
                return None
            self.times[n] += 1
            if n not in self.calls:
                self.next[n] = now + (3 if self.times[n] < 5 else 60)
                continue
            self.next[n] = now + (20 if self.times[n] < 2 else max(ECHOTELL, 6.0 * len(self.next)) * (0.9 + random.random() * 0.2))
            self.said_at = now
            return n
        return None


class Talkers:
    """Who is talking into this node right now: {station: when we last said so}."""

    def __init__(self):
        self.on = {}
        self.off = {}
        self.said = {}
        self.times = []
        self.back = {}              # station -> when its signal came back within a second, lately
        self.wait = {}              # station -> when its change may be told (spread out in a big group)
        self.size_at = -9999.0
        self.had = 0
        self.young = 0.0
        self.size = 0               # how many stations are linked, near and far
        self.seen = {}              # station -> when we last saw its signal
        self.was = set()
        self.radio = False
        self.others = set()
        self.busy_at = -9.0         # ... until when that was so
        self.busy = False           # one of our links is talking to us: we are not the only one
        self.since = {}             # directly linked station -> when it keyed
        self.last = {}              # ... and when we last heard it
        self.hub_new = -9.0
        self.told = {}              # station -> links we told that it talks
        self.direct = {}            # directly linked station -> is it talking to us?
        self.leaf = set()           # directly linked stations with nothing behind them: when they key, it is their own voice
        self.linked = set()         # ... which of them we said are talking
        self.echo = set()           # EchoLink stations linked directly to this node
        self.gone = set()           # ... those that left since the callsigns were looked at last
        self.crowd = set()          # stations that key(ed) while others talk, in a big group
        self.free = {}
        self.first = {}            # when the wait of a station that keyed ends (a choppy signal does not start it again)

    def take(self, e):
        """Note one AMI event; True when it was about our node."""
        if e.get("Node") != OWN:
            return False
        if e.get("Event") == "RPT_RXKEYED":
            self.radio = e.get("EventValue") == "1"
        elif e.get("Event") == "RPT_LINKS":
            n = e.get("EventValue", "").split(",")[0]
            n = int(n) if n.isdigit() else 0
            # The list grows only bit by bit after a link came up (or the hub restarted): a group that was big a short while
            # ago still counts as big, and so does one that has just been linked.
            now = time.monotonic()
            if n >= self.size or now - self.size_at > 600:
                self.size, self.size_at = n, now
            if n and not self.had:
                self.young = now + 90
            self.had = n
            self.list = e.get("EventValue", "")
            self.leaves()
        elif e.get("Event") == "RPT_ALINKS":
            names = e.get("EventValue", "").split(",")[1:]
            self.direct = {t[:-2]: t[-1:] == "K" for t in names if re.fullmatch(r"\d{4,7}", t[:-2]) and not re.fullmatch(NOAPP, t[:-2]) and t[-2:-1] == "T"}
            self.leaves()
            before, self.echo = self.echo, {t[:-2] for t in names if re.fullmatch(r"3\d{6}", t[:-2])}
            self.gone |= before - self.echo
            if self.busy:
                self.busy_at = time.monotonic()
            self.busy = any(t.endswith("K") and not re.fullmatch(NOAPP, t[:-2]) for t in names)
            self.others = {t[:-2] for t in names if t.endswith("K") and re.fullmatch(NOAPP, t[:-2])}
        else:
            return False
        return True

    def leaves(self):
        """The link list names every direct link, each followed by the stations behind it."""
        self.leaf, last, seen = set(), None, set()
        for tok in getattr(self, "list", "").split(",")[1:]:
            if tok[1:] in self.direct and tok[1:] not in seen:
                last = tok[1:]
                seen.add(last)
                self.leaf.add(last)
            elif last:
                self.leaf.discard(last)

    def hub_due(self, now):
        """A hub (more than 2 links) knows at once which link keys it. [(station, 1 or 0)] to tell the others. All of it
        comes from this one program, one after the other, so it can never become a burst."""
        cur = {n for n in self.leaf if self.direct.get(n)} if len(self.direct) > 2 and not switched_off() else set()
        for n in cur:
            self.since.setdefault(n, now)
            self.last[n] = now
        cur |= {n for n in self.since if n in self.direct and now - self.last[n] < HUBHANG}     # choppy sound is not a stop
        for n in [n for n in self.since if n not in cur]:
            del self.since[n], self.last[n]
        out = [(n, 0) for n in sorted(self.linked) if n not in cur]
        self.linked &= cur
        # Each word goes out over every link, so two talkers at a time are enough (one that is keyed for minutes, stuck
        # perhaps, does not count), and with several at once the next one is told a second later.
        busy = [n for n in self.linked if now - self.since[n] < 60]
        for n in sorted(cur - self.linked, key=lambda n: -self.since[n]):
            if len(busy) < 2 and now - self.hub_new >= 1.0 and now - self.said.get(n, -9) >= GAP:
                out.append((n, 1))
                busy.append(n)
                self.linked.add(n)
                self.hub_new = now
        out += [(n, 1) for n in sorted(self.linked) if (n, 1) not in out and now - self.said[n] >= REPEAT]
        for n, keyed in out:
            self.said[n] = now
        return out

    def sync(self, text):
        """After connecting: who is keyed right now (what changed while we were away was never reported to us)."""
        m = re.search(r"RPT_ALINKS=(\S+)", text)
        self.take({"Node": OWN, "Event": "RPT_ALINKS", "EventValue": m.group(1) if m else "0"})
        self.radio = "RPT_RXKEYED=1" in text
        m = re.search(r"RPT_LINKS=(\S+)", text)
        self.take({"Node": OWN, "Event": "RPT_LINKS", "EventValue": m.group(1) if m else "0"})

    def due(self, now):
        """[(station, 1 or 0)] that must be told now."""
        busy = self.busy or now - self.busy_at < 0.4 or bool(self.wait) and others_told()      # choppy sound comes and goes many times a second
        cur = set() if switched_off() else set(self.others) | ({OWN} if self.radio else set())
        # In a big group many stations can key at the very same instant, and that many messages at once can choke a hub.
        # and Asterisk then resends without end. So in a group of more than 4 each change waits: LISTEN s, in which we
        # hear whether others talk as well, and a random moment. A station that talks alone is then told. If somebody else
        # is talking too, many may have keyed together: it waits once more, up to CROWD s, or until the other one stops.
        # "Stopped" after such an over is spread over CROWD s as well.
        for n in cur ^ self.was:
            if self.size <= 4 and now > self.young:
                self.wait[n] = now
            elif n in cur and n in self.first and n not in self.on and now - self.seen.get(n, -9) < HANG:
                self.wait[n] = max(self.first[n], now + random.random() * min(0.15, 0.015 * self.size))     # a choppy signal: its wait goes on
            elif n in self.crowd:
                self.wait[n] = now + random.random() * CROWD
            else:
                self.wait[n] = now + (LISTEN if n in cur else 0) + random.random() * (0.15 if now < self.young else min(0.15, 0.015 * self.size))
            if n in cur:
                self.first[n] = self.wait[n]
        for n, t in list(self.wait.items()):
            if n in cur and n in self.crowd and n not in self.on and not busy:      # the other one stopped: no need to wait
                t = min(t, self.free.setdefault(n, now + LISTEN + random.random() * 0.5))      # longer, but not all at once
            else:
                self.free.pop(n, None)
            if now < t:
                continue
            if n in cur and n not in self.on and n not in self.crowd and busy and (self.size > 4 or now < self.young):
                self.crowd.add(n)
                self.wait[n] = self.first[n] = now + random.random() * min(MOSTCROWD, max(CROWD, self.size / 15))
                continue
            del self.wait[n]
        for n in [n for n in set(self.first) | self.crowd if n not in cur and n not in self.wait and now - self.seen.get(n, -9) >= (0 if n in self.on else HANG)]:
            self.first.pop(n, None)
            self.crowd.discard(n)
        for n in cur - self.was:
            self.free.pop(n, None)
            if n in self.on and self.size > 4:      # keyed again before "stopped" went out: a repeat that fell due in the
                self.on[n] = max(self.on[n], now - REPEAT + 0.2 + random.random() * CROWD)      # pause comes at its own moment
            if now - self.seen.get(n, 0) < 1.0:
                self.back.setdefault(n, []).append(now)
        for n in cur | self.was:
            self.seen[n] = now
        self.was = cur
        for n in list(self.back):
            self.back[n] = [t for t in self.back[n] if now - t < FLAPTIME]
            if not self.back[n]:
                del self.back[n]
        for n in [n for n, t in self.seen.items() if now - t > FLAPTIME]:
            del self.seen[n]
        flicker = {n for n, t in self.back.items() if len(t) >= FLAPS}
        # A flickering signal must not become a stream of messages (every station gets each one):
        # "stopped" only after it has stayed off, and never two messages about a station within GAP.
        # The whole node also has one limit (CAP a second), however many stations are keyed or flickering:
        # key-ups go first, then "stopped", then the repeats. What does not fit waits its turn.
        stops = []
        for n in list(self.on):
            if n in cur:
                self.off.pop(n, None)
            elif self.size > 4 and now - self.seen.get(n, -9) >= HANG and now - self.said[n] > 12:
                del self.on[n]                 # not said for so long that nobody shows it any more: nothing to take back
                self.off.pop(n, None)
            elif now - self.off.setdefault(n, now + (random.random() * CROWD if n in flicker and self.size > 4 else 0)) >= (HANG if n in flicker else 0) and n not in self.wait and (n not in flicker or now - self.said[n] >= GAP):
                stops.append((n, 0))
        new = [(n, 1) for n in sorted(cur) if n not in self.on and n not in self.wait and (n not in flicker or now - self.said.get(n, -GAP) >= GAP)]
        # A choppy signal is repeated in its pauses too: if not, many of them would all speak up at the next key-up.
        again = [(n, 1) for n, t in sorted(self.on.items(), key=lambda x: x[1]) if (n in cur or n in flicker and (n, 0) not in stops) and now - t >= REPEAT]
        if again and self.size > 4 and others_told():
            # Another station is being announced: one name is enough, every word goes out to all. We look again at our own
            # random moment, so that those who wait do not all speak up when that one stops.
            for n, _ in again:
                self.on[n] = now - REPEAT + 0.2 + random.random() * CROWD
            again = []
        self.times = [x for x in self.times if now - x < 1.0]
        out = (new + stops + again)[:max(0, CAP - len(self.times))]
        for n, keyed in out:
            self.times.append(now)
            self.said[n] = now
            if keyed:
                self.on[n] = now
            else:
                del self.on[n], self.off[n]
        return out


_page = [None, False]


def page_has_box():
    """Is the page on this node one that has the box? After an older version was installed over this one it is not:
    then nobody could turn this program off, so it stays silent by itself."""
    try:
        st = os.stat(PAGE)
        seen = (st.st_mtime_ns, st.st_size, st.st_ino)
        if _page[0] != seen:
            with open(PAGE, "rb") as f:
                _page[0], _page[1] = seen, b"function who_on()" in f.read()
        return _page[1]
    except OSError:
        return False


def others_told():
    """Has another station just announced itself (and not stopped)? One name is enough; every word goes out to all."""
    try:
        with open(OTHERS) as f:
            on, at = f.read().split()
        return on == "1" and 0 <= time.time() - float(at) < REPEAT + 0.5
    except (OSError, ValueError):
        return False


def spoken():
    try:
        with open(SPOKEN) as f:
            link, at = f.read().split()
        return (link,) if 0 <= time.time() - float(at) < 1.5 else ()
    except (OSError, ValueError):
        return ()


def switched_off():
    """The page's box was unchecked (it writes "0"). No file, or never touched, means on."""
    if not page_has_box():
        return True
    try:
        with open(SWITCH) as f:
            return f.read(8).strip() == "0"
    except OSError:
        return False


def main():
    talk, echo = Talkers(), Echo()

    def word(station, keyed):
        """The message; an EchoLink station's callsign goes with its number."""
        known = station in echo.calls and station not in talk.gone
        if known:
            echo.bye.pop(station, None)         # it is back and has a callsign again: that says it all
        return "K * %s %d 0%s" % (station, keyed, " " + echo.calls[station] if known else "")

    while True:
        s = None
        try:
            found = ami_login()
            if not found:
                log("no AMI user in manager.conf")
                time.sleep(60)
                continue
            s = socket.create_connection((found[0], found[1]), 5)
            s.sendall(("Action: Login\r\nUsername: %s\r\nSecret: %s\r\nEvents: call\r\n\r\n"
                       % (found[2], found[3])).encode())
            ok, rest = logged_in(s)
            if not ok:
                log("Asterisk refused the AMI login: nothing can be told; trying again in a minute")
                s.close()
                time.sleep(60)
                continue
            log("watching", OWN)
            buf, chans, chans_at, again_at = rest, links(), 0.0, 0.0
            talk.sync(cli("rpt show variables " + OWN))
            while True:
                if select.select([s], [], [], 0.02 if talk.wait or talk.since else 0.1 if talk.off or talk.linked or talk.was - set(talk.on) else 0.5)[0]:
                    data = s.recv(65536)
                    if not data:
                        raise OSError("connection closed")
                    buf += data.decode("utf-8", "replace")
                    *blocks, buf = buf.split("\r\n\r\n")
                    for b in blocks:
                        e = event(b)
                        if e.get("Response") == "Error":
                            log("AMI error:", e.get("Message", ""))
                            if talk.on and time.monotonic() - again_at >= 5:    # a link that called again has a new
                                again_at = chans_at = time.monotonic()          # channel: look again and tell it again
                                chans = links()
                                talk.on = dict.fromkeys(talk.on, 0.0)
                        talk.take(e)
                now = time.monotonic()
                news = [(n, k, False) for n, k in talk.due(now)] + [(n, k, True) for n, k in talk.hub_due(now)]
                for station, keyed, hub in news:    # told at once over the links we know; the list is read again afterwards
                    told = talk.told.setdefault(station, set())
                    hubs = spoken() if station == OWN and keyed else ()
                    count = 0
                    for node, chan in chans:
                        # a hub tells the station itself as well: then that one need not say it too
                        if (node not in hubs or node in told) if keyed else (hub or node in told):
                            told.add(node)
                            count += 1
                            s.sendall(("Action: SendText\r\nChannel: %s\r\nMessage: %s\r\n\r\n"
                                       % (chan, word(station, keyed))).encode())
                    if not keyed:
                        talk.told.pop(station, None)
                    log("told", count, "links:", station, "talking" if keyed else "stopped")
                if news and now - chans_at >= 5:
                    before, chans, chans_at = chans, links(), now
                    for node, chan in chans:
                        if (node, chan) not in before:      # a link that came up since
                            for station in talk.on:
                                if node != station:
                                    talk.told.setdefault(station, set()).add(node)
                                    s.sendall(("Action: SendText\r\nChannel: %s\r\nMessage: %s\r\n\r\n"
                                               % (chan, word(station, 1))).encode())
                # 1.9.4: the callsigns of the EchoLink stations linked here (see the top)
                if page_has_box():
                    echo.look(talk.echo, now, talk.gone)
                    talk.gone = set()
                    if echo.news(now):
                        chans_at = 0.0
                    n = min(echo.bye, key=echo.bye.get) if echo.bye and now - echo.bye_at >= 0.5 else None
                    if n and echo.bye[n][0] <= now:     # one left: said at once, so nobody shows its callsign for the next one
                        echo.bye_at = now
                        del echo.bye[n][0]
                        if not echo.bye[n]:
                            del echo.bye[n]
                        for node, chan in chans:
                            s.sendall(("Action: SendText\r\nChannel: %s\r\nMessage: K * %s 0 0 -\r\n\r\n" % (chan, n)).encode())
                        try:                                        # and this node's own live.sh looks at once
                            fd = os.open("/run/connect-lookup/live.wake", os.O_WRONLY | os.O_NONBLOCK)
                            os.write(fd, b"\n")
                            os.close(fd)
                        except OSError:
                            pass
                    n = echo.due(now, bool(news or talk.wait or talk.others - set(talk.on) and not switched_off()))
                    if n:
                        if not news and now - chans_at >= 5:
                            chans, chans_at = links(), now
                        for node, chan in chans:
                            s.sendall(("Action: SendText\r\nChannel: %s\r\nMessage: %s\r\n\r\n"
                                       % (chan, word(n, 1 if n in talk.on else 0))).encode())
        except OSError as e:
            log("lost AMI:", e)
            time.sleep(5)
        finally:
            if s:
                s.close()


if __name__ == "__main__":
    main()
CL_EOF_ANN
}

emit_keyedwatch() { cat <<'CL_EOF_KW'
#!/usr/bin/python3
# connect-lookup-installer-v1
"""StumpyWare: does the job of the five-times-a-second loop in live.sh without starting a program each time.

Keeps one connection to Asterisk (AMI), asks it the same "rpt show variables", and writes the same two files:
keyed.txt (direct links that are talking, plus RX) and links.txt (RPT_LINKS and the direct link names).
It also reads at once when Asterisk reports a change, instead of waiting for the next fifth of a second.
If it cannot work (no AMI user, no permission) it ends with an error and live.sh carries on the old way.

python3 -I keyed-watch.py <our node> [<folder>]
"""
import os
import re
import select
import socket
import subprocess
import sys
import time

OWN = sys.argv[1]
RUN = sys.argv[2] if len(sys.argv) > 2 else "/run/connect-lookup"
FAST, IDLE = 0.2, 3.0


def ami_login():
    """(host, port, user, secret) from manager.conf (and its #include files), or None.
    1.8: skips templates ([name](!)), follows #include and template inheritance, and prefers a login that may run
    commands (admin first); if none lists such rights it falls back to the first login with a secret, as before."""
    import glob, os
    host, port = "127.0.0.1", 5038
    secs, order, state = {}, [], {"sec": None}

    def read(path, depth):
        try:
            with open(path, errors="replace") as f:
                lines = f.read().splitlines()
        except OSError:
            return
        for line in lines:
            line = line.split(";")[0].strip()
            if line.startswith("#"):
                m = re.match(r"#(?:try)?include\s+(.+)$", line)
                if m and depth < 4:
                    arg = m.group(1).strip().strip('"<>')
                    if not os.path.isabs(arg):
                        arg = os.path.join("/etc/asterisk", arg)
                    for p in sorted(glob.glob(arg)):
                        read(p, depth + 1)
                continue
            m = re.match(r"\[([^\]]+)\]\s*(?:\(([^)]*)\))?", line)
            if m:
                name, mods = m.group(1).strip(), (m.group(2) or "")
                s = secs.get(name)
                if s is None:
                    s = secs[name] = {"tmpl": False, "uses": [], "v": {}}
                    order.append(name)
                for t in [x.strip() for x in mods.split(",") if x.strip()]:
                    if t == "!":
                        s["tmpl"] = True
                    elif t != "+":
                        s["uses"].append(t)
                state["sec"] = name
                continue
            key, eq, value = line.partition("=")
            if not eq or state["sec"] is None:
                continue
            key, value = key.strip().lower(), value.lstrip(">").strip()
            secs[state["sec"]]["v"][key] = value

    read("/etc/asterisk/manager.conf", 0)

    def val(name, key, depth=0):
        s = secs.get(name)
        if s is None or depth > 5:
            return ""
        if key in s["v"]:
            return s["v"][key]
        for t in reversed(s["uses"]):
            r = val(t, key, depth + 1)
            if r:
                return r
        return ""

    g = secs.get("general", {"v": {}})["v"]
    if g.get("port", "").isdigit():
        port = int(g["port"])
    if g.get("bindaddr", "") not in ("", "0.0.0.0", "::"):
        host = g["bindaddr"]
    cands = []
    for i, name in enumerate(order):
        if name == "general" or secs[name]["tmpl"]:
            continue
        sec = val(name, "secret")
        if not sec:
            continue
        rights = [x.strip().lower() for x in val(name, "write").split(",")]
        ok = "all" in rights or "command" in rights
        cands.append((0 if ok else 1, 0 if name == "admin" else 1, i, name, sec))
    if not cands:
        return None
    best = sorted(cands)[0]
    return host, port, best[3], best[4]


def files_from(text, previous_links):
    """(keyed.txt, links.txt or None) from the answer to "rpt show variables", exactly as live.sh makes them;
    None when the answer has no RPT_ALINKS line (then nothing is written)."""
    m = re.search(r"^(.*?)RPT_ALINKS=([^\n]*)", text, re.M)
    if not m:
        return None
    parts = m.group(2).rstrip("\r").split(",")[1:]
    keyed = "".join(p[:-2] + "\n" for p in parts if len(p) >= 2 and p[-2] in "TR" and p[-1] == "K")
    if "RPT_RXKEYED=1" in text:
        keyed += "RX\n"
    lk = re.search(r"RPT_LINKS=([^\n]*)", text)
    lk = lk.group(1).rstrip("\r") if lk else ""
    hd = ",".join(p[:-2] for p in parts if not re.fullmatch(r"000000..", p))
    if not (re.fullmatch(r"[0-9]+(,[A-Za-z][A-Za-z0-9-]*)*", lk) and re.fullmatch(r"[A-Za-z0-9,-]*", hd)):
        lk, hd = "", ""
    both = lk + "\n" + hd + "\n"
    return keyed, (both if both != previous_links else None)


def put(name, text):
    tmp = os.path.join(RUN, name.replace(".txt", ".tmp"))
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | getattr(os, "O_NOFOLLOW", 0), 0o644)
    with os.fdopen(fd, "w", newline="") as f:
        f.write(text)
    os.replace(tmp, os.path.join(RUN, name))


class Ami:
    def __init__(self):
        found = ami_login()
        if not found:
            raise SystemExit("no AMI user in manager.conf")
        self.s = socket.create_connection((found[0], found[1]), 5)
        self.buf = b""
        self.changed = False
        self.worked = False
        self.send("Action: Login", "Username: " + found[2], "Secret: " + found[3], "Events: call")
        if "Response: Success" not in self.answer("Response: "):
            raise SystemExit("AMI login refused")

    def send(self, *lines):
        self.s.sendall(("\r\n".join(lines) + "\r\n\r\n").encode())

    def block(self, wait):
        """One message from Asterisk, or None after "wait" seconds of silence."""
        while b"\r\n\r\n" not in self.buf:
            if not select.select([self.s], [], [], wait)[0]:
                return None
            data = self.s.recv(65536)
            if not data:
                raise OSError("Asterisk closed the connection")
            self.buf += data
        one, self.buf = self.buf.split(b"\r\n\r\n", 1)
        text = one.decode("utf-8", "replace")
        if re.search(r"^Event: RPT_(ALINKS|LINKS|RXKEYED)\r?$", text, re.M) and ("Node: " + OWN + "\r") in text + "\r":
            self.changed = True
        return text

    def answer(self, mark):
        end = time.monotonic() + 5
        while time.monotonic() < end:
            text = self.block(1.0)
            if text is not None and mark in text:
                return text
        raise OSError("no answer from Asterisk")

    def variables(self, n):
        self.send("Action: Command", "Command: rpt show variables " + OWN, "ActionID: v%d" % n)
        text = self.answer("ActionID: v%d\r" % n)
        if "Response: Error" in text:
            raise SystemExit("AMI may not run commands")
        return "\n".join(line[8:] for line in text.split("\r\n") if line.startswith("Output: "))


def watched():
    try:
        return time.time() - os.stat(os.path.join(RUN, "viewed")).st_mtime < 30
    except OSError:
        return False                # no page has been opened: the slow pace is enough (events still wake it)


def asterisk_is_up():
    """Does Asterisk answer on its own command line? (asked only while its Manager port cannot be reached)"""
    try:
        return subprocess.run(["/usr/sbin/asterisk", "-rx", "core show uptime"], stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL, timeout=5).returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def main():
    """Keep watching; after an Asterisk restart connect again. At power-up this starts before Asterisk is ready: wait for
    it. Ends only if Asterisk is up and this still cannot work (then live.sh takes over)."""
    ami = None
    refused = 0
    while True:
        try:
            if ami is None:
                ami = Ami()
            watch(ami)
        except (OSError, SystemExit) as e:
            if ami is not None and ami.worked:
                refused = 0
            if isinstance(e, SystemExit) or (not main.worked and asterisk_is_up()):     # Asterisk being away is not counted
                refused += 1
            if refused > (30 if main.worked else 10) or (isinstance(e, SystemExit) and not main.worked):
                raise               # it cannot do the job (not just a restart): live.sh carries on the old way
            print("keyed-watch:", e, "- connecting again", file=sys.stderr)
            if ami is not None:
                ami.s.close()
                ami = None
                put("keyed.txt", "")        # nothing is known to be talking while Asterisk is away
            time.sleep(2)


def watch(ami):
    links, n, open_, checked = None, 0, True, 0.0
    while True:
        n += 1
        ami.changed = False
        made = files_from(ami.variables(n), links)
        ami.worked = main.worked = True
        if made:
            put("keyed.txt", made[0])
            if made[1] is not None:
                put("links.txt", made[1])
                links = made[1]
        now = time.monotonic()
        if now - checked >= 1:
            checked, open_ = now, watched()
        until = now + (FAST if open_ else IDLE)
        while not ami.changed:
            left = until - time.monotonic()
            if left <= 0:
                break
            ami.block(left)


main.worked = False

if __name__ == "__main__":
    try:
        main()
    except OSError as e:
        print("keyed-watch:", e, file=sys.stderr)
        sys.exit(1)
CL_EOF_KW
}

emit_unit_announce() { cat <<'CL_EOF_UNIT9'
# connect-lookup-installer-v1
[Unit]
Description=StumpyWare - tells linked nodes who is talking into this one
After=asterisk.service

[Service]
User=asterisk
NoNewPrivileges=true
CapabilityBoundingSet=
ProtectHome=true
PrivateTmp=true
ProtectSystem=strict
ReadWritePaths=-/run/connect-lookup
ExecStartPre=-+/usr/bin/systemd-tmpfiles --create /etc/tmpfiles.d/connect-lookup.conf
ExecStart=/usr/bin/python3 -I -u /etc/asterisk/custom/announce.py @NODE@
Restart=always
RestartSec=5
Nice=5

[Install]
WantedBy=multi-user.target
CL_EOF_UNIT9
}

emit_tmpfiles() { cat <<'CL_EOF_TMPF'
# connect-lookup-installer-v1
# StumpyWare: a small folder in RAM for the fast-changing "right now" files, made again at every boot.
# "viewed" is refreshed by the page while it is open.
d /run/connect-lookup 0755 asterisk asterisk -
f /run/connect-lookup/viewed 0664 asterisk www-data -
# 1.7.1: the web page's own small RAM copies (the parsed history and the last finished list, shared by open tabs for a second)
d /run/connect-lookup/web 0750 www-data www-data -
# The log folder (stats lists, names, version notice). On some nodes /var/log/asterisk is a RAM disk (tmpfs) that is
# emptied at every boot, so the folder is made again here. Boot runs this after the local file systems from /etc/fstab
# are mounted (systemd-tmpfiles-setup.service comes after local-fs.target); if a RAM disk is mounted later than that by
# some other service, the live service makes the folder itself (it runs this file again before it starts, and live.sh
# makes the folder if it is still missing).
d /var/log/asterisk/node-history 0755 asterisk asterisk -
# The daily connection history (YYYY-MM-DD.log) on the SD card, kept across reboots. Made only if missing; never emptied
# by this file (the daily cleanup job deletes logs older than 30 days). The web page (www-data) can read it.
d /var/lib/connect-lookup 0755 root root -
d /var/lib/connect-lookup/history 0755 asterisk asterisk -
# the "Show who is keyed" box at the top of the page (1 = on, the default since 1.7.38; 0 = somebody unticked it); the page writes it,
# the who-is-keyed service reads it
f /var/lib/connect-lookup/keyed-switch 0664 asterisk www-data - 1
# ... and ticked again at every boot ("!" = only at boot, not when a service restarts)
w! /var/lib/connect-lookup/keyed-switch - - - - 1
# Quick actions: a button press from the page (www-data) waits here until the quick-actions service (asterisk) runs it
d /run/connect-lookup/macro-q 0770 asterisk www-data -
CL_EOF_TMPF
}

emit_macro() { cat <<'CL_EOF_MACRO'
#!/bin/bash
# connect-lookup-installer-v1
# StumpyWare Quick actions: runs one button from this node's saved list when the page asks for it.
# The page only names a line of the saved list (its line number and a fingerprint of that line); the command
# itself is always built here, from the saved list, after the line is checked again. Nothing typed on the page is ever run.
# Kinds:  connect = connect this node to a node number (3 to 7 digits)   dtmf = send DTMF digits (0-9 A-D * #) on this node
Q=/run/connect-lookup/macro-q
M=/var/lib/connect-lookup/macros/macros-@NODE@.txt
AST=${CL_ASTERISK:-/usr/sbin/asterisk}
reply() { rm -f -- "$Q/res-$1.tmp"; printf '%s\n' "$2" > "$Q/res-$1.tmp" && chmod 644 "$Q/res-$1.tmp" && mv -f "$Q/res-$1.tmp" "$Q/res-$1"; }
run_one() {
  local f=$1 id k h m now line name kind val out rc
  id=${f##*/req-}
  [[ $id =~ ^[0-9a-f]{16}$ ]] || { rm -f -- "$f"; return; }
  read -r k h < <(head -c 200 -- "$f" 2>/dev/null)
  m=$(stat -c %Y -- "$f" 2>/dev/null)
  rm -f -- "$f"
  printf -v now '%(%s)T' -1
  # a press older than 10 seconds is dropped (the page has stopped waiting for it)
  [[ $m =~ ^[0-9]+$ ]] && [ $((now - m)) -le 10 ] || return
  [[ $k =~ ^[0-9]{1,3}$ ]] && [ $((10#$k)) -ge 1 ] && [ $((10#$k)) -le 200 ] && [[ $h =~ ^[0-9a-f]{64}$ ]] || { reply "$id" "ERR Bad request."; return; }
  line=$(sed -n "$((10#$k))p" -- "$M" 2>/dev/null | tr -d '\r')
  if [ -z "$line" ] || [ "$(printf '%s' "$line" | sha256sum | cut -c1-64)" != "$h" ]; then reply "$id" "ERR The button list on the node has changed. Press Reload and try again."; return; fi
  IFS='|' read -r name kind val <<< "$line"
  [[ $name =~ ^[[:space:]]*([^[:space:]#].*)$ ]] && [[ $name != *[[:cntrl:]]* ]] || { reply "$id" "ERR That button is not set up right in the saved list."; return; }
  [[ $kind =~ ^[[:space:]]*([A-Za-z]+)[[:space:]]*$ ]] && kind=${BASH_REMATCH[1],,} || kind=""
  val=${val//[[:space:]]/}; val=${val^^}
  case "$kind" in
    connect)
      if ! [[ $val =~ ^[0-9]{3,7}$ ]] || [ "$val" = "@NODE@" ]; then reply "$id" "ERR That button has a bad node number in the saved list."; return; fi
      out=$("$AST" -rx "rpt cmd @NODE@ ilink 3 $val" 2>&1); rc=$? ;;
    dtmf)
      if ! [[ $val =~ ^[0-9A-D*#]{1,32}$ ]]; then reply "$id" "ERR That button has bad DTMF digits in the saved list."; return; fi
      out=$("$AST" -rx "rpt fun @NODE@ $val" 2>&1); rc=$? ;;
    *) reply "$id" "ERR That button has an unknown kind in the saved list."; return ;;
  esac
  if [ "$rc" -ne 0 ] || grep -qiE 'unable to connect|no such command|not found|unknown|invalid|usage' <<< "$out"; then
    reply "$id" "ERR Asterisk on this node did not take the command."
  else
    reply "$id" "OK"
  fi
}
# 1.7.4: Clear history. The page leaves "hist-<id>" holding ALL or "NODE <node>"; the daily logs (owned by this service's user) are
# rewritten without the connect/disconnect lines asked for. The three newest logs are the ones the page reads, so only those are changed.
# A node whose last logged event is a connect (it is connected now, or its disconnect is about to be logged) keeps that one line,
# so "Connected now" and its Connected at time do not change.
HD1=/var/lib/connect-lookup/history
HD2=/var/log/asterisk/node-history
newest_log() { local m=0 x g; for g in "$1"/20??-??-??.log; do [ -f "$g" ] || continue; x=$(stat -c %Y -- "$g" 2>/dev/null); [[ $x =~ ^[0-9]+$ ]] && [ "$x" -gt "$m" ] && m=$x; done; echo "$m"; }
clear_hist() {
  local f=$1 id req m now node="" all=0 dir files g sz sz2 tmp kf removed=0 a b fd
  id=${f##*/hist-}
  [[ $id =~ ^[0-9a-f]{16}$ ]] || { rm -f -- "$f"; return; }
  req=$(head -c 100 -- "$f" 2>/dev/null | head -n 1 | tr -d '\r')
  m=$(stat -c %Y -- "$f" 2>/dev/null)
  rm -f -- "$f"
  printf -v now '%(%s)T' -1
  [[ $m =~ ^[0-9]+$ ]] && [ $((now - m)) -le 10 ] || return
  if [ "$req" = ALL ]; then all=1
  elif [[ $req == "NODE "* ]] && node=${req#NODE } && [[ $node =~ ^[0-9A-Za-z/-]{1,30}$ ]]; then :
  else reply "$id" "ERR Bad request."; return; fi
  # the folder the page reads: the history folder, unless the node could not write there and its newest log is in the old log folder
  dir=$HD1; [ "$(newest_log "$HD2")" -gt "$(newest_log "$HD1")" ] && dir=$HD2
  [ -d "$dir" ] && [ -w "$dir" ] || { reply "$id" "ERR The history folder cannot be written."; return; }
  files=$(ls -1 "$dir"/20??-??-??.log 2>/dev/null | tail -n 3)
  [ -n "$files" ] || { reply "$id" "ERR There is no history to clear."; return; }
  # the size of every log is taken ONCE, first; both the keep-list and the rewrite use exactly those bytes, so a line the node logs
  # meanwhile cannot make the two disagree (it is added to the end afterwards)
  local -A SZ=()
  for g in $files; do sz=$(stat -c %s -- "$g" 2>/dev/null); [[ $sz =~ ^[0-9]+$ ]] && SZ[$g]=$sz; done
  # private temporary files, made new in the history folder (only this service's user can write there; the web server's queue folder is not used)
  kf=$(mktemp "$dir/.clear-keep.XXXXXX" 2>/dev/null) || { reply "$id" "ERR The history folder cannot be written."; return; }
  # the one line to keep for every node whose last event (over the three logs, oldest first) is a connect: file name and line number
  for g in $files; do
    [ -n "${SZ[$g]:-}" ] && head -c "${SZ[$g]}" -- "$g" 2>/dev/null | awk -v fn="$g" '{ print fn "\t" FNR "\t" $0 }'
  done | awk -F'\t' '{ split($3, f, " "); if (f[4]=="@NODE@" && (f[3]=="C" || f[3]=="D")) { e[f[5]]=f[3]; k[f[5]]=$1 ":" $2 } } END { for (x in e) if (e[x]=="C") print k[x] }' > "$kf" 2>/dev/null || { rm -f -- "$kf"; reply "$id" "ERR The history could not be read."; return; }
  for g in $files; do
    sz=${SZ[$g]:-}; [[ $sz =~ ^[0-9]+$ ]] || continue
    tmp=$(mktemp "$dir/.clear-out.XXXXXX" 2>/dev/null) || continue
    a=$(head -c "$sz" -- "$g" 2>/dev/null | wc -l)
    exec {fd}< "$g" || { rm -f -- "$tmp"; continue; }   # holds the old file open: whatever the node appends to it before the swap is copied afterwards
    head -c "$sz" -- "$g" | awk -v kf="$kf" -v fn="$g" -v all="$all" -v node="$node" 'BEGIN { while ((getline l < kf) > 0) K[l] = 1 }
      { if ($4=="@NODE@" && ($3=="C" || $3=="D") && (all == 1 || $5 == node) && !((fn ":" FNR) in K)) next; print }' > "$tmp" 2>/dev/null || { rm -f -- "$tmp"; exec {fd}<&-; continue; }
    b=$(wc -l < "$tmp" 2>/dev/null)
    if [[ $a =~ ^[0-9]+$ ]] && [[ $b =~ ^[0-9]+$ ]] && [ "$b" -lt "$a" ]; then
      sz2=$(stat -c %s -- "$g" 2>/dev/null); [[ $sz2 =~ ^[0-9]+$ ]] && [ "$sz2" -ge "$sz" ] || sz2=$sz
      tail -c +$((sz + 1)) -- "$g" 2>/dev/null | head -c $((sz2 - sz)) >> "$tmp"
      chmod 644 -- "$tmp" 2>/dev/null
      if mv -f -- "$tmp" "$g"; then
        removed=$((removed + a - b))
        tail -c +$((sz2 + 1)) "/proc/self/fd/$fd" 2>/dev/null >> "$g"   # anything logged to the old file in the last instant
      else rm -f -- "$tmp"; fi
    else rm -f -- "$tmp"; fi
    exec {fd}<&-
  done
  rm -f -- "$kf"
  if [ "$removed" -gt 0 ]; then reply "$id" "OK $removed"
  elif [ "$all" = 1 ]; then reply "$id" "ERR Nothing to clear. Only stations connected right now are left."
  else reply "$id" "ERR Nothing was cleared for node $node. It is connected right now, or it has no history."; fi
}
# 1.7.24: Block / Unblock one node on this node's AllStarLink deny list (the Asterisk database, "denylist/@NODE@/<node>", as in the AllStarLink manual
# page "Allow and deny lists"). The page leaves "blk-<id>" holding LIST, ADD <node> or DEL <node>. Only these three requests exist: one entry is added or
# removed, the list is read, and nothing else is ever touched (no rpt.conf, no allow list, never the whole deny list).
blk_do() {
  local f=$1 id req m now a n out ln allow=0 body="" rc
  id=${f##*/blk-}
  [[ $id =~ ^[0-9a-f]{16}$ ]] || { rm -f -- "$f"; return; }
  req=$(head -c 60 -- "$f" 2>/dev/null | head -n 1 | tr -d '\r')
  m=$(stat -c %Y -- "$f" 2>/dev/null)
  rm -f -- "$f"
  printf -v now '%(%s)T' -1
  [[ $m =~ ^[0-9]+$ ]] && [ $((now - m)) -le 10 ] || return
  read -r a n <<< "$req"
  if [ "$a" = INC ]; then
    # 1.7.24: Stop / Allow incoming connections = the AllStarLink control operator commands 49 (stop) and 50 (allow), sent with "rpt cmd" (nothing in rpt.conf is changed).
    # The node does not report this setting back, so the last command sent is remembered with the Asterisk start time; after Asterisk restarts the state is "unknown".
    local up st="" sf=/run/connect-lookup/incoming.txt cur sv ss
    up=$("$AST" -rx "core show uptime seconds" 2>&1 | grep -oE 'System uptime: *[0-9]+' | grep -oE '[0-9]+$' | head -n1)
    [[ $up =~ ^[0-9]+$ ]] && cur=$((now - up)) || cur=0
    case "$n" in
      STOP|ALLOW)
        if [ "$n" = STOP ]; then out=$("$AST" -rx "rpt cmd @NODE@ cop 49 x" 2>&1); else out=$("$AST" -rx "rpt cmd @NODE@ cop 50 x" 2>&1); fi; rc=$?
        if [ "$rc" -ne 0 ] || grep -qiE 'unable|no such command|not found|unknown|invalid|usage|error' <<< "$out"; then reply "$id" "ERR Asterisk on this node did not take the command."; return; fi
        printf '%s %s\n' "$n" "$cur" > "$sf.tmp" && chmod 644 "$sf.tmp" && mv -f "$sf.tmp" "$sf" ;;
      STATE) ;;
      *) reply "$id" "ERR Bad request."; return ;;
    esac
    st=unknown
    # 1.7.26: the node DOES report this setting: "rpt stats <node>" prints "Incoming connections....: ENABLED / DISABLED" (the app_rpt source reads the same flag that cop 49 / 50 set). That is used first; the last command sent (kept with the Asterisk start time) is only the fallback.
    rs=$("$AST" -rx "rpt stats @NODE@" 2>&1 | grep -i -m1 '^Incoming connections')
    case "$rs" in *DISABLED*) st=stopped ;; *ENABLED*) st=allowed ;; esac
    if [ "$st" = unknown ] && [ -r "$sf" ]; then read -r sv ss < "$sf"; if [[ $ss =~ ^[0-9]+$ ]] && [ "$cur" -gt 0 ] && [ $((cur - ss)) -le 5 ] && [ $((ss - cur)) -le 5 ]; then [ "$sv" = STOP ] && st=stopped; [ "$sv" = ALLOW ] && st=allowed; fi; fi
    reply "$id" "OKINC $st"; return
  fi
  case "$a" in
    LIST) ;;
    ADD|DEL) [[ $n =~ ^[0-9]{3,7}$ ]] && [ "$n" != "@NODE@" ] || { reply "$id" "ERR Bad node number."; return; } ;;
    *) reply "$id" "ERR Bad request."; return ;;
  esac
  if [ "$a" = ADD ]; then
    out=$("$AST" -rx "database put denylist/@NODE@ $n \"Blocked by StumpyWare\"" 2>&1); rc=$?
    { [ "$rc" -eq 0 ] && grep -qi 'success' <<< "$out"; } || { reply "$id" "ERR Asterisk on this node did not take the block."; return; }
  elif [ "$a" = DEL ]; then
    out=$("$AST" -rx "database del denylist/@NODE@ $n" 2>&1); rc=$?
    { [ "$rc" -eq 0 ] && grep -qi 'removed' <<< "$out"; } || { reply "$id" "ERR That node was not on the block list, or Asterisk did not take it."; return; }
  fi
  out=$("$AST" -rx "database show denylist/@NODE@" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { reply "$id" "ERR Asterisk on this node did not answer."; return; }
  while IFS= read -r ln; do
    if [[ $ln =~ ^/denylist/@NODE@/([0-9]{1,7})[[:space:]]*:[[:space:]]*(.*)$ ]]; then body+="${BASH_REMATCH[1]}|${BASH_REMATCH[2]//[|[:cntrl:]]/ }"$'\n'; fi
  done <<< "$out"
  out=$("$AST" -rx "database show allowlist/@NODE@" 2>&1)
  allow=$(grep -c '^/allowlist/@NODE@/' <<< "$out")
  if [ "$a" = ADD ] && ! grep -q "^$n|" <<< "$body"; then reply "$id" "ERR The block was not saved."; return; fi
  if [ "$a" = DEL ] && grep -q "^$n|" <<< "$body"; then reply "$id" "ERR The node is still on the block list."; return; fi
  reply "$id" "OK $allow"$'\n'"${body%$'\n'}"
}
rm -f "$HD1"/.clear-* "$HD2"/.clear-* 2>/dev/null   # temporary files of a clear that a restart cut short
LASTC=0
# 1.7.1: the 0.3-second wait between looks at the queue uses bash's read with a time limit on an empty pipe instead of starting
# the sleep program about three times a second (as the keyed loop in live.sh does); if that pipe cannot be made, or the read ever
# ends early, sleep is used for good, so the loop can never spin. The queue is still looked at every 0.3 seconds, page open or not.
SFD=
{ exec {SFD}<> <(:); } 2>/dev/null || SFD=
nap() { if [ -n "$SFD" ]; then read -r -t "$1" -u "$SFD" _; [ $? -gt 128 ] && return; SFD=; fi; sleep "$1"; }
while true; do
  for f in "$Q"/req-*; do [ -f "$f" ] && run_one "$f"; done
  for f in "$Q"/hist-*; do [ -f "$f" ] && clear_hist "$f"; done
  for f in "$Q"/blk-*; do [ -f "$f" ] && blk_do "$f"; done
  printf -v t '%(%s)T' -1
  # answers the page never picked up are cleared once a minute
  if [ $((t - LASTC)) -ge 60 ]; then LASTC=$t; find "$Q" -maxdepth 1 -type f \( -name 'res-*' -o -name 'w-*' -o -name '.keep-*' \) -mmin +2 -delete 2>/dev/null; fi
  nap 0.3
done
CL_EOF_MACRO
}

emit_unit_macro() { cat <<'CL_EOF_UNIT6'
# connect-lookup-installer-v1
[Unit]
Description=StumpyWare Quick actions (runs the saved buttons of the panel)
After=asterisk.service

[Service]
User=asterisk
# make the folders again first (as root), like the live service
ExecStartPre=-+/usr/bin/systemd-tmpfiles --create /etc/tmpfiles.d/connect-lookup.conf
ExecStart=/etc/asterisk/custom/macro.sh
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
CL_EOF_UNIT6
}

emit_index() { cat <<'CL_EOF_INDEX'
<?php
// connect-lookup-installer-v1
const LOGDIR = '/var/log/asterisk/node-history';
const HISTDIR = '/var/lib/connect-lookup/history';   // the daily connection logs, on the SD card (LOGDIR is used when the node had to write them there)
const RUNDIR = '/run/connect-lookup';   // the fast-changing "right now" files are kept here, in RAM (LOGDIR is used if that folder could not be)
const ASTDB  = '/var/lib/asterisk/astdb.txt';
// the newer copy of a "right now" file (keyed, live, monitor, direct): the RAM folder's, or the one in the log folder
function sfile($n) {
    $a = RUNDIR . '/' . $n; $b = LOGDIR . '/' . $n;
    $ma = @filemtime($a); $mb = @filemtime($b);
    return ($ma !== false && ($mb === false || $ma >= $mb)) ? $a : $b;
}
// seconds since Asterisk last answered the live check (live.txt is written only then), or null if there is no live list yet
function live_age() { $m = @filemtime(sfile('live.txt')); return $m === false ? null : max(0, time() - $m); }
// tells the node a page is open, so it keeps its fast "who is keyed" check (it slows down after 30 seconds without a page); written at most every 5 seconds, only if the marker file exists
function mark_viewed() { $v = RUNDIR . '/viewed'; $m = @filemtime($v); if ($m !== false && time() - $m >= 5) @file_put_contents($v, '1'); }
// the folder the daily logs are being written to: the history folder, unless the node could not write there and its
// newest log is in the old log folder instead (then that folder is read, the way the node's own scripts do)
function hist_dir() {
    $newest = function ($d) { $m = 0; foreach (glob($d . '/20??-??-??.log') ?: [] as $f) $m = max($m, (int)@filemtime($f)); return $m; };
    $h = $newest(HISTDIR); $o = $newest(LOGDIR);
    return ($o > $h) ? LOGDIR : HISTDIR;
}
// 1.7.1: small copies the page keeps in RAM (RUNDIR/web, a folder made by the installer for the web server), so work done for one
// request is not done again for the next. If that folder is missing or cannot be written, or a copy cannot be read, nothing is kept
// and everything is worked out every time, as before. A copy made by another version or for another node number is not used.
const WEBRUN = RUNDIR . '/web';
function ram_get($name) {
    $s = @file_get_contents(WEBRUN . '/' . $name);
    if ($s === false || $s === '') return null;
    $v = @unserialize($s, ['allowed_classes' => false]);
    return (is_array($v) && ($v['k'] ?? null) === '@VERSION@ @NODE@' && is_array($v['d'] ?? null)) ? $v['d'] : null;
}
function ram_put($name, $v) {
    // written to a temporary name first, then renamed, so another request never reads half a file
    if (!is_dir(WEBRUN) || !is_writable(WEBRUN)) return;
    $t = WEBRUN . '/.' . $name . '.' . bin2hex(random_bytes(4)) . '.tmp';
    if (@file_put_contents($t, serialize(['k' => '@VERSION@ @NODE@', 'd' => $v])) !== false && @rename($t, WEBRUN . '/' . $name)) return;
    @unlink($t);
}
// size, times and inode of a file ('' if it is not there): a file whose mark is unchanged has not been written to (or replaced, or had its permissions changed)
function fmark($f) { $st = @stat($f); return $st ? $st['size'] . ':' . $st['mtime'] . ':' . $st['ctime'] . ':' . $st['ino'] : ''; }
function load_events() {
    $files = glob(hist_dir() . '/20??-??-??.log') ?: [];
    sort($files);
    $files = array_slice($files, -3);
    // 1.7.1: the finished list is kept in RAM (events.ser) until one of the three logs changes; then only the log that changed is
    // read again (the events of each log are kept apart, in events-per.ser, which is read only then)
    $sig = [];
    foreach ($files as $f) $sig[$f] = fmark($f);
    $c = ram_get('events.ser');
    if ($c !== null && ($c['sig'] ?? null) === $sig && is_array($c['out'] ?? null)) return $c['out'];
    $c = ram_get('events-per.ser');
    $per = ($c !== null && is_array($c['per'] ?? null)) ? $c['per'] : [];
    $ev = []; $keep = [];
    foreach ($files as $f) {
        if ($sig[$f] !== '' && is_array($per[$f] ?? null) && ($per[$f][0] ?? null) === $sig[$f] && is_array($per[$f][1] ?? null)) {
            $fe = $per[$f][1];
        } else {
            $fh = @fopen($f, 'r');
            if (!$fh) continue;
            $fe = [];
            while (($line = fgets($fh)) !== false) {
                $p = preg_split('/\s+/', trim($line));
                if (count($p) < 5 || !ctype_digit($p[0])) continue;
                if ($p[2] !== 'C' && $p[2] !== 'D') continue;
                if ($p[4] === '@NODE@') continue;   // never list this node itself
                $fe[] = ['t' => (int)$p[0], 'e' => $p[2], 'n' => $p[4]];
            }
            fclose($fh);
        }
        if ($sig[$f] !== '') $keep[$f] = [$sig[$f], $fe];
        foreach ($fe as $x) $ev[] = $x;
    }
    usort($ev, fn($a, $b) => $a['t'] <=> $b['t']);
    // the same connect can be logged twice within a second or two (Asterisk's own connect program and the tracker): keep the first
    $last = []; $out = [];
    foreach ($ev as $x) {
        $l = $last[$x['n']] ?? null;
        if ($x['e'] === 'C' && $l && $l['e'] === 'C' && $x['t'] - $l['t'] <= 3) continue;
        $last[$x['n']] = $x; $out[] = $x;
    }
    ram_put('events-per.ser', ['per' => $keep]);
    ram_put('events.ser', ['sig' => $sig, 'out' => $out]);
    return $out;
}
function newer_version() {
    // newest published version (saved once a day by checkver.sh); only digits and dots are accepted
    $cur = '@VERSION@';
    $f = LOGDIR . '/latest-version.txt';
    if (!is_readable($f)) return null;
    $v = trim((string)@file_get_contents($f, false, null, 0, 64));
    if (!preg_match('/^[0-9]+(\.[0-9]+){1,3}$/', $v)) return null;
    return version_compare($v, $cur, '>') ? $v : null;
}
function echolink_web($q) {
    // same public EchoLink lookup page the background job uses (needs the session cookie it hands out first)
    $url = getenv('CL_ELURL') ?: 'https://www.echolink.org/validation/node_lookup.jsp';
    $ctx = stream_context_create(['http' => ['method' => 'GET', 'timeout' => 8, 'header' => "User-Agent: ConnectLookup\r\n"]]);
    $r = @file_get_contents($url, false, $ctx);
    if ($r === false) return '';
    $ck = [];
    foreach (($http_response_header ?? []) as $h) if (stripos($h, 'Set-Cookie:') === 0) $ck[] = trim((string)strtok(substr($h, 11), ';'));
    $ctx = stream_context_create(['http' => ['method' => 'POST', 'timeout' => 8,
        'header' => "Content-Type: application/x-www-form-urlencoded\r\nUser-Agent: ConnectLookup\r\n" . ($ck ? 'Cookie: ' . implode('; ', $ck) . "\r\n" : ''),
        'content' => 'call=' . $q]]);
    $r = @file_get_contents($url, false, $ctx);
    if ($r === false) return '';
    $r = str_replace(["\r", "\n"], '', $r);
    if (preg_match('~<td>([^<]+)</td><td align="right">' . $q . '</td>~', $r, $m)) {
        $c = trim($m[1]);
        return preg_match('~^[A-Za-z0-9/*-]{3,20}$~', $c) ? $c : '';
    }
    return '';
}
function echo_lookup($csv) {
    $nodes = [];
    foreach (explode(',', substr($csv, 0, 200)) as $n) {
        $n = trim($n);
        if (preg_match('/^3[0-9]{6}$/', $n)) $nodes[$n] = 1;
        if (count($nodes) >= 12) break;
    }
    $out = [];
    if (!$nodes) return $out;
    $em = ei_map();
    $cf = sys_get_temp_dir() . '/connect-lookup-echo.json';
    $cache = is_readable($cf) ? (json_decode((string)@file_get_contents($cf), true) ?: []) : [];
    $tries = 0; $dirty = false;
    // web lookups made for visitors are limited to 30 an hour in all, so nobody can use the page to flood EchoLink from this node
    $web = array_values(array_filter((array)($cache['_w'] ?? []), fn($t) => is_int($t) && $t > time() - 3600));
    foreach (array_keys($nodes) as $n) {
        $c = trim((string)($em[$n]['callsign'] ?? ''));
        if ($c === '') {
            $k = $cache[$n] ?? null;
            if (is_array($k) && time() - (int)($k['t'] ?? 0) < ($k['c'] !== '' ? 86400 : 3600)) $c = (string)$k['c'];
            elseif ($tries < 3 && count($web) < 30) { $tries++; $web[] = time(); $c = echolink_web((int)substr($n, 1)); $cache[$n] = ['c' => $c, 't' => time()]; $dirty = true; }
        }
        if ($c !== '') $out[$n] = $c;
    }
    if ($dirty) {
        // answers older than a week are dropped, so the saved list does not grow forever
        foreach ($cache as $k => $v) { if ($k !== '_w' && (!is_array($v) || time() - (int)($v['t'] ?? 0) > 604800)) unset($cache[$k]); }
        $cache['_w'] = $web;
        @file_put_contents($cf, json_encode($cache), LOCK_EX);
    }
    return $out;
}
function panel_path() {
    // optional right-hand panel: panel.txt holds ONE same-site path such as /node-connect/ ; nothing is shown without that file
    $f = '/var/www/html/connect-lookup/panel.txt';
    if (!is_readable($f)) return null;
    $v = trim((string)@file_get_contents($f, false, null, 0, 200));
    $v = trim((string)strtok($v, "\r\n"));
    if (!preg_match('~^/[A-Za-z0-9._/-]{0,100}$~', $v)) return null;
    if (strpos($v, '//') !== false || strpos($v, '..') !== false) return null;
    return $v;
}
function node_info($nodes) {
    $want = array_flip($nodes);
    $out = [];
    $fh = @fopen(ASTDB, 'r');
    if (!$fh) return $out;
    while (($line = fgets($fh)) !== false && count($out) < count($want)) {
        $i = strpos($line, '|');
        if ($i === false) continue;
        $k = substr($line, 0, $i);
        if (isset($want[$k])) {
            $p = explode('|', rtrim($line), 4);
            $out[$k] = ['call' => $p[1] ?? '', 'desc' => $p[2] ?? '', 'loc' => $p[3] ?? ''];
        }
    }
    fclose($fh);
    return $out;
}
function via_map() {
    $f = '/var/log/asterisk/node-history/topology.json';
    $out = [];
    if (!is_readable($f) || time() - filemtime($f) > 21600) return $out;
    $j = json_decode(@file_get_contents($f), true);
    if (!is_array($j)) return $out;
    foreach (($j['direct'] ?? []) as $d) {
        if (isset($d['node'])) $out[(string)$d['node']] = 'Direct';
    }
    // this node's direct links right now (the same list add_via() uses): a remembered route (kept for 15 minutes,
    // for example over a restart) is shown only while its direct link is one of them
    $cur = [];
    $df = sfile('direct.txt');
    if (is_readable($df) && time() - filemtime($df) < 20) {
        foreach (file($df, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $ln) { $p = preg_split('/\s+/', trim($ln)); if ($p[0] !== '') $cur[$p[0]] = true; }
    }
    $walk = function ($a) use (&$walk, &$out, $cur) {
        if (!is_array($a)) return;
        if (($a['remembered'] ?? null) === true && (!isset($a['direct_node'], $cur[(string)$a['direct_node']]) || abs(time() - (int)($a['confirmed_at'] ?? 0)) > 900)) return;
        if (isset($a['node'], $a['direct_node'])) {
            $n = (string)$a['node'];
            if (!isset($out[$n])) {
                $via = 'via ' . $a['direct_node'];
                if (isset($a['parent_node']) && (string)$a['parent_node'] !== (string)$a['direct_node']) $via .= ' > ' . $a['parent_node'];
                $out[$n] = $via;
                if (!empty($a['reported_node'])) $out[(string)$a['reported_node']] = $via;
            }
        }
        foreach ($a as $v) { if (is_array($v)) $walk($v); }
    };
    $walk($j['display_nodes'] ?? []);
    $walk($j);
    // 1.7.27-rc3: the stations behind each link as the node itself knows them (own_groups), in place of the stats site's answer where that is missing or names another link
    foreach (own_groups($cur) as $n => $d) {
        $n = (string)$n;
        if (!isset($out[$n]) || $out[$n] === '' || strncmp($out[$n], 'via ' . $d, strlen($d) + 4) !== 0 || (strlen($out[$n]) > strlen($d) + 4 && $out[$n][strlen($d) + 4] !== ' ')) $out[$n] = 'via ' . $d;
    }
    return $out;
}
// 1.7.27-rc3: who is behind which direct link, from the node's own RPT_LINKS (links.txt, written by the keyed loop; line 1 = RPT_LINKS, line 2 = the direct links in the same order).
// Asterisk writes every direct link followed by the list its neighbour sent (a flat list: no hop-by-hop route, only the link it comes through). A token is a mode letter
// (T, R, L or C) and the name. Used only while keyed.txt is fresh (the keyed loop is running and Asterisk answers) and only for stations on a direct link that is
// connected now. A station listed under two links, a link name that appears twice (a loop) or a list that does not parse is left out: the stats site's answer stays.
// RPT_LINKS is refreshed by Asterisk when a link connects, drops or keys, and not when a neighbour's list changes alone, so it can be a little behind: the station
// must also be in the live list (live.txt) to be shown, and nothing here can add a station that is not connected.
function own_groups($cur) {
    $f = sfile('links.txt'); $k = sfile('keyed.txt');
    if (!$cur || !is_readable($f)) return [];
    $mk = @filemtime($k);
    if ($mk === false || time() - $mk > 10) return [];
    $ln = file($f, FILE_IGNORE_NEW_LINES);
    if (!is_array($ln) || count($ln) < 2 || !preg_match('/^[0-9]+(,[A-Za-z][A-Za-z0-9-]*)+$/', $ln[0]) || !preg_match('/^[A-Za-z0-9-]+(,[A-Za-z0-9-]+)*$/', $ln[1])) return [];
    $exp = explode(',', $ln[1]);
    $tok = array_slice(explode(',', $ln[0]), 1);
    $cnt = [];
    foreach ($tok as $t) { $n = substr($t, 1); if ($n === '' || preg_match('/^0+$/', $n)) continue; $cnt[$n] = ($cnt[$n] ?? 0) + 1; }
    foreach ($exp as $h) { if (!isset($cur[$h]) || ($cnt[$h] ?? 0) !== 1) return []; }
    $p = 0; $g = null; $res = []; $dup = [];
    foreach ($tok as $t) {
        $n = substr($t, 1);
        if ($n === '' || preg_match('/^0+$/', $n)) continue;
        $i = array_search($n, $exp, true);
        if ($i !== false) { if ($i < $p) return []; $p = $i + 1; $g = $n; continue; }
        if ($g === null) continue;
        if (isset($res[$n]) && $res[$n] !== $g) $dup[$n] = true;
        else $res[$n] = $g;
    }
    foreach ($dup as $n => $_) unset($res[$n]);
    $live = [];
    $lf = sfile('live.txt');
    if (is_readable($lf)) foreach (file($lf, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $x) $live[trim($x)] = true;
    foreach ($res as $n => $d) { if (!isset($live[(string)$n])) unset($res[$n]); }
    return $res;
}
// 1.9.4: the callsign the hub gave for an EchoLink station (elcalls.txt, written by live.sh: time, number, callsign), for one visit. It wins over looking the number up:
// Asterisk picks that number by the caller's internet address, so it can belong to somebody else.
function el_told() { $f = hist_dir() . '/elcalls.txt'; if (!is_readable($f) && is_readable(HISTDIR . '/elcalls.txt')) $f = HISTDIR . '/elcalls.txt'; $o = []; if (is_readable($f)) foreach (file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $l) if (preg_match('~^([0-9]{9,11}) (3[0-9]{6}) (-|[A-Z0-9]{3,9}(?:/[A-Z0-9]{1,4})?(?:-[A-Z])?)$~', $l, $m)) $o[$m[2]][] = [(int)$m[1], $m[3] === '-' ? '' : $m[3]]; return $o; }
// 1.9.5: the EchoLink number that belongs to a callsign (elnum.txt, kept by names.sh: CALL|number|when|misses). CALL => 6 digits
function el_nums() { static $o = null; if ($o !== null) return $o; $o = []; $f = LOGDIR . '/elnum.txt'; if (is_readable($f)) foreach (file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $l) if (preg_match('~^([A-Z0-9]{3,9}(?:/[A-Z0-9]{1,4})?(?:-[A-Z])?)\|([0-9]{6})\|~', $l, $m)) $o[$m[1]] = $m[2]; return $o; }
// rc3: a visit that has just begun (or was over within 10 seconds) and has no callsign yet: the number alone could name somebody else, so it is not looked up yet
// ($k: a hub has given a callsign for this number in the last 3 days, so it will do so again, at the latest at its next turn after about 2 minutes)
function el_new($s, $k = false) { static $o = null; if (($s['start'] ?? null) !== null) return ($s['end'] ?? time()) - $s['start'] < ($k ? 140 : ($s['end'] === null ? 30 : 10));
    if ($s['end'] !== null) return false; if ($o === null) { $f = sfile('elold.txt'); $o = is_readable($f) ? array_flip(file($f, FILE_IGNORE_NEW_LINES)) : false; } return $o !== false && !isset($o[(string)$s['node']]); }
// rc2: "-" in elcalls.txt = that callsign is over. It still names a visit that ended with it; in a visit that goes on, nobody is named until the new
// callsign is there: then '-' is given back, and the page shows the number alone.
function el_call_of($told, $s) { $b = ''; $g = 0; foreach ($told[(string)$s['node']] ?? [] as $t) if ($t[0] >= ($s['start'] ?? ($s['end'] ?? time()) - 86400) && $t[0] <= ($s['end'] ?? time() + 5)) { if ($t[1] === '') $g = $t[0]; elseif ($s['end'] !== null && (int)$t[0] === (int)$s['end']) { if ($b === '') $g = $t[0]; } else { $b = $t[1]; $g = 0; } }   // a callsign noted in the very second this visit ended is the next visit's
    if (!$g) return $b === '' && preg_match('/^3[0-9]{6}$/', (string)$s['node']) && el_new($s, !empty(array_filter($told[(string)$s['node']] ?? [], static fn($t) => $t[1] !== ''))) ? '-' : $b;
    return $s['end'] !== null && $s['end'] - $g <= 140 && $b !== '' ? $b : '-'; }   // 1.9.5: 140 instead of 30: the end can be logged late (45 s seen). A next station's callsign heard before that end wins (above); one that was not heard by then is unknown here
function add_via($r) {
    $vm = via_map();
    $em = ei_map(); $et = el_told();
    $hs = []; $sf = LOGDIR . "/direct-starts.txt"; if (is_readable($sf)) foreach (file($sf, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $hl) { $hp = preg_split("/[[:space:]]+/", trim($hl)); if (count($hp) >= 2) $hs[$hp[0]][] = (int)$hp[1]; }
    $ds = [];
    $df = sfile('direct.txt');
    if (is_readable($df) && time() - filemtime($df) < 20) {
        foreach (file($df, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $ln) {
            $p = preg_split('/\s+/', trim($ln));
            if ($p[0] === '') continue;
            $vm[$p[0]] = 'Direct';
            if (isset($p[1])) $ds[$p[0]] = (int)$p[1];
        }
    }
    foreach ($r['sessions'] as $k => $s) {
        $n = (string)$s['node'];
        $r['sessions'][$k]['via'] = $vm[$n] ?? '';
        if ($s['start'] === null && $s['end'] === null && isset($ds[$n])) $r['sessions'][$k]['start'] = $ds[$n];
        if ($s["start"] === null && $s["end"] !== null && !empty($hs[$n])) { $c = array_filter($hs[$n], fn($t) => $t <= $s["end"]); if ($c) $r["sessions"][$k]["start"] = max($c); }
        $e = $em[$n] ?? null;
        $tc = isset($et[$n]) || preg_match('/^3[0-9]{6}$/', $n) ? el_call_of($et, $r['sessions'][$k]) : '';
        if ($tc === '-') foreach (['call', 'loc', 'desc', 'name'] as $x) { if (isset($s[$x])) $r['sessions'][$k][$x] = ''; }
        elseif ($tc !== '') { if ($s['call'] !== $tc) $r['sessions'][$k]['loc'] = ''; $r['sessions'][$k]['call'] = $tc; }
        elseif ($e && $s['call'] === '') {
            $r['sessions'][$k]['call'] = $e['callsign'];
            if (($s['loc'] ?? '') === '') $r['sessions'][$k]['loc'] = clean_loc($e['location'] ?? '');
        }
        // 1.9.5: "num" = the callsign's own EchoLink number, when the station is connected under another one; '?' = not known yet, and the one it is connected under is known to be somebody else's.
        // Only for showing: "node" stays the number the links know it by (who is keyed, Disconnect and Clear history need that one).
        if (preg_match('/^3[0-9]{6}$/', $n)) {
            $en = el_nums()[strtoupper(trim((string)$r['sessions'][$k]['call']))] ?? '';
            if ($en !== '') { if ('3' . $en !== $n) $r['sessions'][$k]['num'] = $en; }
            elseif ($tc !== '' && $tc !== '-' && ($nc = strtoupper(trim((string)($s['call'] !== '' ? $s['call'] : ($e['callsign'] ?? ''))))) !== '' && $nc !== $tc) $r['sessions'][$k]['num'] = '?';
        }
    }
    // 1.7.1: the Callsign column holds only a callsign, never a frequency or place label (for example "147.375/Blk Mtn"). For an
    // AllStarLink node (not EchoLink, not a web transceiver) whose label is not callsign-shaped: a label that starts with a callsign and a
    // space ("KN4TRV HUB2") shows that first word; otherwise the owner's callsign from the AllStarLink stats record (User_ID, saved by
    // topology.php as "owners" in topology.json); otherwise the Callsign cell is left empty, as for a node with no callsign. The label
    // itself moves to the description (plain text), so it is still shown. An empty label stays as it was (empty) unless an owner is known.
    // rc11: a label that only looks like a callsign (for example "P0WELL", a zero) gives way to the owner's callsign when the label (or its
    // first word) ends in a digit and exactly four letters and differs from the owner's callsign (cs_swap4, the same rule as names.sh/topology.php).
    $ow = owner_map();
    foreach ($r['sessions'] as $k => $s) {
        $n = (string)$s['node']; $lab = trim((string)$s['call']);
        if (!ctype_digit($n) || preg_match('/^3[0-9]{6}$/', $n)) continue;
        // the owner's callsign only while the label shown is the label topology.php saw with it (or the page has no label for the node)
        $own = isset($ow[$n]) && ($lab === '' || strtolower($lab) === strtolower($ow[$n][1])) ? $ow[$n][0] : '';
        if (preg_match(CSRE, strtoupper(preg_replace('/-.*/s', '', $lab)))) {
            if (!cs_swap4($lab, $own)) continue;
            $nc = $own;
        } else {
            $w = strpos($lab, ' ') !== false ? explode(' ', $lab)[0] : '';
            if ($w !== '' && preg_match(CSRE, strtoupper(preg_replace('/-.*/s', '', $w)))) $nc = cs_swap4($w, $own) ? $own : strtoupper($w);
            else $nc = $own;
        }
        if ($lab === '' && $nc === '') continue;
        $r['sessions'][$k]['call'] = $nc;
        $d = trim((string)($s['desc'] ?? ''));
        if ($lab !== '' && stripos($d, $lab) === false) $r['sessions'][$k]['desc'] = $d === '' ? $lab : $lab . ', ' . $d;
    }
    $pp = []; foreach ([LOGDIR . "/people.txt", "/var/www/html/connect-lookup/people.txt"] as $pf) { if (is_readable($pf)) foreach (file($pf, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $pl) { $pq = explode("|", $pl, 2); if (count($pq) == 2) $pp[strtoupper(trim($pq[0]))] = trim($pq[1]); } }
    foreach ($r["sessions"] as $k => $s) { $bc = cs_key($s["call"]); $r["sessions"][$k]["name"] = nice_case(rtrim($pp[$bc] ?? "", " .")); }   // 1.7.13: normal capitals
    // town / state / country of callsigns found on HamDB or RadioID (names.sh writes peopleloc.txt, CALL|Place); shown only where the
    // Location part of "Description / Location" would otherwise be empty (the AllStarLink / EchoLink location always comes first)
    $pl = []; $plf = LOGDIR . "/peopleloc.txt"; if (is_readable($plf)) foreach (file($plf, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $ln) { $pq = explode("|", $ln, 2); if (count($pq) == 2 && trim($pq[1]) !== "") $pl[strtoupper(trim($pq[0]))] = trim($pq[1]); }
    if ($pl) foreach ($r["sessions"] as $k => $s) { $bc = cs_key($s["call"]); if (trim((string)($s["loc"] ?? "")) === "" && isset($pl[$bc], $pp[$bc])) $r["sessions"][$k]["loc"] = nice_case(preg_replace("/,\\s*(United States of America|United States|USA)$/i", "", $pl[$bc]), true); }   // 1.7.12: ", United States" is left off, also on places saved by earlier versions
    // the faded yellow (M) beside the node number marks the station that is actually doing the monitoring:
    // a monitored direct link, or a station further out that is itself connected listen-only. Stations that are only
    // heard through one of this node's monitored links are listen-only too, but they are not marked (the (M) is on that link).
    $mdir = [];
    foreach ($r['sessions'] as $s) { if (!empty($s['mr']) && ($s['via'] ?? '') === 'Direct') $mdir[(string)$s['node']] = true; }
    foreach ($r['sessions'] as $k => $s) {
        if (empty($s['mr']) && empty($s['ms'])) continue;
        unset($r['sessions'][$k]['mr'], $r['sessions'][$k]['ms']);
        $v = (string)($s['via'] ?? '');
        if (!empty($s['ms'])) $mon = true;   // its own stats report says it is listen-only
        elseif ($v === 'Direct') $mon = true;
        elseif (preg_match('/^via (\S+)/', $v, $vm1)) $mon = !isset($mdir[$vm1[1]]);
        else $mon = !$mdir;   // route not known yet: marked only when none of this node's own links is monitored
        if ($mon) $r['sessions'][$k]['mon'] = (!empty($s['ms']) && empty($s['mr'])) ? 2 : 1;   // 1.7.10: 2 = another station monitoring (colored differently), 1 = this node's own monitor link
    }
    usort($r['sessions'], fn($a, $b) => ($b['start'] ?? $b['end'] ?? 0) <=> ($a['start'] ?? $a['end'] ?? 0));
    return $r;
}
// 1.7.35: the "Show who is keyed" box is one switch for the node, kept on the node
function who_on() { return trim((string)@file_get_contents('/var/lib/connect-lookup/keyed-switch', false, null, 0, 8)) === '1'; }
function add_keyed($r) { $k = []; $f = sfile('keyed.txt'); if (is_readable($f) && time() - filemtime($f) < 10) foreach (file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $l) { $l = trim($l); if ($l !== '') $k[] = $l; } $r['keyed'] = $k; $r['who'] = who_on(); $w = []; $pr = []; $tf = RUNDIR . '/talker.txt'; if ($r['who'] && is_readable($tf) && time() - filemtime($tf) < 5) foreach (file($tf, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $l) { $l = trim($l); if (preg_match('/^[A-Za-z0-9-]{3,12}$/', $l)) $w[] = $l; elseif (preg_match('/^\?(3[0-9]{6}|(?=[A-Z0-9-]*[A-Z])[A-Z0-9]{3,8}(-[PW])?)$/', $l, $pm)) $pr[] = $pm[1]; } $r['talker'] = $w; $r['maybe'] = $pr; mark_viewed(); return $r; }
// callsign shape (as names.sh and topology.php): a prefix of 1 to 3 letters/digits with at least one letter, a digit, 1 to 4 letters
const CSRE = '/^([A-Z][A-Z0-9]{0,2}|[0-9][A-Z][A-Z0-9]?|[0-9]{2}[A-Z])[0-9][A-Z]{1,4}$/';
// 1.7.25: the key of a station in people.txt / peopleloc.txt: the callsign without -L / -R, and without a slash suffix (NX3F/L -> NX3F) or a prefix (VE3/NX3F -> NX3F); the same rule as names.sh (slashbase).
// Two readings (W1AW/VE3) give the callsign as it was (nothing is found for it).
function cs_key($s): string { $u = strtoupper(preg_replace("/-.*/", "", trim((string)$s))); if (substr_count($u, '/') !== 1) return $u; list($a, $b) = explode('/', $u);
    if (preg_match(CSRE, $a)) return preg_match('/^([A-Z]|QRP|MM|AM|[0-9])$/', $b) ? $a : $u;
    if (preg_match('/^[A-Z0-9]{1,4}$/', $a) && preg_match(CSRE, $b)) return $b;
    return $u; }
// rc11 tie-break: true when a callsign-shaped label (or the first word of one) gives way to the owner's callsign: both callsign-shaped
// (uppercased, -SUFFIX dropped), different, and the label ends in a digit and exactly four letters (P0WELL, N0NAME). Never otherwise.
function cs_swap4($lab, $own) {
    $b = strtoupper(preg_replace('/-.*/s', '', trim((string)$lab))); $o = strtoupper(preg_replace('/-.*/s', '', trim((string)$own)));
    return $o !== '' && preg_match(CSRE, $b) && preg_match(CSRE, $o) && $b !== $o && preg_match('/[0-9][A-Z]{4}$/', $b);
}
// rc11: a location made only of dots, dashes, commas, slashes and whitespace ("." "-" "," "..") counts as no location; others unchanged
function clean_loc($s) { $s = (string)$s; return preg_match('#^[\s.,/-]*$#u', $s) ? '' : $s; }
// 1.7.13: a name or town looked up from a site is shown with normal capitals (JERRY L BOGGS -> Jerry L Boggs, OWENS CROSS ROADS, AL -> Owens Cross Roads, AL).
// Display only: the saved lists are never changed. Only words written ALL IN CAPITALS (or all in small letters) are changed; a word that already has
// mixed capitals (McDonald, DeLuca) is left as it is. Jr, Sr, II, III, IV, Mc.., O'.. and hyphenated words are kept right; the two-letter state at the end
// of a town is always in capitals. Anything with a letter outside plain A-Z (an accent) is shown exactly as it was.
function nice_case($s, $place = false) {
    $s = (string)$s;
    if ($s === '') return $s;
    $u = (bool)preg_match('/[^\x00-\x7F]/', $s);
    if ($u && !function_exists('mb_strtolower')) return $s;     // an accented letter and no mbstring: shown exactly as it was
    $lower = function ($x) use ($u) { return $u ? mb_strtolower($x, 'UTF-8') : strtolower($x); };
    $upper = function ($x) use ($u) { return $u ? mb_strtoupper($x, 'UTF-8') : strtoupper($x); };
    $cap = function ($x) use ($u, $lower, $upper) { return $u ? $upper(mb_substr($x, 0, 1, 'UTF-8')) . $lower(mb_substr($x, 1, null, 'UTF-8')) : ucfirst($lower($x)); };
    $len = function ($x) use ($u) { return $u ? mb_strlen($x, 'UTF-8') : strlen($x); };
    $part = ['de', 'van', 'von', 'der', 'den', 'da', 'di', 'du', 'la', 'le', 'del', 'della', 'bin', 'ibn', 'ten', 'ter', 'y'];
    $first = true;
    $s = preg_replace_callback("/\p{L}[\p{L}']*/u", function ($m) use (&$first, $part, $lower, $upper, $cap, $len) {
        $w = $m[0]; $isfirst = $first; $first = false;
        if ($len($w) < 2) return $w;
        $up = $upper($w); $lo = $lower($w);
        if ($w === $up) {
            if (preg_match('/^(II|III|IV|VI|VII|VIII|IX)$/', $w)) return $w;
            if ($w === 'JR') return 'Jr';
            if ($w === 'SR') return 'Sr';
            if (strpos($w, "'") !== false) return implode("'", array_map($cap, explode("'", $w)));
            if (preg_match('/^MC\p{L}{3,}$/u', $w)) return 'Mc' . $cap($lower(substr($w, 2)));
            return $cap($w);
        }
        if ($w === $lo) return ($isfirst || !in_array($w, $part, true)) ? $cap($w) : $w;
        return $w;
    }, $s);
    if ($place) $s = preg_replace_callback('/,(\s*)([A-Za-z]{2})$/', function ($m) { return ',' . $m[1] . strtoupper($m[2]); }, $s);
    return $s;
}
// node => [owner's callsign, the label topology.php saw with it], from topology.json "owners" (topology.php keeps them 3 days)
function owner_map() {
    $f = LOGDIR . '/topology.json'; $o = [];
    $j = is_readable($f) ? json_decode((string)@file_get_contents($f), true) : null;
    foreach ((is_array($j) && is_array($j['owners'] ?? null) ? $j['owners'] : []) as $n => $e) {
        $c = is_array($e) ? strtoupper(trim((string)($e['call'] ?? ''))) : '';
        if (preg_match(CSRE, $c) && time() - (int)($e['seen'] ?? 0) <= 259200) $o[(string)$n] = [$c, trim((string)($e['label'] ?? ''))];
    }
    return $o;
}
function ei_map() { $f = "/var/log/asterisk/node-history/topology.json"; $o = []; $j = is_readable($f) ? json_decode(@file_get_contents($f), true) : null; foreach (($j["display_nodes"] ?? []) as $d) { if (($d["callsign"] ?? "") === "") continue; foreach ([$d["node"] ?? "", $d["reported_node"] ?? ""] as $k) { if ($k !== "") $o[(string)$k] = $d; } } $ef = LOGDIR . "/elnames.txt"; if (is_readable($ef)) foreach (file($ef, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $ln) { $p = explode("|", $ln); if (count($p) >= 2) $o["3" . trim($p[0])] = ["callsign" => trim($p[1]), "location" => ""]; } $af = LOGDIR . "/aslnames.txt"; if (is_readable($af)) foreach (file($af, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $ln) { $p = explode("|", $ln); if (count($p) >= 2 && !isset($o[trim($p[0])])) $o[trim($p[0])] = ["callsign" => trim($p[1]), "location" => ""]; } $nf = "/var/www/html/connect-lookup/names.txt"; if (is_readable($nf)) foreach (file($nf, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $ln) { $p = explode("|", $ln); if (count($p) >= 2) $o[trim($p[0])] = ["callsign" => trim($p[1]), "location" => trim($p[3] ?? "")]; } return $o; }
function build() {
    $now = time();
    $cut = $now - 86400;
    $open = [];
    $sess = [];
    $last = [];
    foreach (load_events() as $x) {
        $n = $x['n'];
        $last[$n] = $x['t'];
        $pe = $lastE[$n] ?? ''; $lastE[$n] = $x['e'];
        if ($x['e'] === 'C') {
            // a second C with no D in between means the link was set up again (for example after a restart): the earlier visit ended then
            if (isset($open[$n])) { $s = $open[$n]; $s['end'] = $x['t']; $sess[] = $s; }
            $open[$n] = ['node' => $n, 'start' => $x['t'], 'end' => null];
        } else {
            if (isset($open[$n])) { $s = $open[$n]; $s['end'] = $x['t']; $sess[] = $s; unset($open[$n]); }
            elseif ($pe !== 'D') { $sess[] = ['node' => $n, 'start' => null, 'end' => $x['t']]; }
        }
    }
    $lf = sfile('live.txt');
    if (is_file($lf) && $now - filemtime($lf) < 20) {
        $lt = filemtime($lf);
        $live = [];
        foreach (file($lf, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $l) { $t = trim($l); if ($t !== '@NODE@') $live[$t] = true; }
        foreach ($open as $n => $s) {
            if (!isset($live[$n]) && ($s['start'] ?? 0) < $lt - 5) {
                $s['end'] = $lt; $sess[] = $s; unset($open[$n]);
            }
        }
        foreach ($live as $n => $_) {
            $n = (string)$n;
            if (!isset($open[$n]) && ($last[$n] ?? 0) < $lt - 5) {
                $open[$n] = ['node' => $n, 'start' => null, 'end' => null];
            }
        }
        // stations Asterisk reports as listen-only (monitor); add_via() decides which of them get the (M)
        $mf = sfile('monitor.txt');
        if (is_file($mf) && $now - filemtime($mf) < 20) {
            foreach (file($mf, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $l) { $t = trim($l); if (isset($open[$t])) $open[$t]['mr'] = 1; }
        }
        // stations listening to us: Asterisk shows them as full links, but their own stats report says listen-only (topology.php)
        $tf = LOGDIR . '/topology.json';
        if (is_file($tf) && $now - filemtime($tf) < 600) {
            $tj = json_decode((string)@file_get_contents($tf), true);
            foreach ((is_array($tj) ? ($tj['monitoring'] ?? []) : []) as $t) { $t = (string)$t; if (isset($open[$t])) $open[$t]['ms'] = 1; }
        }
    }
    foreach ($open as $s) $sess[] = $s;
    $sess = array_values(array_filter($sess, fn($s) => $s['end'] === null || $s['end'] >= $cut));
    usort($sess, fn($a, $b) => ($b['start'] ?? $b['end'] ?? 0) <=> ($a['start'] ?? $a['end'] ?? 0));
    $info = node_info(array_values(array_unique(array_column($sess, 'node'))));
    $sj = json_decode((string)@file_get_contents(LOGDIR . '/topology.json'), true);
    $soft = is_array($sj) && is_array($sj['soft'] ?? null) ? $sj['soft'] : [];
    foreach ($sess as &$s) {
        if (!empty($soft[$s['node']][0])) $s['hv'] = 1;
        $i = $info[$s['node']] ?? null;
        $s['call'] = $i['call'] ?? (ctype_digit($s['node']) ? '' : $s['node']);
        $s['desc'] = $i['desc'] ?? '';
        // 1.7.12: no "EchoLink node NNNNNN" text any more: the node number says it, and the page adds a small -E after it (-W for a web transceiver)
        // 1.7.12: no "Web Transceiver" text any more: the node number and callsign in the same blue already say it is a web transceiver
        $s['loc']  = clean_loc($i['loc'] ?? '');
    }
    unset($s);
    return ['now' => $now, 'sessions' => $sess];
}
// ---- Full control / Read-only switch for the panel ----
// panel-access.php (written by the installer, next to this file) holds the app's settings-file path, the row and the two levels,
// and the HASH of the switch password. The password itself is never stored anywhere.
function perm_cfg() {
    static $c = false;
    if ($c === false) {
        $f = __DIR__ . '/panel-access.php';
        $c = is_readable($f) ? include $f : null;
        if (!is_array($c) || !isset($c['db'], $c['id'], $c['full'], $c['ro'])) $c = null;
    }
    return $c;
}
function perm_pdo($c) {
    $p = new PDO('sqlite:' . $c['db']);
    $p->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
    $p->exec('PRAGMA busy_timeout=5000');
    return $p;
}
function perm_get($c) {
    try {
        $s = perm_pdo($c)->prepare('select val from cfg where cfg_id = ?');
        $s->execute([(int)$c['id']]);
        $v = $s->fetchColumn();
        return $v === false ? null : (int)$v;
    } catch (Throwable $e) { return null; }
}
function perm_set($c, $lvl) {
    try {
        $s = perm_pdo($c)->prepare('insert or replace into cfg (cfg_id, val, updated) values (?, ?, ?)');
        $s->execute([(int)$c['id'], (string)(int)$lvl, time()]);
        return true;
    } catch (Throwable $e) { return false; }
}
function perm_token($c, $exp) { return $exp . '.' . hash_hmac('sha256', 'cl-perm|' . $exp, (string)$c['hash']); }
// 1.8.9: how long a browser is remembered after the right password: 400 days (the longest a browser keeps a cookie), until the switch password is changed
const PERM_DAYS = 400;
// 1.8.9: a visitor who comes in through Tailscale (Tailscale Serve) is trusted like a browser that typed the password. Serve itself puts the visitor's Tailscale login
// in the Tailscale-User-Login header, only for people on the tailnet or on a node share, removes any copy a visitor sends, and adds none for public Funnel visitors.
// The header counts only when the request comes from this node itself (Serve talks to the page from 127.0.0.1 / ::1), so a header typed by anyone on the internet is never trusted.
function perm_tailnet() {
    $ra = (string)($_SERVER['REMOTE_ADDR'] ?? '');
    if (!@file_exists('/run/tailscale/tailscaled.sock')) return false;   // only on a node where Tailscale is really installed and running; elsewhere nothing below is trusted
    if ($ra === '127.0.0.1' || $ra === '::1') {
        $u = (string)($_SERVER['HTTP_TAILSCALE_USER_LOGIN'] ?? '');
        return $u !== '' && strlen($u) < 200;
    }
    return perm_ts_peer($ra);
}
// 1.8.9: a visitor who reaches the node directly over Tailscale (its Tailscale address 100.x.y.z or fd7a:115c:a1e0::) is trusted only if Tailscale itself says that address is a
// device on the tailnet (the local Tailscale service's "whois" answer, asked over its own socket; the answer is kept 2 minutes, a "no" 30 seconds).
function perm_ts_peer($ip) {
    $v4 = filter_var($ip, FILTER_VALIDATE_IP, FILTER_FLAG_IPV4) !== false && (ip2long($ip) & 0xFFC00000) === 0x64400000;   // 100.64.0.0/10
    $v6 = filter_var($ip, FILTER_VALIDATE_IP, FILTER_FLAG_IPV6) !== false && stripos(inet_ntop(inet_pton($ip)), 'fd7a:115c:a1e0:') === 0;
    if (!$v4 && !$v6) return false;
    $f = sys_get_temp_dir() . '/connect-lookup-tspeer-' . md5($ip) . '.txt';
    $t = @filemtime($f); $c = @file_get_contents($f);
    if ($t && $c !== false && time() - $t < ($c === '1' ? 120 : 30)) return $c === '1';
    $ok = false;
    $s = @stream_socket_client('unix:///run/tailscale/tailscaled.sock', $en, $es, 2);
    if ($s) {
        stream_set_timeout($s, 2);
        fwrite($s, "GET /localapi/v0/whois?addr=" . rawurlencode($v6 ? '[' . $ip . ']:0' : $ip . ':0') . " HTTP/1.0\r\nHost: local-tailscaled.sock\r\nConnection: close\r\n\r\n");
        $r = (string)stream_get_contents($s, 20000); fclose($s);
        if (preg_match('#^HTTP/1\.[01] 200 #', $r)) {
            $b = json_decode((string)substr($r, (int)strpos($r, "\r\n\r\n") + 4), true);
            $ok = is_array($b) && is_array($b['Node'] ?? null) && !empty($b['Node']['Addresses']) && in_array($ip, array_map(fn($a) => explode('/', (string)$a)[0], (array)$b['Node']['Addresses']), true);
        }
    }
    @file_put_contents($f, $ok ? '1' : '0');
    return $ok;
}
function perm_https() {
    if (!empty($_SERVER['HTTPS'])) return true;
    $ra = (string)($_SERVER['REMOTE_ADDR'] ?? '');
    return ($ra === '127.0.0.1' || $ra === '::1') && strtolower((string)($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '')) === 'https';
}
function perm_unlocked($c) {
    // a browser that gave the right password stays unlocked (signed cookie, 400 days; changing the password locks every browser again)
    if ((string)($c['hash'] ?? '') === '') return false;
    $t = (string)($_COOKIE['cl_perm'] ?? '');
    $p = explode('.', $t, 2);
    if (count($p) !== 2 || !ctype_digit($p[0]) || (int)$p[0] < time()) return false;
    return hash_equals(perm_token($c, (int)$p[0]), $t);
}
// 1.8.9: may this visitor USE Full control while the switch is on? A remembered browser, or a visitor on the owner's Tailscale. A Tailscale visitor follows the owner's switch
// (on for the owner = on for them, off = off) but cannot turn it ON: that still needs the password (or a remembered browser).
function perm_use($c) { return perm_unlocked($c) || ((string)($c['hash'] ?? '') !== '' && perm_tailnet()); }
function perm_fail_file() { return sys_get_temp_dir() . '/connect-lookup-auth.json'; }
// Password tries are counted for each address on its own (a stranger's wrong tries never lock out anyone else):
// after 5 tries in 10 minutes, one more try is allowed only every 5 minutes. A right password clears that address.
// perm_try($ip, false) counts the try BEFORE the password is checked, all under one lock, so many tries sent at once cannot slip past;
// it returns 0 (go ahead) or the seconds to wait. perm_try($ip, true) clears the address after a right password.
function perm_try($ip, $clear) {
    $fh = @fopen(perm_fail_file(), 'c+');
    if (!$fh) return 0;
    flock($fh, LOCK_EX);
    $a = json_decode((string)stream_get_contents($fh), true);
    if (!is_array($a) || isset($a[0])) $a = [];   // empty, damaged, or the older one-list-for-everyone format
    $now = time(); $out = [];
    foreach ($a as $k => $v) {
        if (!is_array($v)) continue;
        $v = array_values(array_filter($v, fn($t) => is_int($t) && $t > $now - 600));
        if ($v) $out[(string)$k] = $v;
    }
    $w = 0;
    if ($clear) unset($out[$ip]);
    else {
        $mine = $out[$ip] ?? [];
        if (count($mine) >= 5) $w = max(0, max($mine) + 300 - $now);
        if ($w === 0) { $mine[] = $now; $out[$ip] = $mine; }
    }
    if (count($out) > 500) $out = array_slice($out, -500, null, true);
    ftruncate($fh, 0); rewind($fh); fwrite($fh, json_encode((object)$out));
    flock($fh, LOCK_UN); fclose($fh);
    return $w;
}
if (isset($_GET['perm'])) {
    header('Content-Type: application/json'); header('Cache-Control: no-store');
    $c = perm_cfg();
    if (!$c) { echo json_encode(['enabled' => false]); exit; }
    $can = (string)($c['hash'] ?? '') !== '';
    $err = ''; $unl = false; $lock = false;
    if ($_SERVER['REQUEST_METHOD'] === 'POST') {
        $b = json_decode((string)file_get_contents('php://input', false, null, 0, 2000), true);
        $mode = is_array($b) ? (string)($b['mode'] ?? '') : '';
        if (($_SERVER['HTTP_X_CL_PERM'] ?? '') !== '1' || ($mode !== 'full' && $mode !== 'ro')) {
            $err = 'Bad request.';
        } elseif (!$can) {
            $err = 'No password has been set for this switch yet. On the node, run the installer with --password.';
        } else {
            $ok = ($mode === 'ro') || perm_unlocked($c);   // turning Full control OFF never asks for the password
            if (!$ok) {
                $ip = (string)($_SERVER['REMOTE_ADDR'] ?? '');
                $w = perm_try($ip, false);
                if ($w > 0) {
                    $err = 'Too many wrong passwords. Try again in ' . (int)ceil($w / 60) . ' minute(s).';
                } else {
                    $pw = (is_array($b) && is_string($b['pw'] ?? null)) ? $b['pw'] : '';
                    if ($pw !== '' && password_verify($pw, (string)$c['hash'])) {
                        $ok = true; $unl = true; perm_try($ip, true);
                        $exp = time() + PERM_DAYS * 86400;
                        setcookie('cl_perm', perm_token($c, $exp), ['expires' => $exp, 'path' => rtrim(dirname($_SERVER['SCRIPT_NAME']), '/') . '/', 'secure' => perm_https(), 'httponly' => true, 'samesite' => 'Strict']);
                    } else {
                        usleep(700000);
                        $err = 'Wrong password.';
                    }
                }
            }
            if ($ok && !perm_set($c, $mode === 'full' ? (int)$c['full'] : (int)$c['ro'])) $err = "The change could not be saved: the web server cannot write the app's settings file.";
            // 1.7.2: on a node that also has the connect app, the switch sets the app's own visitor level the same way (as before 1.7.2)
            if ($ok && $err === '' && !empty($c['mdb']) && isset($c['mid'], $c['mfull'], $c['mro'])) perm_set(['db' => $c['mdb'], 'id' => $c['mid']], $mode === 'full' ? (int)$c['mfull'] : (int)$c['mro']);
            // 1.8.9: turning Full control OFF no longer makes this browser forget the password (it is remembered until the password is changed)
        }
    }
    $cur = perm_get($c);
    $o = ['enabled' => true, 'full' => $cur === (int)$c['full'] && !$lock && ($unl || perm_use($c)), 'canChange' => $can, 'unlocked' => !$lock && ($unl || perm_unlocked($c))];
    if ($err !== '') $o['error'] = $err;
    echo json_encode($o); exit;
}
// ---- Quick actions (the saved buttons in the panel, in a box below its Favorites list) ----
// The list is saved on the node (one line per button:  name|kind|value). The page only gets the names and what each one does;
// a press sends back only the line number and a fingerprint of that line, and the node's quick-actions service checks the line
// again and builds the command itself. Presses are taken only while the panel's switch is on Full control; saving the list from
// the Edit macros screen also needs this browser to be unlocked with the switch password.
const MACRODIR = '/var/lib/connect-lookup/macros';
const MACROS = MACRODIR . '/macros-@NODE@.txt';
const MACROQ = '/run/connect-lookup/macro-q';
const MACROMAX = 10;
function macro_raw() { return is_readable(MACROS) ? (string)@file_get_contents(MACROS, false, null, 0, 20000) : ''; }
// one saved button, checked: returns [name, kind, value] or null
function macro_check($name, $kind, $val) {
    $name = trim((string)$name); $kind = strtolower(trim((string)$kind)); $val = strtoupper(preg_replace('/\s+/', '', (string)$val));
    if ($name === '' || strlen($name) > 160 || !preg_match('//u', $name) || preg_match('/[\x00-\x1F\x7F|]/', $name) || $name[0] === '#') return null;
    if ($kind === 'connect') { if (!preg_match('/^[0-9]{3,7}$/', $val) || $val === '@NODE@') return null; }
    elseif ($kind === 'dtmf') { if (!preg_match('/^[0-9A-D*#]{1,32}$/', $val)) return null; }   // 1.8.1: letters A-D too, as the DTMF box allows
    else return null;
    return [$name, $kind, $val];
}
function macro_list(&$skipped = null) {
    $out = []; $skipped = 0;
    foreach (array_slice(explode("\n", macro_raw()), 0, 200) as $k => $l) {
        $l = str_replace("\r", '', $l);
        $t = trim($l);
        if ($t === '' || $t[0] === '#') continue;
        $p = explode('|', $l);
        $m = count($p) === 3 ? macro_check($p[0], $p[1], $p[2]) : null;
        if ($m === null || count($out) >= MACROMAX) { $skipped++; continue; }
        $out[] = ['i' => $k + 1, 'h' => hash('sha256', $l), 'n' => $m[0], 'k' => $m[1], 'v' => $m[2]];
    }
    return $out;
}
// 1.7.38: Full control counts only for a browser that gave the switch password itself (1.8.9: remembered, or a Tailscale visitor); everybody else sees and gets Read-only
function macro_full() { $c = perm_cfg(); return $c !== null && perm_get($c) === (int)$c['full'] && perm_use($c); }
if (isset($_GET['macro'])) {
    header('Content-Type: application/json'); header('Cache-Control: no-store');
    if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
        $c = perm_cfg(); $sk = 0; $l = macro_list($sk);
        echo json_encode(['node' => '@NODE@', 'switch' => $c !== null, 'full' => macro_full(), 'unlocked' => $c !== null && perm_unlocked($c),
            'max' => MACROMAX, 'base' => hash('sha256', macro_raw()), 'skipped' => $sk, 'list' => $l]);
        exit;
    }
    $res = function ($ok, $t, $lock = false) { echo json_encode(['ok' => $ok, 'msg' => $t] + ($lock ? ['lock' => true] : [])); exit; };
    if (($_SERVER['HTTP_X_CL_MACRO'] ?? '') !== '1') $res(false, 'Bad request.');
    if (!macro_full()) $res(false, 'Quick actions work only while Full control is on.');
    $b = json_decode((string)file_get_contents('php://input', false, null, 0, 20000), true);
    if (is_array($b) && ($b['op'] ?? '') === 'save') {
        // Edit macros: replace the whole list (at most MACROMAX buttons), only if nobody else changed it since this screen was opened
        if (!perm_unlocked(perm_cfg())) $res(false, 'Enter the switch password to save changes.', true);
        $in = $b['list'] ?? null;
        if (!is_array($in) || count($in) > MACROMAX) $res(false, 'At most ' . MACROMAX . ' buttons can be saved.');
        $lines = [];
        foreach (array_values($in) as $n => $x) {
            $m = is_array($x) && is_string($x['n'] ?? null) && is_string($x['k'] ?? null) && is_string($x['v'] ?? null) ? macro_check($x['n'], $x['k'], $x['v']) : null;
            if ($m === null ) $res(false, 'Button ' . ($n + 1) . ' is not filled in right (name, and a code of 0-9 A-D * # or a node number).');
            $lines[] = implode('|', $m);
        }
        if (!is_dir(MACRODIR) || !is_writable(MACRODIR)) $res(false, 'The web server cannot save the list on this node. Run the installer again.');
        $lk = @fopen(MACRODIR . '/.lock', 'c');
        if ($lk) flock($lk, LOCK_EX);
        if (!hash_equals(hash('sha256', macro_raw()), (string)($b['base'] ?? ''))) $res(false, 'The list was changed somewhere else meanwhile. Press Cancel, then Edit macros again.');
        $txt = "# StumpyWare Quick actions for node @NODE@ (saved from the Edit macros screen " . date('Y-m-d H:i') . ")\n"
             . "# One button per line:  name|kind|value   kind: dtmf (0-9 A-D * #) or connect (a node number)\n"
             . ($lines ? implode("\n", $lines) . "\n" : '');
        $tmp = MACRODIR . '/.macros-@NODE@.tmp';
        if (is_file(MACROS)) @copy(MACROS, MACROS . '.bak');
        if (@file_put_contents($tmp, $txt) === false || !@chmod($tmp, 0644) || !@rename($tmp, MACROS)) { @unlink($tmp); $res(false, 'The list could not be saved on this node.'); }
        $res(true, 'Saved.');
    }
    $i = is_array($b) && is_int($b['i'] ?? null) ? $b['i'] : 0;
    $h = is_array($b) && is_string($b['h'] ?? null) ? $b['h'] : '';
    $pick = null;
    foreach (macro_list() as $m) if ($m['i'] === $i && $h !== '' && hash_equals($m['h'], $h)) { $pick = $m; break; }
    if ($pick === null) $res(false, 'That button is no longer in the saved list. Press Reload and try again.');
    if (!is_dir(MACROQ) || !is_writable(MACROQ)) $res(false, 'Quick actions are not set up on this node yet. Run the installer again.');
    if (count(glob(MACROQ . '/req-*') ?: []) >= 3) $res(false, 'The node is busy. Try again in a moment.');
    $id = bin2hex(random_bytes(8));
    $w = MACROQ . '/w-' . $id; $q = MACROQ . '/req-' . $id; $r = MACROQ . '/res-' . $id;
    if (@file_put_contents($w, $pick['i'] . ' ' . $pick['h'] . "\n") === false || !@chmod($w, 0644) || !@rename($w, $q)) { @unlink($w); $res(false, 'The press could not be handed to the node.'); }
    for ($a = 0; $a < 60; $a++) {
        usleep(100000);
        clearstatcache();
        if (is_file($r)) {
            $t = trim((string)@file_get_contents($r, false, null, 0, 300)); @unlink($r);
            if ($t === 'OK') $res(true, 'Sent: ' . $pick['n']);
            $res(false, preg_match('/^ERR ([ -~]{1,200})$/', $t, $mm) ? $mm[1] : 'The node could not run it.');
        }
    }
    if (@unlink($q)) $res(false, 'The node did not answer, so nothing was sent. Is the quick-actions service running?');
    $res(false, 'The node took the press but has not answered yet. It may still run.');
}
// ---- 1.7.4: Clear history (the box at the top of "Last 24 hours", Full control only) ----
// The page sends the word All, or one node number; the quick-actions service of the node (it owns the daily logs) does the clearing.
// Nodes that are connected right now keep their open visit (its Connected at time), so "Connected now" does not change.
if (isset($_GET['hist'])) {
    header('Content-Type: application/json'); header('Cache-Control: no-store');
    $res = function ($ok, $t) { echo json_encode(['ok' => $ok, 'msg' => $t]); exit; };
    if ($_SERVER['REQUEST_METHOD'] !== 'POST' || ($_SERVER['HTTP_X_CL_HIST'] ?? '') !== '1') $res(false, 'Bad request.');
    if (!macro_full()) $res(false, 'Clearing the history works only while Full control is on.');
    $b = json_decode((string)file_get_contents('php://input', false, null, 0, 500), true);
    $w = is_array($b) && is_string($b['w'] ?? null) ? trim($b['w']) : '';
    if (strtolower($w) === 'all') { $line = 'ALL'; $what = 'all'; }
    elseif (preg_match('~^[0-9A-Za-z/-]{1,30}$~', $w)) { $line = 'NODE ' . $w; $what = 'node ' . $w; }
    else $res(false, 'Type a node number, or the word All.');
    if (!is_dir(MACROQ) || !is_writable(MACROQ)) $res(false, 'Clearing is not set up on this node yet. Run the installer again.');
    if (count(glob(MACROQ . '/hist-*') ?: []) >= 2) $res(false, 'The node is busy. Try again in a moment.');
    $id = bin2hex(random_bytes(8));
    $wf = MACROQ . '/w-' . $id; $q = MACROQ . '/hist-' . $id; $r = MACROQ . '/res-' . $id;
    if (@file_put_contents($wf, $line . "\n") === false || !@chmod($wf, 0644) || !@rename($wf, $q)) { @unlink($wf); $res(false, 'The request could not be handed to the node.'); }
    for ($a = 0; $a < 80; $a++) {
        usleep(100000);
        clearstatcache();
        if (is_file($r)) {
            $t = trim((string)@file_get_contents($r, false, null, 0, 300)); @unlink($r);
            if (preg_match('/^OK [0-9]{1,7}$/', $t)) $res(true, $what === 'all' ? 'The 24-hour history was cleared (stations connected right now stay listed).' : 'The history of ' . $what . ' was cleared.');
            $res(false, preg_match('/^ERR ([ -~]{1,200})$/', $t, $mm) ? $mm[1] : 'The node could not clear it.');
        }
    }
    if (@unlink($q)) $res(false, 'The node did not answer, so nothing was cleared. Try again; if it keeps happening, run the StumpyWare installer again.');
    $res(false, 'The node took the request but has not answered yet. It may still clear it; look again in a moment.');
}
// ---- 1.7.24: Block / Unblock (Full control only). list = the node's AllStarLink deny list; add / del = ONE node number. Done by the node's quick-actions service. ----
if (isset($_GET['blk'])) {
    header('Content-Type: application/json'); header('Cache-Control: no-store');
    $res = function ($ok, $t, $x = []) { echo json_encode(['ok' => $ok, 'msg' => $t] + $x); exit; };
    if ($_SERVER['REQUEST_METHOD'] !== 'POST' || ($_SERVER['HTTP_X_CL_BLK'] ?? '') !== '1') $res(false, 'Bad request.');
    if (!macro_full()) $res(false, 'Blocking works only while Full control is on.');
    $b = json_decode((string)file_get_contents('php://input', false, null, 0, 500), true);
    $a = is_array($b) && is_string($b['a'] ?? null) ? $b['a'] : '';
    $n = is_array($b) && is_string($b['n'] ?? null) ? trim($b['n']) : '';
    if ($a === 'list') $line = 'LIST';
    elseif ($a === 'inc_stop') $line = 'INC STOP';
    elseif ($a === 'inc_allow') $line = 'INC ALLOW';
    elseif ($a === 'inc_state') $line = 'INC STATE';
    elseif (($a === 'add' || $a === 'del') && preg_match('~^[0-9]{3,7}$~', $n) && $n !== '@NODE@') $line = ($a === 'add' ? 'ADD ' : 'DEL ') . $n;
    else $res(false, 'Type a node number of 3 to 7 digits (not this node).');
    if (!is_dir(MACROQ) || !is_writable(MACROQ)) $res(false, 'Blocking is not set up on this node yet. Run the installer again.');
    if (count(glob(MACROQ . '/blk-*') ?: []) >= 2) $res(false, 'The node is busy. Try again in a moment.');
    $id = bin2hex(random_bytes(8));
    $wf = MACROQ . '/w-' . $id; $q = MACROQ . '/blk-' . $id; $r = MACROQ . '/res-' . $id;
    if (@file_put_contents($wf, $line . "\n") === false || !@chmod($wf, 0644) || !@rename($wf, $q)) { @unlink($wf); $res(false, 'The request could not be handed to the node.'); }
    for ($i = 0; $i < 80; $i++) {
        usleep(100000);
        clearstatcache();
        if (is_file($r)) {
            $t = (string)@file_get_contents($r, false, null, 0, 4000); @unlink($r);
            if (preg_match('/^OKINC (stopped|allowed|unknown)\s*$/', $t, $mi)) $res(true, $a === 'inc_stop' ? 'Stop incoming was sent to the node.' : ($a === 'inc_allow' ? 'Allow incoming was sent to the node.' : ''), ['inc' => $mi[1]]);
            if (preg_match('/^OK ([0-9]{1,4})\n?(.*)$/s', $t, $mm)) {
                $items = [];
                foreach (explode("\n", trim($mm[2])) as $l) {
                    if (!preg_match('/^([0-9]{1,7})\|(.*)$/', $l, $m2)) continue;
                    $nn = $m2[1]; $call = ''; $desc = ''; $nm = '';
                    foreach (@file(ASTDB, FILE_IGNORE_NEW_LINES) ?: [] as $dl) { if (strpos($dl, $nn . '|') === 0) { $p = explode('|', $dl); $call = trim($p[1] ?? ''); $desc = trim($p[2] ?? ''); break; } }
                    if ($call === '' && preg_match('/^3[0-9]{6}$/', $nn)) { $en = substr($nn, 1); foreach (@file(LOGDIR . '/elnames.txt', FILE_IGNORE_NEW_LINES) ?: [] as $dl) { if (strpos($dl, $en . '|') === 0) { $call = trim(explode('|', $dl)[1] ?? ''); break; } } }
                    if ($call === '') foreach (@file(LOGDIR . '/aslnames.txt', FILE_IGNORE_NEW_LINES) ?: [] as $dl) { if (strpos($dl, $nn . '|') === 0) { $call = trim(explode('|', $dl)[1] ?? ''); break; } }
                    if ($call !== '') { $base = strtoupper(preg_split('~[/-]~', $call)[0]); foreach (@file(LOGDIR . '/people.txt', FILE_IGNORE_NEW_LINES) ?: [] as $dl) { if (strpos($dl, $base . '|') === 0) { $nm = trim(explode('|', $dl)[1] ?? ''); break; } } }
                    $items[] = ['n' => $nn, 'reason' => trim($m2[2]), 'call' => $call, 'name' => $nm, 'desc' => $desc];
                }
                $res(true, $a === 'add' ? 'Node ' . $n . ' is blocked.' : ($a === 'del' ? 'Node ' . $n . ' is unblocked.' : ''), ['items' => $items, 'allow' => (int)$mm[1]]);
            }
            $res(false, preg_match('/^ERR ([ -~]{1,200})/', $t, $mm) ? $mm[1] : 'The node could not do that.');
        }
    }
    if (@unlink($q)) $res(false, 'The node did not answer, so nothing was changed. Try again.');
    $res(false, 'The node took the request but has not answered yet. Look again in a moment.');
}
if (isset($_GET['echo'])) { header('Content-Type: application/json'); header('Cache-Control: no-store'); echo json_encode(echo_lookup((string)$_GET['echo']), JSON_FORCE_OBJECT); exit; }
// 1.7.1: the finished connection list (build() and add_via()) is shared by every open page for up to one second, so several open
// tabs do not each work it out again. A mark made from the files it is read from is kept with it: when any of them changed, the list
// is worked out again at once. "now", the keyed list, the version notice and liveAge are always fresh.
function view_mark() {
    $hd = hist_dir();
    $fs = glob($hd . '/20??-??-??.log') ?: [];
    sort($fs);
    $m = [$hd];
    foreach (array_slice($fs, -3) as $f) $m[] = $f . '=' . fmark($f);
    $m[] = fmark($hd . '/elcalls.txt');
    foreach (['live.txt', 'monitor.txt', 'direct.txt', 'links.txt'] as $n) { $m[] = fmark(RUNDIR . '/' . $n); $m[] = fmark(LOGDIR . '/' . $n); }
    foreach ([LOGDIR . '/topology.json', ASTDB, LOGDIR . '/direct-starts.txt', LOGDIR . '/elnames.txt', LOGDIR . '/elnum.txt', LOGDIR . '/aslnames.txt', LOGDIR . '/people.txt', LOGDIR . '/peopleloc.txt',
              '/var/www/html/connect-lookup/names.txt', '/var/www/html/connect-lookup/people.txt'] as $f) $m[] = fmark($f);
    return md5(implode('|', $m));
}
function shared_view() {
    $mk = view_mark();
    $c = ram_get('view.ser');
    if ($c !== null && ($c['mark'] ?? null) === $mk && is_array($c['r'] ?? null) && is_array($c['r']['sessions'] ?? null)) {
        $age = microtime(true) - (float)($c['t'] ?? 0);
        if ($age >= 0 && $age < 1.0) { $r = $c['r']; $r['now'] = time(); return $r; }
    }
    $r = add_via(build());
    ram_put('view.ser', ['t' => microtime(true), 'mark' => $mk, 'r' => $r]);
    return $r;
}
// 1.7.1: true when this answer may be sent gzip-compressed: the browser accepts gzip, PHP has zlib, and nothing in PHP is compressing
// already. Web servers (Apache's mod_deflate, nginx, lighttpd) leave an answer that already has a Content-Encoding alone, so it is
// never packed twice.
function gzip_ok() {
    if (!function_exists('gzencode') || headers_sent()) return false;
    if (!in_array(strtolower(trim((string)ini_get('zlib.output_compression'))), ['', '0', 'off', 'no', 'false'], true)) return false;
    foreach (ob_list_handlers() as $hn) { if (stripos($hn, 'gz') !== false || stripos($hn, 'zlib') !== false) return false; }
    foreach (explode(',', (string)($_SERVER['HTTP_ACCEPT_ENCODING'] ?? '')) as $p) {
        $q = explode(';', $p);
        if (strtolower(trim($q[0])) !== 'gzip') continue;
        foreach (array_slice($q, 1) as $a) { $a = strtolower(str_replace(' ', '', $a)); if (strncmp($a, 'q=', 2) === 0 && (float)substr($a, 2) <= 0) return false; }
        return true;
    }
    return false;
}
// sends a JSON answer; one of 1 KB or more goes gzip-compressed when gzip_ok() (a small one, such as the keyed list, would only get
// bigger, so it is always sent as it is, with no extra header)
function send_json($s) {
    $s = (string)$s;
    if (strlen($s) >= 1024) {
        header('Vary: Accept-Encoding');
        if (gzip_ok()) {
            $z = gzencode($s, 3);   // level 3: nearly as small as the default level 6, for about a third of the CPU time
            if ($z !== false) { header('Content-Encoding: gzip'); header('Content-Length: ' . strlen($z)); echo $z; return; }
        }
    }
    echo $s;
}
// 1.7.1: when this node's live status is old or missing, the built-in panel's own service may know why (its status file has an "err"
// such as 'The Asterisk Manager did not accept the login in manager.conf'); that text is passed on, if the file is fresh (8 seconds)
function ast_err($la) {
    if ($la !== null && $la <= 30) return '';
    $f = '/run/connect-lookup-panel/status.json';
    $mt = @filemtime($f);
    if ($mt === false || time() - $mt > 8) return '';
    $j = json_decode((string)@file_get_contents($f, false, null, 0, 200000), true);
    $e = is_array($j) && is_string($j['err'] ?? null) ? trim(preg_replace('/[^\x20-\x7E]+/', ' ', $j['err'])) : '';
    return substr($e, 0, 200);
}
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST' && isset($_GET['who'])) {
    header('Content-Type: application/json'); header('Cache-Control: no-store');
    // only this page's own script can send this header (another web site cannot without the node agreeing)
    if (($_SERVER['HTTP_X_CL_WHO'] ?? '') !== '1') { echo '{"ok":false}'; exit; }
    $ok = @file_put_contents('/var/lib/connect-lookup/keyed-switch', $_GET['who'] === '1' ? "1\n" : "0\n") !== false;
    echo json_encode(['ok' => $ok, 'who' => who_on()]); exit;
}
if (isset($_GET['keyed'])) { header('Content-Type: application/json'); header('Cache-Control: no-store'); send_json(json_encode(add_keyed([]))); exit; }
if (isset($_GET['json'])) {
    header('Content-Type: application/json');
    header('Cache-Control: no-store');
    $o = add_keyed(shared_view()); $o['newer'] = newer_version(); $o['liveAge'] = live_age();
    $ae = ast_err($o['liveAge']); if ($ae !== '') $o['astErr'] = $ae;
    // 1.7.1: v = a short mark of everything in the answer except the clock ("now", "liveAge"). The page sends back the v of the last
    // full answer it got; if it is still the same, only the clock is sent ({"same":1,...}) and the page uses its saved copy
    $c = $o; unset($c['now'], $c['liveAge']);
    $o['v'] = substr(md5((string)json_encode($c, JSON_INVALID_UTF8_SUBSTITUTE)), 0, 16);
    if (is_string($_GET['v'] ?? null) && $_GET['v'] === $o['v']) { send_json(json_encode(['same' => 1, 'now' => $o['now'], 'liveAge' => $o['liveAge'], 'v' => $o['v']])); exit; }
    send_json(json_encode($o, JSON_INVALID_UTF8_SUBSTITUTE));
    exit;
}
$PANEL = panel_path();
$PCSS = ''; $PW = []; $PR = []; $PJS = '';
if ($PANEL !== null) {
    // panel.css: extra CSS applied inside the panel; panel-words.txt: lines  old|new  (or old, a TAB, then new, when old contains a | mark); plain text swaps, shown text only
    $f = '/var/www/html/connect-lookup/panel.css';
    if (is_readable($f)) $PCSS = (string)@file_get_contents($f, false, null, 0, 60000);   // 1.7.18: was 20000; panel.css grew past that with the phone rules
    $f = '/var/www/html/connect-lookup/panel-words.txt';
    if (is_readable($f)) foreach (array_slice(file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: [], 0, 40) as $l) {
        $l = rtrim($l, "\r");
        if ($l === '' || $l[0] === '#' || (strpos($l, '|') === false && strpos($l, "\t") === false)) continue;
        list($a, $b) = explode(strpos($l, "\t") !== false ? "\t" : '|', $l, 2);
        if ($a === '' || strlen($a) > 80 || strlen($b) > 80) continue;
        $PW[] = [$a, $b];
    }
    // panel.js: optional small script run inside the panel page as function(doc, data); doc = the panel's page, data = this page's connection data
    $f = '/var/www/html/connect-lookup/panel.js';
    if (is_readable($f)) $PJS = (string)@file_get_contents($f, false, null, 0, 20000);
    // panel-macros.js: the Quick actions row; it runs first (in the same function as panel.js), so a problem while panel.js runs cannot stop it
    $f = '/var/www/html/connect-lookup/panel-macros.js';
    if (is_readable($f)) $PJS = (string)@file_get_contents($f, false, null, 0, 60000) . "\n;\n" . $PJS;
    // panel-remove.txt: one CSS selector per line; matching things are taken out of the panel page
    $f = '/var/www/html/connect-lookup/panel-remove.txt';
    if (is_readable($f)) foreach (array_slice(file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: [], 0, 40) as $l) {
        $l = trim($l);
        if ($l === '' || $l[0] === '#' || strlen($l) > 120) continue;
        if (!preg_match('/^[A-Za-z0-9#._\[\]="\' :*,>+~-]+$/', $l)) continue;
        $PR[] = $l;
    }
}
?>
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>StumpyWare - Node @NODE@</title>
<style>
body{font:15px system-ui,sans-serif;background:#111;color:#d3d8df;margin:0;padding:16px 6px 16px 16px}   /* rc16/rc18: the right side is 6 px (was 16); the left stays 16 px */
h1{font-size:20px;margin:0 0 4px}
.brand{font-weight:700;font-style:italic}
h2{font-size:16px;margin:24px 0 8px;color:#9ecbff}
.sub{color:#888;font-size:13px}
#status.warn{color:#ff6b6b;font-weight:600}
table{border-collapse:collapse;width:100%;max-width:1100px}
th,td{padding:6px 10px;border-bottom:1px solid #2a2a2a;text-align:left}
th{color:#999;font-weight:600;font-size:13px}
a{color:#7cc4ff;text-decoration:none}
a:hover{text-decoration:underline}
a.nl{color:inherit}
.hdr h1 a.nl{text-decoration:none;cursor:pointer}   /* rc17: the node number in the title opens this node's AllStarLink stats page (same address as the node links in Connected now); the title keeps its look */
.hdr h1 a.nl:hover{text-decoration:underline}
#ver a{color:#e05555;text-decoration:underline;animation:clpulse 4s ease-in-out infinite}
#ver a:hover{animation:none;opacity:1}
@keyframes clpulse{0%,100%{opacity:.35}50%{opacity:1}}
@media (prefers-reduced-motion:reduce){#ver a{animation:none}}
.live{color:#5fe08a;font-weight:600}
.empty{color:#777}
.echo td:not(.live), .echo td:not(.live) a { color: #c4e8ff; }
.mtag{color:#d8c35f;opacity:.75;font-weight:600}
/* 1.7.14: small orange note under the description of a connected station that has come back 3 or more times in 24 hours */
.rcn{color:#e08a2e;font-size:.78em;opacity:.9;margin-top:1px}
/* 1.7.20: softer than 1.7.14 (start strength .55 -> .36, day .5 -> .32). 1.7.14: a station that connects while the page is open lights its row yellow, fading out completely in 8 seconds (colour only, no size change) */
@keyframes newflash{from{background:rgba(255,215,40,.36)}to{background:rgba(255,215,40,0)}}
#nowBody tr.newc{animation:newflash 8s linear backwards;animation-delay:var(--fd,0s)}
body.day #nowBody tr.newc{animation-name:newflashday}
@keyframes newflashday{from{background:rgba(235,150,0,.32)}to{background:rgba(235,150,0,0)}}
@media (prefers-reduced-motion:reduce){#nowBody tr.newc{animation:none}}
.mtag2{color:#7fc4ff}
td{font-variant-numeric:tabular-nums}
td[data-start]{min-width:7.5em;white-space:nowrap}
tr.keyed td{background:#2a1212;box-shadow:inset 0 2px 0 #a63636,inset 0 -2px 0 #a63636}
tr.keyed td:first-child{box-shadow:inset 2px 0 0 #a63636,inset 0 2px 0 #a63636,inset 0 -2px 0 #a63636}
tr.keyed td:last-child{box-shadow:inset -2px 0 0 #a63636,inset 0 2px 0 #a63636,inset 0 -2px 0 #a63636}
tr.keyed.talker td{background:transparent;box-shadow:none}
tr.keyed.talker td:first-child{box-shadow:inset 5px 0 0 #ffa21f}
tr.keyed.talker td:last-child{box-shadow:none}
tr.keyed.talker td:first-child{padding-left:14px}
/* cl-wrap-ends */tr.keyed.talker td:first-child{background-image:linear-gradient(#ffa21f,#ffa21f),linear-gradient(#ffa21f,#ffa21f);background-position:left top,left bottom;background-size:18px 3px;background-repeat:no-repeat}
body.day tr.keyed.talker td:first-child{background-image:linear-gradient(#d97800,#d97800),linear-gradient(#d97800,#d97800);background-position:left top,left bottom;background-size:18px 3px;background-repeat:no-repeat}
body.day tr.keyed.talker td{background:transparent}
body.day tr.keyed.talker td:first-child{box-shadow:inset 5px 0 0 #d97800}
/* 1.7.35: who is keyed, repeated beside the "Connected now" heading so it is seen without scrolling a long list */
#nowKeyed{display:inline-flex;flex-wrap:wrap;gap:4px 12px;margin-left:14px;vertical-align:middle;font-weight:400;color:#e6edf3}
body.day #nowKeyed{color:#16202b}
#nowKeyed span{position:relative;display:inline-block;padding:0 10px 0 14px;font-size:13px;line-height:20px;white-space:nowrap;box-shadow:inset 5px 0 0 #d24545;background:linear-gradient(#d24545,#d24545) left top/18px 3px no-repeat,linear-gradient(#d24545,#d24545) left bottom/18px 3px no-repeat}
#nowKeyed span.talker{box-shadow:inset 5px 0 0 #ffa21f;background:linear-gradient(#ffa21f,#ffa21f) left top/18px 3px no-repeat,linear-gradient(#ffa21f,#ffa21f) left bottom/18px 3px no-repeat}
body.day #nowKeyed span{box-shadow:inset 5px 0 0 #9a3b3b;background:linear-gradient(#9a3b3b,#9a3b3b) left top/18px 3px no-repeat,linear-gradient(#9a3b3b,#9a3b3b) left bottom/18px 3px no-repeat}
body.day #nowKeyed span.talker{box-shadow:inset 5px 0 0 #d97800;background:linear-gradient(#d97800,#d97800) left top/18px 3px no-repeat,linear-gradient(#d97800,#d97800) left bottom/18px 3px no-repeat}
#nowKeyed span::before{content:'hub';position:absolute;left:0;right:0;top:-11px;text-align:center;font-size:10px;line-height:11px;color:#7d8794;letter-spacing:.04em;pointer-events:none}
#nowKeyed span.talker::before,#nowKeyed span.solo::before{content:'keyed'}
@media (max-width:700px){#nowKeyed span{margin-top:11px}}
.hvm,.hvm:hover,body.day .hvm{color:#7d8794;font-style:normal;font-weight:400}
tr.maybe td:first-child{box-shadow:inset 3px 0 0 rgba(255,162,31,.8)}
tr.behind td{box-shadow:inset 0 1px 0 #6e3a3a,inset 0 -1px 0 #6e3a3a}
tr.behind td:first-child{box-shadow:inset 1px 0 0 #6e3a3a,inset 0 1px 0 #6e3a3a,inset 0 -1px 0 #6e3a3a}
tr.behind td:last-child{box-shadow:inset -1px 0 0 #6e3a3a,inset 0 1px 0 #6e3a3a,inset 0 -1px 0 #6e3a3a}
#wrap{display:block}
#main{min-width:0}
body.wp #wrap{display:grid;grid-template-columns:minmax(0,1fr) minmax(380px,44%);gap:16px;align-items:start}
body.wp #main{overflow-x:auto}
#panel{display:none}
body.wp #panel{display:flex;flex-direction:column;position:sticky;top:16px;height:calc(100vh - 32px);border:1px solid #2a2a2a;border-radius:6px;overflow:hidden;background:#161616}
#panelbar{display:flex;align-items:center;flex-wrap:wrap;gap:10px;padding:6px 10px;border-bottom:1px solid #2a2a2a;font-size:13px;color:#999}
#panelbar b{color:#9ecbff;font-weight:600}
#panelbar button{background:none;border:0;padding:0;font:inherit;color:#7cc4ff;cursor:pointer}
#panelbar button:hover{text-decoration:underline}
#panelbar #panelReload{margin-left:auto}
#panelbar #permBtn{border:1px solid #2f7d4f;border-radius:11px;padding:1px 10px;color:#7be0a0}
#panelbar #permBtn.ro{border-color:#a33;color:#ff9c9c}
#panelbar #permBtn.dim{opacity:.55;cursor:help}
#panelbar #permBtn:hover{text-decoration:none;background:#1c1c1c}
#permForm{display:flex;align-items:center;gap:6px;margin:0}
#permForm[hidden]{display:none}
#permForm input{width:11em;font:inherit;background:#1c1c1c;color:#d3d8df;border:2px solid #ffd400;border-radius:3px;padding:2px 6px;box-shadow:0 0 8px rgba(255,212,0,.6)}
#permForm input::placeholder{color:#ffd400;font-weight:700;opacity:1}
#permMsg{color:#e0b45f;font-size:12px}
#permMsg:empty{display:none}
#panelf{flex:1;width:100%;border:0;background:#111}
/* 1.8: the panel is hidden until the page has dressed it (its own plain look flashed for a moment on every refresh, with the lists far to the right, then jumped into place) */
#panelf.cl-hold{opacity:0}
/* 1.8: the page's own vertical scrollbar space is kept from the first paint, so the page no longer loads about 1/8 inch too far right and slides back when the lists fill and the scrollbar appears */
html{scrollbar-gutter:stable}
/* rc18: slim, quiet scroll bars (6 px, dim, still draggable) for the page and the two lists; the standard scrollbar-color / scrollbar-width are not used because they switch these rules off. The space kept for the page bar (scrollbar-gutter) shrinks to match. */
html::-webkit-scrollbar,.hscroll::-webkit-scrollbar,#nscroll::-webkit-scrollbar{width:6px;height:6px;background:transparent}
html::-webkit-scrollbar-thumb,.hscroll::-webkit-scrollbar-thumb,#nscroll::-webkit-scrollbar-thumb{background:#2e3b4d;border-radius:3px}
html::-webkit-scrollbar-thumb:hover,.hscroll::-webkit-scrollbar-thumb:hover,#nscroll::-webkit-scrollbar-thumb:hover{background:#42566e}
html::-webkit-scrollbar-corner,.hscroll::-webkit-scrollbar-corner,#nscroll::-webkit-scrollbar-corner{background:transparent}
html:has(body.day)::-webkit-scrollbar-thumb,body.day .hscroll::-webkit-scrollbar-thumb,body.day #nscroll::-webkit-scrollbar-thumb{background:#b9c1cb}
html:has(body.day)::-webkit-scrollbar-thumb:hover,body.day .hscroll::-webkit-scrollbar-thumb:hover,body.day #nscroll::-webkit-scrollbar-thumb:hover{background:#9aa5b2}
html:has(body.cls)::-webkit-scrollbar-thumb,body.cls .hscroll::-webkit-scrollbar-thumb,body.cls #nscroll::-webkit-scrollbar-thumb{background:#444}
/* rc19: browsers without the ::-webkit-scrollbar styling (Firefox) get the standard thin bar in the same dim colors; Chrome, Edge and Safari use the 6 px bars above */
@supports not selector(::-webkit-scrollbar){
html,.hscroll,#nscroll{scrollbar-width:thin;scrollbar-color:#2e3b4d transparent}
html:has(body.day),body.day .hscroll,body.day #nscroll{scrollbar-color:#b9c1cb transparent}
html:has(body.cls),body.cls .hscroll,body.cls #nscroll{scrollbar-color:#444 transparent}
}
@media (min-width:1500px){body.wp #wrap{grid-template-columns:minmax(0,1fr) minmax(380px,min(38%,760px))}body.wp #main table{max-width:none}#nowBody td:nth-child(3),#histBody td:nth-child(6){min-width:15em}}  /* 1.7.12: on wide windows (24, 27, 32 inch screens) the left tables run out to the edge of the left side (no 1100 px limit) and the panel stops growing at 760 px, so names stay on one line */
@media (max-width:1100px){body.wp #wrap{grid-template-columns:1fr}body.wp #panel{position:static;height:85vh}}
.opt{margin:10px 0 0;font-size:13px;color:#aaa}
.opt label{cursor:pointer}
.opt input{vertical-align:middle;margin-right:6px}
@media (min-width:701px){
td.wcn{position:relative;padding-left:calc(10px + 3.6em);text-indent:-3.6em}
td.wcl{position:relative;padding-left:calc(10px + 3.6em);text-indent:-3.6em}
.wl{position:absolute;left:10px;text-indent:0;font-size:11px;color:#777;white-space:nowrap;pointer-events:none;user-select:none;-webkit-user-select:none}
.wl::before{content:attr(data-l)}
}
/* node numbers (with the (M) tag), callsigns, times, Duration, So far, "Connected through" and headings can be held on one line (body.onel / body.onelt); the script switches them on only when the rows do not get taller and the page does not scroll sideways more */
@media (min-width:701px){
body.onel #nowBody td:nth-child(1),body.onel #nowBody td:nth-child(2),body.onel #nowBody td:nth-child(6),body.onel #nowBody td:nth-child(7),body.onel #histBody td:nth-child(1),body.onel #histBody td:nth-child(2),body.onel #histBody td:nth-child(3),body.onel #histBody td:nth-child(4),body.onel #histBody td:nth-child(5),body.onel #main th,body.onelt #nowBody td:nth-child(4){white-space:nowrap}
}
@media (max-width:700px){
body{padding:10px}
h1{font-size:18px}
h2{margin:18px 0 6px}
#main table,#main thead,#main tbody,#main tr,#main td{display:block;width:auto;max-width:none}
#main thead{display:none}
#main tr{position:relative;margin:0 0 8px;padding:5px 10px;background:#161616;border:1px solid #2a2a2a;border-radius:6px}
#main td{position:relative;padding:2px 0 2px 7.4em;border:0;min-width:0;overflow-wrap:anywhere}
#main td::before{position:absolute;left:0;top:2px;width:7em;color:#888;font-size:12px;font-weight:600}
#main td[data-start]{min-width:0}
#main td.empty{padding-left:0}
#nowBody td:nth-child(1)::before{content:"Node"}
#nowBody td:nth-child(2)::before{content:"Callsign"}
#nowBody td:nth-child(3)::before{content:"Name"}
#nowBody td:nth-child(4)::before{content:"Through"}
#nowBody td:nth-child(5)::before{content:"Location"}
#nowBody td:nth-child(6)::before{content:"Connected"}
#nowBody td:nth-child(7)::before{content:"So far"}
#histBody td:nth-child(1)::before{content:"Connected"}
#histBody td:nth-child(2)::before{content:"Disconnected"}
#histBody td:nth-child(3)::before{content:"Duration"}
#histBody td:nth-child(4)::before{content:"Node"}
#histBody td:nth-child(5)::before{content:"Callsign"}
#histBody td:nth-child(6)::before{content:"Name"}
#histBody td:nth-child(7)::before{content:"Location"}
#main td.empty::before{content:none}
#main tr.keyed,#main tr.behind{box-shadow:none}
#main tr.keyed td,#main tr.keyed td:first-child,#main tr.keyed td:last-child,#main tr.behind td,#main tr.behind td:first-child,#main tr.behind td:last-child{box-shadow:none;background:transparent}
#main tr.keyed{background:#2a1212;border-color:#a63636;box-shadow:inset 0 0 0 1px #a63636}
#main tr.behind{border-color:#6e3a3a}
#main tr.keyed.talker{background:#10161e;border-color:#1b2633;box-shadow:none}
body.cls:not(.day) #main tr.keyed.talker{background:#161616;border-color:#2a2a2a}
#main tr.maybe{box-shadow:inset 3px 0 0 rgba(255,162,31,.8)}
#main tr.keyed.talker td,#main tr.keyed.talker td:first-child,#main tr.keyed.talker td:last-child{box-shadow:none;background:transparent}
#main tr.keyed.talker{padding-left:18px}
#main tr.keyed.talker td:first-child{padding-left:0;background-image:none}
#main tr.keyed.talker::before{content:'';position:absolute;left:-1px;top:-1px;bottom:-1px;width:13px;border:solid #ffa21f;border-width:3px 0 3px 5px;border-radius:6px 0 0 6px;pointer-events:none}
body.day #main tr.keyed.talker::before{border-color:#d97800}
}
/* 1.7.4: the small day / night icon beside the outline choice, and the Clear history box at the top of "Last 24 hours" */
.optrow{display:flex;align-items:center;flex-wrap:wrap;gap:6px 10px}
.optrow label{flex:1 1 0;min-width:0}
.daybtn{display:inline-flex;align-items:center;justify-content:center;width:26px;height:26px;padding:0;background:none;border:1px solid #444;border-radius:50%;color:#aaa;cursor:pointer}
.daybtn:hover{color:#d3d8df;border-color:#888}
.clr{margin:0;font-size:13px;color:#aaa}
/* 1.7.16: small search box beside Clear history (shown to everyone, also in read-only) */
.histbar{display:flex;flex-wrap:wrap;align-items:flex-start;gap:6px 14px;margin:0 0 8px}
.hsrch{width:11em;max-width:100%;box-sizing:border-box;font-size:13px;padding:3px 6px;background:#1c1c1c;color:#d3d8df;border:1px solid #333;border-radius:3px}
#histBody tr[hidden]{display:none !important}
.clr[hidden],.clrrow[hidden]{display:none}
.clrrow{display:flex;flex-wrap:wrap;align-items:center;gap:6px 8px}
.clr input{box-sizing:border-box;width:calc(10ch + 16px);max-width:100%;font:inherit;background:#1c1c1c;color:#d3d8df;border:1px solid #333;border-radius:3px;padding:3px 6px}
.clr button{font:inherit;background:#222;color:#d3d8df;border:1px solid #333;border-radius:3px;padding:3px 10px;cursor:pointer}
.clr button:hover{background:#333}
.clr #clrYes{border-color:#a33;color:#ff9c9c}
.clr #clrQ{overflow-wrap:anywhere}
.clrmsg{color:#e0b45f;font-size:12px;margin-top:4px;overflow-wrap:anywhere}
.clrmsg:empty{display:none}
/* 1.7.20 NEW STYLE (display only; nothing about what is shown or how the node is read changes): darker blue-gray page, cards, small summary pills, tidy table headers, sticky Last 24 hours header on a PC.
   Colors of meaning are unchanged (red = keyed, green = Direct / So far, orange = reconnect note, yellow = new station). A phone keeps the 1.7.18 layout. */
body{background:#0a0f15}
th,td{border-bottom-color:#1b2633}
th{font-size:11px;text-transform:uppercase;letter-spacing:.06em;color:#8a97a8;border-bottom:1px solid #2a3a4e}
.optrow{margin:12px 0 0;padding:8px 12px;background:#10161e;border:1px solid #1b2633;border-radius:10px;gap:6px 18px}
.optrow label{flex:0 1 auto}
.nmap{font-size:13px}
.sumline{display:flex;flex-wrap:wrap;gap:8px 10px;margin:12px 0 0}
.sumline[hidden]{display:none}
.chip{background:#10161e;border:1px solid #1b2633;border-radius:999px;padding:4px 14px;font-size:13px;color:#8a97a8}
.chip b{color:#d3d8df;font-size:15px;margin-right:2px}
.card{background:#10161e;border:1px solid #1b2633;border-radius:12px;padding:12px 16px 14px;margin:16px 0 0}
.card h2{margin:0 0 8px}
.cnt{background:#18232f;color:#d3d8df;border-radius:999px;padding:1px 9px;font-size:12px;font-weight:600;margin-left:4px;vertical-align:1px}
.pill{background:rgba(95,224,138,.14);border-radius:999px;padding:1px 10px;font-size:12px;font-weight:600}
tbody tr:last-child td{border-bottom:0}
body.wp #panel{background:#10161e;border-color:#1b2633;border-radius:12px}
#panelbar{border-bottom-color:#1b2633}
#panelf{background:#10161e}
@media (min-width:701px){
#cardNow th:nth-child(7),#nowBody td:nth-child(7){text-align:right}
.hscroll{max-height:68vh;overflow:auto;border-radius:8px}
.hscroll thead th{position:sticky;top:0;z-index:2;background:#10161e;box-shadow:0 1px 0 #2a3a4e}
}
@media (max-width:700px){
.card{background:none;border:0;border-radius:0;padding:0;margin:0}
.card h2{margin:18px 0 6px}
#main tr{background:#10161e;border-color:#1b2633}
}
/* 1.7.20-rc2: title line (name, version beside it, live dot at the right), tidy Last 24 hours search row, panel column as separate cards (the panel's own cards are drawn inside it, see panel.css) */
.hdr{display:flex;align-items:baseline;flex-wrap:wrap;gap:4px 14px}
.hdr h1{margin:0}
#status.lv::before{content:"";display:inline-block;width:8px;height:8px;border-radius:50%;background:#35d07f;box-shadow:0 0 6px #35d07f;margin-right:8px;vertical-align:1px}
@media (min-width:701px){
.hdr h1{font-size:22px}
.hdr #status{margin-left:auto}
.histbar{flex-wrap:nowrap;align-items:center;gap:8px;margin:0 0 10px}
.histbar #hsrch{order:-1;flex:1 1 14em;width:auto;min-width:8em;font-size:14px;padding:7px 10px;background:#0a0f15;border:1px solid #1b2633;border-radius:8px}
.histbar #clrBox{flex:1 1 14em;min-width:0}
.histbar .clrrow{flex-wrap:nowrap}
.histbar .clr label{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);margin:-1px;padding:0;border:0}
.histbar .clr input{flex:1 1 auto;width:auto;min-width:0;max-width:none;font-size:14px;padding:7px 10px;background:#0a0f15;border:1px solid #1b2633;border-radius:8px}
.histbar .clr button{padding:7px 14px;font-size:14px;border-radius:8px;background:#17212d;border:1px solid #33445a}
body.wp #panel{background:transparent;border:0;border-radius:0;overflow:visible}
#panelbar{background:#10161e;border:1px solid #1b2633;border-bottom:0;border-radius:12px 12px 0 0;padding:10px 16px 4px}
#panelf{background:transparent}
}
@media (max-width:700px){.hdr #status{flex:1 0 100%}}
/* 1.7.20-rc2: the title, top bar and summary pills run across the whole width above the two columns, so the Connected now card and the panel start level (as in the approved mock) */
.nmap::after{content:" \2197"}
@media (min-width:701px){
#wrap{margin-top:16px}
#main>.card:first-child{margin-top:0}
}
/* 1.7.20-rc6: tighter top of the page, compact Last 24 hours search row with its labels, slightly lighter column headings */
@media (min-width:701px){
#wrap{margin-top:12px}
.optrow{margin-top:8px;padding:6px 12px}
.sumline{margin-top:8px}
.chip{padding:3px 14px}
.histbar{justify-content:flex-start;gap:8px 10px}
.histbar #hsrch{order:-1;flex:0 0 16em;width:16em;min-width:0}
.histbar #clrBox{flex:0 0 auto;min-width:0}
.histbar .clr label{display:none}

.histbar{flex-wrap:wrap}
.histbar .clr:has(#clrSure:not([hidden])){flex:1 1 100%}
.histbar .clr:has(#clrSure:not([hidden])) .clrrow{flex-wrap:wrap}
.histbar .clr input{flex:0 0 16em;width:16em}
.histbar .clr button{padding:6px 12px;font-size:13px}
body:not(.day) th{color:#a9b5c5}
}
/* 1.7.20-rc6: one alignment: table text starts where the card heading starts; same control height */
@media (min-width:701px){
.card th:first-child,.card td:first-child{padding-left:0}
.card th:last-child,.card td:last-child{padding-right:0}
.histbar #hsrch,.histbar .clr input,.histbar .clr button{height:32px;box-sizing:border-box;padding-top:0;padding-bottom:0}
}
/* 1.7.20-rc6 extras (looks only): digits of equal width so times/durations line up, soft row highlight under the mouse, one blue focus ring on the boxes */
td,th{font-variant-numeric:tabular-nums}
@media (min-width:701px){
#main tbody tr:hover{background:#141c26}
body.day #main tbody tr:hover{background:#ebe7dc}
.histbar input:focus,.optrow input[type=text]:focus{outline:none;border-color:#5b9bd5;box-shadow:0 0 0 2px rgba(91,155,213,.25)}
body.day .histbar input:focus{border-color:#1c5596;box-shadow:0 0 0 2px rgba(42,109,176,.2)}
}
/* 1.7.20-rc7: Search and Clear history boxes sit on the same line as the Last 24 hours heading (PC) */
@media (min-width:701px){
#cardHist{display:grid;grid-template-columns:auto 1fr;column-gap:20px;align-items:center}
#cardHist>h2{grid-column:1;grid-row:1;margin:0 0 8px}
#cardHist>.histbar{grid-column:2;grid-row:1;margin:0 0 8px;min-width:0}
#cardHist>:not(h2):not(.histbar){grid-column:1 / -1}
}
/* 1.7.4-rc2: light background (the icon): a soft neutral light gray (not pure white) that is easy on the eyes, never pure white; panels and cards a little lighter than the page; the red outline of a transmitting row stays red */
body.day{background:#f6f3ec;color:#1b1b1b}
/* 1.8.6 (day only): easier to read - darker, a little heavier print; sizes and positions unchanged except the small column headings (11 to 12 px) */
body.day #nowBody td,body.day #histBody td{font-weight:500}
body.day #nowBody td:nth-child(5),body.day #histBody td:nth-child(7){font-weight:400}
body.day #main thead th,body.day th{color:#1b1b1b;font-weight:700;font-size:12px}
body.day .chip{color:#1b1b1b;font-weight:500}
body.day #top .optrow label{font-weight:500}
body.day #sw-foot,body.day #sw-foot a{font-weight:500}
body.day h2{color:#08305c}
body.day .sub,body.day .opt{color:#3a3a3a}
body.day #status.warn{color:#8f1212}
body.day th{color:#3a3a3a}
body.day th,body.day td{border-bottom-color:#c8c8c8}
body.day a{color:#062f5c}
body.day a.nl{color:inherit}
body.day #ver a{color:#8f1212}
body.day .live{color:#0a4a1e}
body.day .empty{color:#4a4a4a}
body.day .echo td:not(.live),body.day .echo td:not(.live) a{color:#072f55}
body.day .mtag{color:#5e4700}
body.day .mtag2{color:#082e5e;opacity:1}
body.day .rcn{color:#9a4f00}
body.day tr.keyed td{background:#efd2d2}
body.day .wl{color:#4f4f4f}
body.day .daybtn{border-color:#919191;color:#3a3a3a}
body.day .daybtn:hover{color:#000;border-color:#4a4a4a}
body.day .clr{color:#3a3a3a}
body.day .clr input{background:#f6f3ec;color:#1b1b1b;border-color:#adadad}
body.day .clr button{background:#f6f3ec;color:#1b1b1b;border-color:#adadad}
body.day .clr button:hover{background:#cfd6de}
body.day .clr #clrYes{border-color:#8f1212;color:#8f1212}
body.day .clrmsg{color:#6b4500}
body.day #panel{background:#ffffff;border-color:#c8c8c8}
/* 1.7.24: Block / Unblock (Full control only), centered between the Full control pill and Reload */
#panelbar.hasblk #panelReload{margin-left:0}
#blkrow{position:relative;display:inline-flex;gap:6px;align-items:center;margin:0 auto}
#blkrow[hidden]{display:none}
#panelbar #blkrow>button{border:1px solid #2f7d4f;border-radius:11px;padding:1px 10px;line-height:1.35;color:#c3cad4;background:none;cursor:pointer;font-size:12px}
#panelbar #blkrow>button:hover{text-decoration:none;background:#1c1c1c}
#panelbar #blkrow>#blkAdd,#panelbar #blkrow>#blkDel{min-width:6.55em;box-sizing:border-box;text-align:center}   /* 1.7.25: Block as wide as Unblock (the same size) */
#panelbar #blkrow>#blkStop.inc-on{color:#ff2a2a;border-color:#ff2a2a;font-weight:600;animation:clpulse 4s ease-in-out infinite}
body.day #panelbar #blkrow>#blkStop.inc-on{color:#e00000;border-color:#e00000}
@media (prefers-reduced-motion:reduce){#panelbar #blkrow>#blkStop.inc-on{animation:none}}
#blkrow .blksep{width:1px;height:14px;background:#2f7d4f;opacity:.6;margin:0 3px}
body.day #blkrow .blksep{background:#1f6b3a}
#blkPop{position:absolute;top:26px;left:50%;transform:translateX(-50%);z-index:60;min-width:300px;max-width:min(92vw,480px);padding:6px;border-radius:8px;font-size:12px;line-height:1.5;background:#10161e;color:#d3d8df;border:1px solid #33445a;box-shadow:0 6px 18px rgba(0,0,0,.45);white-space:normal}
#blkPop[hidden]{display:none}
#blkPop .bh{display:block;font-weight:600;margin:2px 4px 4px;font-size:11px;letter-spacing:.04em;text-transform:uppercase;opacity:.75}
#blkPop .br{display:flex;gap:8px;align-items:baseline;padding:3px 6px;border-radius:5px;cursor:pointer}
#blkPop .br:hover,#blkPop .br:focus{background:rgba(120,160,220,.18);outline:0}
#blkPop .br .bn{font-variant-numeric:tabular-nums}
#blkPop .br .bc{color:#7cc4ff}
#blkPop .br i{opacity:.65;font-style:normal;overflow-wrap:anywhere}
#blkPop .br .bx{margin-left:auto;font-size:11px;color:#7fb2ff;opacity:0}
#blkPop .br:hover .bx,#blkPop .br:focus .bx{opacity:.95}
#blkPop .bt{padding:4px 6px;overflow-wrap:anywhere}
#blkPop .bw{padding:4px 6px;color:#e0b45f}
#blkPop .bb{display:flex;gap:8px;padding:6px 6px 2px}
#blkPop .bb button{font:inherit;font-size:12px;background:#17212d;color:#d3d8df;border:1px solid #33445a;border-radius:8px;padding:2px 12px;cursor:pointer}
#blkPop .bb button.go{border-color:#a33;color:#ff9c9c}
body.day #panelbar #blkrow>button{border-color:#1f6b3a;color:#2a2f36}
body.day #panelbar #blkrow>button:hover{background:#f6f3ec}
body.day #blkPop{background:#fff;color:#1b1b1b;border-color:#adadad;box-shadow:0 6px 18px rgba(0,0,0,.2)}
body.day #blkPop .br .bc{color:#062f5c}
body.day #blkPop .br .bx{color:#083c7a}
body.day #blkPop .bw{color:#6b4500}
body.day #blkPop .bb button{background:#f6f3ec;color:#1b1b1b;border-color:#adadad}
body.day #blkPop .bb button.go{border-color:#8f1212;color:#8f1212}
body.cls:not(.day) #panelbar #blkrow>button:hover{background:#222}
@media (max-width:700px){#blkrow{margin:0}#blkPop{left:0;transform:none}#panelbar #blkrow>#blkAdd,#panelbar #blkrow>#blkDel{align-self:stretch;display:inline-flex;align-items:center;justify-content:center}}
body.day #panelbar{border-bottom-color:#c8c8c8;color:#3a3a3a}
body.day #panelbar b,body.day #panelbar button{color:#062f5c}
body.day #panelbar #permBtn{border-color:#1f6b3a;color:#0a4a1e}
body.day #panelbar #permBtn.ro{border-color:#8f1212;color:#8f1212}
body.day #panelbar #permBtn:hover{background:#f6f3ec}
body.day #permForm input{background:#ffef8a;color:#1b1b1b;border-color:#b37a00}
body.day #permForm input::placeholder{color:#5c3d00}
body.day #permMsg{color:#6b4500}
body.day #panelf{background:#f6f3ec}
@media (max-width:700px){
body.day #main tr{background:#ffffff;border-color:#c8c8c8}
body.day #main td::before{color:#4a4a4a}
body.day #main tr.keyed{background:#efd2d2;border-color:#9a3b3b}
body.day #main tr.keyed.talker{background:#ffffff;border-color:#c8c8c8;box-shadow:none}
body.day #main tr.behind{border-color:#a56a6a}
}
@media (max-width:700px),(pointer:coarse){.clr input{font-size:16px}}
/* 1.7.20: the new style in the light (day) colors */
body.day .optrow,body.day .chip,body.day .card{background:#ffffff;border-color:#c8c8c8}
body.day .chip{color:#3a3a3a}
body.day .chip b{color:#1b1b1b}
body.day .cnt{background:#cdd4dc;color:#1b1b1b}
body.day .pill{background:rgba(10,74,30,.12)}
body.day .hscroll thead th{background:#ffffff;box-shadow:0 1px 0 #a8a8a8}
@media (max-width:700px){body.day .card{background:none;border:0}}
body.day #status.lv::before{background:#1f8a4a;box-shadow:none}
@media (min-width:701px){
body.day .histbar #hsrch,body.day .histbar .clr input{background:#f6f3ec;border-color:#adadad}
body.day .histbar .clr button{background:#f6f3ec;border-color:#adadad}
body.day.wp #panel{background:transparent;border:0}
body.day #panelbar{background:#ffffff;border:1px solid #c8c8c8;border-bottom:0}
body.day #panelf{background:transparent}
}
/* 1.7.18: PHONE LAYOUT (screens up to 700 px wide only; nothing below applies to a PC): the connect panel sits between "Connected now" and "Last 24 hours",
   both lists show one slim line per station (call sign and name; the node number when there is no call sign), "Last 24 hours" shows the latest 10 with a
   "Show all" button. The tables' own cells are not changed, only hidden by this style. */
#histMore{display:none}
@media (max-width:700px){
body.wp #wrap{display:flex;flex-direction:column;align-items:stretch;gap:0}
body.wp #main{display:contents}
body.wp #main>*{order:1}
body.wp #main>.hh{order:3}
body.wp #panel{order:2;height:auto;max-width:100%;overflow:hidden;margin:16px 0 6px}
body.wp #panelf{flex:none;height:78vh;display:block}
html,body{overflow-x:hidden}
#main #nowBody tr,#main #histBody tr{display:flex;align-items:baseline;gap:10px;padding:8px 12px;margin:0 0 5px}
#main #nowBody td,#main #histBody td{display:none;padding:0}
#main #nowBody td::before,#main #histBody td::before{content:none}
#main #nowBody td:nth-child(2),#main #nowBody td:nth-child(3),#main #histBody td:nth-child(5),#main #histBody td:nth-child(6){display:block}
#main #nowBody td:nth-child(2),#main #histBody td:nth-child(5){flex:0 0 auto;font-weight:600;font-size:16px;min-width:5.5em}
#main #nowBody td:nth-child(3),#main #histBody td:nth-child(6){flex:1 1 auto;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:15px}
#main #nowBody td.empty{display:block;white-space:normal}
#main #nowBody tr.nocall td:nth-child(2),#main #histBody tr.nocall td:nth-child(5){display:none}
#main #nowBody tr.nocall td:nth-child(1),#main #histBody tr.nocall td:nth-child(4){display:block;flex:0 0 auto;min-width:5.5em;font-weight:600;font-size:16px}
#main #histBody.cap tr:nth-child(n+11){display:none}
#histMore:not([hidden]){display:block;width:100%;box-sizing:border-box;margin:2px 0 10px;padding:10px;font:inherit;font-size:15px;background:#222;color:#7cc4ff;border:1px solid #333;border-radius:6px;cursor:pointer}
body.wp #main>#histMore:not([hidden]){order:3}
body.day #histMore{background:#f6f3ec;color:#062f5c;border-color:#adadad}
}
/* 1.7.21 (PC, window at least 1101 wide and 640 high): 1.7.35: Connected now grows to its full length and the page scrolls; Last 24 hours scrolls inside its own box; the panel on the right stays in view and fits the window. Smaller windows and phones keep the 1.7.20 behavior. */
@media (min-width:1101px) and (min-height:640px){
html body.wp:not(.cls){min-height:100vh;box-sizing:border-box;display:flex;flex-direction:column}
html body.wp:not(.cls) #top{flex:0 0 auto}
html body.wp:not(.cls) #wrap{flex:1 0 auto;align-items:stretch}
html body.wp:not(.cls) #main{display:flex;flex-direction:column;min-height:0}
html body.wp:not(.cls) #main>.card{margin-bottom:0}
html body.wp:not(.cls) #cardNow{flex:0 0 auto;box-sizing:border-box}
html body.wp:not(.cls) #nscroll{overflow:visible}
html body.wp:not(.cls) #nscroll thead th{position:sticky;top:0;z-index:2;background:#10161e;box-shadow:0 1px 0 #2a3a4e}
html body.day.wp:not(.cls) #nscroll thead th{background:#ffffff;box-shadow:0 1px 0 #a8a8a8}
html body.wp:not(.cls) #cardHist{flex:0 0 auto;margin-top:16px;box-sizing:border-box}
html body.wp:not(.cls) #cardHist>.hscroll{max-height:none;min-height:0;align-self:stretch}
html body.wp:not(.cls) #nscroll th:last-child,html body.wp:not(.cls) #nscroll td:last-child{padding-right:10px}
html body.wp:not(.cls) #panel{position:sticky;top:8px;align-self:start;height:calc(100vh - var(--toph,110px))}
}
.hscroll thead th{padding-bottom:10px}
#sw-foot{font-size:11px;color:#7d8998;text-align:center;padding:8px 0 0;flex:0 0 auto}
#sw-foot a{color:#7d8998;text-decoration:underline}
body.day #sw-foot,body.day #sw-foot a{color:#34404d}
#nscroll.sc thead th,#hscroll.sc thead th{box-shadow:0 1px 0 #2a3a4e,0 8px 8px -6px rgba(0,0,0,.55)}
body.day #nscroll.sc thead th,body.day #hscroll.sc thead th{box-shadow:0 1px 0 #a8a8a8,0 8px 8px -6px rgba(0,0,0,.25)}
/* 1.7.21-rc3 classic look (night only): the old 1.7.19 colors (plain black page, no card tint); the Classic button also brings back the old scrolling (page scrolls on both sides, see the 1.7.21 block above). Same page, same data, same polling: only this class changes. */
body.cls:not(.day){background:#111;color:#e6e6e6}
body.cls:not(.day) h2{color:#9ecbff}
body.cls:not(.day) th{color:#999}
body.cls:not(.day) th,body.cls:not(.day) td{border-bottom-color:#2a2a2a}
body.cls:not(.day) .sub{color:#888}
body.cls:not(.day) .card{background:transparent;border-color:transparent}
body.cls:not(.day) .optrow,body.cls:not(.day) .chip{background:#161616;border-color:#2a2a2a}
body.cls:not(.day) .chip{color:#999}
body.cls:not(.day) .chip b,body.cls:not(.day) .cnt{color:#e6e6e6}
body.cls:not(.day) .cnt{background:#222}
body.cls:not(.day) #main tr{background:#161616;border-color:#2a2a2a}
body.cls:not(.day) #main tbody tr:hover{background:#1c1c1c}
body.cls:not(.day).wp #panel{background:#161616;border-color:#2a2a2a}
body.cls:not(.day) #panelbar{background:#161616;border-color:#2a2a2a;color:#999}
body.cls:not(.day) #panelf{background:#111}
body.cls:not(.day) .hscroll thead th,html body.cls:not(.day).wp #nscroll thead th{background:#111;box-shadow:0 1px 0 #2a2a2a}
body.cls:not(.day) #nscroll.sc thead th,body.cls:not(.day) #hscroll.sc thead th{box-shadow:0 1px 0 #2a2a2a,0 8px 8px -6px rgba(0,0,0,.6)}
body.cls:not(.day) .histbar #hsrch,body.cls:not(.day) .histbar .clr input{background:#1c1c1c;border-color:#333}
body.cls:not(.day) .histbar .clr button{background:#222;border-color:#333}
body.cls:not(.day) #sw-foot,body.cls:not(.day) #sw-foot a,body.cls:not(.day) #cl-linked,body.cls:not(.day) #top .optrow label{color:#888}
body.cls .hscroll{max-height:none;overflow:visible}
body.cls #nscroll{overflow:visible;margin-right:0}
/* 1.9.6: the new look scrolls like Classic: no small inner boxes on the left (Connected now and Last 24 hours grow, the page scrolls) at any PC window size; phones (700 px and narrower) keep their layout */
@media (min-width:701px){body.wp .hscroll{max-height:none}body.wp:not(.cls) #nscroll.hov{overflow-x:auto;overflow-y:hidden}}   /* rc2: Last 24 hours keeps the sideways scroll bar it had in 1.9.5 (no height limit, so no inner up-and-down box); Connected now gets the same only while it is wider than its column (class hov, set by the script below), so nothing is ever cut off */
/* 1.7.23 (night look only; day and Classic keep theirs): scroll bars in a dim blue-gray that matches the dark cards instead of the bright system white */
.daybtn.clsbtn{width:auto;font:inherit;font-size:12px;padding:2px 9px;border-radius:999px}
.daybtn.clsbtn[aria-pressed="true"]{color:#7cc4ff;border-color:#7cc4ff}
#cl-linked{display:none}
/* 1.7.21 (PC): the day/night switch, Outline choice and network map link sit in the title row beside the version (room is kept for the new-version notice); the line "N nodes linked" shows at the top of the panel beside the Full control pill */
@media (min-width:701px){
#top{display:flex;flex-wrap:wrap;align-items:baseline;column-gap:14px}
#top .hdr{display:contents}
#top .hdr h1{order:1}
#top #ver{order:2;flex:0 0 auto}
#top #status{order:3;margin-left:auto}
#top::after{content:"";order:3;flex:0 0 100%;height:0}
#top #sumLine{order:4;flex:0 0 auto;margin-top:10px;align-self:center}
#top .optrow{order:5;margin:10px 0 0 160px;padding:0;background:none;border:0;flex:0 1 auto;align-self:center;font-size:12.5px;font-weight:400;gap:6px 16px}
#top .optrow label{font-weight:400;color:#8a97a8}
#top .optrow a.nmap{font-weight:400;opacity:.85}
body.day #top .optrow label{color:#34404d}
#cl-linked{display:inline;color:#8a97a8;font-size:12px;margin-left:12px;white-space:nowrap}
body.day #cl-linked{color:#34404d}
/* 1.7.25: CPU Temp at the right end of the top bar (PC): white at night, dark in day mode, orange from 135 F, bright red from 170 F (set by the script) */
#cl-cpu{order:6;margin:10px 0 0 auto;align-self:center;flex:0 0 auto;font-size:13px;color:#f2f4f7;white-space:nowrap;font-variant-numeric:tabular-nums}
body.day #cl-cpu{color:#1b1b1b}
}
@media (max-width:700px){#cl-cpu{display:none !important}}

</style>
</head>
<body<?php if ($PANEL !== null) echo ' class="wp"'; ?>>
<script>try { if (localStorage.getItem('cl-day') === '1') document.body.classList.add('day'); if (localStorage.getItem('cl-cls') === '1') document.body.classList.add('cls'); } catch (e) {}</script>
<div id="top">
<div class="hdr"><h1><span class="brand">StumpyWare</span> - Node <a class="nl" href="https://www.allstarlink.org/stats/@NODE@" target="_blank" rel="noopener noreferrer" title="Open this node on the AllStarLink stats page">@NODE@</a></h1><div class="sub" id="ver">Version @VERSION@</div><div class="sub" id="status">Loading...</div></div>
<div class="opt optrow"><button type="button" id="dayBtn" class="daybtn" aria-label="Switch between a light and a black background" title="Light / black background"><svg viewBox="0 0 16 16" width="16" height="16" aria-hidden="true" focusable="false"><circle cx="8" cy="8" r="6.5" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M8 1.5a6.5 6.5 0 0 1 0 13z" fill="currentColor"/></svg></button><button type="button" id="clsBtn" class="daybtn clsbtn" aria-pressed="false" title="Classic look: the old colors and scrolling of version 1.7.19">Classic</button><label><input type="checkbox" id="behindBox">Show who is keyed behind a link</label></div>
<div id="sumLine" class="sumline" hidden></div>
</div>
<div id="wrap">
<div id="main">
<section class="card" id="cardNow">
<h2>Connected now <span id="nowCount" class="cnt"></span><span id="nowKeyed"></span></h2>
<div class="nscroll" id="nscroll">
<table>
<thead><tr><th>Node</th><th>Callsign</th><th>Name</th><th>Connected through</th><th>Description / Location</th><th>Connected at</th><th>So far</th></tr></thead>
<tbody id="nowBody"></tbody>
</table>
</div>
</section>
<section class="card hh" id="cardHist">
<h2 class="hh">Last 24 hours <span id="histCount" class="cnt"></span></h2>
<div class="histbar hh"><div id="clrBox" class="clr" hidden>
<div id="clrAsk" class="clrrow"><label for="clrIn">Clear history:</label><input type="text" id="clrIn" maxlength="30" placeholder="All or node number" title="Type All to clear the whole 24-hour list, or one node number to clear just that node. Then press Enter." autocomplete="off" autocapitalize="off" spellcheck="false"><button type="button" id="clrBtn">Clear history</button></div>
<div id="clrSure" class="clrrow" hidden><span id="clrQ"></span><button type="button" id="clrYes">Yes, clear it</button><button type="button" id="clrNo">Cancel</button></div>
<div id="clrMsg" class="clrmsg" role="status"></div>
</div>
<input type="search" id="hsrch" class="hsrch" maxlength="20" placeholder="Search node or call" aria-label="Search the last 24 hours by node number or call sign" autocomplete="off" autocapitalize="off" spellcheck="false">
</div>
<div class="hscroll" id="hscroll">
<table class="hh">
<thead><tr><th>Connected</th><th>Disconnected</th><th>Duration</th><th>Node</th><th>Callsign</th><th>Name</th><th>Description / Location</th></tr></thead>
<tbody id="histBody"></tbody>
</table>
</div>
</section>
<button type="button" id="histMore" hidden></button>
</div>
<?php if ($PANEL !== null): $pe = htmlspecialchars($PANEL, ENT_QUOTES); ?>
<aside id="panel">
<div id="panelbar"><button type="button" id="permBtn" hidden></button><form id="permForm" hidden><input type="password" id="permPw" placeholder="Switch password" autocomplete="off" maxlength="200"><button type="submit">OK</button><button type="button" id="permCancel">Cancel</button></form><span id="permMsg"></span><span id="blkrow" hidden><button type="button" id="blkAdd" title="Block the node typed in the Node# box">Block</button><button type="button" id="blkDel" title="Show the blocked nodes; click one to unblock it">Unblock &#9662;</button><span class="blksep"></span><button type="button" id="blkStop" title="Stop all incoming connections to this node (until you press Allow incoming)">Stop incoming</button><button type="button" id="blkAllow" title="Allow incoming connections to this node again">Allow incoming</button><div id="blkPop" hidden role="dialog" aria-label="Blocked nodes"></div></span><button type="button" id="panelReload">Reload</button></div>
<iframe id="panelf" class="cl-hold" title="connect panel" src="<?php echo $pe; ?>"></iframe>
</aside>
<?php endif; ?>
</div>
<div id="sw-foot">StumpyWare @VERSION@ - free, open source (GPL-3.0) - <a href="https://github.com/k4jlb/stumpyware" target="_blank" rel="noopener noreferrer">github.com/k4jlb/stumpyware</a></div>
<script>
var PANELCSS = <?php echo json_encode($PCSS, JSON_HEX_TAG | JSON_HEX_AMP | JSON_HEX_APOS | JSON_HEX_QUOT | JSON_INVALID_UTF8_SUBSTITUTE); ?>;
var PANELJS = <?php echo json_encode($PJS, JSON_HEX_TAG | JSON_HEX_AMP | JSON_HEX_APOS | JSON_HEX_QUOT | JSON_INVALID_UTF8_SUBSTITUTE); ?>;
var PANELREMOVE = <?php echo json_encode($PR, JSON_HEX_TAG | JSON_HEX_AMP | JSON_HEX_APOS | JSON_HEX_QUOT | JSON_INVALID_UTF8_SUBSTITUTE); ?>;
var PANELWORDS = <?php echo json_encode($PW, JSON_HEX_TAG | JSON_HEX_AMP | JSON_HEX_APOS | JSON_HEX_QUOT | JSON_INVALID_UTF8_SUBSTITUTE); ?>;
var BEHIND = false;
var data = null;
var VER = '@VERSION@';
var REPO = 'https://github.com/k4jlb/connect-lookup';
var verShown = null;
function setVer(n){ var e = document.getElementById('ver'); if (!e) return; var ok = typeof n === 'string' && /^[0-9]+(\.[0-9]+){1,3}$/.test(n); var key = ok ? n : ''; if (key === verShown) return; verShown = key; e.textContent = 'Version ' + VER; if (!ok) { e.classList.remove('upd'); return; } e.textContent = 'Version ' + VER + ' - version ' + n + ' is available: '; var a = document.createElement('a'); a.href = REPO; a.target = '_blank'; a.rel = 'noopener noreferrer'; a.textContent = 'get it on GitHub'; e.appendChild(a); e.classList.add('upd'); }
function $(id){ return document.getElementById(id); }
function fmtTime(t){ return new Date(t*1000).toLocaleTimeString([], {hour:'numeric',minute:'2-digit',second:'2-digit'}); }
function fmtDate(t){ return new Date(t*1000).toLocaleDateString([], {month:'short',day:'numeric'}); }
function fmtBoth(t){ return fmtDate(t) + ' ' + fmtTime(t); }
function dur(s){
  s = Math.max(0, Math.floor(s));
  var h = Math.floor(s/3600), m = Math.floor((s%3600)/60), x = s%60;
  return h ? h+'h '+m+'m' : (m ? m+'m '+x+'s' : x+'s');
}
function cell(tr, content, cls){
  var td = document.createElement('td');
  if (content instanceof Node) td.appendChild(content); else td.textContent = content;
  if (cls) td.className = cls;
  tr.appendChild(td);
  return td;
}
// 1.8.1: the callsign for a QRZ address: a slash ending such as /MOBILE, /P or /4 is dropped (W8LM/MOBILE -> W8LM); with a prefix in front (VE3/K4JLB,
// DL/K4JLB) the part that is a full callsign is used (K4JLB). If no part looks like a full callsign the text is used as it was.
function qrzBase(cs) {
  var p = String(cs).toUpperCase().split('/'), full = /^[A-Z0-9]{1,3}[0-9][A-Z]{1,4}$/;
  if (p.length === 2) { if (full.test(p[0])) return p[0]; if (full.test(p[1])) return p[1]; }
  return p.join('/');
}
function nodeCell(tr, s){
  var n = String(s.node);
  var own = /^3[0-9]{6}$/.test(n) && s.num ? String(s.num) : '';   // 1.9.5: the number that belongs to the callsign ('?' = not known yet)
  var td = cell(tr, own ? (own === '?' ? 'EchoLink' : own) : /^3[0-9]{6}$/.test(n) ? n.substring(1) : n);  // 1.7.12: an EchoLink node is shown without its leading 3 (the -E says what it is); data-node and everything else keep the full number
  var m = n.match(/^[A-Za-z0-9]+(\/[A-Za-z0-9]+)?/);
  var cs = m ? m[0] : '';
  if (cs === n && /[0-9]/.test(cs) && /[A-Za-z]/.test(cs)) {
    var a = document.createElement('a');
    a.href = 'https://www.qrz.com/db/' + encodeURIComponent(qrzBase(cs));
    a.target = '_blank';
    a.rel = 'noopener';
    a.textContent = n;
    td.textContent = '';
    td.appendChild(a);
  } else if (/^[0-9]+$/.test(n) && !/^3[0-9]{6}$/.test(n)) {
    var b = document.createElement('a');
    b.href = 'https://www.allstarlink.org/stats/' + encodeURIComponent(n);
    b.target = '_blank';
    b.rel = 'noopener noreferrer';
    b.className = 'nl';
    b.textContent = n;
    td.textContent = '';
    td.appendChild(b);
  }
  // 1.7.12: a small -E after an EchoLink node number and -W after a web transceiver's name (a text mark only: the link, data-node and everything that reads them are unchanged)
  if (own) td.setAttribute('data-ln', n);
  var sfx = own === '?' ? null : /^3[0-9]{6}$/.test(n) ? ['-E', 'EchoLink'] : (/^[0-9]+$/.test(n) ? null : ['-W', 'Web transceiver']);
  if (sfx) { var sp = document.createElement('span'); sp.className = 'nsfx'; sp.textContent = '\u2060' + sfx[0]; sp.style.whiteSpace = 'nowrap'; sp.title = sfx[1]; var lk = td.querySelector('a'); (lk ? lk : td).appendChild(sp); }  // inside the link where there is one, so it has exactly the node's own color
  return td;
}
function callCell(s){
  var el = callCell1(s);
  if (!s.hv || !(s.call || '').trim()) return el;
  var h = document.createElement('span'); h.className = 'nsfx hvm'; h.textContent = '\u2060-H'; h.style.whiteSpace = 'nowrap'; h.title = 'HamVoIP';
  if (el.nodeType === 1) { el.appendChild(h); return el; }
  var w = document.createElement('span'); w.appendChild(el); w.appendChild(h); return w;
}
function callCell1(s){
  var call = (s.call || '').trim();
  var m = call.match(/^[A-Za-z0-9]+(\/[A-Za-z0-9]+)?/);
  var cs = m ? m[0] : '';
  if (cs && /[0-9]/.test(cs) && /[A-Za-z]/.test(cs)) {
    var a = document.createElement('a');
    a.href = 'https://www.qrz.com/db/' + encodeURIComponent(qrzBase(cs));
    a.target = '_blank';
    a.rel = 'noopener noreferrer';
    a.textContent = call;
    return a;
  }
  return document.createTextNode(call);
}
function infoText(s){
  return [s.desc, s.loc].filter(function(x){ return x; }).join(' - ');
}
// 1.7.20: the small summary pills above the lists (connected, direct, via a link, in the last 24 hours); display only, made from the same lists
function updSum(live, hn){
  var e = $('sumLine'); if (!e) return;
  var d = 0, v = 0; live.forEach(function(s){ if (s.via === 'Direct') d++; else if (/^via /.test(s.via || '')) v++; });
  var parts = [[live.length, 'connected'], [d, 'direct'], [v, 'via a link'], [hn, 'in the last 24 hours']];
  e.replaceChildren();
  parts.forEach(function(p){ var c = document.createElement('span'); c.className = 'chip'; var b = document.createElement('b'); b.textContent = p[0]; c.appendChild(b); c.appendChild(document.createTextNode(' ' + p[1])); e.appendChild(c); });
  e.hidden = false;
}
var lastSig = '';
var seenLive = null, flashAt = {};
// 1.7.15: a private node (node number below 2000) is always left off.
// 1.7.24: a row is shown only when it has a REAL callsign (callsign-shaped: KS0CW, W1AW/4, KV4NI-W) or a real name; a callsign at the start of the description
// ("NX3F/L, 446.625 ..." or "WD8KPZ/R - Scottsdale") counts and is shown in the Callsign column. Anything else is left off both lists and the counts
// (display only, nothing is deleted): unknown numbers no source knows (89050, 451923), EchoLink conferences without a callsign, web logins whose label is not a callsign (snip-W).
// A numbered station (AllStar or EchoLink) still waiting for its lookup is kept for 10 minutes (from its start while connected, from its END once finished): the callsign lookup runs
// once a minute, 5 stations per round, and a lookup that failed is tried again after 5 minutes. A web login (letters in the name) needs no lookup, so it has no wait.
// A hidden row comes back as soon as any source gives it a callsign or a name (the test runs at every redraw).
var CS_RE = /^(?=(?:[0-9]*[A-Z]){2})[A-Z0-9]{1,4}[0-9][A-Z]{1,5}$/;   // wide on purpose: any short letters-digit-letters label (W1AW, 9A1AA, 3DA0XX, TM100X, HS9MNW); a label with no digit-then-letters ending (snip, mark, ECR9050) is not a callsign
function csWord(t){
  var m = String(t || '').trim().match(/^([A-Za-z0-9]+)(\/[A-Za-z0-9]+)?(-[A-Za-z0-9]+)?[,;:]?(\s|$)/);
  if (!m || !CS_RE.test(m[1].toUpperCase())) return '';
  return m[1] + (m[2] || '');
}
function realCall(s){ return !!csWord(s.call); }
function realName(s){ var n = String(s.name || '').trim(); return n !== '' && n !== '-'; }
function bareNode(s, nowT){
  var ns = String(s.node);
  if (/^[0-9]+$/.test(ns) && !/^3[0-9]{6}$/.test(ns) && parseInt(ns, 10) < 2000) return true;   // private AllStar nodes (below 2000, like 1100 and 1500) are always left off, same as NetLogger 0.8.8
  if (realCall(s) || realName(s)) return false;
  if (/^[0-9]+$/.test(ns)) {
    var ref = s.end === null ? s.start : s.end, g = 600;
    if (ref && nowT - ref < g) {
      var wt = (g - (nowT - ref)) * 1000 + 500;   // look again when this one's wait is over
      if (!graceT || wt < graceAt) { if (graceT) clearTimeout(graceT); graceAt = wt; graceT = setTimeout(function(){ graceT = 0; graceAt = 0; if (data) buildTables(); }, wt); }
      return false;
    }
  }
  return true;
}
var graceT = 0, graceAt = 0;
function buildTables(){
  data.sessions.forEach(function(s){ if (!csWord(s.call)) { var w = csWord(s.desc); if (w) { s.call = w; s.callFromDesc = 1; } } });   // 1.7.24: a callsign at the start of the description fills the empty Callsign cell
  var nowT = data.now + (Date.now() - data.fetched)/1000;
  var live = data.sessions.filter(function(s){ return s.end === null && !bareNode(s, nowT); });
  // 1.7.14: how many times each station has left and come back in the last 24 hours = its finished visits in the "Last 24 hours" list (counted only while it is connected again now)
  // 1.7.35: flagged only for a burst: 4 or more reconnects within 30 seconds (reconnecting on purpose now and then is normal)
  var backN = rcBursts(data.sessions, nowT);
  // 1.7.14: a station that is connected now but was not on the previous list (the page was already open) gets the bright-yellow fade for 8 seconds; the first list after opening the page flashes nothing
  var nowMs = Date.now(), curLive = {};
  live.forEach(function(s){ curLive[String(s.node)] = 1; });
  if (seenLive !== null) Object.keys(curLive).forEach(function(k){ if (!seenLive[k]) flashAt[k] = nowMs; });
  seenLive = curLive;
  var nb = $('nowBody');
  nb.replaceChildren();
  if (!live.length) {
    var tr0 = document.createElement('tr');
    var td0 = cell(tr0, 'Nobody connected right now', 'empty');
    td0.colSpan = 7;
    nb.appendChild(tr0);
  }
  live.forEach(function(s){
    var tr = document.createElement('tr');
    if (/^3[0-9]{6}$/.test(String(s.node))) tr.className = "echo";
    var fa = flashAt[String(s.node)];
    if (fa && nowMs - fa < 8000) { tr.classList.add('newc'); tr.style.setProperty('--fd', '-' + ((nowMs - fa) / 1000).toFixed(2) + 's'); }
    var nt = nodeCell(tr, s);
    if (s.mon) { var mt = document.createElement('span'); mt.className = (s.mon == 2 ? 'mtag mtag2' : 'mtag'); mt.textContent = '(M)'; mt.title = 'Listen-only connection (monitor)'; nt.appendChild(document.createTextNode(' ')); nt.appendChild(mt); }
    cell(tr, callCell(s));
    cell(tr, s.name || "-");
    var vv = s.via || "-"; var vpl = null; if (vv === "Direct") { vpl = document.createElement('span'); vpl.className = 'pill'; vpl.textContent = vv; } cell(tr, vpl || vv, vv === "Direct" ? "live" : "");
    var itd = cell(tr, infoText(s));
    var rcN = backN[String(s.node)] || 0;
    if (rcN >= 4) { var rcd = document.createElement('div'); rcd.className = 'rcn'; rcd.textContent = 'reconnected ' + rcN + ' times in 30 seconds'; itd.appendChild(rcd); }
    cell(tr, s.start ? fmtBoth(s.start) : 'before logging began');
    if (s.start) cell(tr, dur(nowT - s.start), 'live').setAttribute('data-start', s.start);
    else cell(tr, '-', 'live');
    tr.setAttribute("data-node", s.node);
    if (s.num) tr.setAttribute("data-num", s.num === '?' ? 'EchoLink' : s.num);   // 1.9.6: the number as the list shows it (the banner beside "Connected now" copies it; without the leading 3)
    tr.setAttribute("data-via", s.via || "");
    nb.appendChild(tr);
  });
  var hb = $('histBody'); var done = data.sessions.filter(function(s){ return s.end !== null && !bareNode(s, nowT); }); $("nowCount").textContent = live.length; $("histCount").textContent = done.length; updSum(live, done.length);
  done.sort(function(a, b) { return b.end - a.end; });
  hb.replaceChildren();
  if (!done.length) {
    var tr1 = document.createElement('tr');
    var td1 = cell(tr1, 'No connections in the last 24 hours', 'empty');
    td1.colSpan = 7;
    hb.appendChild(tr1);
  }
  done.forEach(function(s){
    var tr = document.createElement('tr');
    if (/^3[0-9]{6}$/.test(String(s.node))) tr.className = "echo";
    cell(tr, s.start ? fmtBoth(s.start) : 'before logging began');
    if (s.end === null) cell(tr, 'Connected now', 'live'); else cell(tr, fmtBoth(s.end));
    if (s.start && s.end !== null) cell(tr, dur(s.end - s.start));
    else if (s.start) cell(tr, dur(nowT - s.start), 'live').setAttribute('data-start', s.start);
    else cell(tr, '-');
    nodeCell(tr, s);
    cell(tr, callCell(s));
    cell(tr, s.name || "-");
    cell(tr, infoText(s));
    hb.appendChild(tr);
  });
  relabel(true);
}
// When a Name or Description / Location text is too long and runs onto a second line, the extra lines get a small grey label ("(cont.)").
// Only the cells that really wrap get a small gap at their left (class wcn / wcl) where the labels are drawn; the labels are not part of the text, so the text and copying are not changed.
// Short texts that fit on one line get no gap and no label. On a narrow screen (cards) the rows already have their own labels, so none are added.
var WLC = [['#nowBody td:nth-child(3)', '(cont.)', 'wcn'], ['#nowBody td:nth-child(5)', '(cont.)', 'wcl'], ['#histBody td:nth-child(6)', '(cont.)', 'wcn'], ['#histBody td:nth-child(7)', '(cont.)', 'wcl']];
function wlLines(td){
  var n = td.firstChild, out = [];
  if (!n || n.nodeType !== 3 || n.nodeValue.length < 2) return out;
  var r = document.createRange(); r.selectNodeContents(n);
  var rs = r.getClientRects(), tb = td.getBoundingClientRect();
  for (var i = 0; i < rs.length; i++) {
    var t = Math.round(rs[i].top - tb.top);
    if (rs[i].height < 1) continue;
    if (!out.length || t > out[out.length - 1][0] + 2) out.push([t, Math.round(rs[i].height)]);
  }
  return out;
}
// full = true after the rows were rebuilt or the window changed size: every cell is measured again from scratch
var wlW = 0, wlBlock = false;
function relabel(full){
  try {
    var mob = !!(window.matchMedia && window.matchMedia('(max-width:700px)').matches);
    var cs = [], k, i, j, td, list;
    for (k = 0; k < WLC.length; k++) {
      list = document.querySelectorAll(WLC[k][0]);
      for (i = 0; i < list.length; i++) if (!list[i].classList.contains('empty')) cs.push([list[i], WLC[k][1], WLC[k][2]]);
    }
    if (window.innerWidth !== wlW) { wlW = window.innerWidth; full = true; }
    if (full) { wlBlock = false; for (i = 0; i < cs.length; i++) cs[i][0].classList.remove(cs[i][2]); }
    if (mob) { document.body.classList.remove('onel'); document.body.classList.remove('onelt'); }
    if (!mob) {
      var ovf = function(){ var m = $('main'), hs = $('hscroll'); return Math.max(document.documentElement.scrollWidth - document.documentElement.clientWidth, m ? m.scrollWidth - m.clientWidth : 0, hs ? hs.scrollWidth - hs.clientWidth : 0); };   // 1.7.20: the Last 24 hours list scrolls in its own box on a PC, so its sideways overflow counts too
      // one line each for node numbers, callsigns, times, headings: only if that does not make the page scroll sideways more than it does without
      var bd = document.body;
      var rowsH = function(){ var t = 0, rr = document.querySelectorAll('#nowBody tr,#histBody tr'), q; for (q = 0; q < rr.length; q++) t += rr[q].getBoundingClientRect().height; return t; };
      if (full) {
        // tries: nothing held, then everything but "Connected through", then everything; a try is kept only if the page does not scroll sideways more and the rows are not taller in total (on a tie the one with more on one line wins)
        var tries0 = [[], ['onel'], ['onel', 'onelt']], bestH = null, bestO = null, bestT = [], ti, tj;
        for (ti = 0; ti < tries0.length; ti++) {
          bd.classList.remove('onel'); bd.classList.remove('onelt');
          for (tj = 0; tj < tries0[ti].length; tj++) bd.classList.add(tries0[ti][tj]);
          var oo = ovf(), hh = rowsH();
          if (bestH === null) { bestH = hh; bestO = oo; bestT = tries0[ti]; }
          else if (oo <= bestO && hh <= bestH + 0.5) { bestH = Math.min(bestH, hh); bestT = tries0[ti]; }
        }
        bd.classList.remove('onel'); bd.classList.remove('onelt');
        for (tj = 0; tj < bestT.length; tj++) bd.classList.add(bestT[tj]);
      }
      var base0 = ovf();
      // the other columns (times, duration, "through"): the gaps must not make more of those texts wrap onto extra lines
      var oth = document.querySelectorAll('#nowBody td:nth-child(4),#nowBody td:nth-child(6),#nowBody td:nth-child(7),#histBody td:nth-child(1),#histBody td:nth-child(2),#histBody td:nth-child(3)');
      // adds the gaps for a list of cells; keeps them only if the page does not scroll sideways more than before and no other text (other columns, or Name / Location cells without a gap) gets more lines
      var tryAdd = function(list){
        var j, w = [], c0 = 0, c1 = 0, h0 = rowsH();
        for (j = 0; j < list.length; j++) list[j][0].setAttribute('data-wa', '1');
        for (j = 0; j < oth.length; j++) if (!oth[j].classList.contains('empty')) w.push(oth[j]);
        for (j = 0; j < cs.length; j++) if (!cs[j][0].classList.contains(cs[j][2]) && !cs[j][0].hasAttribute('data-wa')) w.push(cs[j][0]);
        for (j = 0; j < w.length; j++) c0 += wlLines(w[j]).length;
        for (j = 0; j < list.length; j++) list[j][0].classList.add(list[j][2]);
        for (j = 0; j < w.length; j++) c1 += wlLines(w[j]).length;
        var bad = ovf() > base0 || c1 > c0 || rowsH() > h0 + 0.5;   // also not taller in total (the gaps narrow the text lines)
        for (j = 0; j < list.length; j++) { list[j][0].removeAttribute('data-wa'); if (bad) list[j][0].classList.remove(list[j][2]); }
        return !bad;
      };
      var only = null;
      for (var pass = 0; pass < 3 && !wlBlock; pass++) {
        var add = [];
        for (i = 0; i < cs.length; i++) if (!cs[i][0].classList.contains(cs[i][2]) && wlLines(cs[i][0]).length > 1) add.push(cs[i]);
        if (!add.length) break;
        // all gaps at once; if that does not fit, only the Location gaps, then only the Name gaps
        var tries = only ? [only] : [null, 'wcl', 'wcn'], done = false;
        for (var t = 0; t < tries.length && !done; t++) {
          var sub = tries[t] ? add.filter(function(x){ return x[2] === tries[t]; }) : add;
          if (!sub.length) continue;
          if (tryAdd(sub)) { done = true; only = tries[t]; }
        }
        if (!done) { wlBlock = true; break; }
      }
    }
    // a gap on a cell that now fits on one line (the columns shifted) is taken off again, so one-line rows stay as they were
    var drop = [];
    for (i = 0; i < cs.length; i++) if (cs[i][0].classList.contains(cs[i][2]) && wlLines(cs[i][0]).length < 2) drop.push(cs[i]);
    for (i = 0; i < drop.length; i++) drop[i][0].classList.remove(drop[i][2]);
    var keys = [];
    for (i = 0; i < cs.length; i++) {
      var want = (mob || !cs[i][0].classList.contains(cs[i][2])) ? [] : wlLines(cs[i][0]).slice(1);
      keys.push(want);
    }
    for (i = 0; i < cs.length; i++) {
      td = cs[i][0];
      var key = keys[i].map(function(a){ return a[0] + ',' + a[1]; }).join(';');
      if ((td.getAttribute('data-wl') || '') === key) continue;
      var old = td.querySelectorAll('.wl');
      for (j = 0; j < old.length; j++) td.removeChild(old[j]);
      for (j = 0; j < keys[i].length; j++) {
        var sp = document.createElement('span');
        sp.className = 'wl'; sp.setAttribute('data-l', cs[i][1]); sp.setAttribute('aria-hidden', 'true');
        sp.style.top = keys[i][j][0] + 'px'; sp.style.lineHeight = keys[i][j][1] + 'px';
        td.appendChild(sp);
      }
      if (key) td.setAttribute('data-wl', key); else td.removeAttribute('data-wl');
    }
  } catch (e) {}
}
// 1.7.20-rc2: the panel's top bar is as wide as the panel's cards: the width of the panel's own scroll bar (Windows draws a wide one) is taken off its right side
function syncBar(){ try { ['nscroll', 'hscroll'].forEach(function (id) { var e = $(id); if (e && !e.__sh) { e.__sh = 1; e.addEventListener('scroll', function () { e.classList.toggle('sc', e.scrollTop > 0); }, { passive: true }); } }); } catch (e) {} try { var ns = $('nscroll'); if (ns) { var sw = ns.offsetWidth - ns.clientWidth; if (sw >= 0 && sw < 40) ns.style.setProperty('--sbw', sw + 'px'); } } catch (e) {} try { var f = $('panelf'), pb = $('panelbar'); if (!f || !pb || !f.contentDocument || !f.contentDocument.documentElement) return; if (!f.contentDocument.getElementById('cl-panel-css') && !f.contentDocument.documentElement.hasAttribute('data-cl-sbok')) return; /* 1.8: not measured while the panel still has its plain look (its own page scroll bar then made the whole panel jump 15 px right and back on every reload) */ var sb = Math.max(0, f.clientWidth - f.contentDocument.documentElement.clientWidth); if (window.matchMedia && window.matchMedia('(max-width:700px)').matches) sb = 0; var v = sb + 'px'; if (pb.style.marginRight !== v) pb.style.marginRight = v; var pn = $('panel'); if (pn) { var nv = sb ? '-' + v : ''; if (pn.style.marginRight !== nv) pn.style.marginRight = nv; var hv = ''; if (getComputedStyle(pn).position === 'sticky') { var tp = Math.max(16, pn.getBoundingClientRect().top); hv = Math.max(420, window.innerHeight - tp - 16) + 'px'; } if (pn.style.height !== hv) pn.style.height = hv; } } catch (e) {} }
window.addEventListener('resize', syncBar); window.addEventListener('scroll', syncBar, {passive: true}); setInterval(syncBar, 1500); (function(){ var f = document.getElementById('panelf'); if (f) f.addEventListener('load', function(){ syncBar(); setTimeout(syncBar, 600); }); })();
var wlTimer = 0;
window.addEventListener('resize', function(){ if (wlTimer) return; wlTimer = setTimeout(function(){ wlTimer = 0; if (!document.hidden) relabel(true); }, 150); });
if (document.fonts && document.fonts.ready) document.fonts.ready.then(function(){ if (!document.hidden) relabel(true); });
function tick(){
  if (!data) return;
  var nowT = data.now + (Date.now() - data.fetched)/1000;
  var els = document.querySelectorAll('[data-start]');
  for (var i = 0; i < els.length; i++) {
    els[i].textContent = dur(nowT - Number(els[i].getAttribute('data-start')));
  }
}
var kt = {}, kfeed = 0, tk = {}, mk = {}, whoBusy = 0;
// 1.7.35: the box shows the node's own switch; a click in another browser is picked up here
function setWho(v){ if (typeof v !== 'boolean' || whoBusy) return; BEHIND = v; var b = $('behindBox'); if (b) b.checked = v; }
// only with Full control on can the box be changed
function setCanWho(v){ var b = $('behindBox'); if (typeof v !== 'boolean' || !b) return; b.disabled = !v; b.parentNode.title = v ? '' : 'Turn on Full control to change this'; }
// 1.7.19: while the panel feeds the list, names that are not plain numbers (an app client such as K4JLB) still come from the node's own keyed list: the panel's list only knows numbered links
// 1.7.27-rc3: a link whose row is in the panel's table (clAll, filled by the panel's hook below, letter names too) is switched on and off by that row alone, so the red follows the right side at the same moment
function inPanel(k){ return !!(window.clAll && window.clAll.indexOf(k) >= 0); }
function noteKeyed(a){ var fresh = Date.now() - kfeed < 1500, t = Date.now(); for (var j = 0; j < a.length; j++) if (!fresh || (!/^[0-9]+$/.test(a[j]) && !inPanel(a[j]))) kt[a[j]] = t; }
// while the node-connect panel is loaded it reports who is keyed, live; the page then follows that exactly (on and off together) instead of its own slower check
function panelKeyed(a){ var t = Date.now(), old = kt; kfeed = t; kt = {}; for (var k in old) if (!/^[0-9]+$/.test(k) && t - old[k] < 2200 && !inPanel(k)) kt[k] = old[k]; for (var j = 0; j < a.length; j++) kt[a[j]] = t; applyKeyed(); }
var pq = {}, pqL = {}, pqAt = 0, pqRX = false;   // (pqL: when it was last keyed; kept lit half a second longer, so a choppy signal does not blink) 1.7.35: what the last quick check said (station -> keyed now?) and when: it knows a key-up about half a second before the panel reports it
function quickKeyed(a){ for (var g in pq) pq[g] = 0; for (var j = 0; j < a.length; j++) if (/^[0-9]+$/.test(a[j])) { pq[a[j]] = 1; pqL[a[j]] = Date.now(); } pqRX = a.indexOf('RX') >= 0; pqAt = Date.now(); }
function ktime(n, t){ if (t - pqAt >= 700 || pq[n] === undefined) return kt[n]; return pq[n] || t - (pqL[n] || 0) < 500 ? pqAt : pqRX ? kt[n] : undefined; }   // RX: this node's own radio talks, then the panel lights every linked station
function applyKeyed(){ var t = Date.now(); var rows = document.querySelectorAll('#nowBody tr[data-node]'); var named = {}; rows.forEach(function(x){ var w = tk[x.getAttribute('data-node')], v = (x.getAttribute('data-via') || '').match(/^via (\S+)/); if (v && w !== undefined && t - w < 2200) named[v[1]] = 1; }); for (var i = 0; i < rows.length; i++) { var s = ktime(rows[i].getAttribute('data-node'), t); var m = (rows[i].getAttribute('data-via') || '').match(/^via (\S+)/); var d = m ? ktime(m[1], t) : undefined; var live = d !== undefined && t - d < 2200; var w = tk[rows[i].getAttribute('data-node')]; var on = (s !== undefined && t - s < 2200) || (BEHIND && live && w !== undefined && t - w < 2200); rows[i].classList.toggle('keyed', on); rows[i].classList.toggle('talker', !!(on && BEHIND && live && w !== undefined && t - w < 2200)); var q = mk[rows[i].getAttribute('data-node')]; rows[i].classList.toggle('maybe', BEHIND && !on && live && q !== undefined && t - q < 2200); rows[i].classList.toggle('behind', false); } topKeyed(rows); }
// 1.7.35: the keyed rows again, beside the "Connected now" heading (red = the link that is coming in first, then orange = who is keying behind it)
var nkSig = '';
function topKeyed(rows){
  var box = document.getElementById('nowKeyed'); if (!box) return;
  var red = [], org = [], sig = '';
  for (var i = 0; i < rows.length; i++) {
    var r = rows[i]; if (!r.classList.contains('keyed') && !r.classList.contains('maybe')) continue;
    var c = r.cells, dn0 = r.getAttribute('data-node'), dnm = r.getAttribute('data-num'), parts = [/^3[0-9]{6}$/.test(dn0) ? (dnm === 'EchoLink' ? 'EchoLink' : (dnm || dn0.substring(1)) + '\u2060-E') : dn0];   // 1.9.6: an EchoLink station reads here exactly as in the list (912367-E, not 3912367); display only, data-node and what the keyed marks use are untouched
    for (var k = 1; k < 3; k++) { var x = c[k] ? c[k].textContent.trim() : ''; if (x && x !== parts[0] && x !== parts[parts.length - 1]) parts.push(x); }
    var o = r.classList.contains('talker') || r.classList.contains('maybe');
    var t = parts.map(function(p, n){ return (n === 2 ? '\u00a0' : '') + p; }).join(' \u00a0');
    var nd = 'via ' + r.getAttribute('data-node'); var hub = o || Array.prototype.some.call(rows, function(x){ var v = x.getAttribute('data-via') || ''; return v === nd || v.indexOf(nd + ' ') === 0; }); (o ? org : red).push(hub ? t : [t]); sig += (o ? 'o' : hub ? 'r' : 's') + t + '|';
  }
  if (sig === nkSig && box.childNodes.length === red.length + org.length) return;
  nkSig = sig; box.textContent = '';
  red.concat(org).forEach(function(e, n){ var s = document.createElement('span'), solo = Array.isArray(e), t = solo ? e[0] : e; if (n >= red.length) s.className = 'talker'; else if (solo) s.className = 'solo'; t.split('\u2060-H').forEach(function(p, i){ if (i) { var h = document.createElement('i'); h.className = 'hvm'; h.textContent = '-H'; s.appendChild(h); } s.appendChild(document.createTextNode(p)); }); s.title = t; box.appendChild(s); });
}
(function(){ function th(){ var t = document.getElementById('top'); if (t) document.documentElement.style.setProperty('--toph', (t.offsetTop + t.offsetHeight + 16) + 'px'); } th(); window.addEventListener('resize', th); setInterval(th, 3000); })();
// 1.9.6-rc2: while the Connected now table is wider than its column, its box gets a sideways scroll bar (class hov) so no column is cut off; the class is taken off before measuring, so it is set only while the table really does not fit
(function(){ var box = document.getElementById('nscroll'), nb = document.getElementById('nowBody'); if (!box || !nb) return; var busy = false, tm = 0;
  function chk(){ if (busy) return; busy = true; var had = box.classList.contains('hov'); box.classList.remove('hov'); var over = box.scrollWidth > box.clientWidth + 1; if (over) box.classList.add('hov'); else if (had) { /* fits again: stays off */ } busy = false; }
  function later(){ clearTimeout(tm); tm = setTimeout(chk, 150); }
  try { new MutationObserver(later).observe(nb, {childList: true, subtree: true}); } catch (e) {} window.addEventListener('resize', later); setInterval(chk, 5000); chk(); })();
// 1.7.35 (PC): Connected now and Last 24 hours each grow with the page up to 50 lines; past 50 a list stops growing and scrolls inside its own box
(function(){ var MAX = 50; [['nowBody','nscroll'],['histBody','hscroll']].forEach(function(p){ var b = document.getElementById(p[0]), box = document.getElementById(p[1]); if (!b || !box) return; function cap(){ var rows = Array.prototype.filter.call(b.rows, function(r){ return r.offsetHeight > 0; }), h = ''; if (false && rows.length > MAX) h = Math.ceil(rows[MAX].getBoundingClientRect().top - box.getBoundingClientRect().top + box.scrollTop) + 'px'; if (box.style.maxHeight !== h) { box.style.maxHeight = h; box.style.overflowY = h ? 'auto' : ''; } } new MutationObserver(cap).observe(b, {childList: true, subtree: true, attributes: true}); window.addEventListener('resize', cap); cap(); }); })();
// most reconnects of each station inside any 30 seconds of the last 24 hours (a reconnect = a visit that began after an earlier one of that station had ended)
function rcBursts(all, nowT){ var by = {}, out = {}; all.forEach(function(s){ (by[String(s.node)] = by[String(s.node)] || []).push(s); }); Object.keys(by).forEach(function(k){ var ends = by[k].filter(function(s){ return s.end !== null; }).map(function(s){ return s.end; }); if (!ends.length) return; var first = Math.min.apply(null, ends); var t = by[k].filter(function(s){ return s.start && s.start >= first && s.start > nowT - 86400; }).map(function(s){ return s.start; }).sort(function(a, b){ return a - b; }); for (var i = 0, j = 0; i < t.length; i++) { while (t[i] - t[j] > 30) j++; out[k] = Math.max(out[k] || 0, i - j + 1); } }); return out; }
var pkAt = 0;
function pollKeyed(){ if (Date.now() - pkAt < 3000) return; var me = pkAt = Date.now(); fetch('?keyed=1', {cache:'no-store'}).then(function(r){ return r.json(); }).then(function(j){ if (data) { data.keyed = j.keyed; data.kat = Date.now(); } if (Date.now() - kfeed >= 1500) kt = {}; else for (var g in kt) if (!/^[0-9]+$/.test(g) && !inPanel(g) && (j.keyed || []).indexOf(g) < 0) delete kt[g]; noteKeyed(j.keyed || []); quickKeyed(j.keyed || []); setWho(j.who); tk = {}; (j.talker || []).forEach(function(n){ tk[n] = Date.now(); }); mk = {}; (j.maybe || []).forEach(function(n){ mk[n] = Date.now(); }); applyKeyed(); }).catch(function(){}).then(function(){ if (pkAt === me) pkAt = 0; }); }
// the extra keyed check is needed unless the panel is reporting who is keyed; while the panel shows this node's own transmitter keyed it is still needed (the panel then reads RX from it)
// 1.7.27-rc2: while the panel feed is fresh (it names the stations by number live) the extra check of ?keyed=1 only matters for links named with letters (app clients),
// so it runs every other round (every 500 ms instead of 250 ms). TO SWITCH THIS OFF: change KEYED_HALF to 0 (see STEPS: one sed command), the page then asks every 250 ms as before.
var KEYED_HALF = 1, kHalfN = 0;
function keyedNeeded(){ if (!KEYED_HALF || BEHIND || (BEHIND && data && data.keyed && data.keyed.length) || Date.now() - kfeed >= 1500 || Object.keys(kt).length) { kHalfN = 0; return true; } kHalfN ^= 1; return kHalfN === 1; }
// "Node isn't answering": the page could not reach the node for at least 4 seconds (two or more failed tries, or no answer within 10 seconds),
// or the node's web page answered but its status service (the live list) has not been updated for more than 30 seconds
var fails = 0, firstFail = 0, lastOk = 0;
// 1.7.1: the page sends back the short mark (v) of the last full answer it got; when nothing but the clock changed the node answers only
// {"same":1, now, liveAge} and the page uses its saved copy of that last answer (lastTxt), so the same list is not sent again every 3 seconds
var lastTxt = '', lastV = '';
function setStatus(t, bad){ var e = $('status'); e.textContent = t; e.classList.toggle('warn', !!bad); e.classList.toggle('lv', /^Live/.test(t)); }
function poll(){
  var ac = typeof AbortController === 'function' ? new AbortController() : null;
  var to = ac ? setTimeout(function(){ ac.abort(); }, 10000) : 0;
  var o = {cache:'no-store'}; if (ac) o.signal = ac.signal;
  fetch('?json=1' + (lastV ? '&v=' + encodeURIComponent(lastV) : ''), o)
    .then(function(r){ return r.text(); })
    .then(function(t){
      clearTimeout(to);
      var j = JSON.parse(t);
      if (j && j.same === 1) {
        if (!lastTxt || j.v !== lastV) { lastTxt = ''; lastV = ''; throw new Error('no saved answer'); }
        var sm = j; j = JSON.parse(lastTxt); j.now = sm.now; j.liveAge = sm.liveAge;
      } else { lastTxt = t; lastV = (j && typeof j.v === 'string') ? j.v : ''; }
      j.fetched = Date.now(); j.kat = j.fetched;
      noteKeyed(j.keyed || []); setWho(j.who); setCanWho(j.canWho);
      data = j;
      setVer(j.newer);
      var sig = JSON.stringify(j.sessions);
      if (sig !== lastSig) { lastSig = sig; buildTables(); }
      applyKeyed();
      tick();
      relabel();
      fails = 0; firstFail = 0; lastOk = Date.now();
      var la = j.liveAge;
      // 1.7.1: the built-in panel's service, when it knows why Asterisk is not answering, gives its own words (astErr)
      var ae = (typeof j.astErr === 'string' && j.astErr) ? ' The panel service says: ' + j.astErr.replace(/\.*$/, '') + '.' : '';
      if (la === null) setStatus("Node isn't answering: the node's web page is up but its status service has not written a status yet (it may be starting up, or Asterisk may be stopped)." + ae + " Checking again...", true);
      else if (typeof la === 'number' && la > 30) setStatus("Node isn't answering: the node's web page is up but its status service has not updated for " + dur(la) + " (Asterisk may be restarting or stopped)." + ae + " Checking again...", true);
      else setStatus('Live - last update ' + new Date().toLocaleTimeString(), false);
    })
    .catch(function(){
      clearTimeout(to);
      fails++; if (!firstFail) firstFail = Date.now();
      if (fails >= 2 && Date.now() - firstFail >= 4000) setStatus("Node isn't answering: the page could not reach the node" + (lastOk ? ' since ' + new Date(lastOk).toLocaleTimeString() : '') + '. Retrying...', true);
      else setStatus('Update failed - retrying...', false);
    });
}
(function(){ var b = $('behindBox'); b.checked = BEHIND; b.addEventListener('change', function(){ var v = b.checked; whoBusy++; BEHIND = v; applyKeyed(); fetch('?who=' + (v ? 1 : 0), {method:'POST', cache:'no-store', headers:{'X-CL-Who':'1'}}).then(function(r){ return r.json(); }).then(function(j){ if (!j.ok) throw 0; }).catch(function(){ BEHIND = !v; b.checked = !v; applyKeyed(); }).then(function(){ whoBusy--; }); }); })();
(function(){
  var r = $('panelReload'), f = $('panelf');
  if (r && f) r.addEventListener('click', function(){ f.classList.add('cl-hold'); f.src = f.getAttribute('src'); });
  if (!f) return;
  function esc(t){ return t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); }
  var rx = PANELWORDS.map(function(w){ return [new RegExp(esc(w[0]), 'gi'), w[1]]; });
  function swap(d){
    if (!rx.length || !d.body) return;
    var wk = d.createTreeWalker(d.body, 4, null), n, i, v;
    while ((n = wk.nextNode())) { v = n.nodeValue; for (i = 0; i < rx.length; i++) v = v.replace(rx[i][0], rx[i][1]); if (v !== n.nodeValue) n.nodeValue = v; }
    var t = d.title; for (i = 0; i < rx.length; i++) t = t.replace(rx[i][0], rx[i][1]); if (t !== d.title) d.title = t;
  }
  var pfn = null;
  if (PANELJS) { try { pfn = new Function('doc', 'data', PANELJS); } catch (e) {} }
  function extra(d){ if (pfn) { try { pfn(d, data); } catch (e) {} } }
  function strip(d){
    var i, j, el, list, at;
    for (i = 0; i < PANELREMOVE.length; i++) {
      try { list = d.querySelectorAll(PANELREMOVE[i]); } catch (e) { continue; }
      for (j = 0; j < list.length; j++) {
        el = list[j];
        if (el.tagName === 'INPUT' && el.type === 'checkbox') { el.checked = false; el.type = 'hidden'; el.setAttribute('data-cl-off', '1'); }
        else if (el.parentNode && !el.getAttribute('data-cl-off')) el.parentNode.removeChild(el);
      }
    }
    list = d.querySelectorAll('[data-cl-off]');
    for (j = 0; j < list.length; j++) {
      el = list[j]; el.checked = false;
      for (i = 0; i < el.attributes.length; i++) { at = el.attributes[i]; if (at.value === 'true') el.setAttribute(at.name, 'false'); }
    }
  }
  // 1.7.27: link quality dots (green / orange / red / gray). The dots sit in front of the node numbers of the connection table in the panel and
  // beside the node number in the title. A click on a dot opens a small box with the details; a click anywhere else closes it. Left-hand tables are not touched.
  var LQCOL = {i: '#4aa8ff', g: '#2fbf71', o: '#ff9f1c', r: '#ff4d4d', n: '#6b7280'}, LQCOLD = {i: '#1f6fc4', g: '#15894a', o: '#c96d00', r: '#d12525', n: '#8a93a3'};
  var LQWORD = {g: 'good', o: 'shaky', r: 'bad', n: 'no data'};
  var lqOpen = null;   // {doc, key}
  function lqCss(x){
    if (x.getElementById('cl-lq-css')) return;
    var s = x.createElement('style'); s.id = 'cl-lq-css';
    s.textContent = 'td:has(>.lqd){white-space:nowrap}#cl-lq-title{width:12px;height:12px;margin:0 8px 2px 0}.lqd{display:inline-block;width:9px;height:9px;border-radius:50%;margin:0 6px 1px 0;vertical-align:middle;cursor:pointer;background:' + LQCOL.n + ';flex:none}' +
      '.lqd.i{background:' + LQCOL.i + '}.lqd.g{background:' + LQCOL.g + '}.lqd.o{background:' + LQCOL.o + '}.lqd.r{background:' + LQCOL.r + '}.lqd.n{background:' + LQCOL.n + '}' +
      'html[data-cl-day] .lqd.i,body.day .lqd.i{background:' + LQCOLD.i + '}html[data-cl-day] .lqd.g,body.day .lqd.g{background:' + LQCOLD.g + '}html[data-cl-day] .lqd.o,body.day .lqd.o{background:' + LQCOLD.o + '}html[data-cl-day] .lqd.r,body.day .lqd.r{background:' + LQCOLD.r + '}html[data-cl-day] .lqd.n,body.day .lqd.n{background:' + LQCOLD.n + '}' +
      '#cl-lq-pop{position:absolute;z-index:99999;width:300px;max-width:calc(100vw - 8px);box-sizing:border-box;padding:10px 12px;border-radius:8px;border:1px solid #3a4560;background:#1a2233;color:#e8ecf4;font:13px/1.35 "Segoe UI",Arial,sans-serif;text-align:left;text-indent:0;white-space:normal;box-shadow:0 6px 20px rgba(0,0,0,.55)}' +
      '#cl-lq-pop.day{background:#fff;color:#1b1b1b;border-color:#b8c0cc;box-shadow:0 6px 20px rgba(0,0,0,.25)}' +
      '#cl-lq-pop b.t{display:block;font-size:14px;margin-bottom:5px}#cl-lq-pop .rw{display:flex;justify-content:space-between;gap:10px;padding:1px 0}#cl-lq-pop .rw span:last-child{text-align:right}' +
      '#cl-lq-pop .wy{margin-top:6px;padding-top:5px;border-top:1px solid rgba(128,140,160,.4)}#cl-lq-pop .ft{margin-top:6px;font-size:11.5px;opacity:.7}';
    (x.head || x.documentElement).appendChild(s);
  }
  function lqRec(d, k){
    var q = null; try { q = d.defaultView.clLQ || null; } catch (e) {}
    if (!q) return null;
    if (k === 'own') return {g: q.own || 'n', own: 1, q: q};
    var r = q.links && q.links[k]; return r ? r : null;
  }
  var lqSince = {};
  function lqPaint(x, d){
    var dots = x.querySelectorAll('.lqd');
    for (var i = 0; i < dots.length; i++) {
      var k = dots[i].getAttribute('data-lq'), r = lqRec(d, k); var g = r ? r.g : 'n', wait = false; if (g !== 'n') delete lqSince[k]; else { if (!lqSince[k]) lqSince[k] = Date.now(); if (Date.now() - lqSince[k] < 90000) { g = 'g'; wait = true; } } var want = 'lqd ' + (k === 'own' && g === 'g' ? 'i' : g);   // 1.9.8: this node's own dot is about its internet only, so good is blue there: green / orange is for links
      if (dots[i].className !== want) dots[i].className = want;
      var al = (k === 'own' ? 'This node\'s own internet: ' : 'Link quality: ') + (wait ? 'no reading yet' : LQWORD[g]); if (dots[i].getAttribute('aria-label') !== al) dots[i].setAttribute('aria-label', al);
    }
  }
  function lqRow(p, a, b, col){ var r = p.ownerDocument.createElement('div'); r.className = 'rw'; var s1 = p.ownerDocument.createElement('span'), s2 = p.ownerDocument.createElement('span'); s1.textContent = a; s2.textContent = b; if (col) s2.style.color = col; r.appendChild(s1); r.appendChild(s2); p.appendChild(r); }
  function lqNum(v, u){ return (typeof v === 'number' && v >= 0) ? v + u : '?'; }
  function lqFill(p, d, k){
    var x = p.ownerDocument, r = lqRec(d, k), day = p.className.indexOf('day') >= 0, C = day ? LQCOLD : LQCOL;
    p.textContent = '';
    var t = x.createElement('b'); t.className = 't'; p.appendChild(t);
    if (!r) { t.textContent = 'Link quality: no reading yet'; var w0 = x.createElement('div'); w0.textContent = 'Not checked yet. A dot starts green and goes gray if no reading comes within 90 seconds. The first one takes about 20 seconds.'; p.appendChild(w0); return; }
    var q = r.q || null, ft = x.createElement('div'); ft.className = 'ft';
    if (r.own) {
      t.textContent = 'Your node ' + (window.CL_NODE || '') + ', internet: ' + LQWORD[r.g]; t.style.color = C[r.g === 'g' ? 'i' : r.g];
      var ln = q && q.links ? Object.keys(q.links) : [], bad = 0, nn = 0;
      if (!ln.length) { var w1 = x.createElement('div'); w1.textContent = 'Nothing is linked, so there is nothing to measure.'; p.appendChild(w1); }
      else { var lh = x.createElement('b'); lh.textContent = 'Links (the connection between two nodes)'; p.appendChild(lh); }
      ln.forEach(function (n) { var o = q.links[n]; nn++; if (o.g === 'o' || o.g === 'r') bad++; lqRow(p, n, LQWORD[o.g] + (typeof o.rtt === 'number' && o.rtt >= 0 ? ' (' + o.rtt + ' ms)' : ''), C[o.g]); });
      // 1.7.27-rc3: the node's own internet result (pings from the node to a public server) and the whole node's network traffic
      var nt = q && q.net ? q.net : null, nb = 0;
      var nh = x.createElement('div'); nh.className = 'wy'; var nb0 = x.createElement('b'); nb0.textContent = 'Your own internet'; nh.appendChild(nb0); p.appendChild(nh);
      if (nt && nt.ok && nt.g !== 'n') {
        var NC = C[nt.g === 'g' ? 'i' : nt.g]; nb = (nt.g === 'o' || nt.g === 'r') ? 1 : 0;
        lqRow(p, 'Pings to ' + nt.tgt, LQWORD[nt.g], NC);
        lqRow(p, 'Round trip (average / worst)', lqNum(nt.avg, ' ms') + ' / ' + lqNum(nt.max, ' ms'));
        lqRow(p, 'Spread of the round trip', lqNum(nt.jit, ' ms'));
        lqRow(p, 'Lost pings (last ' + nt.wn + ')', (typeof nt.loss === 'number' ? nt.loss + ' %' : '?'));
        if (nb) { var nw = x.createElement('div'); nw.style.color = NC; nw.textContent = (nt.g === 'r' ? 'Bad' : 'Shaky') + (nt.now && nt.now !== nt.g ? ' because (reasons from when the color was set; the numbers above are the latest reading):' : ' because:'); p.appendChild(nw); ((nt.why || []).length ? nt.why : ['an earlier reading was worse']).forEach(function (t) { var d1 = x.createElement('div'); d1.style.color = NC; d1.textContent = '- ' + t; p.appendChild(d1); }); }
        if (nt.now && nt.now !== nt.g && LQWORD[nt.now]) { var nl = x.createElement('div'); nl.textContent = 'The latest reading is ' + LQWORD[nt.now] + ((nt.nw || []).length && nt.now !== 'g' ? ': ' + nt.nw.join(' ') : '.') + ' The color changes when 3 of the last 5 readings are worse, or the last 3 in a row are all better, than the shown color. A red that came only from nothing answering clears at the first good reading.'; p.appendChild(nl); }
      } else if (nt && nt.ok && nt.g === 'n') { var nn1 = x.createElement('div'); nn1.textContent = ((nt.why || [])[0] || 'Not measured') + '.'; p.appendChild(nn1); }
      else { var nn0 = x.createElement('div'); nn0.textContent = 'Not measured' + (nt && nt.why ? ': ' + nt.why : '') + '.'; p.appendChild(nn0); }
      if (nt && nt.tr) lqRow(p, 'Whole node traffic (' + nt.tr['if'] + ')', 'in ' + Math.round(nt.tr['in'] / 102.4) / 10 + ' KB/s, out ' + Math.round(nt.tr.out / 102.4) / 10 + ' KB/s');
      var wy = x.createElement('div'); wy.className = 'wy';
      // 1.7.28-rc1: the color above is ONLY the node's own internet result; the links keep their own dots
      wy.textContent = !(nt && nt.ok) ? 'Your own internet could not be measured now, so this dot stays gray. Each link has its own dot.' : nt.g === 'n' ? 'Pings are blocked on this network, so your own internet cannot be measured here and this dot stays gray. Each link has its own dot.' : (nb ? 'Your own internet connection looks weak.' : 'Your own internet reads good.') + (bad ? ' ' + bad + (bad === 1 ? ' link reads' : ' links read') + ' weak. That is the connection between the two nodes, so the other node\'s page can show it too. It does not say that either node is bad.' : '');
      p.appendChild(wy); ft.textContent = 'Blue = your own internet is good. Green, orange and red dots are for links. One lost ping in 20 is ignored (2 or 3 lost = shaky, 4 or more = bad). Pings go from this node to a public server (not AllStar); the traffic is the whole node, not only AllStar. A round trip over 800 ms or a spread over 30 ms = shaky. Updated about every 15 seconds.'; p.appendChild(ft); return;
    }
    t.textContent = 'Link ' + (window.CL_NODE || '') + ' - ' + k + ': ' + (String((r.why || [])[0] || '').indexOf('No reading yet') === 0 ? 'no reading yet' : r.g === 'g' && typeof r.ml !== 'number' && typeof r.mr !== 'number' ? 'good so far, lost packets not counted yet' : LQWORD[r.g]); t.style.color = C[r.g];
    if (typeof r.rtt === 'number') {
      // 1.7.34: say what each number is, "not measured" instead of a false 0, and how old the loss and spread numbers are
      var hv = function (h, v, u) { return h ? lqNum(v, u) : 'none yet'; };   // none yet = that side has measured no audio
      var ag = function (h, a) { return !h ? '-' : typeof a !== 'number' ? 'unknown' : a < 60 ? '<1 min' : a < 3600 ? Math.floor(a / 60) + ' min' : 'over 1 h'; };
      lqRow(p, 'Round trip (one ping)', r.fresh ? 'not measured yet (just connected)' : lqNum(r.rtt, ' ms'));
      lqRow(p, 'One-way delay, about', lqNum(r.wl, '') + ' / ' + lqNum(r.wr, ' ms'));
      // 1.9.8: the same number that sets the color (the box said 0 % beside "lost packets 1.6 %")
      var lm = function (h, v) { return !h ? 'none yet' : typeof v === 'number' ? v + ' %' : 'counting'; };
      lqRow(p, 'Lost (we / they receive)', lm(r.hl, r.ml) + ' / ' + lm(r.hr, r.mr));
      lqRow(p, 'Jitter (arrival spread)', hv(r.hl, r.jl, '') + ' / ' + hv(r.hr, r.jr, ' ms'));
      lqRow(p, 'Last audio measured', ag(r.hl, r.al) + ' / ' + ag(r.hr, r.ar));
      lqRow(p, 'Packets received (we / they)', lqNum(r.kl, 'k') + ' / ' + lqNum(r.kr, 'k'));
    }
    if (typeof r.rc === 'number') lqRow(p, 'Reconnected', r.rc + ' since linked, ' + (r.rcr || 0) + ' in 30 min');
    if (r.dir || r.el) lqRow(p, 'Direction / connected for', (r.dir || '?') + ' / ' + (r.el || '?'));
    var wy2 = x.createElement('div'); wy2.className = 'wy';
    // 1.7.28-rc1: every non-green dot says what is wrong in plain words: the number, its limit, which side measured it, what it does to the audio and where the problem likely is
    var cap = LQWORD[r.g].charAt(0).toUpperCase() + LQWORD[r.g].slice(1);
    if (r.g === 'g') wy2.textContent = r.now && r.now !== 'g' ? 'Good.' : ((r.why || [])[0] || 'Good: measured in both directions, and no number is over its limit.');
    else if (r.g === 'n') wy2.textContent = ((r.why || [])[0] || 'no data');
    else { wy2.textContent = cap + (r.now && r.now !== r.g ? ' because (reasons from when the color was set; the numbers above are the latest reading):' : ' because:'); ((r.why || []).length ? r.why : ['an earlier reading was worse']).forEach(function (t) { var d2 = x.createElement('div'); d2.textContent = '- ' + t; wy2.appendChild(d2); }); }
    if (r.now && r.now !== r.g && LQWORD[r.now]) { var d3 = x.createElement('div'); d3.textContent = 'The latest reading is ' + LQWORD[r.now] + ((r.nw || []).length && r.now !== 'g' && r.now !== 'n' ? ': ' + r.nw.join(' ') : '.') + ' Lost packets, spread and reconnects show at once; the color gets better after 3 better readings in a row.'; wy2.appendChild(d3); }
    wy2.style.color = r.g === 'g' || r.g === 'n' ? '' : C[r.g];
    p.appendChild(wy2);
    if (r.g === 'o' || r.g === 'r') { var bt = x.createElement('div'); bt.style.marginTop = '6px'; bt.textContent = 'This is about the connection between the two nodes. It does not say that either node is bad.'; p.appendChild(bt); }
    ft.textContent = 'Shaky: 0.5 % lost (AllStarLink manual: should be zero; counted while somebody talks, at least 40 seconds in the last 10 minutes; Asterisk counts a long gap as only 10 packets, so long drop-outs read low), 100 ms jitter (Cisco; once orange from jitter, a link stays orange until it falls under 85 ms, so it does not flip at the line), over 400 ms one way (ITU), 4 reconnects within 30 seconds. Bad: 5 % lost (ITU). AllStarLink gives no limit for jitter or delay.'; p.appendChild(ft);
  }
  var lqTm = 0, LQ_STAY = 15000;   // 1.7.27-rc3: the box opens when the mouse is on the dot, stays while the mouse is on the dot or in the box, and closes by itself 15 seconds after the mouse leaves both (1.7.32: 15, was 10)
  function lqHover(){ try { return !!(window.matchMedia && window.matchMedia('(hover: hover)').matches); } catch (e) { return false; } }
  function lqStop(){ if (lqTm) { clearTimeout(lqTm); lqTm = 0; } }
  function lqLater(){ lqStop(); if (lqOpen) lqTm = setTimeout(function(){ lqTm = 0; lqClose(); }, LQ_STAY); }
  function lqClose(){ lqStop(); if (lqOpen) { var o = lqOpen.doc.getElementById('cl-lq-pop'); if (o && o.parentNode) o.parentNode.removeChild(o); lqOpen = null; } }
  function lqShow(x, d, dot, hov){
    var k = dot.getAttribute('data-lq'), same = lqOpen && lqOpen.doc === x && lqOpen.key === k;
    if (same && hov) { lqStop(); return; }
    lqClose(); if (same) return;
    var p = x.createElement('div'); p.id = 'cl-lq-pop';
    var dy = (x === document) ? document.body.classList.contains('day') : x.documentElement.hasAttribute('data-cl-day');
    p.className = dy ? 'day' : ''; x.body.appendChild(p);
    lqOpen = {doc: x, key: k, dot: dot, d: d}; lqFill(p, d, k); p._sig = p.className + '|' + JSON.stringify(lqRec(d, k));
    if (!lqHover()) lqLater();   // no mouse (a phone): a tap opens it, a tap elsewhere or 10 seconds closes it
    var vw = x.documentElement.clientWidth || 600, vh = x.documentElement.clientHeight || 400, rc = dot.getBoundingClientRect(), sx = x.defaultView.pageXOffset || 0, sy = x.defaultView.pageYOffset || 0;
    var w = p.offsetWidth, h = p.offsetHeight, l = Math.max(4, Math.min(rc.left, vw - w - 4)), tp = rc.bottom + 6;
    if (tp + h > vh - 4 && rc.top - h - 6 > 4) tp = rc.top - h - 6;
    p.style.left = (l + sx) + 'px'; p.style.top = Math.max(4, tp + sy) + 'px';
  }
  function lqWire(x, d){
    if (x.__clLq) return; x.__clLq = 1;
    x.addEventListener('click', function (e) {
      var t = e.target && e.target.closest ? e.target.closest('.lqd') : null;
      if (t) { e.preventDefault(); e.stopPropagation(); lqShow(x, d, t, lqHover()); return; }
      if (lqOpen && !(e.target.closest && e.target.closest('#cl-lq-pop'))) lqClose();   // 1.7.27-rc3: a click or tap anywhere else closes it, also in the other frame (the panel and the page are two documents)
    }, true);
    x.addEventListener('mouseover', function (e) {
      if (!lqHover() || !e.target || !e.target.closest) return;
      var t = e.target.closest('.lqd'), inb = e.target.closest('#cl-lq-pop');
      if (t) lqShow(x, d, t, true); else if (inb && lqOpen && lqOpen.doc === x) lqStop(); else if (lqOpen && !lqTm) lqLater();   // (the last part: the dot under the mouse was redrawn, so no mouse-out came)
    }, true);
    x.addEventListener('mouseout', function (e) {
      if (!lqHover() || !lqOpen || lqOpen.doc !== x || !e.target || !e.target.closest) return;
      if (!(e.target.closest('.lqd') || e.target.closest('#cl-lq-pop'))) return;
      var to = e.relatedTarget; if (to && to.closest && (to.closest('.lqd') || to.closest('#cl-lq-pop'))) return;
      lqLater();
    }, true);
    // 1.7.32: on a phone a touch, a drag or a scroll inside the box restarts its 15 seconds, so there is time to read all of it
    ['touchstart', 'touchmove', 'scroll', 'click'].forEach(function (nm) { x.addEventListener(nm, function (e) { if (lqOpen && lqOpen.doc === x && !lqHover() && e.target && e.target.closest && e.target.closest('#cl-lq-pop')) lqLater(); }, { capture: true, passive: true }); });
    x.addEventListener('dblclick', function (e) { if (e.target && e.target.closest && e.target.closest('.lqd')) { e.preventDefault(); e.stopPropagation(); } }, true);
    x.addEventListener('keydown', function (e) { if (e.key === 'Escape') lqClose(); else if (e.key === 'Enter' && e.target && e.target.classList && e.target.classList.contains('lqd')) { e.preventDefault(); lqShow(x, d, e.target); } });
  }
  function lqDress(d){
    lqCss(d); lqCss(document); lqWire(d, d); lqWire(document, d);
    window.CL_NODE = window.CL_NODE || '@NODE@';
    var h1 = document.querySelector('.hdr h1');
    if (h1 && !document.getElementById('cl-lq-title')) { var s = document.createElement('span'); s.id = 'cl-lq-title'; s.className = 'lqd i'; s.setAttribute('data-lq', 'own'); s.setAttribute('role', 'button'); s.setAttribute('tabindex', '0'); h1.insertBefore(s, h1.firstChild); }
    lqPaint(d, d); lqPaint(document, d);
    if (lqOpen) { var po = lqOpen.doc.getElementById('cl-lq-pop'); if (po) { var sg = po.className + '|' + JSON.stringify(lqRec(d, lqOpen.key)); if (po._sig !== sg) { po._sig = sg; lqFill(po, d, lqOpen.key); } } }   // 1.7.30-rc1: the box is redrawn only when its content changed (it was redrawn 10 times a second)
  }
  // 1.7.27-rc2: the tidy-up (dress) used to run 10 times a second, also in a hidden tab. Now it runs only (a) when something changed (the panel's page, the
  // page's day / night / theme classes, the window size, the tab coming back to the front) and (b) once a second as a safety net, and never while the tab is hidden.
  // A pass that itself changes something marks the page changed again, so the next pass (100 ms later) finishes the job exactly as before.
  var dDirty = 1, dLast = 0;
  function dMark(){ dDirty = 1; }
  function dTick(){ if (document.hidden) return; var t = Date.now(); if (!dDirty && t - dLast < 1000) return; dDirty = 0; dLast = t; window.__clDressN = (window.__clDressN || 0) + 1; dress(); }
  try { new MutationObserver(dMark).observe(document.body, {attributes: true}); new MutationObserver(dMark).observe(document.documentElement, {attributes: true}); } catch (e) {}
  window.addEventListener('resize', dMark); document.addEventListener('visibilitychange', dMark);
  // rc19: mouse-wheel hand-over. The browser keeps a wheel turn "latched" on the box under the mouse, so when the Favorites box (or the panel inside its frame) reaches its end, the next 4 to 6 wheel
  // clicks did nothing before the page moved on. Here, when the box under the wheel cannot move any further in that direction, the click is passed at once to the next one up (the panel page, then the page).
  // A box that can still move is left to the browser. Wheel clicks sideways or with Ctrl (zoom) are left alone.
  function wcDelta(ev, el){ return ev.deltaMode === 1 ? ev.deltaY * 40 : (ev.deltaMode === 2 ? ev.deltaY * el.clientHeight : ev.deltaY); }
  function wcCan(el, dy){ return dy > 0 ? el.scrollTop + el.clientHeight < el.scrollHeight - 1 : el.scrollTop > 0; }
  // the panel page scrolls in its body when the body has its own overflow (the Quick actions box makes it longer than the frame), else in the page itself: use whichever really scrolls
  function wcRoot(d){
    var b = d.body, se = d.scrollingElement;
    try { if (b && b.scrollHeight > b.clientHeight + 1 && /auto|scroll/.test(d.defaultView.getComputedStyle(b).overflowY)) return b; } catch (e) {}
    return se;
  }
  function wcPass(ev, d, dy){
    var se = wcRoot(d);
    if (se && wcCan(se, dy)) { ev.preventDefault(); se.scrollTop += dy; return; }
    // 1.9.6-rc2: the right side scrolls on its own: at its end (or top) the wheel stops there and the left page does not move. Only a panel that has nothing to scroll at all passes the wheel on to the page.
    ev.preventDefault(); if (!(se && se.scrollHeight > se.clientHeight + 1)) window.scrollBy(0, dy);
  }
  function wcBox(box, d){
    box.addEventListener('wheel', function(ev){
      if (ev.ctrlKey || !ev.deltaY || Math.abs(ev.deltaX) > Math.abs(ev.deltaY) || d.documentElement.hasAttribute('data-cl-ph')) return;
      var dy = wcDelta(ev, box);
      if (box.scrollHeight > box.clientHeight + 1 && wcCan(box, dy)) { ev.__clWc = 1; return; }
      wcPass(ev, d, dy);
    }, { passive: false });
  }
  function wcDoc(d){
    d.addEventListener('wheel', function(ev){
      if (ev.__clWc || ev.defaultPrevented || ev.ctrlKey || !ev.deltaY || Math.abs(ev.deltaX) > Math.abs(ev.deltaY) || d.documentElement.hasAttribute('data-cl-ph')) return;
      var se = wcRoot(d); if (!se) return;
      var dy = wcDelta(ev, se);
      if (wcCan(se, dy)) return;
      ev.preventDefault(); if (!(se.scrollHeight > se.clientHeight + 1)) window.scrollBy(0, dy);   // 1.9.6-rc2: at its end the right side keeps the wheel (see wcPass)
    }, { passive: false });
  }
  function dress(){
    var d; try { d = f.contentDocument; } catch (e) { return; }
    if (!d || !d.head || !d.documentElement) return;
    if (!d.getElementById('cl-panel-css') && PANELCSS) { var st = d.createElement('style'); st.id = 'cl-panel-css'; st.textContent = PANELCSS; d.head.appendChild(st); }
    // 1.7.18: on a phone-sized screen the panel gets data-cl-ph, which switches on its smaller phone layout (panel.css); a PC never sets it
    if (!d.__clRd) { d.__clRd = 1; d.addEventListener('cl-redraw', function () { try { dress(); } catch (e) {} }); }
    try { lqDress(d); } catch (e) {}
    if (!d.__clDo) { d.__clDo = 1; try { new MutationObserver(dMark).observe(d.documentElement, {childList: true, subtree: true, characterData: true, attributes: true}); } catch (e) {} d.defaultView.addEventListener('resize', dMark); }
    var ph = false; try { ph = !!(window.matchMedia && window.matchMedia('(max-width:700px)').matches); } catch (e) {}
    if (d.documentElement.hasAttribute('data-cl-ph') !== ph) { if (ph) d.documentElement.setAttribute('data-cl-ph', '1'); else d.documentElement.removeAttribute('data-cl-ph'); }
    // 1.7.4: the white background of the page (the small icon) also lights up the panel (its CSS has matching html[data-cl-day] rules)
    var dy = document.body.classList.contains('day');
    if (d.documentElement.hasAttribute('data-cl-day') !== dy) { if (dy) d.documentElement.setAttribute('data-cl-day', '1'); else d.documentElement.removeAttribute('data-cl-day'); }
    var cs = document.body.classList.contains('cls');
    if (d.documentElement.hasAttribute('data-cl-cls') !== cs) { if (cs) d.documentElement.setAttribute('data-cl-cls', '1'); else d.documentElement.removeAttribute('data-cl-cls'); }
    // 1.7.20-rc4: the Favorites table sits in its own box (#cl-favscroll) so only that list scrolls (on a PC; a phone keeps its layout, the box is then a plain wrapper); the Quick actions box is kept below the wrapper
    try { var ftw = d.querySelector('table.favs'); if (ftw && ftw.parentNode && ftw.parentNode.id !== 'cl-favscroll') { var fw = d.createElement('div'); fw.id = 'cl-favscroll'; ftw.parentNode.insertBefore(fw, ftw); fw.appendChild(ftw); } var fw2 = d.getElementById('cl-favscroll'), mb2 = d.getElementById('cl-mac'); if (fw2 && !fw2.__sh) { fw2.__sh = 1; fw2.addEventListener('scroll', function () { fw2.classList.toggle('sc', fw2.scrollTop > 0); }, { passive: true }); } if (fw2 && mb2 && mb2.parentNode === fw2) fw2.parentNode.insertBefore(mb2, fw2.nextSibling); if (fw2 && !fw2.__wc) { fw2.__wc = 1; wcBox(fw2, d); } if (!d.__wc) { d.__wc = 1; wcDoc(d); } } catch (e) {}
    // 1.8.1-rc14 (PC): the Favorites list shows up to 25 rows in full with no scroll bar; from the 26th row on, its box stops at the height of the heading plus 25 rows and scrolls. The rest of the panel (Quick actions and so on) sits below it.
    try { var fw3 = d.getElementById('cl-favscroll'); if (fw3 && !ph) { var rws = fw3.querySelectorAll('table.favs tbody tr'), mh = ''; if (rws.length > 25) { var hd3 = fw3.querySelector('thead'), sum3 = hd3 ? hd3.offsetHeight : 0; for (var ri = 0; ri < 25; ri++) sum3 += rws[ri].offsetHeight; mh = (sum3 + 2) + 'px'; } if ((fw3.style.getPropertyValue('--cl-fmax') || '') !== mh) { if (mh) fw3.style.setProperty('--cl-fmax', mh); else fw3.style.removeProperty('--cl-fmax'); } } } catch (e) {}
    // 1.7.21-rc3 (phone): the panel box grows to the panel's own height so the whole Favorites list shows and the page scrolls as one (a PC keeps its fixed box)
    try { if (ph) { var ph_h = Math.ceil(d.body.getBoundingClientRect().height + (parseFloat(d.defaultView.getComputedStyle(d.body).marginTop) || 0) + (parseFloat(d.defaultView.getComputedStyle(d.body).marginBottom) || 0)); if (ph_h > 200 && Math.abs(ph_h - (parseInt(f.style.height, 10) || 0)) > 2) f.style.height = ph_h + 'px'; } else if (f.style.height) f.style.height = ''; } catch (e) {}
    // 1.7.21-rc3 (PC): the Mode column of the connection table is hidden (cells are only marked cl-mc, never changed or removed; the tint logic still reads them)
    try { var gts = d.querySelectorAll('table.grid'); for (var gi = 0; gi < gts.length; gi++) { var ghr = gts[gi].querySelectorAll('thead tr'); ghr = ghr.length ? ghr[ghr.length - 1].cells : []; var gmc = -1; for (var gh = 0; gh < ghr.length; gh++) if (/^mode$/i.test((ghr[gh].textContent || '').trim())) gmc = gh; if (gmc < 0) continue; var grs = gts[gi].querySelectorAll('tr'); for (var gr = 0; gr < grs.length; gr++) { var gc = grs[gr].cells[gmc]; if (!gc || grs[gr].cells.length !== ghr.length) continue; if (gc.classList.contains('cl-mc') === ph) gc.classList.toggle('cl-mc', !ph); } } } catch (e) {}
    // 1.7.25 (PC): the CPU Temp text of the panel is also shown at the right end of the top bar (white at night, dark by day; orange from 135 F, bright red from 170 F)
    try { var ct1 = d.getElementById('cl-temp'), cp1 = document.getElementById('cl-cpu'), tp1 = document.getElementById('top');
      if (ct1 && tp1 && !ph) { if (!cp1) { cp1 = document.createElement('span'); cp1.id = 'cl-cpu'; tp1.appendChild(cp1); }
        var rw1 = ct1.getAttribute('data-raw') || ct1.textContent, tx1 = ct1.textContent; if (cp1.textContent !== tx1) cp1.textContent = tx1;
        var tf1 = rw1.match(/(-?[0-9]+(?:\.[0-9]+)?)\s*\u00b0?\s*F\b/), tc1 = rw1.match(/(-?[0-9]+(?:\.[0-9]+)?)\s*\u00b0?\s*C\b/), tv1 = tf1 ? parseFloat(tf1[1]) : (tc1 ? parseFloat(tc1[1]) * 9 / 5 + 32 : NaN);
        var col1 = tv1 >= 170 ? (dy ? '#e00000' : '#ff2a2a') : (tv1 >= 135 ? (dy ? '#a85400' : '#ff9f1c') : ''), fw1 = tv1 >= 170 ? '700' : (tv1 >= 135 ? '600' : '');
        if ((cp1.style.getPropertyValue('color') || '') !== col1) { if (col1) cp1.style.setProperty('color', col1, 'important'); else cp1.style.removeProperty('color'); }
        if ((cp1.style.getPropertyValue('font-weight') || '') !== fw1) { if (fw1) cp1.style.setProperty('font-weight', fw1, 'important'); else cp1.style.removeProperty('font-weight'); } }
      else if (cp1 && ph) cp1.remove(); } catch (e) {}
    // 1.7.21 (PC): a # Links cell the app tints gets the same small soft blue pill as the node numbers (the tint itself is hidden by CSS; the app's own color is read from the cell's inline style)
    try { var lrs = d.querySelectorAll('table.favs tbody tr'); for (var lri = 0; lri < lrs.length; lri++) { var lcc = lrs[lri].cells[6]; if (!lcc) continue; var lbg = lcc.style.backgroundColor || '', lm = lbg.match(/rgba?\(([^)]+)\)/), lon = false; if (lm) { var lp = lm[1].split(/[ ,\/]+/).map(Number); lon = (lp.length > 3 ? lp[3] : 1) > 0.05; } if (lcc.classList.contains('cl-lkb') !== lon) lcc.classList.toggle('cl-lkb', lon); if (lon) { var lw = String((lcc.textContent || '').trim().length || 1); if (lcc.style.getPropertyValue('--clw') !== lw) lcc.style.setProperty('--clw', lw); } } } catch (e) {}
    // 1.7.21 (PC): the "N nodes linked (x direct, y adjacent)" line is shown at the top of the panel, beside the Full control pill, and hidden in the table
    try { var lkc = null, lkt = d.querySelectorAll('table.grid td[colspan="6"]'); for (var lki = 0; lki < lkt.length; lki++) if (/^\d+ nodes? linked \(/.test(lkt[lki].textContent)) lkc = lkt[lki];
      if (lkc && lkc.parentNode.className.indexOf('cl-lk') < 0) lkc.parentNode.className = (lkc.parentNode.className + ' cl-lk').trim();
      // 1.7.24 (PC): the text goes into the heading row of the node table, between "Node Info" and "Received", starting where the description text starts
      try { var lkh = d.querySelector('table.grid thead tr:last-child th:nth-child(2)'), lkrh = d.querySelector('table.grid thead tr:last-child th:nth-child(3)'), lkw = d.querySelector('.twrap');
        if (lkh && lkw && !d.documentElement.hasAttribute('data-cl-ph')) {
          var lkt = lkw.querySelector(':scope > .cl-lkt'); if (!lkt) { lkt = d.createElement('span'); lkt.className = 'cl-lkt'; lkw.appendChild(lkt); }   // kept OUTSIDE the table, so the table's own headings and rows are never changed
          var lkx = lkc ? lkc.textContent : ''; if (lkt.textContent !== lkx) lkt.textContent = lkx;
          var lkl = null, lkcs = d.querySelectorAll('table.grid tbody tr:not(.cl-lk) td:nth-child(2)');
          for (var lkn = 0; lkn < lkcs.length && lkl === null; lkn++) {
            var lkta = lkcs[lkn].querySelector('a.cl-qrz'), lktn = null, lkix = 0;
            if (lkta && lkta.nextSibling && lkta.nextSibling.nodeType === 3) { lktn = lkta.nextSibling; lkix = lktn.data.search(/\S/); }
            // 1.7.25: only a row with a callsign link is used (its callsign slot has a fixed width), and the start is measured from the slot, not from the text, so keying / un-keying (a row that changes its text, a longer callsign) never moves it
            if (lktn && lkix >= 0 && lkix < lktn.data.length) { var lkrg = d.createRange(); lkrg.setStart(lktn, lkix); lkrg.setEnd(lktn, lkix + 1); var lkq = lkrg.getBoundingClientRect(); if (lkq && lkq.width > 0) { var lkr0 = lkta.getBoundingClientRect(), lkp0 = parseFloat(d.defaultView.getComputedStyle(lkcs[lkn]).paddingLeft) || 0; lkl = lkcs[lkn].getBoundingClientRect().left + lkp0 + Math.max(0, lkq.left - lkr0.right); } }
          }
          var lhb = lkh.getBoundingClientRect(), lwb = lkw.getBoundingClientRect(); if (lkl !== null) lkt.__off0 = lkl - lwb.left; else lkl = lkt.__off0 != null ? lkt.__off0 + lwb.left : lhb.left + 90;   // 1.7.25: with no callsign row at the moment, the last position is kept
          var lkoff = Math.max(Math.round(lkl - lwb.left), Math.round(lhb.left - lwb.left) + 70), lkmax = lkrh ? Math.max(Math.round(lkrh.getBoundingClientRect().left - lwb.left - lkoff - 8), 0) : 240, lktop = Math.round(lhb.top - lwb.top), lkht = Math.round(lhb.height);
          if (lkt.style.left !== lkoff + 'px') lkt.style.left = lkoff + 'px'; if (lkt.style.maxWidth !== lkmax + 'px') lkt.style.maxWidth = lkmax + 'px'; if (lkt.style.top !== lktop + 'px') lkt.style.top = lktop + 'px'; if (lkt.style.height !== lkht + 'px') lkt.style.height = lkht + 'px';
        } } catch (e) {} } catch (e) {}
    if (rx.length || PANELREMOVE.length || pfn) { swap(d); strip(d); extra(d); if (!d.documentElement.getAttribute('data-cl-w')) { d.documentElement.setAttribute('data-cl-w', '1'); try { new MutationObserver(function(){ swap(d); strip(d); extra(d); }).observe(d.documentElement, {childList:true, subtree:true, characterData:true}); } catch (e) {} } }
  }
  function reveal(){ f.classList.remove('cl-hold'); }
  setTimeout(reveal, 3000);   // never stays hidden, whatever happens
  if (PANELCSS || rx.length || PANELREMOVE.length || pfn) { setInterval(dTick, 100); f.addEventListener('load', function(){ dMark(); dress(); setTimeout(reveal, 250); }); } else reveal();
})();
// 1.7.4: the small icon beside the outline choice switches the page (and the panel) between a black and a white background; each browser remembers its choice
(function(){
  var b = $('dayBtn'); if (!b) return;
  b.setAttribute('aria-pressed', document.body.classList.contains('day') ? 'true' : 'false');
  b.addEventListener('click', function(){
    var on = !document.body.classList.contains('day');
    document.body.classList.toggle('day', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
    try { localStorage.setItem('cl-day', on ? '1' : '0'); } catch (e) {}
  });
})();
// 1.7.21: the Classic button (beside the day / night icon) switches between the new look and the 1.7.19 look (colors and scrolling only); each browser remembers its choice
(function(){
  var b = $('clsBtn'); if (!b) return;
  b.setAttribute('aria-pressed', document.body.classList.contains('cls') ? 'true' : 'false');
  b.addEventListener('click', function(){
    var on = !document.body.classList.contains('cls');
    document.body.classList.toggle('cls', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
    try { localStorage.setItem('cl-cls', on ? '1' : '0'); } catch (e) {}
    try { window.dispatchEvent(new Event('resize')); } catch (e) {}
  });
})();
// 1.7.16: search box beside Clear history: type part of a node number or call sign and only the matching rows of "Last 24 hours" stay
// visible (rows are only hidden, never changed; empty box = nothing hidden). Re-applied each time the list is redrawn.
(function(){
  var inp = $('hsrch'), hb = $('histBody');
  if (!inp || !hb) return;
  var busy = false;
  function apply(){
    if (busy) return; busy = true;
    var t = inp.value.trim().toLowerCase(), t2 = /^3[0-9]{6}$/.test(t) ? t.slice(1) : '', rows = hb.rows, i, r, c, m;
    for (i = 0; i < rows.length; i++) {
      r = rows[i];
      if (!t) { if (r.hidden) r.hidden = false; continue; }
      if (r.cells.length < 5) { r.hidden = false; continue; }
      c = (r.cells[3].textContent + ' ' + r.cells[4].textContent).replace(/\u2060/g, '').toLowerCase();
      m = c.indexOf(t) !== -1 || (t2 !== '' && c.indexOf(t2) !== -1);   // an EchoLink node is shown without its leading 3
      if (r.hidden === m) r.hidden = !m;
    }
    busy = false;
  }
  inp.addEventListener('input', apply);
  try { new MutationObserver(apply).observe(hb, { childList: true }); } catch (e) {}
})();
// 1.7.18: phone layout helper (only acts on screens up to 700 px wide; on a PC it changes nothing): a row with no call sign is marked so the style shows its
// node number instead, "Last 24 hours" is cut to its latest 10 rows with a "Show all" button (not while the search box is in use).
(function(){
  if (!window.matchMedia) return;
  var mq = window.matchMedia('(max-width:700px)'), nb = $('nowBody'), hb = $('histBody'), btn = $('histMore'), inp = $('hsrch'), all = false;
  if (!nb || !hb) return;
  function marks(tb, ci, on){
    var rows = tb.rows, i, r, t, w;
    for (i = 0; i < rows.length; i++) {
      r = rows[i]; w = false;
      if (on && r.cells.length > ci) { t = r.cells[ci].textContent.replace(/\s+/g, ''); w = (t === '' || t === '-'); }
      if (r.classList.contains('nocall') !== w) r.classList.toggle('nocall', w);
    }
  }
  function upd(){
    var on = mq.matches, n = 0, i, rows = hb.rows, q = inp ? inp.value.trim() : '';
    marks(nb, 1, on); marks(hb, 4, on);
    for (i = 0; i < rows.length; i++) if (rows[i].cells.length >= 5) n++;
    var cap = on && !all && q === '' && n > 10;
    if (hb.classList.contains('cap') !== cap) hb.classList.toggle('cap', cap);
    if (btn) {
      var show = on && q === '' && n > 10, tx = all ? 'Show only the latest 10' : 'Show all ' + n + ' (showing 10)';
      if (btn.hidden === show) btn.hidden = !show;
      if (btn.textContent !== tx) btn.textContent = tx;
    }
  }
  if (btn) btn.addEventListener('click', function(){ all = !all; upd(); });
  if (inp) inp.addEventListener('input', upd);
  try { new MutationObserver(upd).observe(nb, { childList: true }); new MutationObserver(upd).observe(hb, { childList: true }); } catch (e) {}
  try { mq.addEventListener('change', upd); } catch (e) { try { mq.addListener(upd); } catch (e2) {} }
  upd();
})();
// 1.7.4: Clear history (top of "Last 24 hours"). Shown only while the switch says Full control is on (the node checks that again). 1.7.21: one button that clears everything; "Are you sure?" comes first. Nodes connected right now are not changed.
(function(){
  var box = $('clrBox'), ask = $('clrAsk'), sure = $('clrSure'), inp = $('clrIn'), q = $('clrQ'), msg = $('clrMsg'), pend = [], busy = false, tm = 0;
  if (!box || !ask || !sure || !inp || !q || !msg) return;
  function say(t){ msg.textContent = t || ''; clearTimeout(tm); if (t) tm = setTimeout(function(){ msg.textContent = ''; }, 10000); }
  function back(){ sure.hidden = true; ask.hidden = false; pend = []; }
  window.clSyncClr = function(){ var on = window.clFullOn === true; box.hidden = !on; if (!on) { back(); say(''); } };
  window.clSyncClr();
  // 1.7.24: the box takes All or one node NUMBER (Enter works too). A callsign is refused: one person can be on several nodes, so it could clear too much.
  function start(){
    if (busy) return;
    var v = inp.value.trim();
    if (!v) { say('Type All, or a node number.'); return; }
    var nodes, what;
    // 1.8: type what the Node column shows: 306894-E or just 306894 (an EchoLink station, logged as 3306894), 3306894, a web name like KV4NI-W or KV4NI, or any node number.
    // Only exact matches with a name or number that is really in the Node column of the list below are cleared (a callsign from the Callsign column alone is still refused).
    if (v.toLowerCase() === 'all') { nodes = ['All']; what = 'the whole 24-hour history'; }
    else {
      var toks = {}, shown = {}, cells = document.querySelectorAll('#histBody tr td:nth-child(4)');
      Array.prototype.forEach.call(cells, function(c){
        var t = (c.textContent || '').replace(/[\u2060\s]/g, ''), mm = t.match(/^(.+?)-([EW])$/);
        var tok = mm ? (mm[2] === 'E' ? '3' + mm[1] : mm[1]) : t;
        var ln = c.getAttribute('data-ln');   // 1.9.5: shown with the callsign's own number, logged under another one
        if (ln) { if (mm) (shown[tok] = shown[tok] || {})[ln] = 1; else toks[ln] = ln; } else if (tok) toks[tok.toLowerCase()] = tok;
      });
      var m1 = v.match(/^([0-9A-Za-z\/]+?)(?:-([EeWw]))?$/), base = m1 ? m1[1] : '', sf = m1 && m1[2] ? m1[2].toUpperCase() : '', tok2 = '', pad = function(x){ return ('000000' + x).slice(-6); };
      if (base && sf === 'E' && /^[0-9]{1,6}$/.test(base)) { tok2 = '3' + pad(base); what = 'the history of EchoLink station ' + base + '-E (logged as node ' + tok2 + ')'; }
      else if (base && sf === 'W' && /[A-Za-z]/.test(base) && toks[base.toLowerCase()]) { tok2 = toks[base.toLowerCase()]; what = 'the history of ' + tok2 + '-W'; }
      else if (base && !sf && /^[0-9]{1,7}$/.test(base)) {
        if (toks[base]) { tok2 = base; what = 'the history of node ' + base; }
        else if (base.length <= 6 && (toks['3' + pad(base)] || shown['3' + pad(base)])) { tok2 = '3' + pad(base); what = 'the history of EchoLink station ' + base + '-E (logged as node ' + tok2 + ')'; }
        else { tok2 = base; what = 'the history of node ' + base; }
      }
      else if (base && !sf && /[A-Za-z]/.test(base) && toks[base.toLowerCase()]) { tok2 = toks[base.toLowerCase()]; what = 'the history of ' + tok2 + ' (shown as ' + tok2 + '-W)'; }
      if (!tok2) { say('Only All, or a name or number shown in the Node column of the list below (like 306894-E, KV4NI-W or 684972) works here, not a callsign or name from other columns. Nothing was cleared.'); return; }
      nodes = [tok2];
      if (shown[tok2]) {
        var lns = Object.keys(shown[tok2]), oth = {}; if (!toks[tok2]) nodes = []; nodes = nodes.concat(lns);
        ((data && data.sessions) || []).forEach(function(s){ if (s.end !== null && lns.indexOf(String(s.node)) >= 0 && '3' + (s.num || '') !== tok2) oth[s.call || String(s.node).slice(1) + '-E'] = 1; });
        what = 'the history of EchoLink station ' + tok2.slice(1) + '-E (logged as node ' + nodes.join(' and ') + ')' + (Object.keys(oth).length ? ' and of ' + Object.keys(oth).join(', ') + ', logged under the same number' : '');
      }
    }
    pend = nodes;
    q.textContent = 'Are you sure? This clears ' + what + (nodes[0] === 'All' ? ' (stations connected right now stay listed).' : ' (if it is connected right now, it stays listed).');
    say(''); ask.hidden = true; sure.hidden = false;
    try { $('clrNo').focus(); } catch (e) {}
  }
  inp.addEventListener('keydown', function(e){ if (e.key === 'Enter') { e.preventDefault(); start(); } });
  $('clrBtn').addEventListener('click', start);
  $('clrNo').addEventListener('click', function(){ if (!busy) back(); });
  $('clrYes').addEventListener('click', function(){
    if (busy || !pend || !pend.length) return;
    busy = true; var list = pend.slice(), msgs = [], okAny = false; say('Working...');
    function post(w){
      return fetch('?hist=1', { method: 'POST', cache: 'no-store', credentials: 'same-origin', headers: { 'Content-Type': 'application/json', 'X-CL-Hist': '1' }, body: JSON.stringify({ w: w }) })
        .then(function(r){ return r.json(); })
        .then(function(j){ msgs.push(j && typeof j.msg === 'string' ? j.msg : 'The node could not clear it.'); if (j && j.ok) okAny = true; });
    }
    var chain = Promise.resolve();
    list.forEach(function(w){ chain = chain.then(function(){ return post(w); }); });
    chain.then(function(){
        say(list.length > 1 ? (okAny ? 'The history of ' + list.length + ' nodes was cleared.' : msgs[0]) : msgs[0]);
        if (okAny) { inp.value = ''; lastSig = ''; lastTxt = ''; lastV = ''; poll(); setTimeout(function(){ lastSig = ''; lastTxt = ''; lastV = ''; poll(); }, 1200); }
      })
      .catch(function(){ say('Could not reach the node. Try again.'); })
      .then(function(){ busy = false; back(); });
  });
})();
// 1.7.24: Block / Unblock one node (Full control only). Block takes the number typed in the Node# box; Unblock shows the blocked nodes (with callsign, name and the reason)
// and a click on one unblocks it, or type its number in the Node# box and press Unblock. Both ask "Are you sure?" first. Only one entry changes; the whole list is never cleared.
(function(){
  var row = $('blkrow'), bar = $('panelbar'), pop = $('blkPop'), addB = $('blkAdd'), delB = $('blkDel');
  if (!row || !bar || !pop || !addB || !delB) return;
  var busy = false, items = [], allow = 0, mode = '';
  var incAsked = false;
  window.clSyncBlk = function(){ var on = window.clFullOn === true; row.hidden = !on; bar.classList.toggle('hasblk', on); if (!on) { shut(); incAsked = false; } else if (!incAsked && window.clIncState) { incAsked = true; window.clIncState(); } };
  window.clSyncBlk();
  function shut(){ pop.hidden = true; pop.replaceChildren(); mode = ''; }
  function nodeBox(){ try { var f = $('panelf'), d = f && f.contentDocument; var b = d && d.getElementById('node'); return b ? String(b.value || '').trim() : ''; } catch (e) { return ''; } }
  function el(t, c, x){ var e = document.createElement(t); if (c) e.className = c; if (x != null) e.textContent = x; return e; }
  function who(n){
    var c = '', nm = '';
    items.forEach(function(i){ if (i.n === n) { c = i.call; nm = i.name; } });
    if (!c) ((data && data.sessions) || []).forEach(function(s){ if (!c && s.num !== '?' && (s.num ? '3' + s.num : String(s.node)) === n) { c = s.call || ''; nm = s.name || ''; } });
    return (c ? ' (' + c + (nm && nm !== '-' ? ', ' + nm : '') + ')' : '');
  }
  // 1.9.5: a station that is connected under a number that is not its own
  function other(n){
    var t = '';
    ((data && data.sessions) || []).forEach(function(s){
      if (s.end !== null || !s.num) return;
      if (String(s.node) === n) t += ' Careful: this number is not ' + s.call + '\'s own. ' + s.call + ' is only connected under it right now, so this blocks somebody else as well.';
      else if ('3' + s.num === n) t += ' Careful: ' + s.call + ' is connected under another number right now (' + s.node + ', somebody else\'s). Blocking ' + n + ' does not stop a connection under that one.';
    });
    return t;
  }
  function call(a, n){
    return fetch('?blk=1', { method: 'POST', cache: 'no-store', credentials: 'same-origin', headers: { 'Content-Type': 'application/json', 'X-CL-Blk': '1' }, body: JSON.stringify({ a: a, n: n || '' }) })
      .then(function(r){ return r.json(); });
  }
  function note(t, warn){ pop.hidden = false; pop.appendChild(el('div', warn ? 'bw' : 'bt', t)); }
  function confirmBox(kind, n){
    pop.replaceChildren(); pop.hidden = false; mode = 'confirm';
    pop.appendChild(el('div', 'bt', kind === 'add'
      ? 'Block node ' + n + who(n) + '? It cannot connect to this node until you unblock it. A station that is connected now stays connected (use Disconnect for that).' + other(n)
      : 'Unblock node ' + n + who(n) + '? It will be able to connect to this node again.'));
    var bb = el('div', 'bb'), go = el('button', 'go', kind === 'add' ? 'Yes, block it' : 'Yes, unblock it'), no = el('button', '', 'Cancel');
    go.type = 'button'; no.type = 'button'; bb.appendChild(go); bb.appendChild(no); pop.appendChild(bb);
    no.addEventListener('click', function(){ shut(); });
    go.addEventListener('click', function(){
      if (busy) return; busy = true; go.disabled = true;
      call(kind, n).then(function(j){
        busy = false;
        if (j && j.ok) { items = j.items || []; allow = j.allow || 0; showList(j.msg); }
        else { pop.replaceChildren(); note(j && j.msg ? j.msg : 'The node could not do that.', true); }
      }).catch(function(){ busy = false; pop.replaceChildren(); note('Could not reach the node. Try again.', true); });
    });
    try { no.focus(); } catch (e) {}
  }
  function showList(msg){
    pop.replaceChildren(); pop.hidden = false; mode = 'list';
    if (msg) pop.appendChild(el('div', 'bt', msg));
    pop.appendChild(el('span', 'bh', 'Blocked nodes (' + items.length + ')' + (items.length ? ' - click one to unblock' : '')));
    if (allow > 0) pop.appendChild(el('div', 'bw', 'This node also has an allow list, so the block list is ignored by Asterisk.'));
    if (!items.length) pop.appendChild(el('div', 'bt', 'No node is blocked.'));
    items.forEach(function(i){
      var r = el('div', 'br'); r.tabIndex = 0;
      r.appendChild(el('span', 'bn', i.n)); if (i.call) r.appendChild(el('span', 'bc', i.call));
      var t = [i.name && i.name !== '-' ? i.name : '', i.reason].filter(function(x){ return x; }).join(' - ');
      if (t) r.appendChild(el('i', '', t));
      r.appendChild(el('span', 'bx', 'Unblock'));
      function pick(){ confirmBox('del', i.n); }
      r.addEventListener('click', pick);
      r.addEventListener('keydown', function(e){ if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); pick(); } });
      pop.appendChild(r);
    });
    pop.appendChild(el('div', 'bt', 'Or type the number in the Node# box and press Unblock.'));
  }
  addB.addEventListener('click', function(){
    if (busy) return; if (!pop.hidden && mode === 'confirm') { shut(); return; }
    var v = nodeBox();
    pop.replaceChildren();
    if (!/^[0-9]{3,7}$/.test(v)) { note('Type the node number to block in the Node# box, then press Block.', true); return; }
    if (v === '@NODE@') { note('That is this node.', true); return; }
    confirmBox('add', v);
  });
  delB.addEventListener('click', function(){
    if (busy) return; if (!pop.hidden && mode === 'list') { shut(); return; }
    var v = nodeBox(); busy = true; pop.replaceChildren(); note('Looking...');
    call('list').then(function(j){
      busy = false;
      if (!j || !j.ok) { pop.replaceChildren(); note(j && j.msg ? j.msg : 'The node could not do that.', true); return; }
      items = j.items || []; allow = j.allow || 0;
      if (/^[0-9]{3,7}$/.test(v)) {
        if (items.some(function(i){ return i.n === v; })) { confirmBox('del', v); return; }
        showList('Node ' + v + ' is not on the block list.'); return;
      }
      showList('');
    }).catch(function(){ busy = false; pop.replaceChildren(); note('Could not reach the node. Try again.', true); });
  });
  // Stop / Allow incoming (control operator commands 49 / 50). A check mark shows only what this node last sent since Asterisk started; after a restart no mark is shown (state unknown).
  var stopB = $('blkStop'), allowB = $('blkAllow');
  // 1.7.25: one of the two pills always carries a mark: allowed = check mark on Allow incoming (Stop looks normal); stopped = Stop incoming turns red and fades in and out (class inc-on), Allow unmarked; not known (Asterisk restarted since the last click) = "?" on Allow incoming. The node cannot report this setting, so it is only what this node last sent.
  function incMark(st){ stopB.textContent = st === 'stopped' ? '\u2713 Incoming stopped' : 'Stop incoming'; stopB.classList.toggle('inc-on', st === 'stopped'); allowB.textContent = st === 'stopped' ? 'Allow incoming' : '\u2713 Allow incoming'; stopB.title = st === 'stopped' ? 'Incoming connections are STOPPED. Press Allow incoming to let stations connect again.' : 'Stop all incoming connections to this node (until you press Allow incoming)'; allowB.title = st === 'unknown' ? 'Shown as allowed: the node did not report this setting, and incoming connections are allowed again whenever Asterisk starts (unless Stop incoming is pressed).' : 'Allow incoming connections to this node again'; }
  window.clIncState = function(){ if (window.clFullOn !== true) return; call('inc_state').then(function(j){ if (j && j.ok && j.inc) incMark(j.inc); }).catch(function(){}); };
  function incConfirm(kind){
    if (busy) return; if (!pop.hidden && mode === 'inc') { shut(); return; }
    pop.replaceChildren(); pop.hidden = false; mode = 'inc';
    pop.appendChild(el('div', 'bt', kind === 'stop'
      ? 'Stop incoming? No station can connect to this node until you press Allow incoming. Stations connected now stay connected. Incoming is allowed again whenever Asterisk restarts.'
      : 'Allow incoming? Stations can connect to this node again.'));
    var bb = el('div', 'bb'), go = el('button', 'go', kind === 'stop' ? 'Yes, stop incoming' : 'Yes, allow incoming'), no = el('button', '', 'Cancel');
    go.type = 'button'; no.type = 'button'; bb.appendChild(go); bb.appendChild(no); pop.appendChild(bb);
    no.addEventListener('click', function(){ shut(); });
    go.addEventListener('click', function(){
      if (busy) return; busy = true; go.disabled = true;
      call(kind === 'stop' ? 'inc_stop' : 'inc_allow').then(function(j){
        busy = false; pop.replaceChildren();
        if (j && j.ok) { incMark(j.inc || 'unknown'); note(j.msg + (j.inc === 'unknown' ? ' (The node did not report the setting back.)' : '')); setTimeout(function(){ if (mode === 'inc') shut(); }, 4000); }
        else note(j && j.msg ? j.msg : 'The node could not do that.', true);
      }).catch(function(){ busy = false; pop.replaceChildren(); note('Could not reach the node. Try again.', true); });
    });
    try { no.focus(); } catch (e) {}
  }
  stopB.addEventListener('click', function(){ incConfirm('stop'); });
  allowB.addEventListener('click', function(){ incConfirm('allow'); });
  document.addEventListener('click', function(e){ if (!pop.hidden && !row.contains(e.target)) shut(); }, true);   // capture phase: the clicked row is still in the page when this runs
  document.addEventListener('keydown', function(e){ if (e.key === 'Escape' && !pop.hidden) shut(); });
})();
// Full control / Read-only switch (top of the panel). Hidden unless the installer set it up on this node.
(function(){
  var btn = $('permBtn'), form = $('permForm'), pw = $('permPw'), msg = $('permMsg');
  if (!btn || !form || !pw || !msg) return;
  var st = null, timer = null;
  function say(t, keep){ msg.textContent = t || ''; clearTimeout(timer); if (t && !keep) timer = setTimeout(function(){ msg.textContent = ''; }, 6000); }
  function show(s){
    st = s;
    window.clFullOn = !!(s && s.enabled && s.full);
    if (window.clSyncClr) window.clSyncClr();
    if (window.clSyncBlk) window.clSyncBlk();
    if (!s || !s.enabled) { btn.hidden = true; form.hidden = true; return; }
    if (form.hidden) btn.hidden = false;
    btn.className = (s.full ? '' : 'ro') + (s.canChange ? '' : ' dim');
    btn.textContent = s.full ? 'Full control: ON' : 'Full control: OFF (read-only)';
    btn.title = !s.canChange ? 'No password is set for this switch yet. On the node, run the installer with --password.'
      : (s.full ? 'Click to turn full control off (read-only). No password needed.' : 'Click to turn full control on' + (s.unlocked ? '.' : '. Asks for the switch password.'));
  }
  function call(body){
    var o = { method: body ? 'POST' : 'GET', cache: 'no-store', credentials: 'same-origin' };
    if (body) { o.headers = { 'Content-Type': 'application/json', 'X-CL-Perm': '1' }; o.body = JSON.stringify(body); }
    return fetch('?perm=1', o).then(function(r){ return r.json(); });
  }
  function load(){ call().then(show).catch(function(){}); }
  function reloadPanel(){ var f = $('panelf'); if (f) { f.classList.add('cl-hold'); setTimeout(function(){ f.classList.remove('cl-hold'); }, 3000); f.src = f.getAttribute('src'); } }
  function send(pwd){
    if (!st) return;
    var b = { mode: st.full ? 'ro' : 'full' };
    if (pwd) b.pw = pwd;
    say('Working...', true);
    call(b).then(function(s){
      pw.value = '';
      if (s.error) {
        // a wrong password leaves the box open for another try; anything else closes it
        var again = /^Wrong password/.test(s.error);
        form.hidden = !again; show(s); say(s.error);
        if (again) pw.focus();
        return;
      }
      form.hidden = true; show(s); say('Saved.'); reloadPanel();
    }).catch(function(){ say('Could not reach the node. Try again.'); });
  }
  // 1.7: read the switch from the node at the click (another tab, or a tab Edge put to sleep, may be showing an old state)
  function act(){
    if (!st) return;
    if (!st.canChange) { say(btn.title); return; }
    if (st.full || st.unlocked) { send(''); return; }   // turning OFF never asks; turning ON asks unless this browser is unlocked
    say(''); btn.hidden = true; form.hidden = false; pw.value = ''; pw.focus();
  }
  btn.addEventListener('click', function(){
    if (!st) return;
    var want = !st.full;   // what the click asks for: the opposite of what this tab shows
    call().then(function(s){ show(s); if (s && s.enabled && s.full === want) { say(want ? 'Full control is on.' : 'Full control is off (read-only).'); return; } act(); }).catch(act);
  });
  document.addEventListener('visibilitychange', function(){ if (!document.hidden && form.hidden) load(); });
  form.addEventListener('submit', function(e){ e.preventDefault(); if (pw.value) send(pw.value); });
  $('permCancel').addEventListener('click', function(){ form.hidden = true; pw.value = ''; say(''); show(st); });
  load();
  setInterval(function(){ if (form.hidden) load(); }, 30000);
})();
// the page rests while its tab is hidden (no checks with the node), and checks at once when the tab is shown again
poll();
setInterval(function(){ if (!document.hidden) poll(); }, 3000);
setInterval(tick, 1000);
setInterval(function(){ if (!document.hidden && keyedNeeded()) pollKeyed(); }, 250);
setInterval(applyKeyed, 100);
document.addEventListener('visibilitychange', function(){ if (!document.hidden) { fails = 0; firstFail = 0; poll(); if (keyedNeeded()) pollKeyed(); } });
</script>
</body>
</html>
CL_EOF_INDEX
}

# put MODE TARGET EMITTER : write one file (old copy is saved first)
# what the hand-installed trials of 1.7.35 left behind
remove_trials() {
  # 1.9.9: the trial service is touched only when its own file says it is ours (the installer marker, or its program in the trial folder)
  if [ -e "$UNITDIR/stumpy-announce.service" ]; then
    if grep -qs -e "$MARK" -e '/usr/local/lib/stumpy-announce' "$UNITDIR/stumpy-announce.service"; then systemctl disable --now stumpy-announce.service >/dev/null 2>&1; rm -f "$UNITDIR/stumpy-announce.service"
    else warn "$UNITDIR/stumpy-announce.service was not made by this installer, so it was left in place"; fi
  fi
  # 1.9.9: only what is plainly ours is removed: files that carry the installer marker; a folder of the same name with other files in it is left alone
  local d tf
  for d in /usr/local/lib/stumpy-announce /usr/local/src/announce-trial; do
    [ -d "$d" ] || continue
    # 1.9.9: file by file: only a regular file that itself carries the installer marker goes; anything else stays, and the folder goes only when nothing is left in it
    while IFS= read -r -d '' tf; do grep -qs "$MARK" "$tf" && rm -f "$tf"; done < <(find "$d" -type f -print0 2>/dev/null)
    find "$d" -depth -type d -empty -delete 2>/dev/null
    [ -d "$d" ] && warn "$d still holds files that are not StumpyWare's, so it was left in place"
  done
  [ -f "$CARDDIR/live.sh.before-speed" ] && grep -qs "$MARK" "$CARDDIR/live.sh.before-speed" && rm -f "$CARDDIR/live.sh.before-speed"
}
remove_keyed() {
  local s   # one at a time: when one of them is not on the node, a single command for both would stop neither
  for s in connect-lookup-keyed.service connect-lookup-announce.service; do stop_ours "$s"; done
  rm_ours "$UNITDIR/connect-lookup-keyed.service" "$UNITDIR/connect-lookup-announce.service" "$CUSTOM/whokeyed.py" "$CUSTOM/announce.py"; rm -f "$CARDDIR/keyed-switch" "$RUNDIR/talker.txt" "$RUNDIR/recent.txt" "$RUNDIR/others.txt" "$RUNDIR/spoken.txt"
  note "\"who is keyed\" removed (this version no longer has it)"
}
put() {
  local mode=$1 target=$2 fn=$3
  if [ -e "$target" ]; then
    install -d -m 755 "$BK"
    # 1.7.6: the built-in panel's index.php is saved as panel-index.php, so it no longer overwrites the saved copy of the page's own index.php
    local bn; bn=$(basename "$target"); [ "$(dirname "$target")" = "$FBWEB" ] && bn="panel-$bn"
    cp -p "$target" "$BK/$bn.$STAMP"
  fi
  # 1.9.9: written to a fresh, uniquely named file next to the target (never through a link that may already sit at a fixed .tmp name), then renamed over it
  case "$NODE" in *[!0-9]*) die "The node number must be digits only" ;; esac   # 1.9.9: it goes into the sed expression below
  local tmp; tmp=$(mktemp "$target.XXXXXX") || die "Could not write $target"
  "$fn" | sed "s/@NODE@/$NODE/g; s/@VERSION@/$VERSION/g" > "$tmp" || { rm -f "$tmp"; die "Could not write $target"; }
  chmod "$mode" "$tmp"
  mv -f "$tmp" "$target" || { rm -f "$tmp"; die "Could not move $target into place"; }
}

# 1.9.9: remove a file only when it carries this installer's marker (a file of the same name that somebody else made is left alone and reported)
# 1.9.9: stop and switch off a service only when its unit file carries this installer's marker; a unit of the same name made by somebody else is not touched
stop_ours() {
  local u=$1
  [ -e "$UNITDIR/$u" ] || [ -L "$UNITDIR/$u" ] || return 0
  if grep -q "$MARK" "$UNITDIR/$u" 2>/dev/null; then systemctl disable --now "$u" >/dev/null 2>&1; else warn "$UNITDIR/$u was not made by this installer, so it was not stopped"; fi
}
# 1.9.9: make an empty marker file without ever writing through a link that somebody put there (root writes these inside folders the web user can write)
mark_file() { rm -f -- "$1"; : > "$1"; }
# 1.9.9 (the design rule): the installer, running as root, never opens, reads, creates or changes anything INSIDE a folder the web server
# or Asterisk can write (the web folders of the app, $FBDATA, $MACRODIR, $HIST, $LOGDIR, ...). A link or a swapped file put there by
# that user would otherwise be followed with root's rights. All such work is done AS THE FOLDER'S OWN USER (runuser): there a link or a
# race can only reach what that user can already reach. Files made that way are owned by that user from the start (no chown needed).
# as_user USER "VAR VAR.." cmd args... : runs cmd (a command, or one of the functions named in AS_FNS) as USER and hands back the
# notes, warnings and the listed variables. Root itself works only in root-owned folders (markers next to the installer's own files).
AS_FNS="as_user mark_file is_untouched_sample is_untouched_sample_w fb_fav_count app_favs_file fb_app_dirs emit_fav_entries find_panel_app_w panel_access_info_w fb_access_info_w seed_favorites_w fb_save_app_favs_w fb_favs_from_app_w fb_merge_into_app_w seed_macros_w mig_names_w mig_hist_w"
AS_VARS="NODE WEB CARDDIR LOGDIR HIST FBDATA FBDB MACRODIR MACROS MARK APP_PATH FB_SHARED CUSTOM ACCESS"
as_user() {
  local u=$1 ret=$2 out rc line n v tok script
  shift 2
  if [ "$(id -u)" != 0 ] || [ "$u" = root ]; then "$@"; return $?; fi
  # fail closed: never fall back to running this work as root
  if ! id "$u" >/dev/null 2>&1 || ! command -v runuser >/dev/null 2>&1; then warn "cannot run a step as the user $u (the user or the runuser program is missing), so it was skipped"; return 1; fi
  # a one-time word in front of every report line: the user's own files cannot forge a report line (they cannot know the word)
  tok=$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')
  script="cd / || exit 1
note() { printf '@@${tok}N %s\n' \"\$*\"; }
warn() { printf '@@${tok}W %s\n' \"\$*\"; }
ASU_RET='$ret'
$(declare -p $AS_VARS 2>/dev/null)
$(declare -f $AS_FNS 2>/dev/null)
\"\$@\"
_rc=\$?
for _v in \$ASU_RET; do printf '@@${tok}V %s %s\n' \"\$_v\" \"\$(printf '%s' \"\${!_v}\" | base64 -w0)\"; done
exit \$_rc"
  out=$(runuser -u "$u" -- bash -c "$script" _ "$@" </dev/null); rc=$?   # (the child's error text goes to the screen, never into a value that is captured)
  while IFS= read -r line; do
    case "$line" in
      "@@${tok}N "*) note "${line#@@${tok}N }" ;;
      "@@${tok}W "*) warn "${line#@@${tok}W }" ;;
      "@@${tok}V "*)
        n=${line#@@${tok}V }; v=${n#* }; n=${n%% *}
        case " $ret " in *" $n "*) [[ $n =~ ^[A-Z_]+$ ]] && printf -v "$n" '%s' "$(printf '%s' "$v" | base64 -d 2>/dev/null)" ;; esac ;;
      *) [ -n "$line" ] && printf '%s\n' "$line" ;;
    esac
  done <<< "$out"
  return $rc
}
rm_ours() {
  local f
  for f in "$@"; do
    [ -e "$f" ] || continue
    if grep -q "$MARK" "$f" 2>/dev/null; then rm -f "$f"; else warn "$f was not made by this installer, so it was left in place"; fi
  done
}
emit_panel_css() { cat <<'CL_EOF_PANEL_CSS'
/* Restyles the right-hand panel to match the StumpyWare page: black, same fonts and colors. */
html,body{background:#10161e !important;color:#d3d8df !important;font:15px system-ui,sans-serif !important}
a{color:#7cc4ff !important}
::-webkit-scrollbar{background:transparent !important}
::-webkit-scrollbar-thumb{background:#2e3b4d !important;border-radius:3px}
::-webkit-scrollbar-thumb:hover{background:#42566e !important}
::-webkit-scrollbar-corner{background:transparent !important}
header{background:#10161e !important;color:#9ecbff !important;border-bottom:1px solid #1b2633 !important;border-radius:0 !important;font-size:0 !important}
header a,header small{font-size:15px !important;margin-right:12px !important}
/* the top line keeps only the version and node title (the app's name is not shown): no login, logout, settings, users, touch screen or update links */
header a.logo,header a[href*="/user/"],header a[href*="/cfg/"],header a[href*="/simple/"],header a[href*="github.com"]{display:none !important}
h1,h2,h3{color:#9ecbff !important}
table.favs thead tr,table.grid thead tr{background:#10161e !important}
table.favs th,table.grid th{color:#999 !important;font-weight:600 !important;font-size:13px !important}
table.favs td,table.grid td,table.favs th,table.grid th{border-bottom:1px solid #1b2633 !important}
table.favs tbody tr:hover,table.grid tbody tr:hover{background:#1c1c1c !important}
table.grid tr.gColor td{background:#10161e !important}
a.menu{background:#10161e !important;color:#7cc4ff !important;border:1px solid #1b2633 !important;border-radius:3px !important}
a.menu:hover{background:#1c1c1c !important;text-decoration:underline !important}
input[type=text],input[type=number],input[type=password],select,textarea{background:#1c1c1c !important;color:#d3d8df !important;border:1px solid #333 !important}
input[type=button],input[type=submit],button,.button1{background:#222 !important;color:#d3d8df !important;border:1px solid #333 !important;border-radius:3px !important}
input[type=button]:hover,input[type=submit]:hover,button:hover,.button1:hover{background:#333 !important}
pre{background:#161616 !important;color:#d3d8df !important;border:1px solid #1b2633 !important}
.favEditPanel{background:#10161e !important;border:1px solid #444 !important}
/* the program's own logo and its outside links are not shown in this panel */
img[src*="lscan" i],a[href*="lscan.info" i],a[href*="facebook" i],a[href*="idgsd" i]{display:none !important}
/* nothing under the favorites list: file chooser, system details, temperature, Node Stats button and outside links */
form:has(#_favsfile),#_favsfile,label[for="_favsfile"],#scanmsg,#statmsg,#cputemp,.m5,input[value="Node Stats"]{display:none !important}
/* Connection Status table, node entry box and Favorites table: same width, about 0.4 inch of space on each side */
table.grid,table.favs,#nodeForm{box-sizing:border-box !important;width:calc(100% - 0.8in) !important;max-width:none !important;margin-left:0.4in !important;margin-right:0.4in !important}
#nodeForm fieldset{box-sizing:border-box !important;width:100% !important;margin:0 !important;border:1px solid #1b2633 !important;border-radius:3px !important}
/* bigger, easier-to-hit controls */
#nodeForm input[type=text]{font-size:18px !important;padding:8px 10px !important;width:7.5em !important;margin:4px !important}
#nodeForm input[type=button],#nodeForm input[type=submit],#nodeForm button{font-size:16px !important;padding:10px 16px !important;min-height:44px !important;margin:4px !important;cursor:pointer !important}
#nodeForm input.small{font-size:14px !important;padding:8px 12px !important;min-height:38px !important}
/* 1.7.16: every box in the Node# area (Node#, Connect, Disconnect, Monitor, Local Mon, Add/Edit/Delete Favorite, DTMF) a touch smaller so all four top buttons stay on one row; Node# label and box 0.3 inch to the left */
#nodeForm input[type=text]{font-size:16px !important;padding:7px 9px !important;width:5.9em !important;margin:3px !important}
#nodeForm fieldset{padding-left:4px !important;padding-right:4px !important}
body:has(#sw-mark) #nodeForm #node{text-align:center !important}   /* rc5: Node# and typed digits sit in the middle of the box */
/* 1.7.16-rc3: the word Node# sits inside the box as faint placeholder text (gone when typing); the separate label is hidden but kept for screen readers */
body:has(#sw-mark) #nodeForm label[for="node"]{position:absolute !important;width:1px !important;height:1px !important;overflow:hidden !important;clip:rect(0 0 0 0) !important;margin:-1px !important;padding:0 !important;border:0 !important}
#nodeForm input[type=button]:is([data-a="connect"],[data-a="disconnect"],[data-a="monitor"],[data-a="localmonitor"],[data-a="dtmf"]){font-size:14.5px !important;padding:8px 11px !important;min-height:40px !important;margin:3px !important}
#nodeForm input.small{font-size:13px !important;padding:7px 10px !important;min-height:34px !important;margin:3px !important}
body:not(:has(#sw-mark)) #nodeForm input[type=button]:is([value="Connect"],[value="Disconnect"],[value="Monitor"],[value="Local Monitor"],[value="Local Mon"]){font-size:14.5px !important;padding:6px 11px !important;min-height:40px !important}
#nodeForm input[value="Connect"]{border-color:#2f7d4f !important}
#nodeForm input[value="Disconnect"]{border-color:#a33 !important}
#nodeForm input[type=checkbox]{transform:scale(1.4) !important;margin:0 8px 0 6px !important}
#nodeForm label{font-size:15px !important}
/* the box around the Connection Status table fills the whole width, so the table inside can too */
.twrap{display:block !important;width:100% !important;max-width:none !important;box-sizing:border-box !important;overflow-x:visible !important}
/* outlines: Add Favorite blue, Delete Favorite bright black (gray) */
#nodeForm input[value="Add Favorite"]{border-color:#3b82f6 !important}
#nodeForm input[value="Delete Favorite"]{border-color:#8a8a8a !important}
/* EchoLink numbers: the leading 3 is only the connect code, so it is not shown (the text itself is unchanged) */
td.cl-echo-num::first-letter{font-size:0 !important}
/* 1.9.5: an EchoLink station connected under somebody else's number: its own number is shown, the text of the cell stays the number the link has */
td.nodeNum.cl-own .cl-ln{display:none !important}
td.nodeNum.cl-own::after{content:attr(data-own)}
#cl-echo-note{font-size:12px;color:#9a9a9a;margin:4px 0 6px;text-align:center}
header{display:flex !important;align-items:center !important;flex-wrap:wrap !important}
#cl-temp{margin-left:auto !important;align-self:center !important;font-size:15px !important;color:#d3d8df !important;white-space:nowrap !important;text-align:center !important}
header small{display:none !important}
a.cl-echo-call,a.cl-echo-call:visited{color:#ffffff !important}
@media (max-width:600px){table.grid,table.favs,#nodeForm{width:100% !important;margin-left:0 !important;margin-right:0 !important}table.grid,table.favs{font-size:13px !important}.twrap{overflow-x:auto !important}}
/* the app paints keyed rows plain maroon and the favorites number column pure red: both use the same red as the StumpyWare page (faint maroon fill, thin red outline) */
table.grid tr.tColor td,table.grid tr.rColor td,table.grid tr.rColor td a{background-color:#2a1212 !important}
table.grid tr.tColor td,table.grid tr.rColor td{color:#d3d8df !important;box-shadow:inset 0 2px 0 #a63636,inset 0 -2px 0 #a63636 !important}
table.grid tr.tColor td:first-child,table.grid tr.rColor td:first-child{box-shadow:inset 2px 0 0 #a63636,inset 0 2px 0 #a63636,inset 0 -2px 0 #a63636 !important}
table.grid tr.tColor td:last-child,table.grid tr.rColor td:last-child{box-shadow:inset -2px 0 0 #a63636,inset 0 2px 0 #a63636,inset 0 -2px 0 #a63636 !important}
/* favorites number column (0, 1, 2 ...): the app fades it green/red with activity; here it fades between the page's faint red (#2a1212) and a slightly brighter red, with the thin red outline while live (the panel script below sets the color) */
table.favs td.cl-fl{background-image:linear-gradient(#2a1212,#2a1212) !important}
table.favs td.cl-fk{background-image:linear-gradient(var(--clbg,#2a1212),var(--clbg,#2a1212)) !important}
table.favs td.cl-fo{box-shadow:inset 0 0 0 2px #a63636 !important}
/* the Favorites Rx% column (6th) is hidden; it stays in the page, so the app's own script that fills it and LCnt keeps working */
table.favs tr > :nth-child(6){display:none !important}
/* a favorite that has not transmitted in the last 10 minutes: no red at all, just the plain row color */
table.favs td.cl-fn{background-image:linear-gradient(#10161e,#10161e) !important}
table.favs tbody tr:hover td.cl-fn{background-image:linear-gradient(#1c1c1c,#1c1c1c) !important}
/* node numbers (Favorites list and Node Connection table): the same green as the So far times on the page (#5fe08a); a linked favorite's lit cell uses a dark fill of that same green, fading with the app's own fade */
td.nodeNum,td.nodeNum a{color:#5fe08a !important}
table.favs td.cl-gn{background-image:none !important;background-color:transparent !important;position:relative;isolation:isolate}
table.favs td.cl-gn::before{content:"";position:absolute;left:-2px;top:50%;transform:translateY(-50%);height:22px;width:calc(var(--clw,6) * 1ch + 20px);border-radius:999px;background:rgba(91,155,213,.30);z-index:-1}
table.favs td.nodeNum.cl-gn,table.favs td.nodeNum.cl-gn a{color:#e3eefb !important}
/* 1.7.1: button outlines of the built-in panel only (body:has(#sw-mark) is true only on the built-in panel page, never on the AllScan panel):
   Connect double green, Disconnect double red, Monitor and Local Mon single amber (a little less bright than in rc3/rc4; 1.7.1-rc8: Local Mon a little more orange); Permanent sits beside DTMF */
body:has(#sw-mark) #nodeForm input[data-a="connect"]{border:3px double #36a465 !important}
body:has(#sw-mark) #nodeForm input[data-a="disconnect"]{border:3px double #c14d4d !important}
body:has(#sw-mark) #nodeForm input[data-a="monitor"]{border:2px solid #96743a !important}
body:has(#sw-mark) #nodeForm input[data-a="localmonitor"]{border:2px solid #a26e34 !important}
/* 1.7.1: the button of the mode the node reports for the link in the Node# box keeps a faint tint (data-cl-mode is set only by the built-in panel's own script):
   T Transceive = Connect green, R Receive only = Monitor amber, L Local Monitor = Local Mon amber, N not connected = Disconnect red */
body:has(#sw-mark) #nodeForm[data-cl-mode="N"] input[data-a="connect"]{background:#1f3d2b !important}
body:has(#sw-mark) #nodeForm[data-cl-mode="N"] input[data-a="connect"]:hover{background:#28503a !important}
body:has(#sw-mark) #nodeForm[data-cl-mode="R"] input[data-a="monitor"],body:has(#sw-mark) #nodeForm[data-cl-mode="L"] input[data-a="localmonitor"]{background:#3d3320 !important}
body:has(#sw-mark) #nodeForm[data-cl-mode="R"] input[data-a="monitor"]:hover,body:has(#sw-mark) #nodeForm[data-cl-mode="L"] input[data-a="localmonitor"]:hover{background:#4d412a !important}
body:has(#sw-mark) #nodeForm[data-cl-mode="T"] input[data-a="disconnect"]{background:#452424 !important}
body:has(#sw-mark) #nodeForm[data-cl-mode="T"] input[data-a="disconnect"]:hover{background:#563030 !important}
/* 1.7.1: the same outlines and mode tint on AllScan's panel while it is shown inside the StumpyWare page (this file is used only there;
   AllScan opened on its own stays plain). Its buttons are found by their words: a button AllScan does not have, or names differently,
   simply keeps AllScan's own look. The padding is made smaller by as much as the outline is wider, so no button changes size.
   data-cl-mode is set by panel.js from AllScan's own Connection Status table, only when everything in it is recognised. */
body:not(:has(#sw-mark)) #nodeForm input[type=button][value="Connect"]{border:3px double #36a465 !important;padding:8px 14px !important}
body:not(:has(#sw-mark)) #nodeForm input[type=button][value="Disconnect"]{border:3px double #c14d4d !important;padding:8px 14px !important}
body:not(:has(#sw-mark)) #nodeForm input[type=button]:is([value="Monitor"],[value="Local Monitor"],[value="Local Mon"]){border:2px solid #96743a !important;padding:9px 15px !important}
body:not(:has(#sw-mark)) #nodeForm input[type=button]:is([value="Local Monitor"],[value="Local Mon"]){border-color:#a26e34 !important}
body:not(:has(#sw-mark)) #nodeForm[data-cl-mode="N"] input[type=button][value="Connect"]{background:#1f3d2b !important}
body:not(:has(#sw-mark)) #nodeForm[data-cl-mode="N"] input[type=button][value="Connect"]:hover{background:#28503a !important}
body:not(:has(#sw-mark)) #nodeForm[data-cl-mode="R"] input[type=button][value="Monitor"],body:not(:has(#sw-mark)) #nodeForm[data-cl-mode="L"] input[type=button]:is([value="Local Monitor"],[value="Local Mon"]){background:#3d3320 !important}
body:not(:has(#sw-mark)) #nodeForm[data-cl-mode="R"] input[type=button][value="Monitor"]:hover,body:not(:has(#sw-mark)) #nodeForm[data-cl-mode="L"] input[type=button]:is([value="Local Monitor"],[value="Local Mon"]):hover{background:#4d412a !important}
body:not(:has(#sw-mark)) #nodeForm[data-cl-mode="T"] input[type=button][value="Disconnect"]{background:#452424 !important}
body:not(:has(#sw-mark)) #nodeForm[data-cl-mode="T"] input[type=button][value="Disconnect"]:hover{background:#563030 !important}
/* 1.7.2: every mode tint (Connect, Disconnect, Monitor, Local Mon) fades out softly about 5 s after it appears (1.7.1: Disconnect only, after 30 s);
   data-cl-nf is set by the panel's script when the 5 s are up */
#nodeForm[data-cl-nf] input[data-a]:not(:hover),body:not(:has(#sw-mark)) #nodeForm[data-cl-nf] input[type=button]:is([value="Connect"],[value="Disconnect"],[value="Monitor"],[value="Local Monitor"],[value="Local Mon"]):not(:hover){transition:background-color 1.5s ease !important}
/* 1.7.1: AllScan's panel: a favorite linked in Receive Only (cl-fmr) or Local Monitor (cl-fml) mode gets an amber node-number cell instead of the green
   (set by panel.js from AllScan's Connection Status table; the built-in panel paints the same two ambers itself; 1.7.1-rc8: Local Monitor a little more orange) */
table.favs td.nodeNum.cl-fmr{background-image:linear-gradient(#6a5014,#6a5014) !important}
table.favs td.nodeNum.cl-fml{background-image:linear-gradient(#724a14,#724a14) !important}
body:has(#sw-mark) #cl-permwrap{margin-left:14px !important;vertical-align:middle !important}
body:has(#sw-mark) #cl-echo-note{margin:2px 0 0 !important}
/* 1.7.20-rc2 NEW STYLE of the panel (PC only; a phone, which has data-cl-ph, keeps its 1.7.18 layout): the top part (title, connection table, buttons) is one card, the Favorites list a second card, the Quick actions box a third;
   buttons in one even grid; table headings in small capitals with thin row lines. Colors of meaning (red keyed, green linked, mode tints on the buttons) are untouched. */
html{--cl-card:#10161e;--cl-line:#1b2633;--cl-bg:#0a0f15;--cl-hov:#141c26;--cl-btnbg:#17212d;--cl-btnbd:#33445a;--cl-txt:#d3d8df;--cl-inp:#0a0f15;--cl-g:#2a8a5a;--cl-gt:#35d07f;--cl-r:#a04545;--cl-rt:#ff8a8a;--cl-a:#9a7b2c;--cl-at:#f2c94c;--cl-gh:#27824f;--cl-rh:#b03f3f;--cl-ah:#a9831f;--cl-hh:#fff;--cl-ahh:#fff}
html[data-cl-day]{--cl-card:#ffffff;--cl-line:#c8c8c8;--cl-bg:#f6f3ec;--cl-hov:#ebe7dc;--cl-btnbg:#f6f3ec;--cl-btnbd:#adadad;--cl-txt:#1b1b1b;--cl-inp:#f6f3ec;--cl-g:#1f6b3a;--cl-gt:#0a4a1e;--cl-r:#8f1212;--cl-rt:#8f1212;--cl-a:#8a6414;--cl-at:#6b4500;--cl-gh:#2f8f5b;--cl-rh:#c14d4d;--cl-ah:#e0b63a;--cl-hh:#fff;--cl-ahh:#1b1b1b}
html:not([data-cl-ph]){overflow:hidden !important}
html:not([data-cl-ph])::-webkit-scrollbar,html:not([data-cl-ph]) ::-webkit-scrollbar{width:6px !important;height:6px !important}
html:not([data-cl-ph]),html:not([data-cl-ph]) body{background:var(--cl-bg) !important}
html:not([data-cl-ph]) body{padding:0 !important;margin:0 !important;max-width:none !important;min-width:0 !important;text-align:left !important}
html:not([data-cl-ph]) body>br,html:not([data-cl-ph]) body h2.cl-sec{display:none !important}
html:not([data-cl-ph]) body header{display:flex !important;width:100% !important;box-sizing:border-box !important;background:var(--cl-card) !important;border:1px solid var(--cl-line) !important;border-top:0 !important;border-bottom:0 !important;border-radius:0 !important;padding:2px 16px 8px !important}
html:not([data-cl-ph]) body .twrap{display:block !important;width:100% !important;box-sizing:border-box !important;background:var(--cl-card) !important;border:1px solid var(--cl-line) !important;border-top:0 !important;border-radius:0 0 12px 12px !important;padding:0 16px 8px !important}
html:not([data-cl-ph]) body .twrap:has(~ #nodeForm){border-bottom:0 !important;border-radius:0 !important}
html:not([data-cl-ph]) body table.grid{width:100% !important;min-width:0 !important;margin:0 !important;border-radius:0 !important;overflow:visible !important}
html:not([data-cl-ph]) body table.grid thead tr:first-child{display:none !important}
html:not([data-cl-ph]) body table tr th,html:not([data-cl-ph]) body table tr td{border-left:0 !important;border-right:0 !important;border-top:0 !important;border-radius:0 !important;border-bottom:1px solid var(--cl-line) !important;text-align:left}
html:not([data-cl-ph]) body table.favs tbody tr:last-child td{border-bottom:0 !important}
html:not([data-cl-ph]) body table.favs th,html:not([data-cl-ph]) body table.grid th{text-transform:uppercase !important;letter-spacing:.06em !important;font-size:11px !important;font-weight:600 !important;padding:8px !important}
html:not([data-cl-ph]) body table.favs td,html:not([data-cl-ph]) body table.grid td{padding:5px 8px !important}
html:not([data-cl-ph]) body table.favs tr>:first-child,html:not([data-cl-ph]) body table.grid tr>:first-child{padding-left:12px !important}
html:not([data-cl-ph]) body table.favs tr>:last-child,html:not([data-cl-ph]) body table.grid tr>:last-child{padding-right:12px !important}
html:not([data-cl-ph]) body table.favs thead tr,html:not([data-cl-ph]) body table.grid thead tr,html:not([data-cl-ph]) body table.grid tr.gColor td{background:var(--cl-card) !important}
html:not([data-cl-ph]) body table.favs tbody tr:hover,html:not([data-cl-ph]) body table.grid tbody tr:hover{background:var(--cl-hov) !important}
html:not([data-cl-ph]) body table.favs td.cl-fn{background-image:linear-gradient(var(--cl-card),var(--cl-card)) !important}
html:not([data-cl-ph]) body table.favs tbody tr:hover td.cl-fn{background-image:linear-gradient(var(--cl-hov),var(--cl-hov)) !important}
html:not([data-cl-ph]) body form#nodeForm{display:block !important;width:100% !important;max-width:none !important;margin:0 !important;box-sizing:border-box !important;background:var(--cl-card) !important;border:1px solid var(--cl-line) !important;border-top:0 !important;border-radius:0 0 12px 12px !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm fieldset{display:grid !important;grid-template-columns:repeat(auto-fill,minmax(max(96px,calc((100% - 32px) / 5)),1fr));gap:8px;align-items:center;width:100% !important;margin:0 !important;box-sizing:border-box !important;border:0 !important;border-radius:0 !important;padding:6px 16px 16px !important;background:none !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm fieldset>br{display:none !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm input[type=text]#node{width:100% !important;height:38px !important;box-sizing:border-box !important;margin:0 !important;padding:0 8px !important;font-size:15px !important;background:var(--cl-inp) !important;border:1px solid var(--cl-line) !important;border-radius:8px !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm input[type=button],html:not([data-cl-ph]) body #nodeForm#nodeForm input[type=submit],html:not([data-cl-ph]) body #nodeForm#nodeForm button{width:100% !important;height:38px !important;min-height:38px !important;box-sizing:border-box !important;margin:0 !important;padding:0 4px !important;font-size:13.5px !important;font-weight:500 !important;white-space:nowrap !important;color:var(--cl-txt) !important;border:1px solid var(--cl-btnbd) !important;border-radius:8px !important;cursor:pointer}
html:not([data-cl-ph]) body #nodeForm input[type=button],html:not([data-cl-ph]) body #nodeForm input[type=submit],html:not([data-cl-ph]) body #nodeForm button{background:var(--cl-btnbg) !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm :is([data-a="connect"],input[type=button][value="Connect"]){border-color:var(--cl-g) !important;color:var(--cl-gt) !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm :is([data-a="disconnect"],input[type=button][value="Disconnect"]){border-color:var(--cl-r) !important;color:var(--cl-rt) !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm :is([data-a="monitor"],input[type=button][value="Monitor"]){border-color:var(--cl-a) !important;color:var(--cl-at) !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm #cl-permwrap{display:flex !important;align-items:center;justify-content:center;gap:6px;margin:0 !important;vertical-align:baseline !important;white-space:nowrap}
html:not([data-cl-ph]) body #nodeForm#nodeForm #cl-permwrap label{font-size:13px !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm input[type=checkbox]{transform:none !important;margin:0 !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm #cl-echo-note{grid-column:1/-1;margin:2px 0 0 !important;text-align:left !important;font-size:12px}
html:not([data-cl-ph]) body>h2:has(+ #cl-favscroll),html:not([data-cl-ph]) body>h2:has(+ table.favs){margin:16px 0 0 !important;padding:12px 16px 8px !important;background:var(--cl-card);border:1px solid var(--cl-line);border-bottom:0;border-radius:12px 12px 0 0;text-align:left;font-style:normal !important;font-size:16px;color:#9ecbff !important;font-weight:700}
html:not([data-cl-ph]) body table.favs{overflow:visible !important;display:table !important;width:100% !important;max-width:none !important;margin:0 !important;box-sizing:border-box !important;background:none;border:0 !important;border-radius:0 !important}
html:not([data-cl-ph]) body #cl-mac{width:100% !important;margin:16px 0 0 !important;border-radius:12px !important;background:var(--cl-card) !important}
/* 1.7.20-rc3: pointing the mouse at Connect, Disconnect or Monitor fills the whole button green, red or yellow before any click (Local Mon and the other buttons keep their plain hover) */
html:not([data-cl-ph]) body #nodeForm#nodeForm :is([data-a="connect"],input[type=button][value="Connect"]):hover{background:var(--cl-gh) !important;border-color:var(--cl-gh) !important;color:var(--cl-hh) !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm :is([data-a="disconnect"],input[type=button][value="Disconnect"]):hover{background:var(--cl-rh) !important;border-color:var(--cl-rh) !important;color:var(--cl-hh) !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm :is([data-a="monitor"],input[type=button][value="Monitor"]):hover{background:var(--cl-ah) !important;border-color:var(--cl-ah) !important;color:var(--cl-ahh) !important}
/* 1.7.20-rc4: only the Favorites list scrolls (its heading row stays in view); the top part (connection table, buttons) stays in place and grows; the Quick actions box stays below */
html:not([data-cl-ph]) body{display:flex !important;flex-direction:column;height:100vh !important;overflow-y:auto !important;overflow-x:hidden !important;box-sizing:border-box !important}
html:not([data-cl-ph]) body>*{flex:0 0 auto}
html:not([data-cl-ph]) body>#cl-favscroll{flex:0 0 auto;min-height:0;max-height:var(--cl-fmax,none);overflow-y:auto;overflow-x:hidden;background:var(--cl-card);border:1px solid var(--cl-line);border-top:0;border-radius:0 0 12px 12px}
html:not([data-cl-ph]) body>#cl-favscroll table.favs thead th{position:sticky;top:0;z-index:2;background:var(--cl-card) !important;box-shadow:0 1px 0 var(--cl-line)}
html:not([data-cl-ph]) body>input.small{align-self:flex-start;margin:8px 16px 0}
html:not([data-cl-ph]) body>#cl-mac{margin-bottom:8px !important}

/* 1.7.20-rc6: Edit macros: its own small button, same size and style as Restart Asterisk, right beside it (PC) */
html:not([data-cl-ph]) body>#cl-botrow{display:inline-grid;grid-auto-flow:column;grid-auto-columns:1fr;align-self:flex-start;align-items:stretch;gap:8px;margin:8px 16px 0}
html:not([data-cl-ph]) #cl-botrow>input.small{margin:0 !important;width:auto !important}
html:not([data-cl-ph]) #cl-botrow a.cl-mac-edit{display:block;box-sizing:border-box;margin:0;padding:1px 6px;font:11px/13.75px Verdana,Arial,Helvetica,sans-serif !important;text-align:center;white-space:nowrap;background:#222 !important;color:#d3d8df !important;border:1px solid #333;border-radius:3px;cursor:pointer;text-decoration:none}
html:not([data-cl-ph]) #cl-botrow a.cl-mac-edit:hover{background:#2c2c2c !important}
html:not([data-cl-ph]) #cl-botrow a.cl-mac-edit.off{color:#777 !important;cursor:not-allowed}
html:not([data-cl-ph]) #cl-mac .cl-mac-edrow:empty{display:none}
/* 1.7.20-rc5: thin silver line between the connection table and the Node#/Connect/Disconnect/Monitor buttons */
html:not([data-cl-ph]) body form#nodeForm{position:relative}
html:not([data-cl-ph]) body form#nodeForm::before{content:"";position:absolute;top:0;left:16px;right:16px;height:1px;background:#8d99a8;opacity:.75}
html[data-cl-day]:not([data-cl-ph]) body form#nodeForm::before{background:#9aa4af;opacity:1}
html[data-cl-day] #cl-botrow a.cl-mac-edit{background:#f6f3ec !important;color:#1b1b1b !important;border-color:#adadad !important}
html[data-cl-day] #cl-botrow a.cl-mac-edit:hover{background:#f6f3ec !important}
html[data-cl-day] #cl-botrow a.cl-mac-edit.off{color:#777 !important}
/* 1.7.20-rc6: Favorites heading left and blue like the others; Description left, # Links centered; lighter headings; Quick actions in one neat row */
html[data-cl-day] body>h2:has(+ #cl-favscroll),html[data-cl-day] body>h2:has(+ table.favs){color:#08305c !important}
html:not([data-cl-ph]) body table.favs th:nth-child(4),html:not([data-cl-ph]) body table.favs td:nth-child(4){text-align:left !important}
html:not([data-cl-ph]) body table.favs th:last-child,html:not([data-cl-ph]) body table.favs td:last-child{text-align:center !important}
html:not([data-cl-ph]):not([data-cl-day]) body table.favs th,html:not([data-cl-ph]):not([data-cl-day]) body table.grid th{color:#a9b5c5 !important}
html:not([data-cl-ph]) body #cl-mac{display:flex !important;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:2px 14px;padding:6px 14px !important}
html:not([data-cl-ph]) #cl-mac .cl-mac-lab{margin:0 !important;flex:0 0 auto}
html:not([data-cl-ph]) #cl-mac .cl-mac-edrow{margin:0 !important;flex:0 0 auto}
html:not([data-cl-ph]) #cl-mac .cl-mac-note{margin:0 !important;flex:1 1 auto;text-align:right}
html:not([data-cl-ph]) #cl-mac .cl-mac-row{flex:1 1 100%;order:3;margin-top:4px}
html:not([data-cl-ph]) #cl-mac .cl-mac-row:empty{display:none}
/* 1.7.20-rc6: one alignment, one corner radius for buttons, one border color for the three cards */
html:not([data-cl-ph]) body .twrap table.grid tr>:first-child{padding-left:0 !important}
html:not([data-cl-ph]) body .twrap table.grid tr>:last-child{padding-right:0 !important}
html:not([data-cl-ph]) body table.favs tr>:first-child{padding-left:16px !important}
html:not([data-cl-ph]) body table.favs tr>:last-child{padding-right:16px !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm :is(input[type=button],input[type=submit],button,input[type=text]#node){border-radius:8px !important}
html:not([data-cl-ph]) #cl-botrow>input.small,html:not([data-cl-ph]) #cl-botrow a.cl-mac-edit{border-radius:6px !important}
html:not([data-cl-ph]) body #cl-mac,html[data-cl-day]:not([data-cl-ph]) body #cl-mac{border-color:var(--cl-line) !important}
/* 1.7.20-rc6 extras (looks only) */
html:not([data-cl-ph]) body table.favs td,html:not([data-cl-ph]) body table.grid td{font-variant-numeric:tabular-nums}
html:not([data-cl-ph]) body #nodeForm input[type=text]:focus{outline:none !important;border-color:#5b9bd5 !important;box-shadow:0 0 0 2px rgba(91,155,213,.25)}
html[data-cl-day]:not([data-cl-ph]) body #nodeForm input[type=text]:focus{border-color:#1c5596 !important}
/* 1.7.20-rc7: quiet gray lines (orange means "reconnect" elsewhere), same row height in both tables, Restart Asterisk / Edit macros dressed like the other panel buttons */
/* 1.7.21: the Quick actions buttons are the same small size and look as Restart Asterisk and Edit macros (PC only) */
html:not([data-cl-ph]) #cl-mac .cl-mac-row{gap:8px;justify-content:flex-start}
html:not([data-cl-ph]) #cl-mac button.cl-mb{box-sizing:border-box !important;min-height:0 !important;margin:0 !important;padding:1px 6px !important;font:11px/13.75px Verdana,Arial,Helvetica,sans-serif !important;border-radius:8px !important;border:1px solid var(--cl-btnbd) !important;background:var(--cl-btnbg) !important;color:var(--cl-txt) !important}
html:not([data-cl-ph]) #cl-mac button.cl-mb:hover:not([disabled]){background:var(--cl-hov) !important}
html:not([data-cl-ph]) #cl-mac button.cl-mb[disabled]{opacity:.55;cursor:not-allowed}
html:not([data-cl-ph]) body table.grid tr.cl-lk{display:none !important}
html[data-cl-ph] body table.grid tr.cl-one{display:none !important}
/* 1.7.24 (PC): the "N nodes linked (x direct, y adjacent)" text sits in the heading row of the node table, between "Node Info" and "Received", starting where the descriptions start (no extra row, no extra height; same gray as before) */
html:not([data-cl-ph]) body .twrap{position:relative}
html:not([data-cl-ph]) body .twrap>.cl-lkt{position:absolute;display:flex;align-items:center;font-size:11px;font-weight:400;letter-spacing:0;text-transform:none;color:#8a97a8;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;pointer-events:none}
html[data-cl-day]:not([data-cl-ph]) body .twrap>.cl-lkt{color:#34404d}
html[data-cl-cls]:not([data-cl-day]):not([data-cl-ph]) body .twrap>.cl-lkt{color:#888}

/* 1.7.21-rc2: the # column is a thin colored bar on the row's left edge (red while keyed, fading as before) instead of a filled cell; CPU Temp small gray right; more room above the Favorites header; soft shadow under the header of a scrolled list */
html:not([data-cl-ph]) body table.favs td:first-child.cl-fk,html:not([data-cl-ph]) body table.favs td:first-child.cl-fl,html:not([data-cl-ph]) body table.favs td:first-child.cl-fn,html:not([data-cl-ph]) body table.favs td:first-child.cl-fo{background-image:none !important;background-color:transparent !important;color:var(--cl-txt) !important}
html:not([data-cl-ph]) body table.favs td:first-child.cl-fk{box-shadow:inset 3px 0 0 var(--clbar,rgba(224,70,70,.5)) !important}
html:not([data-cl-ph]) body table.favs td:first-child.cl-fl{box-shadow:inset 3px 0 0 rgba(53,208,127,.6) !important}
html:not([data-cl-ph]) body table.favs td:first-child.cl-fo{box-shadow:inset 3px 0 0 #e04646 !important}
html:not([data-cl-ph]) header{display:flex !important;align-items:baseline}
html[data-cl-ph],html[data-cl-ph] body{overflow-x:hidden !important}
html[data-cl-ph] #cl-favscroll{overflow-x:auto}
html[data-cl-ph] body table.favs th,html[data-cl-ph] body table.favs td{padding-left:3px !important;padding-right:3px !important}
/* 1.7.22 (PC panel): in the connection table the description in Node info starts on one straight line: the callsign gets a fixed-width slot (a longer callsign pushes only its own row), and a description that wraps lines up under itself (hanging indent) */
html:not([data-cl-ph]) body table.grid td:has(> a.cl-qrz:first-child){--cw:5.6em;padding-left:calc(10px + var(--cw)) !important;text-indent:calc(-1 * var(--cw))}
html:not([data-cl-ph]) body table.grid td > a.cl-qrz:first-child{display:inline-block;min-width:var(--cw);box-sizing:border-box;text-indent:0;margin-right:0 !important;white-space:nowrap}
html:not([data-cl-ph]) body .cl-mc{display:none !important}
html:not([data-cl-ph]) body table.grid th:nth-child(2){width:52%}
html:not([data-cl-ph]) body table.grid td:nth-child(2) a{margin-right:.6em}
html:not([data-cl-ph]) body table.grid th:nth-child(n+3),html:not([data-cl-ph]) body table.grid td:nth-child(n+3){padding-left:12px !important}
html:not([data-cl-ph]) header #cl-temp{float:none;margin:0 0 0 auto !important;font-size:11px !important;color:#7d8998 !important;font-weight:400 !important;white-space:nowrap}
html[data-cl-day]:not([data-cl-ph]) header #cl-temp{color:#34404d !important}
/* 1.7.25 (PC): the CPU Temp readout is shown on the page's top bar (right end) instead of in this box; a phone keeps it here */
html:not([data-cl-ph]) header #cl-temp{display:none !important}
html:not([data-cl-ph]) body table.favs th{padding-top:12px !important}
html:not([data-cl-ph]) body>#cl-favscroll.sc thead th{box-shadow:0 1px 0 var(--cl-line),0 8px 8px -6px rgba(0,0,0,.5) !important}
html[data-cl-day]:not([data-cl-ph]) body>#cl-favscroll.sc thead th{box-shadow:0 1px 0 var(--cl-line),0 8px 8px -6px rgba(0,0,0,.25) !important}
/* 1.7.21-rc2: Restart Asterisk and Edit macros on the Quick actions heading line (right), box ends level with the left column; same soft hover in all tables; # Links pill */
html:not([data-cl-ph]) #cl-mac>#cl-botrow{order:5;display:inline-grid;grid-auto-flow:column;grid-auto-columns:1fr;gap:8px;margin:0 0 0 auto !important;align-self:center}
html:not([data-cl-ph]) body>#cl-mac{margin-bottom:0 !important}
html:not([data-cl-ph]) body{padding-bottom:0 !important}
html:not([data-cl-ph]) body table.favs tbody tr:hover,html:not([data-cl-ph]) body table.grid tbody tr:hover{background:var(--cl-hov) !important}
html[data-cl-day]:not([data-cl-ph]) body table.favs tbody tr:hover,html[data-cl-day]:not([data-cl-ph]) body table.grid tbody tr:hover{background:#ebe7dc !important}
html:not([data-cl-ph]) body table.favs td.cl-lkb{background-image:none !important;background-color:transparent !important;position:relative;isolation:isolate;color:#e3eefb !important}
html:not([data-cl-ph]) body table.favs td.cl-lkb::before{content:"";position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);height:22px;width:calc(var(--clw,1) * 1ch + 20px);border-radius:999px;background:rgba(91,155,213,.30);z-index:-1}
html[data-cl-day]:not([data-cl-ph]) body table.favs td.cl-lkb{color:#08305c !important}
html[data-cl-day]:not([data-cl-ph]) body table.favs td.cl-lkb::before{background:rgba(30,90,160,.42)}
html[data-cl-day]:not([data-cl-ph]) body table.favs td.nodeNum.cl-gn::before,html[data-cl-day]:not([data-cl-ph]) body table.favs td.nodeNum.cl-fmr::before,html[data-cl-day]:not([data-cl-ph]) body table.favs td.nodeNum.cl-fml::before{background:rgba(30,90,160,.42)}
html[data-cl-day]:not([data-cl-ph]) body table.favs td.nodeNum.cl-gn,html[data-cl-day]:not([data-cl-ph]) body table.favs td.nodeNum.cl-gn a,html[data-cl-day]:not([data-cl-ph]) body table.favs td.nodeNum.cl-fmr,html[data-cl-day]:not([data-cl-ph]) body table.favs td.nodeNum.cl-fml{color:#08305c !important}
/* 1.7.21: Quick actions box only as tall as its small buttons (heading like Favorites, buttons centered); Favorites node numbers have two states only (connected now = soft navy tag, otherwise plain text) with a small legend; same row height and header line as the two lists on the left */
html:not([data-cl-ph]) body #cl-mac{flex-wrap:nowrap !important;gap:12px !important;padding:6px 16px !important;min-height:0 !important}
html:not([data-cl-ph]) #cl-mac .cl-mac-lab{order:1;font-size:13px !important;font-weight:500;color:#8a97a8 !important;white-space:nowrap}
html[data-cl-day]:not([data-cl-ph]) #cl-mac .cl-mac-lab{color:#34404d !important}
html:not([data-cl-ph]) #cl-mac .cl-mac-row{order:2;flex:1 1 auto !important;margin:0 !important;justify-content:center !important;flex-wrap:wrap}
html:not([data-cl-ph]) #cl-mac .cl-mac-note{order:3;flex:0 1 auto !important;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
html:not([data-cl-ph]) #cl-mac .cl-mac-edrow{order:4}
html:not([data-cl-ph]) body table.favs td.nodeNum:not(.cl-gn):not(.cl-fmr):not(.cl-fml),html:not([data-cl-ph]) body table.favs td.nodeNum:not(.cl-gn):not(.cl-fmr):not(.cl-fml) a{color:var(--cl-txt) !important}
html:not([data-cl-ph]) body table.favs td.nodeNum.cl-fmr,html:not([data-cl-ph]) body table.favs td.nodeNum.cl-fml{background-image:none !important;background-color:transparent !important;position:relative;isolation:isolate}
html:not([data-cl-ph]) body table.favs td.nodeNum.cl-fmr::before,html:not([data-cl-ph]) body table.favs td.nodeNum.cl-fml::before{content:"";position:absolute;left:-2px;top:50%;transform:translateY(-50%);height:22px;width:calc(var(--clw,6) * 1ch + 20px);border-radius:999px;background:rgba(91,155,213,.30);z-index:-1}
html:not([data-cl-ph]) body table.favs td.nodeNum.cl-fmr,html:not([data-cl-ph]) body table.favs td.nodeNum.cl-fml,html:not([data-cl-ph]) body table.favs td.nodeNum.cl-fmr a,html:not([data-cl-ph]) body table.favs td.nodeNum.cl-fml a{color:#e3eefb !important}
html[data-cl-day]:not([data-cl-ph]) body table.favs td.nodeNum.cl-fmr,html[data-cl-day]:not([data-cl-ph]) body table.favs td.nodeNum.cl-fml{color:#fff !important}
html:not([data-cl-ph]) body table.favs td,html:not([data-cl-ph]) body table.grid td{padding-top:7px !important;padding-bottom:7px !important}
html:not([data-cl-ph]):not([data-cl-day]) body table.favs th,html:not([data-cl-ph]):not([data-cl-day]) body table.grid th{border-bottom-color:#2a3a4e !important}
html[data-cl-day]:not([data-cl-ph]) body table.favs th,html[data-cl-day]:not([data-cl-ph]) body table.grid th{border-bottom-color:#a8a8a8 !important}
html:not([data-cl-ph]) #cl-mac .cl-mac-note{color:#8a97a8 !important}
html[data-cl-day]:not([data-cl-ph]) #cl-mac .cl-mac-note{color:#34404d !important}
html:not([data-cl-ph]) body #nodeForm#nodeForm #cl-echo-note{font-size:11px !important;color:#7d8998 !important}
html[data-cl-day]:not([data-cl-ph]) body #nodeForm#nodeForm #cl-echo-note{color:#34404d !important}
html:not([data-cl-ph]) body table.favs td,html:not([data-cl-ph]) body table.grid td{line-height:18px !important}
html:not([data-cl-ph]) #cl-botrow>input.small,html:not([data-cl-ph]) #cl-botrow a.cl-mac-edit{border-radius:8px !important;border-color:var(--cl-btnbd) !important;background:var(--cl-btnbg) !important;color:var(--cl-txt) !important}
html:not([data-cl-ph]) #cl-botrow a.cl-mac-edit:hover,html:not([data-cl-ph]) #cl-botrow>input.small:hover{background:var(--cl-hov) !important}
/* 1.7.4-rc2: light background (the page sets data-cl-day on this panel while its day / night icon is on "light"): the same panel in soft neutral light gray colors, never pure white */
html[data-cl-day],html[data-cl-day] body{background:#f6f3ec !important;color:#1b1b1b !important}
html[data-cl-day] ::-webkit-scrollbar{background:transparent !important}
/* 1.8.6 (day only): darker, a little heavier print */
html[data-cl-day] table.favs tbody td,html[data-cl-day] table.grid tbody td{font-weight:500 !important}
html[data-cl-day] table.favs thead th,html[data-cl-day] table.grid thead th{color:#1b1b1b !important;font-weight:700 !important;font-size:12px !important}
html[data-cl-day] #cl-mac,html[data-cl-day] #cl-permwrap label{font-weight:500 !important}
html[data-cl-day] ::-webkit-scrollbar-thumb{background:#b9c1cb !important}
html[data-cl-day] ::-webkit-scrollbar-thumb:hover{background:#9aa5b2 !important}
html[data-cl-day] a{color:#062f5c !important}
html[data-cl-day] header{background:#f6f3ec !important;color:#08305c !important;border-bottom-color:#c8c8c8 !important}
html[data-cl-day] h1,html[data-cl-day] h2,html[data-cl-day] h3{color:#08305c !important}
html[data-cl-day] table.favs thead tr,html[data-cl-day] table.grid thead tr,html[data-cl-day] table.grid tr.gColor td{background:#f6f3ec !important}
html[data-cl-day] table.favs th,html[data-cl-day] table.grid th{color:#3a3a3a !important}
html[data-cl-day] table.favs td,html[data-cl-day] table.grid td,html[data-cl-day] table.favs th,html[data-cl-day] table.grid th{border-bottom-color:#c8c8c8 !important}
html[data-cl-day] table.favs tbody tr:hover,html[data-cl-day] table.grid tbody tr:hover{background:#ebe7dc !important}
html[data-cl-day] table.grid tr.tColor td,html[data-cl-day] table.grid tr.rColor td,html[data-cl-day] table.grid tr.rColor td a{background-color:#efd2d2 !important;color:#1b1b1b !important}
html[data-cl-day] td.nodeNum,html[data-cl-day] td.nodeNum a{color:#0a4a1e !important}
html[data-cl-day] table.favs td.cl-fk,html[data-cl-day] table.favs td.cl-fl,html[data-cl-day] td.nodeNum.cl-gn,html[data-cl-day] td.nodeNum.cl-gn a,html[data-cl-day] td.nodeNum.cl-fmr,html[data-cl-day] td.nodeNum.cl-fml{color:#fff !important}
html[data-cl-day] table.favs td.cl-fn{background-image:linear-gradient(#f6f3ec,#f6f3ec) !important}
html[data-cl-day] table.favs tbody tr:hover td.cl-fn{background-image:linear-gradient(#ebe7dc,#ebe7dc) !important}
html[data-cl-day] a.cl-echo-call,html[data-cl-day] a.cl-echo-call:visited{color:#000 !important}
html[data-cl-day] #cl-echo-note,html[data-cl-day] #cl-temp{color:#3a3a3a !important}
html[data-cl-day] input[type=text],html[data-cl-day] input[type=number],html[data-cl-day] input[type=password],html[data-cl-day] select,html[data-cl-day] textarea{background:#f6f3ec !important;color:#1b1b1b !important;border-color:#adadad !important}
html[data-cl-day] input[type=button],html[data-cl-day] input[type=submit],html[data-cl-day] button,html[data-cl-day] .button1{background:#f6f3ec !important;color:#1b1b1b !important;border-color:#adadad !important}
html[data-cl-day] input[type=button]:hover,html[data-cl-day] input[type=submit]:hover,html[data-cl-day] button:hover{background:#cfd6de !important}
html[data-cl-day] #nodeForm fieldset{border-color:#adadad !important}
html[data-cl-day] #nodeForm input[data-a="connect"]{border:3px double #1f6b3a !important}
html[data-cl-day] #nodeForm input[data-a="disconnect"]{border:3px double #8f1212 !important}
html[data-cl-day] #nodeForm input[data-a="monitor"],html[data-cl-day] #nodeForm input[data-a="localmonitor"]{border:2px solid #8a6414 !important}
html[data-cl-day] body:has(#sw-mark) #nodeForm[data-cl-mode="N"] input[data-a="connect"]{background:#c6dfcd !important}
html[data-cl-day] body:has(#sw-mark) #nodeForm[data-cl-mode="R"] input[data-a="monitor"],html[data-cl-day] body:has(#sw-mark) #nodeForm[data-cl-mode="L"] input[data-a="localmonitor"]{background:#eadcab !important}
html[data-cl-day] body:has(#sw-mark) #nodeForm[data-cl-mode="T"] input[data-a="disconnect"]{background:#f0c9c9 !important}
html[data-cl-day] #statmsg{color:#1b1b1b !important}
html[data-cl-day] #scanmsg{color:#3a3a3a !important}
html[data-cl-day] #cl-mac .cl-mac-lab{color:#3a3a3a !important}
html[data-cl-day] #cl-mac{border-color:#3a6798 !important}
html[data-cl-day] #cl-mac button.cl-mb{background:#c9d8e8 !important;border-color:#3a6798 !important;color:#0e2f52 !important}
html[data-cl-day] #cl-mac button.cl-mb:hover{background:#d0d9e2 !important}
html[data-cl-day] #cl-mac button.cl-mb[disabled]{background:#e0e0e0 !important;border-color:#c8c8c8 !important;color:#5c5c5c !important}
html[data-cl-day] #cl-mac a.cl-mac-edit{color:#062f5c !important}
html[data-cl-day] #cl-mac a.cl-mac-edit.off{color:#5c5c5c !important}
html[data-cl-day] #cl-mac .cl-mac-note{color:#6b4500 !important}
html[data-cl-day] .cl-ov .cl-it button.cl-del{color:#8f1212 !important}
html[data-cl-day] table.favs tbody td:nth-child(7)[style*="rgb"]{color:#fff !important}
/* 1.8.6 (day only): the shaded # Links pill (text on a pale pill) keeps dark blue print; the white print above is for a solid colored cell */
html[data-cl-day]:not([data-cl-ph]) body table.favs tbody td.cl-lkb{color:#08305c !important}
/* 1.8.6 (day only): the number cell of a lit favorite (the page sets data-cl-lk to k = red fill or t = orange fill) has white print, desktop and phone (it was dark print on the dark red or orange fill) */
html[data-cl-day]:not([data-cl-ph]) body table.favs tbody td[data-cl-lk]:not([data-cl-lk=""]),html[data-cl-day][data-cl-ph] table.favs tbody td[data-cl-lk]:not([data-cl-lk=""]){color:#fff !important}
/* 1.8.6 (day only): print on the pale blue pill of a linked, monitored or local-monitored favorite is dark blue (it was white on pale blue: desktop monitor rows and phone linked rows; phone monitor rows are amber cells and keep white print) */
html[data-cl-day]:not([data-cl-ph]) body table.favs tbody td.nodeNum.cl-fmr,html[data-cl-day]:not([data-cl-ph]) body table.favs tbody td.nodeNum.cl-fmr a,html[data-cl-day]:not([data-cl-ph]) body table.favs tbody td.nodeNum.cl-fml,html[data-cl-day]:not([data-cl-ph]) body table.favs tbody td.nodeNum.cl-fml a{color:#08305c !important}
html[data-cl-day][data-cl-ph] table.favs tbody td.nodeNum.cl-gn:not(.cl-fmr):not(.cl-fml),html[data-cl-day][data-cl-ph] table.favs tbody td.nodeNum.cl-gn:not(.cl-fmr):not(.cl-fml) a{color:#08305c !important}
html[data-cl-day] td.nodeNum[data-cl-fm]{color:#fff !important}
html[data-cl-day] table.grid tr.lColor td,html[data-cl-day] table.grid tr.bColor td,html[data-cl-day] table.grid tr.cColor td.nodeNum{color:#fff !important}
/* 1.9.6: Favorites grow with the panel page and the whole right side scrolls as one (like Classic) in every look. rc2: when the right side reaches its end the left page does not start to move */
html:not([data-cl-ph]),html:not([data-cl-ph]) body{overscroll-behavior:contain}
html:not([data-cl-ph]) body>#cl-favscroll{flex:none;min-height:0;max-height:none;overflow:visible}
html[data-cl-cls]:not([data-cl-day]){--cl-card:#111;--cl-line:#2a2a2a;--cl-bg:#111;--cl-hov:#1c1c1c;--cl-btnbg:#222;--cl-btnbd:#333;--cl-txt:#e6e6e6;--cl-inp:#1c1c1c}
html[data-cl-cls]:not([data-cl-day]),html[data-cl-cls]:not([data-cl-day]) body{background:#111 !important;color:#e6e6e6 !important}
html[data-cl-cls]:not([data-cl-day]) ::-webkit-scrollbar{background:transparent !important}
html[data-cl-cls]:not([data-cl-day]) ::-webkit-scrollbar-thumb{background:#444 !important}
/* rc19: Firefox (no ::-webkit-scrollbar): the standard thin bar in the same dim colors */
@supports not selector(::-webkit-scrollbar){
html:not([data-cl-ph]),html:not([data-cl-ph]) body>#cl-favscroll{scrollbar-width:thin !important;scrollbar-color:#2e3b4d transparent !important}
html[data-cl-day]:not([data-cl-ph]),html[data-cl-day]:not([data-cl-ph]) body>#cl-favscroll{scrollbar-color:#b9c1cb transparent !important}
html[data-cl-cls]:not([data-cl-day]):not([data-cl-ph]),html[data-cl-cls]:not([data-cl-day]):not([data-cl-ph]) body>#cl-favscroll{scrollbar-color:#444 transparent !important}
}
html[data-cl-cls]:not([data-cl-day]) header{background:#111 !important;border-bottom-color:#2a2a2a !important}
html[data-cl-cls]:not([data-cl-day]) table.favs thead tr,html[data-cl-cls]:not([data-cl-day]) table.grid thead tr,html[data-cl-cls]:not([data-cl-day]) table.grid tr.gColor td{background:#111 !important}
html[data-cl-cls]:not([data-cl-day]) table.favs td,html[data-cl-cls]:not([data-cl-day]) table.grid td,html[data-cl-cls]:not([data-cl-day]) table.favs th,html[data-cl-cls]:not([data-cl-day]) table.grid th{border-bottom-color:#2a2a2a !important}
html[data-cl-cls]:not([data-cl-day]):not([data-cl-ph]) body table.favs th,html[data-cl-cls]:not([data-cl-day]):not([data-cl-ph]) body table.grid th{color:#999 !important;border-bottom-color:#3a3a3a !important}
html[data-cl-cls]:not([data-cl-day]) table.favs tbody tr:hover,html[data-cl-cls]:not([data-cl-day]) table.grid tbody tr:hover,html[data-cl-cls]:not([data-cl-day]):not([data-cl-ph]) body table.favs tbody tr:hover,html[data-cl-cls]:not([data-cl-day]):not([data-cl-ph]) body table.grid tbody tr:hover{background:#1c1c1c !important}
html[data-cl-cls]:not([data-cl-day]) table.favs td.cl-fn{background-image:linear-gradient(#111,#111) !important}
html[data-cl-cls]:not([data-cl-day]) input[type=text],html[data-cl-cls]:not([data-cl-day]) input[type=number],html[data-cl-cls]:not([data-cl-day]) input[type=password],html[data-cl-cls]:not([data-cl-day]) select,html[data-cl-cls]:not([data-cl-day]) textarea{background:#1c1c1c !important;border-color:#333 !important}
html[data-cl-cls]:not([data-cl-day]) input[type=button],html[data-cl-cls]:not([data-cl-day]) input[type=submit],html[data-cl-cls]:not([data-cl-day]) button,html[data-cl-cls]:not([data-cl-day]) .button1{background:#222 !important;border-color:#333 !important}
html[data-cl-cls]:not([data-cl-day]) a.menu{background:#111 !important;border-color:#2a2a2a !important}
html[data-cl-cls]:not([data-cl-day]) #nodeForm fieldset,html[data-cl-cls]:not([data-cl-day]) body #cl-mac,html[data-cl-cls]:not([data-cl-day]):not([data-cl-ph]) body #cl-mac{border-color:#2a2a2a !important}
html[data-cl-cls]:not([data-cl-day]) #cl-botrow a.cl-mac-edit,html[data-cl-cls]:not([data-cl-day]) #cl-mac button.cl-mb{background:#222 !important;border-color:#333 !important;color:#e6e6e6 !important}
/* 1.8: Quick actions (PC). The title and the red-outlined EDIT MACROS button sit centered in the gap under Favorites; the macro buttons are small pills, centered, in their own card below it (it grows taller when many wrap), with Restart Asterisk on its own line. The Favorites box is moved up under the connect buttons (thin gap). The phone keeps its layout. */
html:not([data-cl-ph]) body>h2:has(+ #cl-favscroll),html:not([data-cl-ph]) body>h2:has(+ table.favs){margin-top:5px !important}
/* 1.8: a clear closing line under the end of the Favorites list, above the Restart / title / EDIT MACROS row */
html:not([data-cl-ph]) body>#cl-favscroll{border-bottom:2px solid #3b5068 !important}
html[data-cl-day]:not([data-cl-ph]) body>#cl-favscroll{border-bottom:2px solid #6a819e !important}
html:not([data-cl-ph]) body #cl-mac#cl-mac{display:block !important;background:none !important;border:0 !important;padding:0 !important;margin:0 0 8px !important;width:100% !important;height:auto !important;overflow:visible !important;box-sizing:border-box}
html:not([data-cl-ph]) #cl-mac#cl-mac .cl-mac-lab{display:flex !important;flex:none;align-items:center;justify-content:center;gap:14px !important;margin:9px 0 !important}
html:not([data-cl-ph]) #cl-mac#cl-mac .cl-mac-ttl{font:500 12px Verdana,Arial,Helvetica,sans-serif !important;color:#8a97a8 !important;border:1px solid #6b5420;background:#171309;border-radius:8px;padding:3px 16px;white-space:nowrap}
html[data-cl-day]:not([data-cl-ph]) #cl-mac#cl-mac .cl-mac-ttl{color:#34404d !important;border-color:#d9b25c;background:#fff6dd}
html:not([data-cl-ph]) #cl-mac#cl-mac .cl-mac-edrow{display:none !important}
html:not([data-cl-ph]) #cl-mac#cl-mac a.cl-mac-edit{display:inline-block !important;margin:0 !important;border:2px solid #b4565a !important;border-radius:999px !important;padding:1px 12px !important;font:600 11px/13.75px Verdana,Arial,Helvetica,sans-serif !important;letter-spacing:.03em;background:transparent !important;color:#d3d8df !important;white-space:nowrap;text-decoration:none}
html[data-cl-day]:not([data-cl-ph]) #cl-mac#cl-mac a.cl-mac-edit{border-color:#b94a4e !important;color:#1b1b1b !important}
html:not([data-cl-ph]) #cl-mac#cl-mac a.cl-mac-edit.off{border-color:#8a4a4c !important;color:#777 !important}
html:not([data-cl-ph]) #cl-mac#cl-mac .cl-mac-card{display:flex;flex-direction:column;align-items:stretch;border:1px solid var(--cl-line);border-radius:12px;background:var(--cl-card);padding:10px 14px}
html:not([data-cl-ph]) #cl-mac#cl-mac .cl-mac-row{order:1;display:flex;flex:none !important;flex-wrap:wrap;justify-content:center !important;gap:6px 8px !important;margin:0 !important}
html:not([data-cl-ph]) #cl-mac#cl-mac button.cl-mb{padding:2px 8px !important;font:13px/16px Verdana,Arial,Helvetica,sans-serif !important;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;text-align:center}
html:not([data-cl-ph]) #cl-mac#cl-mac #cl-botrow{display:inline-flex !important;align-items:center;margin:0 !important;padding:0;border:0}
html:not([data-cl-ph]) #cl-mac#cl-mac #astrestart{margin:0 !important;border:2px solid #5b88bd !important;border-radius:999px !important;padding:1px 12px !important;cursor:pointer !important;transition:background-color .25s ease}
html:not([data-cl-ph]) #cl-mac#cl-mac a.cl-mac-edit{transition:background-color .25s ease}
/* 1.9.3: the green address pill (same size and shape as Restart Asterisk) */
html:not([data-cl-ph]) #cl-mac#cl-mac #cl-ipp{margin:0 10px 0 0 !important;border:2px solid #3fae5a !important;border-radius:999px !important;padding:1px 12px !important;cursor:pointer !important;width:auto !important;background:rgba(63,174,90,.16) !important;color:#8fe3a2 !important;transition:background-color .25s ease}
html:not([data-cl-ph]) #cl-mac#cl-mac #cl-ipp:hover{background:rgba(63,174,90,.38) !important;color:#fff !important}
html[data-cl-day]:not([data-cl-ph]) #cl-mac#cl-mac #cl-ipp{border-color:#1f7a36 !important;background:rgba(31,122,54,.12) !important;color:#14602a !important}
html[data-cl-day]:not([data-cl-ph]) #cl-mac#cl-mac #cl-ipp:hover{background:rgba(31,122,54,.3) !important;color:#0a3a18 !important}
html[data-cl-ph] #cl-ipp{display:none !important}
/* 1.9.3: the row never wraps: smaller gaps, and the title gives way (shortens with ...) before anything drops to a second line */
html:not([data-cl-ph]) #cl-mac#cl-mac .cl-mac-lab{flex-wrap:nowrap !important;gap:8px !important}
html:not([data-cl-ph]) #cl-mac#cl-mac #cl-ipp{margin:0 4px 0 0 !important}
html:not([data-cl-ph]) #cl-mac#cl-mac .cl-mac-ttl{padding:3px 10px !important;flex:0 1 auto !important;min-width:0 !important;overflow:hidden !important;text-overflow:ellipsis !important}
html:not([data-cl-ph]) #cl-mac#cl-mac #cl-botrow,html:not([data-cl-ph]) #cl-mac#cl-mac a.cl-mac-edit{flex:none !important;white-space:nowrap !important}
html:not([data-cl-ph]) #cl-mac#cl-mac #astrestart:hover{background:rgba(91,136,189,.38) !important;color:#fff !important}
html[data-cl-day]:not([data-cl-ph]) #cl-mac#cl-mac #astrestart:hover{background:rgba(47,106,168,.2) !important;color:#0a2c52 !important}
html:not([data-cl-ph]) #cl-mac#cl-mac a.cl-mac-edit:not(.off):hover{background:rgba(180,86,90,.38) !important;color:#fff !important}
html[data-cl-day]:not([data-cl-ph]) #cl-mac#cl-mac a.cl-mac-edit:not(.off):hover{background:rgba(185,74,78,.2) !important;color:#5a0f12 !important}
html[data-cl-day]:not([data-cl-ph]) #cl-mac#cl-mac #astrestart{border-color:#1d4f8a !important}
html:not([data-cl-ph]) #cl-mac#cl-mac .cl-mac-card:has(> .cl-mac-row:empty):not(:has(> .cl-mac-note:not(:empty))){display:none !important}
html:not([data-cl-ph]) #cl-mac#cl-mac .cl-mac-note{order:3;flex:none !important;text-align:center !important;white-space:normal !important;margin:6px 0 0 !important}
html[data-cl-ph] #cl-mac .cl-mac-card{display:contents}
/* 1.8: a macro button turns light blue under the mouse (only where there is a real mouse, so a tap on a phone leaves no sticky color; not on a disabled button) */
@media (hover:hover){
html #cl-mac#cl-mac button.cl-mb:hover:not([disabled]){background:#3d70a8 !important;border-color:#7fb0e6 !important;color:#fff !important}
html[data-cl-day] #cl-mac#cl-mac button.cl-mb:hover:not([disabled]){background:#9fc4ea !important;border-color:#2f68a6 !important;color:#0a2c52 !important}
}
html[data-cl-ph] #cl-mac a.cl-mac-edit{border:2px solid #b4565a !important;border-radius:999px !important;padding:1px 10px !important;font-weight:600 !important;letter-spacing:.03em}
html[data-cl-day][data-cl-ph] #cl-mac a.cl-mac-edit{border-color:#b94a4e !important}
html[data-cl-cls]:not([data-cl-day]):not([data-cl-ph]) #cl-mac .cl-mac-lab,html[data-cl-cls]:not([data-cl-day]) #cl-mac .cl-mac-note,html[data-cl-cls]:not([data-cl-day]) header #cl-temp{color:#999 !important}
/* 1.7.25 (PC): the faint "SW version" mark of the panel (it sat on top of the Quick actions row / under the CPU Temp) is kept in the page but not drawn; the version is shown at the top of the page and in the footer line. A phone keeps it as before. */
html:not([data-cl-ph]) #sw-mark{position:absolute !important;width:1px !important;height:1px !important;overflow:hidden !important;clip:rect(0 0 0 0) !important;white-space:nowrap !important}
/* 1.7.18: phone layout of the panel (only while the page sets data-cl-ph on a screen up to 700 px wide; a PC never gets it): smaller, even boxes */
html[data-cl-ph] #nodeForm fieldset{display:grid !important;grid-template-columns:repeat(6,1fr);gap:6px;padding:8px !important;margin:6px 0 !important;border:1px solid #2a2a2a !important;border-radius:6px}
html[data-cl-ph] #nodeForm fieldset>br,html[data-cl-ph] #nodeForm fieldset>label[for=node]{display:none !important}
html[data-cl-ph] #nodeForm #node{grid-column:1/7;width:100% !important;box-sizing:border-box;height:30px !important;min-height:30px !important;font-size:13px !important;margin:0 !important;padding:0 8px !important}
html[data-cl-ph] #nodeForm input[type=button],html[data-cl-ph] #nodeForm input[type=submit]{width:100% !important;box-sizing:border-box;height:30px !important;min-height:30px !important;font-size:12px !important;line-height:1 !important;padding:0 4px !important;margin:0 !important;border-width:1px !important;border-style:solid !important;border-radius:5px !important}
html[data-cl-ph] #nodeForm [data-a=connect]{grid-column:1/4;grid-row:3}
html[data-cl-ph] #nodeForm [data-a=disconnect]{grid-column:4/7;grid-row:3}
html[data-cl-ph] #nodeForm [data-a=monitor]{grid-column:1/3;grid-row:4}
html[data-cl-ph] #nodeForm [data-a=localmonitor]{grid-column:3/5;grid-row:4}
html[data-cl-ph] #nodeForm [data-a=dtmf]{grid-column:5/7;grid-row:4}
html[data-cl-ph] #nodeForm input.small[value="Add Favorite"]{grid-column:1/3;grid-row:5;font-size:11px !important}
html[data-cl-ph] #nodeForm #favedit{grid-column:3/5;grid-row:5;font-size:11px !important}
html[data-cl-ph] #nodeForm #favdel{grid-column:5/7;grid-row:5;font-size:11px !important}
html[data-cl-ph] #nodeForm #cl-permwrap{grid-column:1/7;grid-row:6;display:flex;align-items:center;gap:6px}
html[data-cl-ph] #nodeForm #cl-permwrap *{font-size:12px !important}
html[data-cl-ph] #nodeForm input#permanent{appearance:auto;-webkit-appearance:checkbox;width:14px !important;height:14px !important;min-height:0 !important;margin:0 !important}
html[data-cl-ph] #nodeForm #cl-echo-note{grid-column:1/7;grid-row:7;font-size:11px !important;line-height:1.25;text-align:left !important}
html[data-cl-ph] table.favs{font-size:11px !important;width:100% !important}
html[data-cl-ph] table.favs td,html[data-cl-ph] table.favs th{padding:3px 4px !important;font-size:11px !important;line-height:1.15 !important}
html[data-cl-ph] h2,html[data-cl-ph] .cl-sec{font-size:13px !important;margin:8px 0 4px !important}
html[data-cl-ph] table.grid{font-size:10px !important;table-layout:fixed;width:100% !important;min-width:0 !important}
html[data-cl-ph] .twrap{overflow-x:hidden !important}
html[data-cl-ph] table.grid td,html[data-cl-ph] table.grid th{padding:2px 2px !important;font-size:10px !important;overflow-wrap:anywhere}
html[data-cl-ph] #cl-mac,html[data-cl-ph] #cl-mac *{font-size:11px !important}
html[data-cl-ph] #cl-mac button,html[data-cl-ph] #cl-mac input{padding:2px 8px !important;min-height:26px !important;margin:2px !important}
CL_EOF_PANEL_CSS
}

emit_panel_js() { cat <<'CL_EOF_PANEL_JS'
// Runs inside the right-hand panel as function(doc, data).
// EchoLink stations (3 + their EchoLink number) in the Favorites list and the connection table: callsign in the name cell, and the leading 3 hidden on screen.
var ct = doc.getElementById('cputemp'), hd = doc.querySelector('header');
if (ct && hd) { var rawt = ct.textContent; var tb = doc.getElementById('cl-temp'); if (!tb) { tb = doc.createElement('span'); tb.id = 'cl-temp'; hd.appendChild(tb); }
  if (tb.getAttribute('data-raw') !== rawt || !tb.__stamp) { tb.setAttribute('data-raw', rawt); tb.__stamp = new Date(); }
  var sd = tb.__stamp, sh = sd.getHours(), sm = sd.getMinutes(); var stime = (sh % 12 || 12) + ':' + (sm < 10 ? '0' : '') + sm + ' ' + (sh >= 12 ? 'PM' : 'AM');
  var tt = rawt.replace(/\s+/g, ' ').replace(/\s*\/\s*-?[0-9.]+\s*\u00b0?\s*C\b/, '').replace(/\s*@\s*[0-9]{1,2}:[0-9]{2}(:[0-9]{2})?/, '').trim() + ' @ ' + stime;
  if (tb.textContent !== tt) tb.textContent = tt;
  // 1.7.25: at 135 degrees F or higher the CPU Temp text turns orange, at 170 BRIGHT red and bold (the node starts to slow itself down at about 176); below 170 it keeps its normal look. (1.7.21-rc4 text: the CPU Temp text turned red (the app's text is e.g. "CPU Temp: 105°F / 40.5°C"; the °F number is used, a Celsius-only text is converted)
  try { var tf = rawt.match(/(-?[0-9]+(?:\.[0-9]+)?)\s*\u00b0?\s*F\b/), tcm = rawt.match(/(-?[0-9]+(?:\.[0-9]+)?)\s*\u00b0?\s*C\b/), tv = tf ? parseFloat(tf[1]) : (tcm ? parseFloat(tcm[1]) * 9 / 5 + 32 : NaN), hot = tv >= 135; var dayp = doc.documentElement.hasAttribute('data-cl-day');
    var tcol = tv >= 170 ? (dayp ? '#e00000' : '#ff2a2a') : (hot ? (dayp ? '#a85400' : '#ff9f1c') : '');
    if ((tb.style.getPropertyValue('color') || '') !== tcol) { if (tcol) { tb.style.setProperty('color', tcol, 'important'); tb.style.setProperty('font-weight', tv >= 170 ? '700' : '600', 'important'); } else { tb.style.removeProperty('color'); tb.style.removeProperty('font-weight'); } } } catch (e) {} }
var pw = doc.defaultView; if (pw && !pw.__clTemp && typeof pw.xhttpApiInit === 'function') { pw.__clTemp = pw.setInterval(function () { try { pw.xhttpApiInit('f=getCpuTemp'); } catch (e) {} }, 10000); }
var E = window.__clEcho;
if (!E) {
  E = window.__clEcho = { map: {}, asked: {}, busy: false };
  try { E.map = JSON.parse(localStorage.getItem('cl-echo') || '{}') || {}; } catch (e) {}
}
var known = {};
if (data && data.sessions) for (var j = 0; j < data.sessions.length; j++) { var x = data.sessions[j]; if (x.call && /^3[0-9]{6}$/.test(String(x.node))) { if (!x.num) known[String(x.node)] = String(x.call).trim(); else if (x.num !== '?') known['3' + x.num] = String(x.call).trim(); } }
// A callsign at the start of a name cell opens its QRZ page (same address StumpyWare uses); -L / -R style endings are dropped for the address. A link the cell already had is replaced.
// In the Favorites list the Name column then shows only the callsign (the words after it are left out); other tables keep their text.
// 1.8.1: the callsign for a QRZ address: a slash ending such as /MOBILE, /P or /4 is dropped (W8LM/MOBILE -> W8LM); with a prefix in front (VE3/K4JLB,
// DL/K4JLB) the part that is a full callsign is used (K4JLB). If no part looks like a full callsign the text is used as it was.
function qrzBase(cs) {
  var p = String(cs).toUpperCase().split('/'), full = /^[A-Z0-9]{1,3}[0-9][A-Z]{1,4}$/;
  if (p.length === 2) { if (full.test(p[0])) return p[0]; if (full.test(p[1])) return p[1]; }
  return p.join('/');
}
function linkCall(cell) {
  if (cell.querySelector('a.cl-qrz')) return;
  var kids = cell.children.length;
  if (kids > 1 || (kids === 1 && cell.children[0].tagName !== 'A')) return;
  var txt = cell.textContent;
  var only = !!(cell.closest && cell.closest('table.favs'));
  var m = txt.match(/^(\s*)([A-Za-z0-9]{1,3}[0-9][A-Za-z]{1,4}(?:\/[A-Za-z0-9]+)?(?:-[A-Za-z0-9]{1,3})?)(?=[\s,;:]|$)/);
  if (!m) return;
  var a = doc.createElement('a');
  a.className = 'cl-qrz';
  a.href = 'https://www.qrz.com/db/' + encodeURIComponent(qrzBase(m[2].split('-')[0]));
  a.target = '_blank';
  a.rel = 'noopener noreferrer';
  a.textContent = m[2];
  a.addEventListener('click', function (e) { e.stopPropagation(); });
  a.addEventListener('dblclick', function (e) { e.stopPropagation(); });
  var rest = txt.slice(m[0].length);
  cell.textContent = '';
  if (m[1]) cell.appendChild(doc.createTextNode(m[1]));
  cell.appendChild(a);
  if (rest && !only) cell.appendChild(doc.createTextNode(rest));
}
// Favorites headings: Name is shown as Callsign, Desc as Description and LCnt as # Links (only the words change; the app's sort links and arrows stay as they are)
(function () {
  var hh = doc.querySelectorAll('table.favs thead th');
  for (var a = 0; a < hh.length; a++) {
    var wk = doc.createTreeWalker(hh[a], 4, null), tn;
    while ((tn = wk.nextNode())) {
      var tv = tn.nodeValue.trim();
      if (tv === 'Name') tn.nodeValue = tn.nodeValue.replace('Name', 'Callsign');
      else if (tv === 'Desc') tn.nodeValue = tn.nodeValue.replace('Desc', 'Description');
      else if (tv === 'LCnt') tn.nodeValue = tn.nodeValue.replace('LCnt', '# Links');
    }
  }
})();
// Favorites # Links: the app writes a dash there when the stats server has no report at all for that node (it is not reporting, usually turned off); the dash is shown as No report.
// A cell that is still blank (not looked up yet, a lookup that failed, or an EchoLink favorite) is left blank. Sorting by # Links works as before (a dash and No report both sort last).
(function () {
  var fr = doc.querySelectorAll('table.favs tbody tr');
  for (var a = 0; a < fr.length; a++) {
    var lc = fr[a].cells[6];
    if (lc && (lc.textContent || '').trim() === '-') { lc.textContent = 'No report'; lc.style.whiteSpace = 'nowrap'; lc.style.fontSize = '10px'; lc.style.paddingLeft = '2px'; lc.style.paddingRight = '2px'; }
  }
})();
// 1.7.4: a favorite with no description: an empty Description cell, not a dash (the 4th column; the built-in panel writes it empty itself, this covers any other source of the list)
(function () {
  var fr = doc.querySelectorAll('table.favs tbody tr');
  for (var a = 0; a < fr.length; a++) {
    var dc = fr[a].cells[3];
    if (dc && dc.children.length === 0 && (dc.textContent || '').trim() === '-') dc.textContent = '';
  }
})();
var need = [];
var tables = doc.querySelectorAll('table.grid, table.favs');
for (var t = 0; t < tables.length; t++) {
  var tb = tables[t];
  var isGrid = tb.classList.contains('grid');
  var hr = tb.querySelectorAll('thead tr'); hr = hr.length ? hr[hr.length - 1].cells : [];
  var col = -1;
  for (var h = 0; h < hr.length; h++) if (new RegExp(isGrid ? '^node info$' : '^(name|callsign)$', 'i').test((hr[h].textContent || '').trim())) col = h;
  if (col < 0) continue;
  var rows = tb.querySelectorAll('tbody tr');
  for (var i = 0; i < rows.length; i++) {
    var nc = rows[i].querySelector('td.nodeNum') || rows[i].cells[0];
    var cell = rows[i].cells[col];
    if (!cell) continue;
    try { linkCall(cell); } catch (e) {}
    if (!nc) continue;
    var m = (nc.textContent || '').match(/\b(3[0-9]{6})\b/);
    if (!m) continue;
    try { var qa = cell.querySelector('a.cl-qrz'); if (qa && !qa.classList.contains('cl-echo-call')) qa.classList.add('cl-echo-call'); } catch (e) {}
    var n = m[1], cur = (cell.textContent || '').replace(/[\s ]+/g, ' ').trim();
    // the leading 3 is only the connect code: hide it on screen (the text is unchanged, so selecting a row still fills in the full number)
    if (/^\s*3[0-9]{6}\s*$/.test(nc.textContent || '') && !nc.classList.contains('cl-echo-num')) nc.classList.add('cl-echo-num');
    var blank = cur === '' || cur === '-' || cur === n || /^EchoLink/i.test(cur);
    if (!blank) continue;
    var call = known[n] || E.map[n];
    if (call) { if (cell.textContent !== call) cell.textContent = call; }
    else if (!E.asked[n]) need.push(n);
  }
}
if (need.length && !E.busy) {
  E.busy = true;
  var ask = need.slice(0, 12);
  ask.forEach(function (n) { E.asked[n] = 1; });
  fetch('?echo=' + ask.join(','), { cache: 'no-store' })
    .then(function (r) { return r.json(); })
    .then(function (j) {
      for (var k in j) if (/^3[0-9]{6}$/.test(k) && typeof j[k] === 'string') E.map[k] = j[k];
      try { localStorage.setItem('cl-echo', JSON.stringify(E.map)); } catch (e) {}
    })
    .catch(function () { ask.forEach(function (n) { delete E.asked[n]; }); })
    .then(function () { E.busy = false; });
}
// Favorites number column: the app paints it green when linked and red (fading with activity) when keyed; read that color and mark the cell, so the panel CSS can show the page's reds instead
// Red is shown only for a favorite that transmitted in the last 10 minutes: the time is noted while the app shows its red, and the faint red stays 10 minutes after that
(function () {
  var w = doc.defaultView, cells = doc.querySelectorAll('table.favs tbody tr td:first-child');
  var F = window.__clFavT, now = Date.now();
  if (!F) {
    F = window.__clFavT = { t: {}, saved: 0, dirty: false };
    try { F.t = JSON.parse(localStorage.getItem('cl-favt') || '{}') || {}; } catch (e) {}
  }
  for (var q = 0; q < cells.length; q++) {
    var c = cells[q], st = '', col = '', live = false, tt = 0, painted = false;
    try {
      var mm = (c.style.backgroundColor || w.getComputedStyle(c).backgroundColor || '').match(/rgba?\(([^)]+)\)/);
      if (mm) {
        var pp = mm[1].split(/[ ,\/]+/).map(Number), al = pp.length > 3 ? pp[3] : 1;
        if (al > 0.05) {
          if (pp[0] > pp[1] + 40) {
            st = 'k';
            tt = Math.max(0, Math.min(1, (pp[0] * al - 76) / 72));   // the app's red runs from 15% to 29% lightness (red value about 76 to 148)
            col = 'rgb(' + Math.round(42 + tt * 65) + ',' + Math.round(18 + tt * 14) + ',' + Math.round(18 + tt * 14) + ')';
            live = tt > 0.85;
          } else if (pp[1] > pp[0] + 10) st = 'l';
          painted = st !== '';
        }
      }
    } catch (e) {}
    var nn = (c.parentNode && c.parentNode.cells && c.parentNode.cells[1]) ? c.parentNode.cells[1].textContent.trim() : '';
    if (nn && st === 'k') { F.t[nn] = now; F.dirty = true; }
    if (st && !(nn && F.t[nn] && now - F.t[nn] < 10000)) { st = ''; col = ''; live = false; }
    var none = painted && st === '';
    if (c.classList.contains('cl-fn') !== none) c.classList.toggle('cl-fn', none);
    if (c.classList.contains('cl-fk') !== (st === 'k')) c.classList.toggle('cl-fk', st === 'k');
    if (c.classList.contains('cl-fl') !== (st === 'l')) c.classList.toggle('cl-fl', st === 'l');
    if (c.classList.contains('cl-fo') !== live) c.classList.toggle('cl-fo', live);
    if (col && c.style.getPropertyValue('--clbg') !== col) c.style.setProperty('--clbg', col);
    var bar = st === 'k' ? 'rgba(224,70,70,' + (0.3 + 0.7 * tt).toFixed(2) + ')' : ''; if (c.style.getPropertyValue('--clbar') !== bar) c.style.setProperty('--clbar', bar);
  }
  if (F.dirty && now - F.saved > 5000) { F.dirty = false; F.saved = now; try { localStorage.setItem('cl-favt', JSON.stringify(F.t)); } catch (e) {} }
  // Favorites Node column: the app lights a linked favorite's node number green; use a dark fill of the page's green (#5fe08a), fading the same way
  var nc2 = doc.querySelectorAll('table.favs tbody tr td.nodeNum');
  for (var z = 0; z < nc2.length; z++) {
    var d = nc2[z], gcol = '';
    try {
      var m2 = (d.style.backgroundColor || w.getComputedStyle(d).backgroundColor || '').match(/rgba?\(([^)]+)\)/);
      if (m2) {
        var p2 = m2[1].split(/[ ,\/]+/).map(Number), a2 = p2.length > 3 ? p2[3] : 1;
        if (a2 > 0.05 && p2[1] > p2[0] + 10) {
          var t2 = Math.max(0, Math.min(1, (p2[1] * a2 - 30) / 90));
          gcol = 'rgb(' + Math.round(12 + t2 * 8) + ',' + Math.round(28 + t2 * 26) + ',' + Math.round(50 + t2 * 48) + ')';   // 1.7.20-rc7: muted dark blue (was dark green), same fade
        }
      }
    } catch (e) {}
    if (d.classList.contains('cl-gn') !== (gcol !== '')) d.classList.toggle('cl-gn', gcol !== '');
    if (gcol && d.style.getPropertyValue('--clgn') !== gcol) d.style.setProperty('--clgn', gcol);
    if (gcol || d.classList.contains('cl-fmr') || d.classList.contains('cl-fml')) { var wl = String((d.textContent || '').trim().length || 6); if (d.style.getPropertyValue('--clw') !== wl) d.style.setProperty('--clw', wl); }
  }
})();
// The app's Node Connection table learns who is transmitting the moment it happens; hand its keyed rows to the page's red outline, so both sides switch on and off together.
// A keyed link row (red) counts. This node's own PTT row (its transmitter is keyed, hang time included) lights the stations being sent to: if a link is the one talking, only that link stays lit (the rest of the links are just being repeated to); if nobody on a link is talking and this node's own receiver is keyed (the local microphone or radio: RX in the page's keyed list), every linked station is lit.
// The node's transmitter also keys by itself for its ID, courtesy tones and announcements, and a moment before a talking link turns red: those never light every station.
try {
  if (typeof window.panelKeyed === 'function' && doc.querySelector('table.grid')) {
    var gr = doc.querySelectorAll('table.grid tbody tr'), ka = [], all = [], own = !!doc.querySelector('table.grid tbody tr.tColor');
    for (var x = 0; x < gr.length; x++) {
      var kc = gr[x].cells[0], km = kc ? (kc.textContent || '').match(/^\s*([0-9]{3,7}|[A-Za-z][A-Za-z0-9-]{2,19})\s*$/) : null;
      if (!km || gr[x].classList.contains('tColor')) continue;
      all.push(km[1]);
      if (gr[x].classList.contains('rColor')) ka.push(km[1]);
    }
    // own is shared with the page, which then keeps its RX check going; an RX answer older than a second is not used
    window.clOwn = own;
    if (!own) { window.clSrc = null; }
    else if (ka.length) { window.clSrc = ka.slice(); }
    // 1.7.27-rc3: the node's own transmitter stays keyed through its hang time and courtesy tone; that no longer keeps the red lit after the link row has dropped (it used to hold the last lit links)
    else { ka = (data && data.keyed && data.keyed.indexOf('RX') >= 0 && Date.now() - (data.kat || 0) < 1000) ? all : []; }
    window.clAll = all;
    window.panelKeyed(ka);
  }
} catch (e) {}
// 1.7.1: AllScan's panel (the built-in panel does this itself): the button of the mode AllScan's own Connection Status table shows for the
// node in its Node# box keeps a faint tint (panel.css): Transceive = Connect, Receive Only = Monitor, Local Monitor = Local Mon, a node not
// in the table = Disconnect. Used only when everything is recognised: a #nodeForm with a Node# box, a status table with a Mode heading,
// and every link row's mode one of those words (or Connecting). Anything else: no tint, AllScan's own look.
try {
  (function () {
    var nf = doc.getElementById('nodeForm');
    if (!nf || doc.getElementById('sw-mark')) return;
    var box = doc.getElementById('node') || nf.querySelector('input[name="node"]');
    var v = box ? String(box.value || '').trim() : '', md = '';
    var words = { 'transceive': 'T', 'receive only': 'R', 'local monitor': 'L', 'connecting': '' };
    if (/^[0-9]{1,7}$/.test(v)) {
      var key = String(Number(v)), seen = false, good = true, hit = null, own = false;
      var grids = doc.querySelectorAll('table.grid');
      for (var g = 0; g < grids.length && good; g++) {
        if (grids[g].id === 'table_' + key) own = true;
        var hr = grids[g].querySelectorAll('thead tr'); hr = hr.length ? hr[hr.length - 1].cells : [];
        var mc = -1;
        for (var h = 0; h < hr.length; h++) if (/^mode$/i.test((hr[h].textContent || '').trim())) mc = h;
        if (mc < 0) continue;
        seen = true;
        var rows = grids[g].querySelectorAll('tbody tr');
        for (var r = 0; r < rows.length; r++) {
          // a link row has one cell per heading; the node's own line and the "nodes linked" line are skipped
          if (rows[r].cells.length !== hr.length) continue;
          var nn = (rows[r].cells[0].textContent || '').trim(), mt = (rows[r].cells[mc].textContent || '').trim().toLowerCase();
          if (!Object.prototype.hasOwnProperty.call(words, mt)) { good = false; break; }
          if (nn === key) hit = words[mt];
        }
      }
      if (seen && good && !own) md = hit !== null ? hit : 'N';
    }
    // 1.7.2: every tint fades out about 5 s after it appears (1.7.1: Disconnect only, 30 s); another number in the box or another mode starts it again
    var S = window.__clNFade || (window.__clNFade = { k: null, t0: 0 }), done = false;
    if (md !== '') { if (S.k !== key + '|' + md) { S.k = key + '|' + md; S.t0 = Date.now(); } done = Date.now() - S.t0 >= 5000; if (done) md = ''; }
    else S.k = null;
    if (nf.hasAttribute('data-cl-nf') !== done) { if (done) nf.setAttribute('data-cl-nf', '1'); else nf.removeAttribute('data-cl-nf'); }
    if ((nf.getAttribute('data-cl-mode') || '') !== md) { if (md) nf.setAttribute('data-cl-mode', md); else nf.removeAttribute('data-cl-mode'); }
  })();
} catch (e) {}
// 1.7.1: AllScan's panel (the built-in panel does this itself): a favorite whose link AllScan's Connection Status table shows as Receive Only
// gets an amber node-number cell (cl-fmr), as Local Monitor a slightly different amber (cl-fml), instead of the green. Same rule as above:
// used only when every link row's mode is a known word; anything else, or a node shown with two different modes, keeps the app's own look.
try {
  (function () {
    if (doc.getElementById('sw-mark')) return;
    var fc = doc.querySelectorAll('table.favs tbody tr td.nodeNum');
    if (!fc.length) return;
    var words = { 'transceive': 'T', 'receive only': 'R', 'local monitor': 'L', 'connecting': '' }, map = {}, seen = false, good = true;
    var nk = function (t) { t = (t || '').trim(); return /^[0-9]{1,7}$/.test(t) ? String(Number(t)) : ''; };
    var grids = doc.querySelectorAll('table.grid');
    for (var g = 0; g < grids.length && good; g++) {
      var hr = grids[g].querySelectorAll('thead tr'); hr = hr.length ? hr[hr.length - 1].cells : [];
      var mc = -1;
      for (var h = 0; h < hr.length; h++) if (/^mode$/i.test((hr[h].textContent || '').trim())) mc = h;
      if (mc < 0) continue;
      seen = true;
      var rows = grids[g].querySelectorAll('tbody tr');
      for (var r = 0; r < rows.length; r++) {
        if (rows[r].cells.length !== hr.length) continue;
        var nn = nk(rows[r].cells[0].textContent), mt = (rows[r].cells[mc].textContent || '').trim().toLowerCase();
        if (!Object.prototype.hasOwnProperty.call(words, mt)) { good = false; break; }
        if (!nn) continue;
        var m = words[mt];
        map[nn] = (Object.prototype.hasOwnProperty.call(map, nn) && map[nn] !== m) ? 'x' : m;
      }
    }
    for (var i = 0; i < fc.length; i++) {
      var a = (seen && good) ? (map[nk(fc[i].textContent)] || '') : '';
      if (fc[i].classList.contains('cl-fmr') !== (a === 'R')) fc[i].classList.toggle('cl-fmr', a === 'R');
      if (fc[i].classList.contains('cl-fml') !== (a === 'L')) fc[i].classList.toggle('cl-fml', a === 'L');
    }
  })();
} catch (e) {}
CL_EOF_PANEL_JS
}

emit_panel_macros() { cat <<'CL_EOF_PANEL_MACROS'
// Quick actions (StumpyWare 1.6): a box of this node's saved buttons (with the Edit macros link), below the panel's Favorites list, and the Edit macros screen.
// Runs inside the right-hand panel as function(doc, data), before panel.js. Each button only names a line of the list saved
// on the node; the node checks that line again and runs it. Buttons and editing work only while the switch is on Full control,
// and saving the list also needs the switch password (once per browser, for 8 hours, like the switch itself).
(function () {
  try {
    var M = window.__clMac;
    if (!M) M = window.__clMac = { st: null, at: 0, loading: false, doc: null, busy: false, ok: false };
    var load = function (force, then) {
      if (M.loading) { if (then) setTimeout(then, 800); return; }
      if (!force && (document.hidden || Date.now() - M.at < 15000)) return;
      M.loading = true;
      fetch('?macro=1', { cache: 'no-store', credentials: 'same-origin' })
        .then(function (r) { return r.json(); })
        .then(function (j) { if (j && typeof j === 'object' && Array.isArray(j.list)) { M.st = j; M.ok = true; } })
        .catch(function () {})
        .then(function () { M.at = Date.now(); M.loading = false; if (then) then(); });
    };
    // a new panel page (the panel was reloaded, for example after the switch was used): the buttons stay greyed out until the node has answered again
    if (M.doc !== doc) { M.doc = doc; M.ok = false; load(true); } else load(false);
    var hs = doc.getElementsByTagName('h2'), anchor = null;
    for (var a = 0; a < hs.length; a++) if ((hs[a].textContent || '').trim() === 'Favorites') { anchor = hs[a]; break; }
    var box = doc.getElementById('cl-mac');
    // 1.7.4-rc2: an old separate Edit macros box (rc1) is not used any more
    var oldeb = doc.getElementById('cl-mac-edbox'); if (oldeb && oldeb.parentNode) oldeb.parentNode.removeChild(oldeb);
    if (!anchor || !doc.head || !doc.body || !M.st) { if (box && box.parentNode) box.parentNode.removeChild(box); return; }
    if (!doc.getElementById('cl-mac-css')) {
      var cs = doc.createElement('style'); cs.id = 'cl-mac-css';
      cs.textContent =
        '#cl-mac{box-sizing:border-box;width:calc(100% - 0.8in);margin:10px 0.4in 0;border:1px solid #2f5a8f;border-radius:6px;padding:8px 10px}' +
        '#cl-mac .cl-mac-lab{position:relative;display:flex;flex-wrap:wrap;justify-content:center;gap:4px 14px;font-size:13px;color:#999;margin:0 0 6px}' +
        '#cl-mac .cl-mac-edrow{text-align:center;font-size:13px;margin:0 0 8px}' +
        '#cl-mac a.cl-mac-edit{color:#7cc4ff !important;cursor:pointer;text-decoration:none}' +
        '#cl-mac a.cl-mac-edit:hover{text-decoration:underline}' +
        '#cl-mac a.cl-mac-edit.off{color:#5d5d66 !important;cursor:not-allowed;text-decoration:none}' +
        '#cl-mac .cl-mac-row{display:flex;flex-wrap:wrap;gap:8px;justify-content:center}' +
        '#cl-mac button.cl-mb{background:#142235 !important;border:1px solid #2f5a8f !important;color:#cfe3ff !important;border-radius:6px !important;padding:8px 14px !important;font:15px system-ui,sans-serif !important;min-height:40px;cursor:pointer;max-width:100%;overflow-wrap:anywhere;text-align:center}' +
        '#cl-mac button.cl-mb:hover{background:#1a2f4a !important}' +
        '#cl-mac button.cl-mb[disabled]{background:#17171b !important;border-color:#2a2a30 !important;color:#5d5d66 !important;cursor:not-allowed}' +
        '#cl-mac .cl-mac-note{font-size:12px;color:#e0b45f;margin:6px 0 0}' +
        '#cl-mac .cl-mac-note:empty{display:none}' +
        '.cl-ov{position:fixed;inset:0;background:rgba(0,0,0,.65);display:flex;align-items:center;justify-content:center;padding:12px;z-index:1000;box-sizing:border-box}' +
        '.cl-ov[hidden]{display:none !important}' +
        '.cl-ov .cl-dlg{box-sizing:border-box;background:#1a1a20;border:1px solid #333;border-radius:10px;padding:16px;width:100%;max-width:460px;max-height:100%;overflow-y:auto;color:#d3d8df;font:15px system-ui,sans-serif;text-align:left}' +
        '.cl-ov .cl-t{display:block;margin:0 0 8px;font-size:17px;font-weight:600;color:#d3d8df;overflow-wrap:anywhere;text-align:center}' +
        '.cl-ov .cl-mac-what{background:#0d0d10;border:1px solid #333;border-radius:6px;padding:8px 10px;margin:10px 0 14px;font-size:14px;overflow-wrap:anywhere}' +
        '.cl-ov .cl-acts{display:flex;gap:8px;justify-content:flex-end;flex-wrap:wrap;margin-top:12px}' +
        '.cl-ov button{padding:8px 14px !important;font:15px system-ui,sans-serif !important;border-radius:6px !important;cursor:pointer}' +
        '.cl-ov button.cl-yes{background:#143a24 !important;border:1px solid #2e7d4f !important;color:#cdf5da !important}' +
        '.cl-ov .cl-it{display:flex;flex-wrap:wrap;align-items:center;gap:6px 8px;padding:9px 2px;border-bottom:1px solid #2a2a2a}' +
        '.cl-ov .cl-it .cl-tx{flex:1 1 12em;min-width:0}' +
        '.cl-ov .cl-it .cl-nm{overflow-wrap:anywhere}' +
        '.cl-ov .cl-cmd{font-family:Consolas,Menlo,monospace;font-size:13px;color:#999;overflow-wrap:anywhere}' +
        '.cl-ov .cl-it button{padding:4px 10px !important;font-size:13px !important;min-height:0}' +
        '.cl-ov .cl-it button.cl-del{color:#ff9c9c !important;border-color:#7a2a2a !important}' +
        '.cl-ov button.cl-add{display:block;width:100%;margin-top:10px;text-align:left;color:#7cc4ff !important;background:#1c1c22 !important;border:1px solid #2a2a2a !important}' +
        '.cl-ov .cl-small{font-size:13px;color:#999;margin:6px 2px 0}' +
        '.cl-ov .cl-msg{font-size:13px;color:#e0b45f;margin-top:8px}' +
        '.cl-ov .cl-msg:empty{display:none}' +
        '.cl-ov .cl-form{border:1px solid #2f5a8f;border-radius:8px;padding:10px;margin-top:10px}' +
        '.cl-ov .cl-form[hidden],.cl-ov .cl-pw[hidden]{display:none !important}' +
        '.cl-ov .cl-f{display:grid;grid-template-columns:4.5em minmax(0,1fr);gap:8px;align-items:center}' +
        '.cl-ov .cl-f input,.cl-ov .cl-f select,.cl-ov .cl-pw input{box-sizing:border-box;width:100%;min-width:0;padding:6px 8px;font-size:15px;border-radius:6px}' +
        '.cl-ov .cl-pw{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin:6px 0 10px}' +
        '.cl-ov .cl-pw input{flex:1 1 10em;width:auto;border:2px solid #ffd400 !important}' +
        '.cl-ov .cl-pw .cl-small{flex-basis:100%;color:#1b1b1b;background:#ffd400;font-weight:700;font-size:15px;padding:4px 8px;border-radius:6px;margin:0}' +
        '@media (max-width:600px){#cl-mac{width:100%;margin-left:0;margin-right:0}}';
      doc.head.appendChild(cs);
    }
    var mk = function (tag, cls, txt) { var e = doc.createElement(tag); if (cls) e.className = cls; if (txt !== undefined) e.textContent = txt; return e; };
    var btn = function (cls, txt) { var b = mk('button', cls, txt); b.type = 'button'; return b; };
    if (!box) {
      box = mk('div'); box.id = 'cl-mac';
      var lab = mk('div', 'cl-mac-lab'); lab.appendChild(mk('span', 'cl-mac-ttl'));
      var er = mk('div', 'cl-mac-edrow'), ea = mk('a', 'cl-mac-edit', 'EDIT MACROS'); ea.href = '#'; ea.setAttribute('role', 'button'); er.appendChild(ea);
      box.appendChild(lab); box.appendChild(er); box.appendChild(mk('div', 'cl-mac-row')); box.appendChild(mk('div', 'cl-mac-note'));
    }
    // 1.8: the macro buttons and the note sit in their own bordered card; the title (and, on a PC, the EDIT MACROS button) stay above it, outside the card
    if (!box.querySelector('.cl-mac-card')) { var card1 = mk('div', 'cl-mac-card'); var row1 = box.querySelector('.cl-mac-row'), note1 = box.querySelector('.cl-mac-note'); if (row1) card1.appendChild(row1); if (note1) card1.appendChild(note1); box.appendChild(card1); }
    // 1.7.4-rc2: the whole Quick actions box (title, Edit macros link and the buttons) is BELOW the Favorites list, so a button is never pressed by accident; nothing of it is above Favorites
    var ft = doc.getElementById('favs') || doc.querySelector('table.favs') || anchor.nextElementSibling;
    if (ft === box) ft = box.previousElementSibling;
    if (ft && ft.parentNode && ft.parentNode.id === 'cl-favscroll') ft = ft.parentNode;
    { var cfb = doc.getElementById('cl-cf'); if (cfb && ft && cfb.parentNode === ft.parentNode && cfb.previousSibling === ft) ft = cfb; }   // 1.9.0-test: the callsign box sits right under Favorites, the Quick actions box below it   // 1.7.20-rc4: the box goes below the scrolling Favorites box, not inside it
    if (ft && ft.parentNode) { if (box.parentNode !== ft.parentNode || box.previousSibling !== ft) ft.parentNode.insertBefore(box, ft.nextSibling); }
    else if (box.parentNode) box.parentNode.removeChild(box);
    // 1.7.20-rc7: on a PC the small "Edit macros" link sits on the same line as the Restart Asterisk button (phone and read-only keep it in the Quick actions box)
    try {
      var ea0 = doc.querySelector('a.cl-mac-edit'), rb0 = doc.getElementById('astrestart'), br0 = doc.getElementById('cl-botrow'), ph0 = doc.documentElement.hasAttribute('data-cl-ph');
      var card0 = box.querySelector('.cl-mac-card'), lab0 = box.querySelector('.cl-mac-lab');
      if (ea0 && !ph0) {
        // 1.8: Restart Asterisk (left) and EDIT MACROS (right) sit beside the title, above the card
        if (lab0 && ea0.parentNode !== lab0) lab0.appendChild(ea0);
        if (rb0 && lab0) {
          // 1.8: Restart Asterisk sits on the title line, left of the title (its behavior and confirm step are unchanged)
          if (!br0) { br0 = doc.createElement('div'); br0.id = 'cl-botrow'; rb0.parentNode.insertBefore(br0, rb0); }
          if (rb0.parentNode !== br0) br0.appendChild(rb0);
          var ip0 = doc.getElementById('cl-ipp'); if (ip0 && (ip0.parentNode !== br0 || ip0.nextSibling !== rb0)) br0.insertBefore(ip0, rb0);   // 1.9.3: the green address pill sits left of Restart Asterisk
          if (br0.parentNode !== lab0 || lab0.firstChild !== br0) lab0.insertBefore(br0, lab0.firstChild);
        }
      } else if (ea0 && ph0) {
        var er0 = box.querySelector('.cl-mac-edrow'); if (er0 && ea0.parentNode !== er0) er0.appendChild(ea0);
        if (br0) {
          if (rb0 && rb0.parentNode === br0) { box.parentNode.insertBefore(rb0, box.nextSibling); }
          if (br0.parentNode) br0.parentNode.removeChild(br0);
        }
      }
    } catch (e) {}
    var say = function (t, keep) {
      var n = box.querySelector('.cl-mac-note'); if (!n) return;
      n.textContent = t || ''; clearTimeout(M.tm);
      if (t && !keep) M.tm = setTimeout(function () { if (n.textContent === t) n.textContent = ''; }, 8000);
    };
    var cmd = function (k, v) { return k === 'connect' ? 'rpt cmd ' + M.st.node + ' ilink 3 ' + v : 'rpt fun ' + M.st.node + ' ' + v; };
    var what = function (m) { return m.k === 'connect' ? 'Connect node ' + M.st.node + ' to node ' + m.v : 'Send the DTMF code ' + m.v + ' on node ' + M.st.node; };
    var post = function (q, hdr, body) {
      var h = { 'Content-Type': 'application/json' }; h[hdr] = '1';
      return fetch(q, { method: 'POST', cache: 'no-store', credentials: 'same-origin', headers: h, body: JSON.stringify(body) }).then(function (r) { return r.json(); });
    };
    // "Run this?" popup
    var ov = doc.getElementById('cl-mac-ov');
    if (!ov) {
      ov = mk('div', 'cl-ov'); ov.id = 'cl-mac-ov'; ov.hidden = true;
      var dl = mk('div', 'cl-dlg'); dl.setAttribute('role', 'dialog'); dl.setAttribute('aria-modal', 'true');
      dl.appendChild(mk('div', 'cl-t')); dl.appendChild(mk('div', 'cl-mac-what'));
      var ac = mk('div', 'cl-acts'), no = btn('cl-no', 'Cancel'), yes = btn('cl-yes', 'Yes, run it');
      ac.appendChild(no); ac.appendChild(yes); dl.appendChild(ac); ov.appendChild(dl); doc.body.appendChild(ov);
      var close = function () { ov.hidden = true; ov.__m = null; };
      ov.addEventListener('click', function (e) { if (e.target === ov) close(); });
      no.addEventListener('click', close);
      doc.addEventListener('keydown', function (e) { if (e.key === 'Escape') { close(); var ed0 = doc.getElementById('cl-mac-ed'); if (ed0 && ed0.__close) ed0.__close(); } });
      yes.addEventListener('click', function () {
        var m = ov.__m; close();
        if (!m || M.busy) return;
        M.busy = true; say('Working on "' + m.n + '"...', true);
        post('?macro=1', 'X-CL-Macro', { i: m.i, h: m.h })
          .then(function (j) { say(j && typeof j.msg === 'string' ? j.msg : 'The node could not run it.'); })
          .catch(function () { say('Could not reach the node. Try again.'); })
          .then(function () { M.busy = false; load(true); });
      });
    }
    // Edit macros screen: works on a copy of the list; nothing changes on the node until Save
    var ed = doc.getElementById('cl-mac-ed');
    if (!ed) {
      ed = mk('div', 'cl-ov'); ed.id = 'cl-mac-ed'; ed.hidden = true;
      var d = mk('div', 'cl-dlg'); d.setAttribute('role', 'dialog'); d.setAttribute('aria-modal', 'true');
      var ttl = mk('div', 'cl-t'), pw = mk('div', 'cl-pw'), lst = mk('div'), add = btn('cl-add', '+  Add Macro'), left = mk('div', 'cl-small');
      pw.appendChild(mk('div', 'cl-small', 'To save changes, enter the switch password once:'));
      var pwi = mk('input'); pwi.type = 'password'; pwi.maxLength = 200; pwi.autocomplete = 'off'; pwi.placeholder = 'Switch password';
      var pwb = btn('', 'OK'); pw.appendChild(pwi); pw.appendChild(pwb);
      var fm = mk('div', 'cl-form'); fm.hidden = true;
      var fg = mk('div', 'cl-f'), fn = mk('input'), fk = mk('select'), fv = mk('input'), fvl = mk('label', '', 'Code');
      fn.type = 'text'; fn.maxLength = 40; fn.placeholder = 'Start Connection check'; fn.id = 'cl-mac-fn';
      fv.type = 'text'; fv.maxLength = 32; fv.id = 'cl-mac-fv'; fv.setAttribute('inputmode', 'tel'); fv.style.fontFamily = 'Consolas,Menlo,monospace';
      fk.id = 'cl-mac-fk';
      [['dtmf', 'DTMF code'], ['connect', 'Connect to a node']].forEach(function (o) { var op = mk('option', '', o[1]); op.value = o[0]; fk.appendChild(op); });
      var l1 = mk('label', '', 'Name'), l2 = mk('label', '', 'Kind'); l1.htmlFor = fn.id; l2.htmlFor = fk.id; fvl.htmlFor = fv.id;
      [l1, fn, l2, fk, fvl, fv].forEach(function (x) { fg.appendChild(x); });
      var fp = mk('div', 'cl-cmd'), fmsg = mk('div', 'cl-msg'), fa = mk('div', 'cl-acts'), fno = btn('', 'Cancel'), fok = btn('cl-yes', 'OK');
      fp.style.marginTop = '8px'; fa.appendChild(fno); fa.appendChild(fok);
      fm.appendChild(fg); fm.appendChild(fp); fm.appendChild(fmsg); fm.appendChild(fa);
      var msg = mk('div', 'cl-msg'), acts = mk('div', 'cl-acts'), cno = btn('', 'Cancel'), csave = btn('cl-yes', 'Save');
      acts.appendChild(cno); acts.appendChild(csave);
      [ttl, pw, lst, add, left, fm, msg, acts].forEach(function (x) { d.appendChild(x); });
      ed.appendChild(d); doc.body.appendChild(ed);
      var S = { list: [], base: '', max: 10, edit: -1, saving: false };
      var nameErr = function (n) {
        if (!n) return 'Give the button a name.';
        if (n.length > 40) return 'The name can be at most 40 letters.';
        if (/[|\u0000-\u001f\u007f]/.test(n)) return 'The name cannot contain the | mark.';
        if (n.charAt(0) === '#') return 'The name cannot start with #.';
        return '';
      };
      var valErr = function (k, v) {
        if (k === 'connect') return /^[0-9]{3,7}$/.test(v) && v !== String(M.st.node) ? '' : 'Enter a node number (3 to 7 digits), not this node itself.';
        return /^[0-9A-D*#]{1,32}$/i.test(v) ? '' : 'The code can only use the digits 0-9, the letters A-D, * and # (up to 32).';
      };
      var draw = function () {
        ttl.textContent = 'Macros - node ' + M.st.node;
        while (lst.firstChild) lst.removeChild(lst.firstChild);
        S.list.forEach(function (m, i) {
          var it = mk('div', 'cl-it'), tx = mk('div', 'cl-tx');
          tx.appendChild(mk('div', 'cl-nm', m.n)); tx.appendChild(mk('div', 'cl-cmd', cmd(m.k, m.v))); it.appendChild(tx);
          var up = btn('', '↑'), dn = btn('', '↓'), eb = btn('', 'Edit'), db = btn('cl-del', 'Delete');
          up.title = 'Move up'; dn.title = 'Move down'; up.disabled = i === 0; dn.disabled = i === S.list.length - 1;
          up.addEventListener('click', function () { var x = S.list.splice(i, 1)[0]; S.list.splice(i - 1, 0, x); draw(); });
          dn.addEventListener('click', function () { var x = S.list.splice(i, 1)[0]; S.list.splice(i + 1, 0, x); draw(); });
          eb.addEventListener('click', function () { form(i); });
          db.addEventListener('click', function () { S.list.splice(i, 1); fm.hidden = true; draw(); });
          [up, dn, eb, db].forEach(function (x) { it.appendChild(x); });
          lst.appendChild(it);
        });
        if (!S.list.length) lst.appendChild(mk('div', 'cl-small', 'No macros yet. Press Add Macro.'));
        var n = S.max - S.list.length;
        left.textContent = n + ' of ' + S.max + ' slots left. Use the arrows to change the order of the buttons.';
        add.disabled = n <= 0; csave.disabled = S.saving;
      };
      var prev = function () { var k = fk.value, v = fv.value.replace(/\s+/g, ''); fvl.textContent = k === 'connect' ? 'Node' : 'Code'; fp.textContent = v ? 'Sends: ' + cmd(k, v) : ''; };
      var form = function (i) {
        S.edit = i; var m = i >= 0 ? S.list[i] : { n: '', k: 'dtmf', v: '' };
        fn.value = m.n; fk.value = m.k; fv.value = m.v; fmsg.textContent = ''; prev(); fm.hidden = false; fn.focus();
      };
      fk.addEventListener('change', prev); fv.addEventListener('input', prev);
      fno.addEventListener('click', function () { fm.hidden = true; });
      fok.addEventListener('click', function () {
        var n = fn.value.trim(), k = fk.value, v = fv.value.replace(/\s+/g, '');
        var e = nameErr(n) || valErr(k, v); if (e) { fmsg.textContent = e; return; }
        if (S.edit >= 0) S.list[S.edit] = { n: n, k: k, v: v }; else if (S.list.length < S.max) S.list.push({ n: n, k: k, v: v });
        fm.hidden = true; draw();
      });
      add.addEventListener('click', function () { if (S.list.length < S.max) form(-1); });
      ed.__close = function () { ed.hidden = true; fm.hidden = true; };
      ed.addEventListener('click', function (e) { if (e.target === ed) ed.__close(); });
      cno.addEventListener('click', ed.__close);
      pwb.addEventListener('click', function () {
        if (!pwi.value) return;
        msg.textContent = 'Checking...';
        post('?perm=1', 'X-CL-Perm', { mode: 'full', pw: pwi.value }).then(function (s) {
          pwi.value = '';
          if (s && s.unlocked) { pw.hidden = true; msg.textContent = ''; } else msg.textContent = (s && s.error) || 'Wrong password.';
        }).catch(function () { msg.textContent = 'Could not reach the node. Try again.'; });
      });
      csave.addEventListener('click', function () {
        if (S.saving) return;
        if (!fm.hidden) { msg.textContent = 'Press OK or Cancel on the macro you are editing first.'; return; }
        S.saving = true; draw(); msg.textContent = 'Saving...';
        post('?macro=1', 'X-CL-Macro', { op: 'save', base: S.base, list: S.list }).then(function (j) {
          if (j && j.ok) { ed.__close(); say('Saved.'); load(true); return; }
          if (j && j.lock) pw.hidden = false;
          msg.textContent = (j && j.msg) || 'The list could not be saved.';
        }).catch(function () { msg.textContent = 'Could not reach the node. Try again.'; })
          .then(function () { S.saving = false; draw(); });
      });
      ed.__open = function () {
        var st = M.st;
        S.list = st.list.map(function (m) { return { n: m.n, k: m.k, v: m.v }; });
        S.base = st.base || ''; S.max = st.max || 10; S.edit = -1; S.saving = false;
        pw.hidden = !!st.unlocked; msg.textContent = st.skipped ? 'Note: ' + st.skipped + ' line(s) of the saved list could not be read and will be dropped when you save.' : '';
        fm.hidden = true; draw(); ed.hidden = false;
      };
    }
    var st = M.st, real = !!st.full, full = real && !!M.ok, list = st.list.slice(0, 20);
    var sig = JSON.stringify([full, !!st.switch, M.busy, st.node, list]);
    if (box.__sig === sig) return;
    box.__sig = sig;
    var lb = box.querySelector('.cl-mac-ttl'), rw = box.querySelector('.cl-mac-row'), el = doc.querySelector('a.cl-mac-edit') || box.querySelector('.cl-mac-edit');
    var lt = 'Quick actions for node ' + String(st.node || '');
    if (!window.clFitTitle) { window.clFitTitle = function (t) { try { var f = t.getAttribute('data-full') || t.textContent; if (t.textContent !== f) t.textContent = f; if (t.scrollWidth > t.clientWidth + 1) t.textContent = 'Quick actions'; } catch (e) {} };
      window.clFitAll = function () { try { var fr = document.getElementById('panelf'), d = fr && fr.contentDocument, t = d && d.querySelector('.cl-mac-ttl'); if (t) window.clFitTitle(t); } catch (e) {} };
      window.addEventListener('resize', window.clFitAll); setInterval(window.clFitAll, 1500); }
    lb.setAttribute('data-full', lt); window.clFitTitle(lb); [150, 600, 2000].forEach(function (ms) { setTimeout(window.clFitAll, ms); });
    el.classList.toggle('off', !full);
    el.title = full ? 'Add, change, delete or reorder these buttons' : 'Turn Full control on to edit the buttons';
    el.onclick = function (e) {
      e.preventDefault();
      if (!full || M.busy) return;
      load(true, function () { if (M.st && M.st.full && ed.__open) ed.__open(); else say('Turn Full control on to edit the buttons.'); });
    };
    while (rw.firstChild) rw.removeChild(rw.firstChild);
    list.forEach(function (m) {
      var b = btn('cl-mb', String(m.n)); b.title = what(m); b.disabled = !full || M.busy;
      b.addEventListener('click', function () {
        if (!full || M.busy) return;
        ov.__m = m;
        ov.querySelector('.cl-t').textContent = 'Run "' + m.n + '"?';
        ov.querySelector('.cl-mac-what').textContent = what(m);
        ov.hidden = false;
        try { ov.querySelector('.cl-no').focus(); } catch (e) {}
      });
      rw.appendChild(b);
    });
    // 1.8: on a PC every macro pill gets the same width: that of the longest label, at least 80 and at most 150 px (a longer label is cut with ...; its full text is the tooltip)
    try {
      if (!doc.documentElement.hasAttribute('data-cl-ph')) {
        var bs = rw.querySelectorAll('button.cl-mb'), mw = 0, i0;
        for (i0 = 0; i0 < bs.length; i0++) bs[i0].style.width = 'auto';
        for (i0 = 0; i0 < bs.length; i0++) mw = Math.max(mw, Math.ceil(bs[i0].getBoundingClientRect().width));
        mw = Math.min(150, Math.max(80, mw));
        for (i0 = 0; i0 < bs.length; i0++) bs[i0].style.width = mw + 'px';
      }
    } catch (e) {}
    if (!M.busy) {
      // 1.8: no "No quick actions yet" line: with no macros the card shows only Restart Asterisk
      if (!list.length) { var n1 = box.querySelector('.cl-mac-note'); if (n1) n1.textContent = ''; }
      else if (!st.switch) say('Quick actions need the Full control / Read-only switch, which is not set up on this node.', true);
      else if (!real) say('Read-only: quick actions are switched off. Turn Full control on to use them.', true);
      else { var n0 = box.querySelector('.cl-mac-note'); if (n0 && /^(No quick actions|Quick actions need|Read-only:)/.test(n0.textContent)) n0.textContent = ''; }
    }
  } catch (e) {}
})();
CL_EOF_PANEL_MACROS
}

emit_panel_words() { cat <<'CL_EOF_PANEL_WORDS'
# old|new   (shown text only, case does not matter);  a line with a TAB uses the TAB instead of | (for old text that contains a | mark)
 | 	
Connection Status|
CL_EOF_PANEL_WORDS
}

emit_panel_remove() { cat <<'CL_EOF_PANEL_REMOVE'
# CSS selectors, one per line: these are taken out of the panel page.
# A check box is replaced by a hidden one that always stays off (the page's own script still reads it).
# (a line that starts with # is a comment, so write an id as input#name, not #name)
label[for="autodisc"]
input#autodisc
label[for="automondisc"]
input#automondisc
CL_EOF_PANEL_REMOVE
}

emit_fav_entries() { cat <<'CL_EOF_FAVS'
label[] = "K4JLB --CLOUD--, White Pine,TN 684972"
cmd[] = "rpt cmd %node% ilink 3 684972"
label[] = "K4JLB Home, White Pine,TN 684971"
cmd[] = "rpt cmd %node% ilink 3 684971"
label[] = "K4JLB Mobile , WHITE PINE, TN. 67270"
cmd[] = "rpt cmd %node% ilink 3 67270"
label[] = "KD4HZN 147.315, Rogersville Tennessee 680640"
cmd[] = "rpt cmd %node% ilink 3 680640"
label[] = "KD4HZN 224.480, Rogersville Tn. 686590"
cmd[] = "rpt cmd %node% ilink 3 686590"
label[] = "KD4HZN No Bob, Rogersville Tn. 686591"
cmd[] = "rpt cmd %node% ilink 3 686591"
label[] = "K4JOZ Zebra Water Cooler, Whitesburg,TN 675841"
cmd[] = "rpt cmd %node% ilink 3 675841"
label[] = " ,  3494563"
cmd[] = "rpt cmd %node% ilink 3 3494563"
label[] = " ,  3510366"
cmd[] = "rpt cmd %node% ilink 3 3510366"
label[] = " ,  675840"
cmd[] = "rpt cmd %node% ilink 3 675840"
label[] = "K4JLB Mobile, White Pine, TN. 684974"
cmd[] = "rpt cmd %node% ilink 3 684974"
CL_EOF_FAVS
}

emit_fb_page() { cat <<'CL_EOF_FB_PAGE'
<?php
// connect-lookup-installer-v1
// StumpyWare - Copyright (C) 2026 K4JLB. Free software under the GNU General Public License,
// version 3 or (at your option) any later version, WITHOUT ANY WARRANTY. See the LICENSE file,
// or https://www.gnu.org/licenses/
// StumpyWare built-in panel. It is used ONLY on a node where the connect app is not installed: the StumpyWare page shows it on
// its right side, in the same place and with the same look as that app's page. Written for StumpyWare; it uses none of that app's code.
// Node status comes from Asterisk through the small panel service (connect-lookup-panel.service, file /run/connect-lookup-panel/status.json).
const NODE = '@NODE@';
const VER = '@VERSION@';
const RUN = '/run/connect-lookup-panel';
const ASTDB = '/var/lib/asterisk/astdb.txt';
const ASTDB_LOG = '/var/log/asterisk/' . 'astdb.txt';   // the second usual copy
const FBDB = '/var/lib/connect-lookup/panel/settings.db';   // the switch's own setting (Full control / Read-only)
// this panel's Favorites list (label[] / cmd[] pairs, the usual node-panel layout). 1.7.2: on a node that also has the connect app,
// the installer names the app's own list in favorites-file.txt, so both show the same favorites; otherwise the panel's own list.
function favs_file() {
    $d = '/var/lib/connect-lookup/panel';
    $p = trim((string)@file_get_contents($d . '/favorites-file.txt', false, null, 0, 600));
    return (preg_match('#^/[A-Za-z0-9._/-]+\.ini$#', $p) === 1 && strpos($p, '..') === false && is_file($p)) ? $p : $d . '/favorites.ini';
}
define('FAVS', favs_file());

// 1.9.0-test: CALLSIGN FAVORITES (experiment). Callsigns (guests and phone or computer app users show up as a T-name like TWB2JPQ in the node lists AllStarLink reports) are kept in
// their own file, never in the Favorites list (favorites.ini is not touched, older versions simply do not know this file). Presence = the name is in the node list of a node the
// favorites batch already asks about (the Favorites plus this node), or is linked to this node right now (the page tells). Last seen = the last time that was so.
const CALLFAVS = '/var/lib/connect-lookup/panel/callfavs.txt';
const CALLSEEN = '/var/lib/connect-lookup/panel/callseen.json';
const CALLNAMES = '/var/lib/connect-lookup/panel/callnames.json';   // 1.9.2: the name of each callsign (shown in the Add favorite list); only for callsigns in the list
function cf_ok(string $c): bool { return preg_match('#^[A-Z0-9]{3,10}(/[A-Z0-9]{1,4})?(-[A-Z0-9]{1,3})?$#', $c) === 1 && preg_match('/[A-Z]/', $c) === 1; }
function cf_list(): array {
    $t = is_file(CALLFAVS) ? @file_get_contents(CALLFAVS, false, null, 0, 20000) : false;
    $o = [];
    if ($t !== false) foreach (preg_split('/\R/', $t) as $l) { $l = strtoupper(trim($l)); if (cf_ok($l)) $o[$l] = true; if (count($o) >= 40) break; }
    return array_keys($o);
}
// 1.9.0-test14: every lock result is checked (a failed lock means: no write, a safe message or a retry later); locks are released on every exit path.
// 1.9.0-test13: write helpers. Every write goes to a UNIQUE temporary file in the same folder and is then renamed over the real file (a complete file or the old one, never half a file); read-modify-write
// jobs hold a lock (flock on a small lock file) while they read, change and write. Never hold two of these locks at once.
const CFLOCK = '/var/lib/connect-lookup/panel/cf.lock';
function cf_lock(string $f) {   // waits at most about 3 seconds; null = could not get it: the caller must then NOT do the protected write
    $h = @fopen($f, 'c'); if (!$h) return null;
    for ($i = 0; $i < 60; $i++) { if (@flock($h, LOCK_EX | LOCK_NB)) return $h; usleep(50000); }
    @fclose($h); return null;
}
function cf_unlock($h): void { if ($h) { @flock($h, LOCK_UN); @fclose($h); } }
function cf_atomic(string $path, string $data): bool {
    $d = dirname($path); if (!is_dir($d) || !is_writable($d)) return false;
    $tmp = @tempnam($d, '.cf'); if ($tmp === false) return false;
    if (@file_put_contents($tmp, $data) !== strlen($data)) { @unlink($tmp); return false; }
    @chmod($tmp, 0664);
    if (!@rename($tmp, $path)) { @unlink($tmp); return false; }
    return true;
}
function cf_atomic_json(string $path, $v): bool { $j = json_encode($v); if ($j === false || $j === 'null') return false; return cf_atomic($path, $j); }
// the stats of a hub are good for "online now" only while its own updated_at is at most 10 minutes old (and not more than 60 s in the future). Hits are kept as [hub, updated_at] and checked again here, when they are shown.
function cf_fresh_hubs($rows, int $now): array {
    $o = [];
    foreach ((array)$rows as $r) { if (!is_array($r) || count($r) < 2) continue; $ut = (int)$r[1]; if ($ut <= 0 || $now - $ut > 600 || $ut - $now > 60) continue; $o[] = (string)$r[0]; }
    return array_values(array_unique($o));
}
function cf_save(array $l): bool {
    $t = $l ? implode("\n", $l) . "\n" : '';
    return cf_atomic(CALLFAVS, $t);   // test14: no direct write to the real file any more; if this fails the old list stays exactly as it was
}
// test15: one place that says whether the stats site must not be asked (5 minutes after any refusal: fstats-pause is the page's mark, stats-429 is the node's; both come from the original installer)
// test19: a time stamp is only believed when it is real (above 0) and not from the future (more than 60 s ahead): a stamp that fails this is treated as missing / expired, so a damaged or clock-jumped file can never block the search for ever
function wide_fresh(int $t, int $now, int $max): bool { return $t > 0 && $t <= $now + 60 && $now - $t <= $max; }
function wide_mt_age(string $f, int $now): int { $m = (int)@filemtime($f); return ($m > 0 && $m <= $now + 60) ? $now - $m : 1000000; }   // age of a stamp file; missing or from the future = very old
function wide_paused(int $now): bool { clearstatcache(); return wide_mt_age(RUN . '/fstats-pause', $now) < 300 || wide_mt_age('/run/connect-lookup/stats-429', $now) < 300; }
// test15: a node-list token is ONE mode letter followed by the name (T684972, TWB2JPQ, R100). Anything else is ignored, never "repaired" by cutting off the first character.
function cf_tok(string $tk): ?string { $tk = trim($tk); return preg_match('/^[A-Za-z][A-Za-z0-9\/-]{1,16}$/', $tk) === 1 ? substr($tk, 1) : null; }
function wide_ids_hash(array $ids): string { return substr(sha1(implode(',', $ids)), 0, 16); }
function cf_match(string $name, string $c): bool { $name = strtoupper($name); return $name === $c; /* EXACT match only: the plain callsign is a person using an app or EchoLink; K4JLB-L / -R (EchoLink links and repeaters) and K4JLB-P (a portable node) are radio nodes and never match (unless the owner typed that exact name into the list) */ }
// called with every answer of the stats batch: which of the callsign favorites are named in a node's list ("nodes": T123,TWB2JPQ,R456 ...); only the hits are kept
function cf_hits(array $nodes, int $now): void {
    $cl = cf_list();
    if (!$cl || !is_dir(RUN) || !is_writable(RUN)) return;
    $hit = []; $elh = []; $elm = cf_elmap();
    foreach ($nodes as $k => $e) {
        $st = is_array($e) ? ($e['stats'] ?? null) : null;
        if (!is_array($st) || !is_string($st['nodes'] ?? null)) continue;
        $ts = strtotime((string)($st['updated_at'] ?? '')); if (!$ts || $now - $ts > 600 || $ts - $now > 60) continue;   // a hub that has not reported for 10 minutes (or reports from the future) says nothing about who is on it now
        foreach (explode(',', $st['nodes']) as $tk) {
            $nm = cf_tok($tk); if ($nm === null) continue;
            if (ctype_digit($nm)) { if (isset($elm[$nm]) && count($hit[$elm[$nm]] ?? []) < 5) { $hit[$elm[$nm]][] = [(string)$k, $ts]; $elh[$elm[$nm]] = true; } continue; }
            foreach ($cl as $c) if (cf_match($nm, $c)) { if (count($hit[$c] ?? []) < 5) $hit[$c][] = [(string)$k, $ts]; }
            if (isset($elm[$nm]) && count($hit[$elm[$nm]] ?? []) < 5) { $hit[$elm[$nm]][] = [(string)$k, $ts]; $elh[$elm[$nm]] = true; }
        }
    }
    cf_atomic_json(RUN . '/fbatch-calls.json', ['t' => $now, 'hits' => (object)$hit, 'el' => (object)$elh]);   // every hit carries the hub's own updated_at
}
// EchoLink: the public list of every station logged in to EchoLink (www.echolink.org/logins.jsp: callsign, place or "In Conference *NAME*", ON or BUSY, time, node number) is read at most every 2 minutes
// (gzip, about 160 KB) and only the rows of the callsign favorites are kept (exact callsign match only: K4JLB does not match K4JLB-L or K4JLB-R). The node numbers found there also tie a callsign to the T3<number> names that
// AllStar hubs report for EchoLink users. A failed read waits 5 minutes. Read only while callsign favorites exist.
function cf_elogins(array $cl, int $now) {
    $f = RUN . '/elogins.json';
    if (!is_dir(RUN) || !is_writable(RUN)) return null;
    clearstatcache();
    $c = @json_decode((string)@file_get_contents($f), true);
    $okAge = wide_mt_age(RUN . '/elogins-ok', $now);          // last successful download
    $failAge = wide_mt_age(RUN . '/elogins-fail', $now);      // last failed download
    // a download only when: the last good one is 120 s old, the last failure is 5 minutes old, and nobody else is downloading right now (flock). A changed callsign list does NOT shorten the 120 s.
    if ($okAge >= 120 && $failAge >= 300 && wide_mt_age(RUN . '/elogins-try', $now) >= 10) {
        $lk = @fopen(RUN . '/elogins.lock', 'c');
        if ($lk && @flock($lk, LOCK_EX | LOCK_NB)) {
            clearstatcache();
            if (wide_mt_age(RUN . '/elogins-ok', $now) >= 120 && wide_mt_age(RUN . '/elogins-fail', $now) >= 300) {   // checked again inside the lock
                @touch(RUN . '/elogins-try');
                $ctx = stream_context_create(['http' => ['timeout' => 10, 'ignore_errors' => true, 'header' => "User-Agent: StumpyWare\r\nAccept-Encoding: " . (function_exists('gzdecode') ? 'gzip' : 'identity') . "\r\n"]]);
                $http_response_header = [];
                $raw = @file_get_contents(getenv('CL_ELLOGINS') ?: 'https://www.echolink.org/logins.jsp', false, $ctx, 0, 4000000); $code = 0;
                foreach ((array)($http_response_header ?? []) as $hl) if (preg_match('#^HTTP/\S+\s+(\d{3})#', $hl, $m)) $code = (int)$m[1];
                if ($raw !== false && $code === 200) $raw = stats_gunzip($raw);
                $hits = []; $tot = 0;
                if ($raw !== false && $code === 200 && strpos((string)$raw, 'Current Logins') !== false && preg_match_all('#<td>([^<]{2,16})</td><td>([^<]*)</td><td>(ON|BUSY)</td><td[^>]*>[^<]*</td><td[^>]*>([0-9]{1,6})</td>#', (string)$raw, $mm, PREG_SET_ORDER)) {
                    $tot = count($mm);
                    $conf = [];
                    foreach ($mm as $x) { $nm = trim($x[1]); if ($nm !== '' && $nm[0] === '*') $conf[$nm] = (int)$x[4]; }
                    foreach ($mm as $x) foreach ($cl as $cs) if (cf_match(trim($x[1]), $cs) && count($hits[$cs] ?? []) < 6) {
                        $loc = substr(trim(html_entity_decode($x[2])), 0, 60); $cn = 0;
                        if (preg_match('/^(?:In Conference|Connect to)\s*(\*[^*]+\*)/i', $loc, $q) && isset($conf[$q[1]])) $cn = $conf[$q[1]];
                        $hits[$cs][] = [trim($x[1]), $loc, $x[3], (int)$x[4], $cn];
                    }
                }
                if ($tot > 500 && cf_atomic_json($f, ['t' => $now, 'total' => $tot, 'for' => (object)array_fill_keys($cl, 1), 'hits' => (object)$hits])) @touch(RUN . '/elogins-ok');   // a real list (thousands of stations) replaces the cache; anything small or broken never does
                else @touch(RUN . '/elogins-fail');   // no good answer: the old cache stays, nothing asks for 5 minutes
            }
            @flock($lk, LOCK_UN);
        }
        if ($lk) @fclose($lk);
    }
    $c = @json_decode((string)@file_get_contents($f), true);
    $ct = is_array($c) ? (int)($c['t'] ?? 0) : 0;   // same rule as cf_elmap(): after 0, at most 5 minutes old, at most 60 s ahead
    return ($ct > 0 && $now - $ct <= 300 && $ct - $now <= 60) ? $c : null;   // older than 5 minutes: not shown, so nothing stale counts as online
}
function cf_elmap(): array {
    $c = @json_decode((string)@file_get_contents(RUN . '/elogins.json'), true); $m = []; $now = time(); $ct = is_array($c) ? (int)($c['t'] ?? 0) : 0;
    if ($ct <= 0 || $now - $ct > 300 || $ct - $now > 60) return [];   // test14: a list older than 5 minutes (or with a bad time) never names anybody
    if (is_array($c) && is_array($c['hits'] ?? null)) foreach ($c['hits'] as $cs => $rows) foreach ((array)$rows as $r) if (is_int($r[3] ?? null) && $r[3] > 0 && $r[3] < 1000000) $m['3' . sprintf('%06d', $r[3])] = (string)$cs;
    return $m;
}
// 1.9.0-test3: WIDE SEARCH. A callsign that is not on a Favorite hub, not linked here and not in the batch is searched for on EVERY hub that has a link (about 7,000: the hub list comes from
// /v1/stats/summary once an hour, then 500 hubs per question, 3 seconds apart, so one round is about 15 questions and about 45 seconds). A round is started at most every 3 minutes (WIDE_EVERY), only while a page asks
// and only while some callsign is still unfound; callsigns found on a Favorite hub or this node never wait for it. Same stats-site limits as the Favorites batch (paused 5 minutes after any refusal, own cap of 20 questions a minute).
// What a round finds is used for up to 7 minutes. No answer of the stats site is guessed or kept longer.
function wide_every(): int { $v = (int)trim((string)@file_get_contents('/var/lib/connect-lookup/panel/wide-every.txt', false, null, 0, 20)); return ($v >= 60 && $v <= 900) ? $v : 60; }   // seconds between rounds; 60 is the minimum (test14): a number in panel/wide-every.txt (60 to 900) can only slow it down
// test18: the once-an-hour hub list request: only one request at a time asks (a non-blocking lock; the others use the saved list), so the 120 s stamp cannot be passed by two requests together
function wide_ids(int $now): ?array {
    $il = @fopen(RUN . '/wide-ids.lock', 'c');
    if ($il && @flock($il, LOCK_EX | LOCK_NB)) { try { return wide_ids_ask($now); } finally { @flock($il, LOCK_UN); @fclose($il); } }
    if ($il) @fclose($il);
    $c = @json_decode((string)@file_get_contents(RUN . '/wide-ids.json'), true);
    return (is_array($c) && !empty($c['ids'])) ? $c['ids'] : null;
}
function wide_ids_ask(int $now): ?array {
    $f = RUN . '/wide-ids.json'; clearstatcache();
    $c = @json_decode((string)@file_get_contents($f), true);
    if (is_array($c) && wide_fresh((int)($c['t'] ?? 0), $now, 3599) && !empty($c['ids'])) return $c['ids'];
    if (wide_mt_age(RUN . '/wide-ids-try', $now) < 120 || wide_paused($now)) return (is_array($c) && !empty($c['ids'])) ? $c['ids'] : null;   // test15: no summary request while a pause is running (the caller checks the pause again after this returns, whatever it returns)
    if (!@touch(RUN . '/wide-ids-try')) return (is_array($c) && !empty($c['ids'])) ? $c['ids'] : null;   // the stamp could not be written: no request
    $ctx = stream_context_create(['http' => ['timeout' => 15, 'ignore_errors' => true, 'header' => "User-Agent: StumpyWare\r\nAccept-Encoding: " . (function_exists('gzdecode') ? 'gzip' : 'identity') . "\r\n"]]);
    $http_response_header = [];
    $raw = @file_get_contents(getenv('CL_WIDESUM') ?: 'https://api.allstarlink.org/v1/stats/summary', false, $ctx, 0, 3000000); $code = 0;
    foreach ((array)($http_response_header ?? []) as $hl) if (preg_match('#^HTTP/\S+\s+(\d{3})#', $hl, $m)) $code = (int)$m[1];
    if ($code === 429) { @touch(RUN . '/fstats-pause'); return (is_array($c) && !empty($c['ids'])) ? $c['ids'] : null; }
    $j = ($raw !== false && $code === 200) ? json_decode((string)stats_gunzip($raw), true) : null;
    if (!is_array($j)) return (is_array($c) && !empty($c['ids'])) ? $c['ids'] : null;
    $fi = array_flip((array)($j['fields'] ?? [])); $ni = $fi['node'] ?? 0; $li = $fi['link_count'] ?? 1; $rows = null;
    foreach ($j as $v) if (is_array($v) && $v && is_array($v[0] ?? null) && is_int($v[0][$ni] ?? null)) { $rows = $v; break; }
    if (!$rows || count($rows) < 1000) return (is_array($c) && !empty($c['ids'])) ? $c['ids'] : null;   // not a real list
    $ids = [];
    foreach ($rows as $r) if (is_int($r[$ni] ?? null) && (int)($r[$li] ?? 0) > 0 && $r[$ni] >= 2000 && $r[$ni] < 2000000) $ids[$r[$ni]] = (int)$r[$li];
    arsort($ids); $ids = array_slice(array_keys($ids), 0, 12000);
    cf_atomic_json($f, ['t' => $now, 'ids' => $ids, 'h' => wide_ids_hash($ids)]);
    return $ids;
}
// one step of a round: 500 hubs. Returns 'ok' (a batch is done, more to come), 'done' (round finished and saved), 'wait' (nothing asked) or 'fail' (a failure: the caller stops, nothing retries for a while).
function wide_step(array $cl, int $now): string {
    // measures what the search really costs on this node: processor time (user+system) and wall time of every step that asked the stats site, in RUN/wide-stats.json (read with ?widestats=1)
    clearstatcache(); $m0 = (int)@filemtime(RUN . '/wide-try'); $u0 = getrusage(); $w0 = microtime(true);
    $r = wide_step_run($cl, $now);
    clearstatcache();
    if ((int)@filemtime(RUN . '/wide-try') !== $m0) {
        $u1 = getrusage();
        $cpu = (int)round((($u1['ru_utime.tv_sec'] - $u0['ru_utime.tv_sec']) + ($u1['ru_stime.tv_sec'] - $u0['ru_stime.tv_sec'])) * 1000 + (($u1['ru_utime.tv_usec'] - $u0['ru_utime.tv_usec']) + ($u1['ru_stime.tv_usec'] - $u0['ru_stime.tv_usec'])) / 1000);
        $wall = (int)round((microtime(true) - $w0) * 1000);
        wide_stats_add($now, function (array $ws) use ($cpu, $wall, $now): array {
            $ws['steps'] = (int)($ws['steps'] ?? 0) + 1; $ws['cpu_ms'] = (int)($ws['cpu_ms'] ?? 0) + $cpu; $ws['wall_ms'] = (int)($ws['wall_ms'] ?? 0) + $wall; $ws['last'] = $now; $ws['every'] = wide_every();
            $wc = @json_decode((string)@file_get_contents(RUN . '/wide-calls.json'), true); if (is_array($wc)) { $ws['last_round_hubs'] = (int)($wc['n'] ?? 0); $ws['last_round_kind'] = (string)($wc['kind'] ?? ''); $ws['head_round_secs'] = (int)($wc['head']['t'] ?? 0) - (int)($wc['head']['t0'] ?? 0); }
            return $ws; });
    }
    return $r;
}
// read-modify-write of wide-stats.json under its lock
function wide_stats_add(int $now, callable $fn): void {
    $lk = cf_lock(RUN . '/wide-data.lock'); if (!$lk) return;
    try {
        $ws = @json_decode((string)@file_get_contents(RUN . '/wide-stats.json'), true); if (!is_array($ws)) $ws = ['since' => $now, 'steps' => 0, 'cpu_ms' => 0, 'wall_ms' => 0];
        cf_atomic_json(RUN . '/wide-stats.json', $fn($ws));
    } finally { cf_unlock($lk); }
}
// test16: writes a FINISHED round (every batch already processed and counted) to wide-calls.json under wide-data.lock. Only after the write succeeded is the round's state file removed.
// If the lock or the write fails, the complete state is kept with cp=1 ("commit pending") and a retry time; the next step only repeats this commit, it never asks the stats site again.
function wide_commit(array $st, string $sf, string $wf, int $now): string {
    $okw = false; $lk = cf_lock(RUN . '/wide-data.lock');
    if ($lk) {
        try {
            $o = @json_decode((string)@file_get_contents($wf), true); if (!is_array($o)) $o = [];
            $o['head'] = ['t' => $now, 't0' => (int)$st['t0'], 'hits' => (object)$st['hits'], 'el' => (object)$st['el']];
            if ($st['kind'] === 'full') $o['tail'] = ['t' => $now, 't0' => (int)$st['t0'], 'hits' => (object)$st['hitsT'], 'el' => (object)$st['elT']];   // only a finished full round sets this
            $o['n'] = (int)$st['n']; $o['kind'] = $st['kind'];
            $okw = cf_atomic_json($wf, $o);
        } finally { cf_unlock($lk); }
    }
    if ($okw) { @unlink($sf); return 'done'; }
    $st['cp'] = 1; $st['retry'] = $now + 30; $st['fails'] = (int)($st['fails'] ?? 0) + 1;
    if ($st['fails'] >= 3) @unlink($sf); else cf_atomic_json($sf, $st);   // the finished round is kept (not lost, not counted twice); after 3 failed commits it is dropped
    return 'fail';
}
function wide_step_run(array $cl, int $now): string {
    if (!$cl || !is_dir(RUN) || !is_writable(RUN)) return 'wait';
    clearstatcache();
    $sf = RUN . '/wide-state.json'; $wf = RUN . '/wide-calls.json';
    if (wide_browser_here($now) || wide_lease_active($now)) return 'wait';   // a PC page is here and doing the search (it holds a lease while it scans)
    $st = @json_decode((string)@file_get_contents($sf), true);
    if (is_array($st) && isset($st['pos']) && !wide_fresh((int)($st['t0'] ?? 0), $now, 120)) { @unlink($sf); $st = null; }   // a round older than 2 minutes is dropped, never finished and stamped fresh
    // test17: a finished round waiting to be written (cp=1) is a local file write: it needs neither the API pause nor the hub list, and it still finishes if the list has changed. Its retry time and failure limit are kept.
    if (is_array($st) && isset($st['pos']) && !empty($st['cp'])) { if ((int)($st['retry'] ?? 0) > $now) return 'wait'; return wide_commit($st, $sf, $wf, $now); }
    // from here on the stats site is involved (an unfinished or new round): the pause is checked first, then the hub list, then the pause again
    if (wide_paused($now)) return 'wait';   // (test15: asks-pause was never written by anything, removed)
    $ids = wide_ids($now); if (!$ids || wide_paused(time())) return 'wait';   // test15: checked again after wide_ids(): a refusal of the summary request must stop this step even when old hub numbers are at hand
    $HEAD = 2000;   // the 2,000 busiest hubs (4 questions) hold about 89% of the app users: asked every minute; the other hubs (10 more questions) every 4 minutes
    if (is_array($st) && (int)($st['retry'] ?? 0) > $now) return 'wait';   // after a failure the same batch is not asked again for a while
    $lh = wide_ids_hash($ids);
    if (is_array($st) && isset($st['pos']) && !hash_equals((string)($st['lh'] ?? ''), $lh)) { @unlink($sf); $st = null; }   // the hub list changed (or the state has no list hash): the unfinished round is dropped, never mixed with a new list
    if (!is_array($st) || !isset($st['pos'])) {
        $done = @json_decode((string)@file_get_contents($wf), true); $every = 2 * wide_every();   // the node's own search (only when no PC page is searching) is half as often
        $needHead = $now - (int)($done['head']['t0'] ?? 0) >= $every; $needTail = $now - (int)($done['tail']['t0'] ?? 0) >= 360;
        if (!$needHead && !$needTail) return 'wait';
        $st = ['t0' => $now, 'pos' => 0, 'kind' => $needTail ? 'full' : 'head', 'hits' => [], 'el' => [], 'hitsT' => [], 'elT' => [], 'n' => 0, 'fails' => 0, 'lh' => $lh];
    }
    $limit = $st['kind'] === 'full' ? count($ids) : min($HEAD, count($ids));
    if (!stats_slot(RUN . '/asks-wide', 40)) return 'wait';
    $pos = (int)$st['pos']; $slice = array_slice($ids, $pos, max(0, min(500, $limit - $pos)));
    if (!$slice) { @unlink($sf); return 'wait'; }
    $rank = array_flip(array_map('strval', $slice));   // the batch is added to $st in memory; it is saved (or committed) only at the end of this step
    $elm = cf_elmap();
    $ctx = stream_context_create(['http' => ['method' => 'POST', 'timeout' => 10, 'ignore_errors' => true,
        'header' => "User-Agent: StumpyWare\r\nContent-Type: application/json\r\nAccept: application/json\r\nAccept-Encoding: " . (function_exists('gzdecode') ? 'gzip' : 'identity') . "\r\n",
        'content' => json_encode(['nodes' => array_map('intval', $slice)])]]);
    $http_response_header = [];
    if (wide_lease_active(time()) || wide_browser_here(time()) || wide_paused(time())) return 'wait';   // checked again right before the question: a page may have taken the round meanwhile
    @touch(RUN . '/wide-try');
    $raw = @file_get_contents(getenv('CL_BATCHURL') ?: 'https://api.allstarlink.org/v1/stats/multi-nodes', false, $ctx, 0, 6000000); $code = 0; $ra = 0;
    foreach ((array)($http_response_header ?? []) as $hl) { if (preg_match('#^HTTP/\S+\s+(\d{3})#', $hl, $m)) $code = (int)$m[1]; if (preg_match('#^Retry-After:\s*(\d{1,6})#i', $hl, $m)) $ra = (int)$m[1]; }
    if ($code === 429) { @file_put_contents(RUN . '/fbatch-pause', (string)max(300, $ra)); @touch(RUN . '/fstats-pause'); @unlink($sf); return 'fail'; }   // refused: the round is dropped, nothing asks for 5 minutes
    $j = ($raw !== false && $code === 200) ? json_decode((string)stats_gunzip($raw), true) : null;
    if (!is_array($j) || !isset($j['nodes']) || !is_array($j['nodes'])) {
        $st['fails'] = (int)($st['fails'] ?? 0) + 1;   // an unreachable site or an unreadable answer: wait 1, then 2, then 3 minutes, then the round is dropped (earlier good results stay as they are)
        if ($st['fails'] >= 3) @unlink($sf); else { $st['retry'] = $now + 60 * $st['fails']; cf_atomic_json($sf, $st); }
        return 'fail';
    }
    // test14: the answer must be about the hubs that were asked: unknown keys are ignored, and at least 95% of the asked hubs must be in the answer (the stats site lists a hub it does not know as null)
    $got = 0; foreach ($slice as $sid0) if (array_key_exists((string)$sid0, $j['nodes'])) $got++;
    if ($got < 0.95 * count($slice)) {
        $st['fails'] = (int)($st['fails'] ?? 0) + 1;
        if ($st['fails'] >= 3) @unlink($sf); else { $st['retry'] = $now + 60 * $st['fails']; cf_atomic_json($sf, $st); }
        return 'fail';
    }
    foreach ($j['nodes'] as $k => $e) {
        if (!isset($rank[(string)$k])) continue;   // not one of the hubs asked about
        $s2 = is_array($e) ? ($e['stats'] ?? null) : null;
        if (!is_array($s2) || !is_string($s2['nodes'] ?? null)) continue;
        $ts = strtotime((string)($s2['updated_at'] ?? '')); if (!$ts || $now - $ts > 600 || $ts - $now > 60) continue;   // the hub's own time must be real, at most 10 minutes old and not from the future
        $tail = ($pos + (int)($rank[(string)$k] ?? 0)) >= $HEAD; $hk = $tail ? 'hitsT' : 'hits'; $ek = $tail ? 'elT' : 'el';
        foreach (explode(',', $s2['nodes']) as $tk) {
            $nm = cf_tok($tk); if ($nm === null) continue;
            if (ctype_digit($nm)) { if (isset($elm[$nm]) && count($st[$hk][$elm[$nm]] ?? []) < 5) { $st[$hk][$elm[$nm]][] = [(string)$k, $ts]; $st[$ek][$elm[$nm]] = 1; } continue; }
            foreach ($cl as $c) if (cf_match($nm, $c) && count($st[$hk][$c] ?? []) < 5) $st[$hk][$c][] = [(string)$k, $ts];
        }
    }
    $st['pos'] = $pos + 500; $st['n'] = (int)$st['n'] + $got; $st['fails'] = 0; unset($st['retry']);
    if ($st['pos'] >= $limit) return wide_commit($st, $sf, $wf, $now);   // the last batch is counted once, here; if the write fails the finished round stays saved (cp=1) and only the write is retried
    return cf_atomic_json($sf, $st) ? 'ok' : 'fail';   // not saved = the old state file stays and the same batch is asked again (the file never held this batch)
}
// hubs where each callsign was last found (5 most recent per callsign, kept on the card): they are added to the Favorites batch, so a person who comes back to a hub we saw them on is found within
// about 10 to 25 seconds, without waiting for the wide search
const CALLHUBS = '/var/lib/connect-lookup/panel/callhubs.json';
function cf_hubs_read(): array { $j = @json_decode((string)@file_get_contents(CALLHUBS), true); return is_array($j) ? $j : []; }
function cf_hubs_note(array $hubs, array $cl, int $now): void {   // $hubs: CALL => [hub numbers found now]
    $lk = cf_lock(CFLOCK); if (!$lk) return;   // no lock = no write (the note is only a convenience)
    try {
    $cl = cf_list();   // test17: the list is read again inside the lock: a callsign removed meanwhile is never written back
    $h = cf_hubs_read(); $chg = false;
    foreach ($hubs as $c => $ns) if (in_array($c, $cl, true)) foreach ($ns as $n) {
        if (!preg_match('/^[0-9]{4,7}$/', (string)$n) || (int)$n < 2000 || (int)$n >= 2000000 || (string)$n === NODE) continue;
        $row = $h[$c] ?? []; $new = [[(int)$n, $now]];
        foreach ($row as $r) if ((int)$r[0] !== (int)$n) $new[] = $r; else if ($now - (int)$r[1] < 60) { $new[0][1] = (int)$r[1]; }
        $new = array_slice($new, 0, 5);
        if ($new !== $row) { $h[$c] = $new; $chg = true; }
    }
    foreach (array_keys($h) as $k) if (!in_array($k, $cl, true)) { unset($h[$k]); $chg = true; }
    if ($chg) cf_atomic_json(CALLHUBS, $h);
    } finally { cf_unlock($lk); }
}
// 1.9.0-test3: the search can be done by the PAGE (the viewing PC's browser asks the stats site itself: ~2.5 s and ~17 ms of its processor for a full round) instead of the node. The page asks ?wideclaim=1
// when it is able to (a PC-size screen, not a phone, not on a slow or data-saving connection); the node says go only when a round is due and nobody else has claimed it in the last 25 s (so several open pages
// never scan at the same time), and takes the page's answer in ?widepost=1. While a page keeps asking, the node does not search by itself; with no such page open (only a phone), the node falls back to its own search.
// ---- the page's search: one scanner at a time, by a LEASE ----
// wide-lease.json = {tok (128-bit one-time token), sid (the page's id), kind head|full, t (granted), exp (lease end: 60 s, renewed by every heartbeat, at most 5 minutes in all), max, expect (hubs a round of this kind has)}.
// Locks (never two at once): wide-claim.lock = the lease file (grant, heartbeat, consume); wide-data.lock = wide-calls.json and wide-stats.json; wide-lock = the node's own scan (taken by the callfavs request that runs it).
function wide_due(int $now): array {
    $done = @json_decode((string)@file_get_contents(RUN . '/wide-calls.json'), true); $every = wide_every();
    $h0 = (int)($done['head']['t0'] ?? 0); $t0 = (int)($done['tail']['t0'] ?? 0); if ($h0 > $now + 60) $h0 = 0; if ($t0 > $now + 60) $t0 = 0;   // test19: a finished-round time from the future counts as "never done"
    return ['head' => $now - $h0 >= $every, 'tail' => $now - $t0 >= max(240, 4 * $every)];
}
// ---- ONE OWNER OF THE SEARCH (test14) ----
// Both the page (wide_claim) and the node (wide_node_acquire) decide while holding wide-claim.lock, and each makes itself the owner BEFORE letting that lock go:
//   page: lease file written (it first takes the node's wide-lock for a moment, so a running node scan blocks it) while holding wide-claim.lock;
//   node: refuses if a lease is active or a PC page is present, then takes wide-lock (non-blocking) while holding wide-claim.lock, and keeps wide-lock for its whole scan.
// So there is no moment in which both can see "free". Lock order everywhere: wide-claim.lock first, wide-lock (never waited for) second; wide-data.lock is never taken while holding either.
function wide_node_acquire(int $now) {
    $cl = cf_lock(RUN . '/wide-claim.lock'); if (!$cl) return null;
    $nl = null;
    try {
        if (wide_browser_here($now) || wide_lease_active($now)) return null;
        $h = @fopen(RUN . '/wide-lock', 'c'); if (!$h) return null;
        if (!@flock($h, LOCK_EX | LOCK_NB)) { @fclose($h); return null; }
        $nl = $h;
    } finally { cf_unlock($cl); }
    return $nl;   // the caller holds the node's scan lock and releases it when it is done
}
function wide_browser_here(int $now): bool { clearstatcache(); return wide_mt_age(RUN . '/wide-browser', $now) < 15; }   // a capable PC page is open (it asks every 5 s)
function wide_lease_read(): ?array { $l = @json_decode((string)@file_get_contents(RUN . '/wide-lease.json'), true); return is_array($l) ? $l : null; }
function wide_lease_active(int $now): bool { $l = wide_lease_read(); return $l !== null && (int)($l['exp'] ?? 0) > $now && (int)$l['exp'] <= $now + 300; }   // test19: an expiry more than 300 s ahead is damaged (a lease lasts 60 s, 300 s at most)
function wide_claim(int $now, string $sid): array {
    if (!is_dir(RUN) || !is_writable(RUN) || !preg_match('/^[a-f0-9]{16,32}$/', $sid)) return ['go' => 0];
    @touch(RUN . '/wide-browser');
    if (wide_paused($now)) return ['go' => 0, 'paused' => 1];   // test15: before anything (the hub list request included)
    // test14: the node must know the hub list (the page's results are checked against it): read from /v1/stats/summary at most once an hour; without it nothing is granted
    $hl = wide_ids($now); if (!is_array($hl) || count($hl) < 1000) return ['go' => 0];
    if (wide_paused(time())) return ['go' => 0, 'paused' => 1];   // the hub list request may just have been refused
    $lk = cf_lock(RUN . '/wide-claim.lock'); if (!$lk) return ['go' => 0];
    $nl = null;
    try {
        $need = array_values(array_filter(explode(',', (string)@file_get_contents(RUN . '/wide-need.txt')), fn($c) => cf_ok($c)));
        $due = wide_due($now); clearstatcache();
        if (!$need || (!$due['head'] && !$due['tail'])) return ['go' => 0];
        if (wide_lease_active($now)) return ['go' => 0];   // somebody holds the lease (a crashed page loses it after 60 s)
        if (wide_mt_age(RUN . '/wide-fail', $now) < 60) return ['go' => 0, 'paused' => 1];   // a page gave a round up less than a minute ago: not at once again
        $nl = @fopen(RUN . '/wide-lock', 'c'); if (!$nl) return ['go' => 0];
        if (!@flock($nl, LOCK_EX | LOCK_NB)) { @fclose($nl); $nl = null; return ['go' => 0]; }   // the node's own scan is running right now; kept (not released) until the lease is written
        // test18: the node's saved round is read again here, while wide-lock is held (the node cannot change it now)
        $nst = @json_decode((string)@file_get_contents(RUN . '/wide-state.json'), true);
        if (is_array($nst) && isset($nst['pos']) && !empty($nst['cp'])) {
            if (wide_fresh((int)($nst['t0'] ?? 0), $now, 120)) {
                // a FINISHED round, at most 2 minutes old, waiting to be written is never discarded and no grant is made. Writing it is only a local file write, so it is done right here when its retry time has come (the node itself would wait while a page is present).
                if ((int)($nst['retry'] ?? 0) <= $now) wide_commit($nst, RUN . '/wide-state.json', RUN . '/wide-calls.json', $now);
                return ['go' => 0];
            }
            @unlink(RUN . '/wide-state.json');   // test19: too old (or no usable time): never written, removed under wide-lock, and the claim goes on below
        }
        $kind = $due['tail'] ? 'full' : 'head';
        $ids = @json_decode((string)@file_get_contents(RUN . '/wide-ids.json'), true); $nid = is_array($ids) ? count((array)($ids['ids'] ?? [])) : 0; $lh = $nid > 0 ? wide_ids_hash((array)$ids['ids']) : '';
        $expect = $nid > 1000 ? ($kind === 'full' ? $nid : min(2000, $nid)) : 0;
        $tok = bin2hex(random_bytes(16));
        $lease = ['tok' => $tok, 'sid' => $sid, 'kind' => $kind, 't' => $now, 'exp' => $now + 60, 'max' => $now + 300, 'expect' => $expect, 'hb' => 0, 'lh' => $lh];
        $okl = cf_atomic_json(RUN . '/wide-lease.json', $lease);
        if ($okl) @unlink(RUN . '/wide-state.json');   // the page owns the search now: only now the node's unfinished round is dropped (if the lease could not be written, the node's round stays as it was)
        @flock($nl, LOCK_UN); @fclose($nl); $nl = null;
        if (!$okl) return ['go' => 0];
        return ['go' => 1, 'tok' => $tok, 'now' => $now, 'full' => $kind === 'full' ? 1 : 0, 'calls' => $need, 'elmap' => (object)cf_elmap(), 'every' => wide_every(), 'head' => 2000, 'lh' => $lh];
    } finally { if ($nl) { @flock($nl, LOCK_UN); @fclose($nl); } cf_unlock($lk); }
}
// the page's messages: op hb (heartbeat, renews the lease), op done (the finished round), op abort (gives the lease back; code 429 = the stats site refused the page)
function wide_post(int $now): string {
    $b = @json_decode((string)@file_get_contents('php://input', false, null, 0, 40000), true);
    if (!is_array($b)) return 'bad';
    $op = (string)($b['op'] ?? ''); $tok = (string)($b['tok'] ?? ''); $sid = (string)($b['sid'] ?? '');
    if (!preg_match('/^[a-f0-9]{32}$/', $tok) || !preg_match('/^[a-f0-9]{16,32}$/', $sid) || !in_array($op, ['hb', 'done', 'abort'], true)) return 'refused';
    $lk = cf_lock(RUN . '/wide-claim.lock'); if (!$lk) return 'busy';
    $ls = wide_lease_read();
    $own = $ls !== null && hash_equals((string)($ls['tok'] ?? ''), $tok) && hash_equals((string)($ls['sid'] ?? ''), $sid) && $now <= (int)($ls['exp'] ?? 0) + 3;   // the lease holder, in time (3 s grace for a slow answer)
    if (!$own) { cf_unlock($lk); return 'refused'; }
    $committing = ($ls['st'] ?? '') === 'commit' && $now < (int)($ls['ct'] ?? 0) + 20;   // another submission of this grant is being written right now
    if ($op === 'hb') {
        if ($committing || ($ls['st'] ?? '') === 'commit' || $now >= (int)($ls['max'] ?? 0)) { if ($now >= (int)($ls['max'] ?? 0)) @unlink(RUN . '/wide-lease.json'); cf_unlock($lk); return 'refused'; }   // a scan may not hold the lease for more than 5 minutes
        $ls['exp'] = min($now + 60, (int)$ls['max']); $ls['hb'] = (int)($ls['hb'] ?? 0) + 1; $okh = cf_atomic_json(RUN . '/wide-lease.json', $ls); cf_unlock($lk); return $okh ? 'ok' : 'busy';
    }
    if ($op === 'abort') {
        if ($committing) { cf_unlock($lk); return 'busy'; }
        @unlink(RUN . '/wide-lease.json'); cf_unlock($lk);
        if ((int)($b['code'] ?? 0) !== 429) @touch(RUN . '/wide-fail');   // a given-up round: no new grant for a minute
        if ((int)($b['code'] ?? 0) === 429 && wide_mt_age(RUN . '/fstats-pause', $now) >= 300) @touch(RUN . '/fstats-pause');   // a page's report starts one 5-minute pause, never extends a running one
        return 'aborted';
    }
    // op done. The grant is NOT used up yet: it is marked "committing" (which also keeps every other scan out), the results are written, and only then is the lease removed.
    if ($committing) { cf_unlock($lk); return 'busy'; }
    $kind = (string)($b['kind'] ?? ''); $n = (int)($b['n'] ?? 0); $ex = (int)($ls['expect'] ?? 0);
    $batches = $ex > 0 ? (int)ceil($ex / 500) : 1;
    // the claimed number of hubs must fit the round that was granted, the page must have used the hub list of the grant (same hash) and sent a heartbeat for each batch
    if ($kind !== (string)$ls['kind'] || $n < 1 || ($ex > 0 && ($n < 0.9 * $ex || $n > 1.1 * $ex)) || (int)($ls['hb'] ?? 0) < max(1, (int)ceil(0.9 * $batches)) || !hash_equals((string)($ls['lh'] ?? ''), (string)($b['lh'] ?? '')) || (string)($ls['lh'] ?? '') === '') { cf_unlock($lk); return 'refused'; }
    $idsf = @json_decode((string)@file_get_contents(RUN . '/wide-ids.json'), true);   // the list must still be the one the grant was made with
    if (!is_array($idsf) || !is_array($idsf['ids'] ?? null) || !hash_equals((string)$ls['lh'], wide_ids_hash($idsf['ids']))) { @unlink(RUN . '/wide-lease.json'); cf_unlock($lk); return 'refused'; }
    $ls['st'] = 'commit'; $ls['ct'] = $now; $ls['exp'] = max((int)$ls['exp'], $now + 25);
    if (!cf_atomic_json(RUN . '/wide-lease.json', $ls)) { cf_unlock($lk); return 'busy'; }
    cf_unlock($lk);
    $cl = cf_list();
    // the hubs this grant was allowed to scan: head = the first 2000 of the hub list, full = all of it; a head hit must come from the first 2000, a tail hit from the rest
    $allow = [];
    foreach (array_slice($idsf['ids'], 0, ((string)$ls['kind'] === 'full') ? 12000 : 2000) as $i0 => $id0) $allow[(string)$id0] = $i0;
    $mk = function ($h, $e, bool $tail) use ($cl, $now, $allow) {
        $hh = []; if (!is_array($h)) $h = [];
        foreach ($h as $c => $ns) { if (!is_string($c) || !in_array($c, $cl, true) || !is_array($ns)) continue;
            foreach (array_slice($ns, 0, 5) as $r) { if (!is_array($r) || count($r) < 2 || !is_scalar($r[0]) || !is_numeric($r[1])) continue; $hub = (string)$r[0]; $ut = (int)$r[1];
                if (!preg_match('/^[0-9]{4,7}$/', $hub) || !isset($allow[$hub]) || ($allow[$hub] >= 2000) !== $tail) continue;   // a hub outside this grant
                if ($ut > 0 && $now - $ut <= 600 && $ut - $now <= 60 && !in_array($hub, array_column($hh[$c] ?? [], 0), true)) $hh[$c][] = [$hub, $ut]; } }
        $ee = []; if (is_array($e)) foreach ($e as $c => $v) if (is_string($c) && in_array($c, $cl, true) && isset($hh[$c])) $ee[$c] = 1;
        return ['hits' => (object)$hh, 'el' => (object)$ee];
    };
    $dl = cf_lock(RUN . '/wide-data.lock');
    if (!$dl) {   // the results could not be written now: the grant goes back to "running" so the same page can send them again (nothing was committed)
        $lk = cf_lock(RUN . '/wide-claim.lock');
        if ($lk) { try { $l2 = wide_lease_read(); if ($l2 !== null && hash_equals((string)($l2['tok'] ?? ''), $tok)) { unset($l2['st'], $l2['ct']); cf_atomic_json(RUN . '/wide-lease.json', $l2); } } finally { cf_unlock($lk); } }
        return 'busy';
    }
    $okw = false; $again = false;
    try {
        $o = @json_decode((string)@file_get_contents(RUN . '/wide-calls.json'), true); if (!is_array($o)) $o = [];
        if (hash_equals((string)($o['gid'] ?? ''), $tok)) { $again = true; $okw = true; }   // this grant was written before (the answer got lost): never written twice
        else {
            $t0 = (int)$ls['t'];
            $o['head'] = ['t' => $now, 't0' => $t0] + $mk($b['hits'] ?? [], $b['el'] ?? [], false);
            if ((string)$ls['kind'] === 'full') $o['tail'] = ['t' => $now, 't0' => $t0] + $mk($b['hitsT'] ?? [], $b['elT'] ?? [], true);   // only a granted, finished full round sets this
            $o['n'] = $n; $o['kind'] = (string)$ls['kind']; $o['src'] = 'page'; $o['gid'] = $tok;
            $okw = cf_atomic_json(RUN . '/wide-calls.json', $o);
        }
    } finally { cf_unlock($dl); }
    $lk = cf_lock(RUN . '/wide-claim.lock');
    if ($lk) { try { $l2 = wide_lease_read(); if ($l2 !== null && hash_equals((string)($l2['tok'] ?? ''), $tok)) { if ($okw) @unlink(RUN . '/wide-lease.json'); else { unset($l2['st'], $l2['ct']); cf_atomic_json(RUN . '/wide-lease.json', $l2); } } } finally { cf_unlock($lk); } }   // committed: the grant is gone; not written: it can be sent again
    if (!$okw) return 'busy';
    if ($again) return 'ok';
    wide_stats_add($now, function (array $ws) use ($b, $now): array {
        $ws['page_rounds'] = (int)($ws['page_rounds'] ?? 0) + 1; $ws['page_ms'] = (int)($ws['page_ms'] ?? 0) + min(600000, (int)($b['ms'] ?? 0)); $ws['page_cpu_ms'] = (int)($ws['page_cpu_ms'] ?? 0) + min(600000, (int)($b['cpu'] ?? 0)); $ws['last_page'] = $now; return $ws; });
    return 'ok';
}
// 1.9.0-test9: a callsign is added only after a real lookup finds it: callook.info (US FCC), then HamDB, then RadioID (the sites StumpyWare already uses for names).
// 'yes' = found on one of them; 'no' = all three answered normally and none knows it; 'unknown' = no site found it and at least one did not answer (nothing is added then, and the page says so).
// 1.9.2: a name as the lookup sites give it (ALL CAPS) -> "Jerry L Boggs"; Jr / Sr / II / III / IV keep their usual look; nothing odd is kept
function cf_tidy_name(string $n): string {
    $n = (string)preg_replace('/\s+[.,]+(?=\s|$)/u', '', $n); $n = (string)preg_replace('/,(?=\s|$)/u', '', $n);   // 1.9.3: a stray " ." or a comma after a word ("TATE, JR .") is not kept
    $n = trim((string)preg_replace('/\s+/u', ' ', $n)); if ($n === '' || strlen($n) > 80 || preg_match('/[\x00-\x1f\x7f<>&"]/', $n)) return '';
    $o = []; foreach (explode(' ', $n) as $w) { $u = strtoupper($w);
        if (in_array($u, ['II', 'III', 'IV', 'V', 'VI'], true)) $o[] = $u; elseif (in_array($u, ['JR', 'JR.'], true)) $o[] = 'Jr' . (substr($u, -1) === '.' ? '.' : ''); elseif (in_array($u, ['SR', 'SR.'], true)) $o[] = 'Sr' . (substr($u, -1) === '.' ? '.' : '');
        else { if (!function_exists('mb_strtolower') && preg_match('/[\x80-\xff]/', $w)) { $o[] = $w; continue; }   // no mbstring on the node: an accented word is kept exactly as it came
            $mu = function_exists('mb_strtolower'); $t = preg_replace_callback('/(^|[-\'.])(\p{L})/u', fn($m) => $m[1] . ($mu ? mb_strtoupper($m[2]) : strtoupper($m[2])), $mu ? mb_strtolower($w) : strtolower($w)); if (preg_match('/^Mc[a-z]{2,}$/', $t)) $t = 'Mc' . ucfirst(substr($t, 2)); $dx = ['Dejesus' => 'DeJesus', 'Desantis' => 'DeSantis', 'Deleon' => 'DeLeon', 'Devito' => 'DeVito', 'Demarco' => 'DeMarco', 'Derosa' => 'DeRosa', 'Depaul' => 'DePaul', 'Dejong' => 'DeJong', 'Devries' => 'DeVries', 'Delacruz' => 'DeLaCruz']; if (isset($dx[$t])) $t = $dx[$t]; $o[] = $t; } }
    return implode(' ', $o);
}
// 1.9.2: "WHITE PINE" + "tn" -> "White Pine, TN" (a town and state from the same lookup that gave the name)
function cf_tidy_place(string $city, string $st): string {
    $city = cf_tidy_name($city); $st = trim($st); if ($city === '') return '';
    $st = (strlen($st) === 2) ? strtoupper($st) : cf_tidy_name($st);
    return $st !== '' ? $city . ', ' . $st : $city;
}
function cf_names(): array { $o = @json_decode((string)@file_get_contents(CALLNAMES), true); if (!is_array($o)) return [];
    foreach ($o as $k => $e) { if (!is_array($e)) continue;   // 1.9.2: names and towns saved earlier are shown in the same style as new ones, whichever site they came from
        if (isset($e['n']) && $e['n'] !== '') $o[$k]['n'] = cf_tidy_name((string)$e['n']);
        if (isset($e['l']) && $e['l'] !== '') { $p = strrpos((string)$e['l'], ', '); $o[$k]['l'] = $p === false ? cf_tidy_name((string)$e['l']) : cf_tidy_place(substr((string)$e['l'], 0, $p), substr((string)$e['l'], $p + 2)); } }
    return $o; }
function cf_lookup(string $c, ?string &$nm = null, ?string &$loc = null): string {
    $b = strtoupper((string)preg_replace('#[/-].*$#', '', $c)); $t0 = microtime(true); @ini_set('default_socket_timeout', '3');   // a site that hangs costs at most 3 seconds, and the whole lookup stops after 9
    $get = function (string $u) use ($t0): ?array {
        if (microtime(true) - $t0 > 9) return null;
        $x = stream_context_create(['http' => ['timeout' => 3, 'ignore_errors' => true, 'header' => "User-Agent: StumpyWare\r\n"]]);
        $r = @file_get_contents($u, false, $x); $code = 0;
        foreach ((array)($http_response_header ?? []) as $hl) if (preg_match('#^HTTP/\S+\s+(\d{3})#', $hl, $m)) $code = (int)$m[1];
        if ($r === false || $code < 200 || $code > 299) return null;
        $j = @json_decode((string)$r, true); return is_array($j) ? $j : null;
    };
    $bad = 0; $ok = false; $gn = ''; $gl = '';   // 1.9.2: a site that confirms the callsign but gives no usable name no longer ends the search; the first usable name (and its town) wins
    $fin = function () use (&$nm, &$loc, &$gn, &$gl): string { $nm = $gn; $loc = $gl; return 'yes'; };
    $j = $get(rtrim((string)(getenv('CL_CALLOOK') ?: 'https://callook.info'), '/') . '/' . rawurlencode($b) . '/json');
    if ($j === null || !isset($j['status'])) $bad++; elseif ($j['status'] === 'VALID') { $ok = true; $n1 = cf_tidy_name((string)($j['name'] ?? '')); $l2 = (string)($j['address']['line2'] ?? ''); $p1 = ''; if (preg_match('/^(.+?),\\s*([A-Za-z]{2})\\b/', $l2, $pm)) $p1 = cf_tidy_place($pm[1], $pm[2]); if ($n1 !== '') { $gn = $n1; $gl = $p1; return $fin(); } } elseif ($j['status'] !== 'INVALID') $bad++;
    $j = $get(rtrim((string)(getenv('CL_HAMDB') ?: 'https://api.hamdb.org'), '/') . '/' . rawurlencode($b) . '/json/stumpyware');
    $h = is_array($j) ? ($j['hamdb'] ?? null) : null;
    if (!is_array($h)) $bad++; else { $hc = $h['callsign'] ?? null; $st = strtoupper((string)($h['messages']['status'] ?? ''));
        if (is_array($hc) && strtoupper((string)($hc['call'] ?? '')) === $b) { $ok = true; $n1 = cf_tidy_name(trim((string)($hc['fname'] ?? '') . ' ' . (string)($hc['name'] ?? ''))); $p1 = cf_tidy_place((string)($hc['addr2'] ?? ''), (string)($hc['state'] ?? '')); if ($n1 !== '') { $gn = $n1; $gl = $p1; return $fin(); } } if ($st !== 'NOT_FOUND') $bad++; }
    $j = $get(rtrim((string)(getenv('CL_RADIOID') ?: 'https://radioid.net'), '/') . '/api/dmr/user/?callsign=' . rawurlencode($b));
    if ($j === null || !is_array($j['results'] ?? null)) { if (!($j !== null && isset($j['count']) && (int)$j['count'] === 0)) $bad++; }
    else { foreach ($j['results'] as $x) if (is_array($x) && strtoupper(trim((string)($x['callsign'] ?? ''))) === $b) { $ok = true; $n1 = cf_tidy_name(trim((string)($x['fname'] ?? '') . ' ' . (string)($x['surname'] ?? ''))); $p1 = cf_tidy_place((string)($x['city'] ?? ''), (string)($x['state'] ?? '')); if ($n1 !== '') { $gn = $n1; $gl = $p1; return $fin(); } break; } }
    if ($ok) return $fin();   // valid callsign, no usable name anywhere: accepted (name stays empty)
    return $bad ? 'unknown' : 'no';
}
// 1.9.2: names for callsigns that were added before names were kept: ONE lookup per request, at most one every 4 s (the same small lock and stamp as Add), a failed try waits 1 h, then 6 h, then a day; the page asks only while its Add favorite list is open
function cf_names_fill(): array {
    $now = time(); $nm = cf_names(); $l = cf_list(); $pick = null; $out = []; $lo = []; $more = 0;
    foreach ($l as $c) { $e = $nm[$c] ?? null; if (is_array($e) && ($e['n'] ?? '') !== '') { $out[$c] = (string)$e['n']; $lo[$c] = (string)($e['l'] ?? ''); continue; }
        $k = is_array($e) ? (int)($e['k'] ?? 1) : 0; $wait = [0, 3600, 21600][min($k, 2)] ?? 86400; if ($k >= 3) $wait = 86400;
        if (!is_array($e) || $now - (int)($e['t'] ?? 0) >= $wait) { $more++; if ($pick === null) $pick = $c; } }
    if ($pick === null) return ['names' => (object)$out, 'locs' => (object)$lo, 'more' => 0];
    $tl = cf_lock(RUN . '/cf-lookup.lock'); if (!$tl) return ['names' => (object)$out, 'locs' => (object)$lo, 'more' => $more];
    try { clearstatcache(); $lf = RUN . '/cf-lookup-try'; if (wide_mt_age($lf, time()) < 4 || !@touch($lf)) return ['names' => (object)$out, 'locs' => (object)$lo, 'more' => $more]; } finally { cf_unlock($tl); }
    $got = ''; $gl = ''; $v = cf_lookup($pick, $got, $gl);   // the slow part (up to 9 s) is done before the list lock is taken
    $lk = cf_lock(CFLOCK); if (!$lk) return ['names' => (object)$out, 'locs' => (object)$lo, 'more' => $more];
    try {
        if (in_array($pick, cf_list(), true)) {   // only while it is still in the list
            $nm = cf_names(); $prev = is_array($nm[$pick] ?? null) ? $nm[$pick] : [];
            $nm[$pick] = ($v === 'yes' && $got !== '') ? ['n' => $got, 'l' => $gl, 't' => time()] : ['n' => '', 't' => time(), 'k' => (int)($prev['k'] ?? 0) + 1];
            if (cf_atomic_json(CALLNAMES, $nm) && $got !== '' && $v === 'yes') { $out[$pick] = $got; $lo[$pick] = $gl; $more--; } elseif ($v !== 'yes' || $got === '') $more--;
        }
    } finally { cf_unlock($lk); }
    return ['names' => (object)$out, 'locs' => (object)$lo, 'more' => max(0, $more)];
}
function cf_post(string $act): string {
    $c = strtoupper(trim((string)($_POST['call'] ?? '')));
    if (!cf_ok($c)) return 'That is not a valid callsign.';
    $l = cf_list();
    if ($act === 'Add Callsign') {
        if (in_array($c, $l, true)) return "$c is already in the callsign list.";
        if (count($l) >= 40) return 'The callsign list holds up to 40.';
        // test14: this request already passed Full control and the same-site check (the page's own gate, before fav_post); the outside lookups are limited to one every 4 seconds
        // test17: the check and the stamp are one step under their own small lock (not CFLOCK, and not held during the lookup); no lock = no lookup
        $tl = cf_lock(RUN . '/cf-lookup.lock'); if (!$tl) return 'Please wait a few seconds and try again.';
        try { clearstatcache(); $lf = RUN . '/cf-lookup-try'; if (wide_mt_age($lf, time()) < 4) return 'Please wait a few seconds and try again.'; if (!@touch($lf)) return 'Please wait a few seconds and try again.'; } finally { cf_unlock($tl); }
        $nm = ''; $loc = ''; $v = cf_lookup($c, $nm, $loc);   // the slow part (up to 9 s) is done before the lock is taken
        if ($v === 'no') return "$c is not a valid callsign (no FCC or HamDB or RadioID record). Check the spelling.";
        if ($v === 'unknown') return "Could not check the callsign $c right now (the lookup sites did not answer). Try again in a minute.";
        $lk = cf_lock(CFLOCK); if (!$lk) return 'The callsign list could not be saved (busy). Try again.';
        try {
            $l = cf_list();   // read again inside the lock: two adds at the same moment both stay
            if (in_array($c, $l, true)) return "$c is already in the callsign list.";
            if (count($l) >= 40) return 'The callsign list holds up to 40.';
            $l[] = $c; $ok = cf_save($l);
            if ($ok) { $nmap = cf_names(); $nmap[$c] = $nm !== '' ? ['n' => $nm, 'l' => (string)$loc, 't' => time()] : ['n' => '', 't' => time(), 'k' => 1]; cf_atomic_json(CALLNAMES, $nmap); }   // no usable name anywhere: noted as already asked, so the list does not ask all three sites again at once (next try in 1 hour)   // 1.9.2: the name found by the check just made (no second lookup)
        } finally { cf_unlock($lk); }
        return $ok ? "Added callsign $c. It shows in the App Users box when they are on an app." : 'The callsign list could not be saved.';
    }
    $lk = cf_lock(CFLOCK); if (!$lk) return 'The callsign list could not be saved (busy). Try again.';
    try {
        $l = cf_list();
        if (!in_array($c, $l, true)) return "$c is not in the callsign list.";
        $l = array_values(array_diff($l, [$c]));
        $ok = cf_save($l);   // the list first: if it cannot be saved nothing else is touched
        if ($ok) foreach ([CALLSEEN, CALLHUBS, CALLNAMES] as $ff) { $o = @json_decode((string)@file_get_contents($ff), true); if (is_array($o) && isset($o[$c])) { unset($o[$c]); cf_atomic_json($ff, $o); } }   // nothing is kept about a removed callsign
    } finally { cf_unlock($lk); }
    return $ok ? "Removed callsign $c." : 'The callsign list could not be saved.';
}
const FAVDESC = '/var/lib/connect-lookup/panel/favorites-desc.txt';   // descriptions typed in the "Change a favorite" box, one "node|description" line each

function h($s) { return htmlspecialchars((string)$s, ENT_SUBSTITUTE | ENT_QUOTES | ENT_HTML5, 'UTF-8'); }
// this node's own line in astdb.txt: [callsign, description, location]
function own_info() {
    foreach ([ASTDB, ASTDB_LOG] as $f) {
        $fh = @fopen($f, 'r');
        if (!$fh) continue;
        while (($l = fgets($fh)) !== false) {
            if (strncmp($l, NODE . '|', strlen(NODE) + 1) !== 0) continue;
            $p = explode('|', rtrim($l, "\r\n"));
            fclose($fh);
            return [trim($p[1] ?? ''), trim($p[2] ?? ''), trim($p[3] ?? '')];
        }
        fclose($fh);
    }
    return ['', '', ''];
}
// CPU temperature line (shown at the top right of the panel), or '' where the node has no temperature sensor
function cpu_temp() {
    $c = 0;
    $zs = getenv('CL_THERMAL') ? [getenv('CL_THERMAL')] : ['/sys/class/thermal/thermal_zone0/temp', '/sys/class/thermal/thermal_zone3/temp'];
    foreach ($zs as $f) { $v = (int)@file_get_contents($f, false, null, 0, 32); if ($v) { $c = $v; break; } }
    if (!$c) return '';
    $c /= 1000.0; $f = (int)round($c * 1.8 + 32); $c = (int)round($c);
    $bg = $f < 130 ? 'background:darkgreen;' : ($f < 150 ? 'background:#660;' : 'background:red;color:yellow;font-weight:bold;');
    return 'CPU Temp: <span style="' . $bg . '">&nbsp;' . $f . '&deg;F / ' . $c . '&deg;C&nbsp;</span> @ ' . date('H:i');
}

if (isset($_GET['st'])) {
    // the status for the Connection Status table; also tells the panel service that a panel is open (it stops asking Asterisk 30 seconds after the last one)
    header('Content-Type: application/json'); header('Cache-Control: no-store');
    $v = RUN . '/viewed'; $m = @filemtime($v);
    if ($m === false || time() - $m >= 2) @touch($v);
    $f = RUN . '/status.json';
    $j = is_readable($f) ? (string)@file_get_contents($f, false, null, 0, 200000) : '';
    $age = ($j !== '') ? time() - (int)@filemtime($f) : null;
    if ($j === '' || $age > 8) { echo json_encode(['wait' => 1, 'age' => $age]); exit; }
    // 1.7.27-rc2: the status answer (a few KB, asked twice a second) goes gzip-compressed when the browser accepts it, exactly as the main page's answers do
    if (strlen($j) >= 1024 && function_exists('gzencode') && !headers_sent()
        && in_array(strtolower(trim((string)ini_get('zlib.output_compression'))), ['', '0', 'off', 'no', 'false'], true)
        && preg_match('/(^|,)\s*gzip\s*(;\s*q=(?!0(\.0*)?\s*(,|$))[0-9.]+)?\s*(,|$)/i', (string)($_SERVER['HTTP_ACCEPT_ENCODING'] ?? ''))) {
        $z = gzencode($j, 3);
        if ($z !== false) { header('Vary: Accept-Encoding'); header('Content-Encoding: gzip'); header('Content-Length: ' . strlen($z)); echo $z; exit; }
    }
    echo $j; exit;
}
function fb_ts_peer($ip) {
    $v4 = filter_var($ip, FILTER_VALIDATE_IP, FILTER_FLAG_IPV4) !== false && (ip2long($ip) & 0xFFC00000) === 0x64400000;   // 100.64.0.0/10
    $v6 = filter_var($ip, FILTER_VALIDATE_IP, FILTER_FLAG_IPV6) !== false && stripos(inet_ntop(inet_pton($ip)), 'fd7a:115c:a1e0:') === 0;
    if (!$v4 && !$v6) return false;
    $f = sys_get_temp_dir() . '/connect-lookup-tspeer-' . md5($ip) . '.txt';
    $t = @filemtime($f); $c = @file_get_contents($f);
    if ($t && $c !== false && time() - $t < ($c === '1' ? 120 : 30)) return $c === '1';
    $ok = false;
    $s = @stream_socket_client('unix:///run/tailscale/tailscaled.sock', $en, $es, 2);
    if ($s) {
        stream_set_timeout($s, 2);
        fwrite($s, "GET /localapi/v0/whois?addr=" . rawurlencode($v6 ? '[' . $ip . ']:0' : $ip . ':0') . " HTTP/1.0\r\nHost: local-tailscaled.sock\r\nConnection: close\r\n\r\n");
        $r = (string)stream_get_contents($s, 20000); fclose($s);
        if (preg_match('#^HTTP/1\.[01] 200 #', $r)) {
            $b = json_decode((string)substr($r, (int)strpos($r, "\r\n\r\n") + 4), true);
            $ok = is_array($b) && is_array($b['Node'] ?? null) && !empty($b['Node']['Addresses']) && in_array($ip, array_map(fn($a) => explode('/', (string)$a)[0], (array)$b['Node']['Addresses']), true);
        }
    }
    @file_put_contents($f, $ok ? '1' : '0');
    return $ok;
}
// true only while the switch is on Full control. The switch settings (panel-access.php, next to the StumpyWare page) must point at
// this panel's own settings file; anything else counts as Read-only.
function full_on() {
    $c = @include dirname(__DIR__) . '/panel-access.php';
    if (!is_array($c) || ($c['db'] ?? '') !== FBDB || !isset($c['id'], $c['full'])) return false;
    // 1.7.38: only for a browser that gave the switch password itself (the same signed cookie as the page beside this panel); 1.8.9: remembered, or a Tailscale visitor
    $k = explode('.', (string)($_COOKIE['cl_perm'] ?? ''), 2);
    if ((string)($c['hash'] ?? '') === '') return false;
    $ra = (string)($_SERVER['REMOTE_ADDR'] ?? '');
    $tn = false;
    if (@file_exists('/run/tailscale/tailscaled.sock')) {
        if ($ra === '127.0.0.1' || $ra === '::1') { $u = (string)($_SERVER['HTTP_TAILSCALE_USER_LOGIN'] ?? ''); $tn = $u !== '' && strlen($u) < 200; }
        else $tn = fb_ts_peer($ra);
    }
    if (!$tn && (count($k) !== 2 || !ctype_digit($k[0]) || (int)$k[0] < time()
        || !hash_equals(hash_hmac('sha256', 'cl-perm|' . $k[0], (string)$c['hash']), $k[1]))) return false;
    try {
        $p = new PDO('sqlite:' . FBDB, null, null, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
        $p->exec('PRAGMA busy_timeout=2000');
        $s = $p->prepare('select val from cfg where cfg_id = ?');
        $s->execute([(int)$c['id']]);
        return (string)$s->fetchColumn() === (string)(int)$c['full'];
    } catch (Throwable $e) { return false; }
}

// ---------- Favorites ----------
// the node list (astdb.txt: node|call|description|location), the newer of the two usual copies
function astdb_all() {
    static $db = null;
    if ($db !== null) return $db;
    $db = []; $best = ''; $bm = 0;
    foreach ([ASTDB, ASTDB_LOG] as $f) { $m = @filemtime($f); if ($m !== false && $m > $bm && @filesize($f) > 100) { $best = $f; $bm = $m; } }
    $fh = $best !== '' ? @fopen($best, 'r') : false;
    if ($fh) {
        while (($l = fgets($fh)) !== false) {
            $p = explode('|', rtrim($l, "\r\n"));
            if (count($p) >= 4 && ctype_digit($p[0])) $db[$p[0]] = [$p[1], $p[2], $p[3]];
        }
        fclose($fh);
    }
    return $db;
}
// the first node number (4 to 8 digits) in a cmd[] line
function cmd_node($c) { return preg_match('/[0-9]{4,8}/', (string)$c, $m) ? $m[0] : ''; }
// The list as [position => [node, label]], in the order of the file: the [general] section, then this node's own section, then any other.
// A node that appears twice is shown once (the first time). Returns null if the file is there but cannot be read.
function fav_list() {
    if (!file_exists(FAVS)) return [];
    $ini = @parse_ini_file(FAVS, true);
    if ($ini === false) return null;
    $labels = []; $cmds = [];
    $order = array_keys($ini);
    usort($order, function ($a, $b) { $r = function ($k) { return $k === 'general' ? 0 : ((string)$k === NODE ? 1 : 2); }; return $r($a) - $r($b); });
    foreach ($order as $sec) {
        if (!is_array($ini[$sec])) continue;
        foreach ((array)($ini[$sec]['label'] ?? []) as $v) $labels[] = trim((string)$v);
        foreach ((array)($ini[$sec]['cmd'] ?? []) as $v) $cmds[] = trim((string)$v);
    }
    $out = []; $seen = [];
    foreach ($cmds as $i => $c) {
        $n = cmd_node($c);
        if ($c === '' || $n === '' || isset($seen[$n])) continue;
        $seen[$n] = 1;
        $out[$i] = [$n, $labels[$i] ?? ''];
    }
    return $out;
}
// EchoLink callsigns the panel service looked up (it can ask Asterisk; this page cannot)
function el_calls() {
    static $m = null;
    if ($m === null) { $j = @file_get_contents(RUN . '/echolink.json', false, null, 0, 200000); $m = is_string($j) ? (json_decode($j, true) ?: []) : []; }
    return $m;
}
// 1.7.17-rc2: the town of an EchoLink favorite's station, from the town list this node keeps itself (peopleloc.txt, CALL|Town, ST; the same list the
// "Connected now" table uses). The callsign comes from the EchoLink list, else from this node's own EchoLink name list (elnames.txt); the -L / -R / -E
// ending is dropped. Nothing found: a dash as before. Display only; nothing is saved.
// rc6: the callsign this node itself saved for an EchoLink node (elnames.txt, EchoLink ID without the 3), shown when the EchoLink list has none; '' if unknown
function el_saved($node) {
    if (!preg_match('/^3[0-9]{6}$/', (string)$node)) return '';
    $n = substr((string)$node, 1); $f = '/var/log/asterisk/node-history/elnames.txt';
    if (is_readable($f)) foreach (file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $ln) { $p = explode('|', $ln); if (count($p) >= 2 && trim($p[0]) === $n && trim($p[1]) !== '' && trim($p[1]) !== '-') return strtoupper(trim($p[1])); }
    return '';
}
function el_town($node, $who, $label = '') {
    $d = '/var/log/asterisk/node-history';
    // rc5: the callsign is the first callsign-shaped word of what the lists give ("KN4TRV HUB2" -> KN4TRV, "WA1TDH-L" -> WA1TDH, "W4KEV/R" -> W4KEV),
    // not the whole text; rc3: none there: the one written in the favorite's label ("KD4PBH-R 3530247")
    $c = '';
    foreach ([(string)$who, (string)$label] as $src) { if (preg_match('/(?<![A-Z0-9])([A-Z0-9]{1,3}[0-9][A-Z]{1,4})(?![A-Z0-9])/', strtoupper($src), $lm)) { $c = $lm[1]; break; } }
    if (($c === '' || $c === '-') && preg_match('/^3[0-9]{6}$/', (string)$node)) {
        $n = substr((string)$node, 1); $c = '';
        $f = $d . '/elnames.txt';
        if (is_readable($f)) foreach (file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $ln) { $p = explode('|', $ln); if (count($p) >= 2 && trim($p[0]) === $n) { $c = strtoupper(preg_replace('/-.*/', '', trim($p[1]))); break; } }
    }
    if ($c === '' || $c === '-') return '-';
    $f = $d . '/peopleloc.txt';
    if (is_readable($f)) foreach (file($f, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $ln) { $p = explode('|', $ln, 2); if (count($p) == 2 && strtoupper(trim($p[0])) === $c && trim($p[1]) !== '') return trim($p[1]); }
    return '-';
}
// The columns shown for one favorite: [callsign/name, description, location]. The name comes from the label in the file, with what is
// already in the other columns taken out; when nothing is left the callsign is used. Text that would be shown twice is shown once.
// A description typed in the "Change a favorite" box (favorites-desc.txt) is shown instead of the AllStarLink one; $base = true gives the AllStarLink one.
// 1.7.16-rc4: the Location column of the Favorites list is shown in the same standard form as "Connected now": normal capitals
// (WHITE PINE, TN -> White Pine, TN), a spelled-out US state as its two letters (Rogersville Tennessee -> Rogersville, TN) and ", USA" left off a US place.
// Display only: the saved favorites and the node's own lists are never changed. Text in [brackets], a dash, or anything with an accented letter is shown exactly as it was.
function fav_loc($s) {
    $s = trim((string)$s);
    if ($s === '' || $s === '-' || $s[0] === '[' || preg_match('/[^\x00-\x7F]/', $s)) return $s;
    $st = ['alabama'=>'AL','alaska'=>'AK','arizona'=>'AZ','arkansas'=>'AR','california'=>'CA','colorado'=>'CO','connecticut'=>'CT','delaware'=>'DE','florida'=>'FL','georgia'=>'GA','hawaii'=>'HI','idaho'=>'ID','illinois'=>'IL','indiana'=>'IN','iowa'=>'IA','kansas'=>'KS','kentucky'=>'KY','louisiana'=>'LA','maine'=>'ME','maryland'=>'MD','massachusetts'=>'MA','michigan'=>'MI','minnesota'=>'MN','mississippi'=>'MS','missouri'=>'MO','montana'=>'MT','nebraska'=>'NE','nevada'=>'NV','new hampshire'=>'NH','new jersey'=>'NJ','new mexico'=>'NM','new york'=>'NY','north carolina'=>'NC','north dakota'=>'ND','ohio'=>'OH','oklahoma'=>'OK','oregon'=>'OR','pennsylvania'=>'PA','rhode island'=>'RI','south carolina'=>'SC','south dakota'=>'SD','tennessee'=>'TN','texas'=>'TX','utah'=>'UT','vermont'=>'VT','virginia'=>'VA','washington'=>'WA','west virginia'=>'WV','wisconsin'=>'WI','wyoming'=>'WY'];
    $names = array_keys($st); usort($names, function ($a, $b) { return strlen($b) - strlen($a); });   // longest first (West Virginia before Virginia)
    $s = preg_replace('/\s+/', ' ', $s);
    $us = false;
    if (preg_match('/^(.*?)[\s,]+(USA|U\.S\.A\.|United States of America|United States)$/i', $s, $m) && trim($m[1], " ,") !== '') { $s = trim($m[1], " ,"); $us = true; }
    // a spelled-out state at the end, after at least one word of town: "Rogersville Tennessee", "Rogersville, Tennessee" (a state name alone is left as it is)
    if (isset($st[strtolower($s)])) { }
    elseif (preg_match('/^(.+?)[\s,]+(' . implode('|', array_map('preg_quote', $names)) . ')$/i', $s, $m) && trim($m[1], " ,") !== '') {
        $s = trim($m[1], " ,") . ', ' . $st[strtolower($m[2])];
    } elseif (preg_match('/^(.+?)\s*,\s*([A-Za-z]{2})$/', $s, $m) && trim($m[1]) !== '') {
        $s = trim($m[1]) . ', ' . strtoupper($m[2]);                       // "Whitesburg,TN" / "Rogersville, Tn" -> "Whitesburg, TN"
    } elseif (preg_match('/^(.+?) ([A-Za-z]{2})$/', $s, $m) && in_array(strtoupper($m[2]), ['AL','AK','AZ','AR','CA','CO','CT','DE','FL','GA','HI','ID','IL','IN','IA','KS','KY','LA','ME','MD','MA','MI','MN','MS','MO','MT','NE','NV','NH','NJ','NM','NY','NC','ND','OH','OK','OR','PA','RI','SC','SD','TN','TX','UT','VT','VA','WA','WV','WI','WY'], true)
              && ($m[2] === strtoupper($m[2]) || (ctype_upper($m[2][0]) && !in_array(strtoupper($m[2]), ['ME','HI','OK','LA','PA','MA','ID','IN','OR','OH','CO','DE'], true)))) {
        $s = $m[1] . ', ' . strtoupper($m[2]);                              // "Rogersville Tn" / "White Pine TN" (no comma) -> "..., TN"
    }
    return nice_case_loc($s);
}
// normal capitals for the town part: a word written ALL IN CAPITALS or all in small letters is changed, a word with mixed capitals (McMinn, DeLuca) is kept; the state letters are always capitals
function nice_case_loc($s) {
    $part = ['de', 'van', 'von', 'der', 'den', 'da', 'di', 'du', 'la', 'le', 'del', 'della', 'bin', 'ibn', 'ten', 'ter', 'y'];
    $first = true;
    $s = preg_replace_callback("/[A-Za-z][A-Za-z']*/", function ($m) use (&$first, $part) {
        $w = $m[0]; $isfirst = $first; $first = false;
        if (strlen($w) < 2 || (strlen($w) === 2 && $w === strtoupper($w))) return $w;   // a two-letter word in capitals (TN, KY, HT) stays
        $up = strtoupper($w); $lo = strtolower($w);
        if ($w === $up) {
            if (preg_match('/^(II|III|IV|VI|VII|VIII|IX)$/', $w)) return $w;
            if (strpos($w, "'") !== false) return implode("'", array_map(function ($x) { return ucfirst(strtolower($x)); }, explode("'", $w)));
            if (preg_match('/^MC[A-Z]{3,}$/', $w)) return 'Mc' . ucfirst(strtolower(substr($w, 2)));
            return ucfirst($lo);
        }
        if ($w === $lo) return ($isfirst || !in_array($w, $part, true)) ? ucfirst($w) : $w;
        return $w;
    }, $s);
    return preg_replace_callback('/,\s*([A-Za-z]{2})$/', function ($m) { return ', ' . strtoupper($m[1]); }, $s);
}
function fav_cols($node, $label, $base = false) {
    $known = astdb_all();
    if (isset($known[$node])) $row = $known[$node];
    elseif ((int)$node < 3000000) $row = ['-', '[Unknown node]', '[Check the number]'];
    else { $calls = el_calls(); $who = (string)($calls[$node] ?? ''); if ($who === '' || $who === '-') $who = el_saved($node); $row = [$who === '' ? '-' : $who, '[EchoLink: ' . (int)substr($node, 1) . ']', '-']; }
    [$call, $desc, $loc] = $row;
    $edge = " .,;\n\r\t\v\x00";
    $clean = function ($t) use ($edge) { return trim(preg_replace('/ {2}/', ' ', (string)$t), $edge); };
    $name = (string)$label;
    foreach ([$node, $call, $desc, $loc, ' ,'] as $piece) if ((string)$piece !== '') $name = str_replace((string)$piece, ' ', $name);
    $call = $clean($call); $name = $clean($name); $desc = $clean($desc); $loc = $clean($loc);
    // 1.7.17-rc2 / rc6: a favorite with no location of its own gets the town of its callsign's lookup (never replaces a location the node gives).
    // rc6: tested AFTER the clean-up above, so a node list location that is only a dot ("593786|KN4TRV HUB2||.") counts as no location.
    if (preg_match('#^[\s.,;/_-]*$#', $loc)) { $tw = el_town($node, $call, (string)$label); if ($tw !== '-') $loc = $tw; }   // rc6: only dots, dashes, commas, slashes, blanks = no location
    $units = ['mhz' => 'MHz', 'MHZ' => 'MHz', 'hz' => 'Hz'];
    $name = strtr($name, $units); $desc = strtr($desc, $units);
    $hasCall = $call !== '' && $call !== '-';
    if ($name === '') $name = $call;
    elseif ($hasCall && !str_contains($name, $call)) $name = $call . ' ' . $name;
    $cl = strlen($call);
    if ($desc === '' && $cl > 2 && strlen($name) > $cl && str_starts_with($name, $call)) { $desc = trim(substr($name, $cl), $edge); $name = $call; }
    if ($call !== '' && str_contains($name, $call) && str_contains($desc, $call . ' ')) $desc = trim(implode('', explode($call, $desc)), $edge);
    if (!$base) { $own = fav_descs(); if (isset($own[$node])) $desc = $own[$node]; }
    $long = strlen($name) > 33;
    return [$long ? substr($name, 0, 33) : $name, $long, $desc, $loc];
}
// write the list file in one step (a copy of the old one is kept as favorites.ini.bak in the panel's own folder); false if it could not be written
function fav_write(array $lines) {
    $t = implode("\n", $lines);
    if (substr($t, -1) !== "\n") $t .= "\n";
    $bak = '/var/lib/connect-lookup/panel/favorites.ini.bak';
    $tmp = FAVS . '.tmp';
    if (@file_put_contents($tmp, $t) !== false) {
        if (@parse_ini_file($tmp, true) === false) { @unlink($tmp); return false; }
        if (file_exists(FAVS)) @copy(FAVS, $bak);
        @chmod($tmp, 0664);
        return @rename($tmp, FAVS);
    }
    // 1.7.2: the connect app's folder may not let the web server make a new file there: the shared list is then checked first and written in place
    if (!is_file(FAVS) || !is_writable(FAVS)) return false;
    $chk = @tempnam(sys_get_temp_dir(), 'clfav');
    if ($chk === false) return false;
    $good = @file_put_contents($chk, $t) !== false && @parse_ini_file($chk, true) !== false;
    @unlink($chk);
    if (!$good) return false;
    // 1.8: the list is emptied only after its copy was saved (a list that is already empty has nothing to lose)
    if (filesize(FAVS) > 0 && (!@copy(FAVS, $bak) || filesize($bak) !== filesize(FAVS))) return false;
    $fh = @fopen(FAVS, 'c');
    if (!$fh) return false;
    $ok = flock($fh, LOCK_EX) && ftruncate($fh, 0) && fwrite($fh, $t) === strlen($t) && fflush($fh);
    flock($fh, LOCK_UN); fclose($fh);
    if (!$ok && is_file($bak) && filesize($bak) > 0) @copy($bak, FAVS);   // a failed write puts the old list back
    return $ok;
}
function fav_lines() {
    if (!file_exists(FAVS)) return ['; Favorites of the StumpyWare built-in panel', '[general]'];
    $t = @file_get_contents(FAVS);
    return $t === false ? null : explode("\n", rtrim(str_replace("\r", '', $t), "\n"));
}
// a description that may be kept: 1 to 120 characters of UTF-8 text, no line breaks or other control characters
function desc_ok($t) { return is_string($t) && preg_match('/^[^\p{Cc}\x{2028}\x{2029}\x{202A}-\x{202E}\x{2066}-\x{2069}\x{FEFF}]{1,120}$/u', $t) === 1; }
// The own descriptions as [node => text]. A missing or unreadable file, or a line that is not "node|description", is simply no own
// description: the AllStarLink one is shown, never an error.
function fav_descs($fresh = false) {
    static $m = null;
    if ($m !== null && !$fresh) return $m;
    $m = [];
    $t = is_file(FAVDESC) ? @file_get_contents(FAVDESC, false, null, 0, 1000000) : false;
    if (!is_string($t)) return $m;
    foreach (explode("\n", $t) as $l) {
        $p = explode('|', rtrim($l, "\r"), 2);
        if (count($p) === 2 && preg_match('/^[0-9]{4,8}$/', $p[0]) && !isset($m[$p[0]]) && desc_ok($p[1])) $m[$p[0]] = $p[1];
    }
    return $m;
}
// set ($text not empty) or remove ($text empty) the own description of $node, and remove the one of $drop (a node number that was
// changed); the file is written in one step. False if it could not be written.
function fav_desc_put($node, $text, $drop = '') {
    $m = fav_descs(true);
    $had = $m;
    unset($m[$drop], $m[$node]);
    if ($text !== '') $m[$node] = $text;
    if ($m === $had) return true;
    $t = '';
    foreach ($m as $k => $v) $t .= $k . '|' . $v . "\n";
    $tmp = FAVDESC . '.tmp';
    if (@file_put_contents($tmp, $t) === false) return false;
    @chmod($tmp, 0664);
    if (!@rename($tmp, FAVDESC)) { @unlink($tmp); return false; }
    fav_descs(true);
    return true;
}
// Add Favorite / Delete Favorite / Edit Favorite (the form posts to this page). Returns a short message (shown in the message box).
function fav_post() {
    $n = trim((string)($_POST['node'] ?? ''));
    $act = (string)($_POST['Submit'] ?? '');
    if ($act === 'Add Callsign' || $act === 'Remove Callsign') return cf_post($act);   // 1.9.0-test
    if (!preg_match('/^[1-9][0-9]{0,7}$/', $n)) return 'That is not a valid node number.';
    $lines = fav_lines();
    if ($lines === null) return 'The favorites list could not be read.';
    $isCmd = function ($l) { return preg_match('/^\s*cmd\[\]\s*=/', $l) === 1; };
    $isLabel = function ($l) { return preg_match('/^\s*label\[\]\s*=\s*".*"\s*$/', $l) === 1; };
    $isFav = function ($l) { return preg_match('/^\s*cmd\[\]\s*=\s*"rpt cmd %node% ilink 3 ([0-9]{4,8})"\s*$/', $l, $m) ? $m[1] : ''; };
    if ($act === 'Add Favorite') {
        $last = -1;
        foreach ($lines as $i => $l) { if ($isCmd($l)) { if (cmd_node($l) === $n) return "Node $n is already in the Favorites list."; $last = $i; } }
        $db = astdb_all();
        [$c, $d, $lo] = $db[$n] ?? ['', '', ''];
        $pair = ['label[] = "' . str_replace('"', "'", "$c $d, $lo $n") . '"', 'cmd[] = "rpt cmd %node% ilink 3 ' . $n . '"'];
        if ($last >= 0) array_splice($lines, $last + 1, 0, $pair);
        else {
            $g = -1; foreach ($lines as $i => $l) if (preg_match('/^\s*\[general\]\s*$/', $l)) { $g = $i; break; }
            if ($g < 0) { $lines[] = '[general]'; $g = count($lines) - 1; }
            array_splice($lines, $g + 1, 0, $pair);
        }
        if (!fav_write($lines)) return 'The favorites list could not be saved.';
        return fav_desc_put($n, '') ? "Added node $n to the Favorites list." : "Added node $n to the Favorites list, but an old description of it could not be cleared.";
    }
    if ($act === 'Delete Favorite') {
        $out = []; $hit = false;
        foreach ($lines as $i => $l) {
            if ($isCmd($l) && cmd_node($l) === $n) { $hit = true; if ($out && $isLabel(end($out))) array_pop($out); continue; }
            $out[] = $l;
        }
        if (!$hit) return "Node $n is not in the Favorites list.";
        if (!fav_write($out)) return 'The favorites list could not be saved.';
        return fav_desc_put($n, '') ? "Removed node $n from the Favorites list." : "Removed node $n from the Favorites list, but its description could not be cleared.";
    }
    if ($act === 'Edit Favorite') {
        $o = trim((string)($_POST['fav_old'] ?? '')); $de = trim((string)($_POST['fav_desc'] ?? '')); $ord = trim((string)($_POST['fav_pos'] ?? ''));
        if (!preg_match('/^[0-9]{4,8}$/', $o) || !preg_match('/^[0-9]{4,8}$/', $n)) return 'Both node numbers need 4 to 8 digits.';
        if (!preg_match('/^[1-9][0-9]*$/', $ord)) return 'The position needs to be a whole number of 1 or more.';
        $pairs = []; $at = -1;
        foreach ($lines as $i => $l) {
            $fn = $isFav($l);
            if ($fn === '') continue;
            if ($fn === $n && $fn !== $o) return "Node $n is already in the Favorites list.";
            if ($i > 0 && $isLabel($lines[$i - 1])) { if ($fn === $o) { if ($at >= 0) return "Node $o is in the list more than once, so nothing was changed."; $at = count($pairs); } $pairs[] = $i - 1; }
        }
        if ($at < 0) return "Node $o was not found in the Favorites list.";
        if ((int)$ord > count($pairs)) return 'The position can be 1 to ' . count($pairs) . '.';
        $txt = [];
        foreach ($pairs as $k => $li) $txt[$k] = [$lines[$li], $lines[$li + 1]];
        // the same node keeps its two lines as they are; a new node number gets a fresh label, made the way Add Favorite makes it
        $lab = '';
        foreach ((array)fav_list() as $f) if ($f[0] === $o) { $lab = $f[1]; break; }
        $aslOld = fav_cols($o, $lab, true)[2];
        if ($n === $o) $me = $txt[$at];
        else {
            $db = astdb_all();
            [$c, $d, $lo] = $db[$n] ?? ['', '', ''];
            $lab = str_replace('"', "'", "$c $d, $lo $n");
            $me = ['label[] = "' . $lab . '"', 'cmd[] = "rpt cmd %node% ilink 3 ' . $n . '"'];
        }
        // the description: empty, or the same as the AllStarLink one, means no own description (with a new node number, the old
        // node's AllStarLink description left as it was shown counts as that too; an own description moves to the new number)
        $asl = fav_cols($n, trim($lab), true)[2];
        $mine = $de !== '' && $de !== $asl && ($n === $o || $de !== $aslOld);
        if ($mine && !desc_ok($de)) return 'The description can be up to 120 characters, with no line breaks or other control characters.';
        $was = isset(fav_descs()[$o]);
        $old = $lines;
        array_splice($txt, $at, 1);
        array_splice($txt, (int)$ord - 1, 0, [$me]);
        foreach ($pairs as $k => $li) { $lines[$li] = $txt[$k][0]; $lines[$li + 1] = $txt[$k][1]; }
        if ($lines !== $old && !fav_write($lines)) return 'The favorites list could not be saved.';
        if (!fav_desc_put($n, $mine ? $de : '', $n !== $o ? $o : '')) return "Saved favorite $n (position $ord), but the description could not be saved.";
        return "Saved favorite $n (" . ($mine ? "description: $de" : ($was ? 'description back to the AllStarLink one' : 'AllStarLink description')) . ", position $ord).";
    }
    return 'Bad request.';
}
// a browser on another site must not be able to change the list: the form must come from this node's own page
function same_site() {
    // 1.8: a browser says where the request came from in Sec-Fetch-Site (all current ones); "same-origin" passes, anything else from a browser is refused
    $sf = strtolower((string)($_SERVER['HTTP_SEC_FETCH_SITE'] ?? ''));
    if ($sf !== '' && $sf !== 'same-origin') return false;
    foreach (['HTTP_ORIGIN', 'HTTP_REFERER'] as $k) {
        $v = (string)($_SERVER[$k] ?? '');
        if ($v === '' || $v === 'null') continue;
        $h = (string)parse_url($v, PHP_URL_HOST); $p = parse_url($v, PHP_URL_PORT);
        $me = strtolower((string)($_SERVER['HTTP_HOST'] ?? ''));
        // the same host name (and the same port, when the address has one)
        return $h !== '' && (strtolower($h . ($p ? ':' . $p : '')) === $me || strtolower($h) === preg_replace('/:\d+$/', '', $me));
    }
    // 1.8: no Origin and no Referer (or both "null"): allowed only when the browser itself says same-origin; older programs that say nothing are refused
    return $sf === 'same-origin';
}

// 1.7.34: the stats site allows about 30 questions a minute from one internet address, for every node behind it together. Each side of StumpyWare keeps its own
// count of the last minute (the page: asks-fav, written by the web user; topology.php and live.sh: asks-topo, written by the asterisk user) and its own limit.
// Limits: 6 for the page and 4 for the rest (rc13; were 10 and 5), or the two numbers in /var/lib/connect-lookup/stats-rate.txt (for example "20 6") on a node that has an internet
// address to itself. If the count file cannot be used, the question is allowed, as before 1.7.34 (a refusal from the site still pauses everything for a minute).
function stats_rate(int $which): int {
    $r = [6, 4];   // rc13: was 10 and 5 (several nodes can share one home address)
    if (preg_match('/^\s*(\d{1,2})[\s,]+(\d{1,2})\s*$/', (string)@file_get_contents(getenv('CL_STATSRATE') ?: '/var/lib/connect-lookup/stats-rate.txt', false, null, 0, 40), $m)
        && $m[1] >= 1 && $m[2] >= 1 && $m[1] + $m[2] <= 28) $r = [(int)$m[1], (int)$m[2]];
    return $r[$which];
}
function stats_slot(string $f, int $max): bool {
    $h = @fopen($f, 'c+');
    if (!$h || !flock($h, LOCK_EX)) return true;
    $now = microtime(true);
    $a = array_filter(array_map('floatval', explode(' ', (string)stream_get_contents($h))), fn($t) => $t > $now - 61 && $t <= $now + 1);
    $ok = count($a) < $max;
    if ($ok) { $a[] = $now; ftruncate($h, 0); rewind($h); fwrite($h, implode(' ', array_map(fn($t) => sprintf('%.2F', $t), $a))); }
    fclose($h);
    return $ok;
}
// 1.7.39: the stats site (upgraded Dec 26, 2026) gzips its answers when asked, and no longer sends node.Status. A node counts as registered ("active") when its
// regseconds (the time of its last registration) is not older than 10 minutes (600 s, the stats site's own rule).
function stats_gunzip($raw) {
    return (is_string($raw) && strlen($raw) > 18 && $raw[0] === "\x1f" && $raw[1] === "\x8b" && function_exists('gzdecode')) ? (@gzdecode($raw) ?: false) : $raw;
}
function stats_active($r): string {
    if (!isset($r->node)) return '0';
    if (($r->node->Status ?? '') === 'Active') return '1';
    $rs = max((int)($r->node->regseconds ?? 0), (int)($r->node->reg6seconds ?? 0));   // 1.8.7: a node registered over IPv6 has reg6seconds (AllScan 1.19 uses the newer of the two)
    return ($rs > 0 && time() - $rs <= 600 && $rs <= time() + 60) ? '1' : '0';
}
// 1.8.1: when each favorite last transmitted (for the faint "recently active" mark). The best of: the stats site's lastkeyup (the time it received the node's last key-up post; empty for nodes that
// send none), the node's keyed flag, and a rise in its key-up count or transmit time between two of our batch answers (dated when the stats site got the newer answer; if our previous answer is more than
// 10 minutes older, dated at that previous answer, as the rise could have happened anywhere in the gap). A rise faster than possible (more than one key-up per 3 s, or more transmit seconds than twice the
// elapsed time: a broken node) is ignored. Kept in the panel's RAM folder only; nothing is written to any other file.
function fav_track(array $out, int $now): array {
    $kf = RUN . '/fkey.json';
    $trk = @json_decode((string)@file_get_contents($kf), true);
    if (!is_array($trk)) $trk = [];
    $new = [];
    foreach ($out as $k => $e) {
        if (!empty($e['off'])) continue;
        $u = (int)@strtotime((string)($e['u'] ?? '')); if ($u <= 0 || $u > $now + 60) $u = $now;
        $p = $trk[$k] ?? null; $last = is_array($p) ? (int)($p['last'] ?? 0) : 0;
        // 1.8.1-rc10: the stats site's keytime (seconds since the node's own radio last keyed, as of its post) is back (Dec 27). On a node with a radio it dates the last key exactly (post time minus keytime),
        // with no wait: it is not moved by IDs or by network traffic (measured). A node with no radio shows a keytime about as large as its uptime (never keyed): that is ignored.
        $kt = isset($e['kt']) ? (int)$e['kt'] : -1; $upt = (int)($e['up'] ?? 0);
        // rc12: a keytime of 0 may also mean "this node reports none" (AllScan reads it so), so 0 counts only when something else backs it: the keyed flag, a lastkeyup within 2 minutes of the post, or a counter rise since our last answer
        $bk = !empty($e['k']) || (!empty($e['lk']) && abs($u - (int)$e['lk']) <= 120) || (is_array($p) && isset($p['ku'], $p['tt']) && ($e['ku'] > $p['ku'] || $e['tt'] > $p['tt']));
        // rc15: the stats site's lastkeyup (an exact time, sent by nodes with a radio; null for hubs) is used first when it is valid (a real time, not in the future, not before the node's own uptime start);
        // keytime is the backup for a node that sends no lastkeyup. On the favorites measured Dec 27 both name the same key (within 1 to 8 seconds) and lastkeyup is the later of the two.
        $lkv = (int)($e['lk'] ?? 0); $haveLk = $lkv > 1000000000 && $lkv <= $u + 60 && ($upt <= 0 || $lkv >= $u - $upt - 60);
        if ($haveLk) $last = max($last, min($lkv, $now));
        elseif ($kt >= 0 && ($kt > 0 || $bk) && $upt > 0 && $kt < $upt - 60) { $kl = $u - $kt; if ($kl > 0 && $kl <= $now + 60) $last = max($last, min($kl, $now)); }
        // 1.8.1-rc6: the keyed flag says nothing about how long a key was down (an ID of 3 seconds looks the same as talking), so it is not used here (lastkeyup and keytime are used above, rc15);
        // only a rise in the node's counters counts, and only when the transmit time that rose is at least 6 seconds per key-up that rose (talking, not IDs)
        if (is_array($p) && isset($p['ku'], $p['tt'], $p['u'], $p['t']) && $e['ku'] >= $p['ku'] && $e['tt'] >= $p['tt'] && ($e['ku'] > $p['ku'] || $e['tt'] > $p['tt'])) {
            $dt = $u - (int)$p['u'];
            if ($dt > 0 && !($e['tt'] - $p['tt'] > 2 * $dt || ($e['ku'] - $p['ku']) > $dt / 3) && ($e['tt'] - $p['tt']) >= 6 * max(1, $e['ku'] - $p['ku'])) $last = max($last, ($now - (int)$p['t'] > 600) ? (int)$p['t'] : $u);
        }
        $new[$k] = ['ku' => $e['ku'], 'tt' => $e['tt'], 'u' => $u, 't' => $now, 'last' => $last];
        $out[$k]['last'] = $last;
    }
    if (is_dir(RUN) && is_writable(RUN) && @file_put_contents("$kf." . getmypid(), json_encode($new)) !== false) @rename("$kf." . getmypid(), $kf);
    return $out;
}
// 1.7.39: ONE question for all favorites (api.allstarlink.org/v1/stats/multi-nodes: keyed, # Links, key-ups, transmit time, uptime for every node asked about, not cached by
// the site). The favorites the page has asked about in the last 15 minutes are asked together, at most every 15 seconds (rc12) and at most 5 times a minute (the site allows 3600 an hour per internet address, shared by every node behind it), and never for 5 minutes
// after a refusal (429). It replaces the one-question-per-favorite traffic. It has no registration time, so a favorite counts as "up" (the dark color kept for the phone view)
// when it posted its stats in the last 10 minutes; a node that has not (the site sends null) is shown as off, as the old answer did. If the batch does not work, every
// favorite is asked for as before (the node's own question).
// 1.8.8: the page now asks for ALL favorites in one request (?fstats=all) and this answers them from the one batch: $more lists the other favorites to register for the next batch,
// and $fetch = false only reads what the last batch holds (no registering, no asking the stats site). The batch is refreshed when it is 10 seconds old (was 15) and at most 8 times
// a minute (was 5): the site allows 3,600 a hour from one internet address (about 480 an hour here while a page is open, and nothing when no page is open).
function fav_batch(string $n, array $more = [], bool $fetch = true): ?array {
    if (!is_dir(RUN) || !is_writable(RUN)) return null;
    $af = RUN . '/fbatch-asked.json'; $bf = RUN . '/fbatch.json'; $pz = RUN . '/fbatch-pause'; $now = time();
    clearstatcache();
    $asked = @json_decode((string)@file_get_contents($af), true);
    if (!is_array($asked)) $asked = [];
    $asked = array_filter($asked, fn($t) => is_int($t) && $t > $now - 900);
    $new = !isset($asked[$n]); $asked[$n] = $now;
    if ($fetch) foreach ($more as $mn) { $mn = (string)$mn; if (!isset($asked[$mn])) $new = true; $asked[$mn] = $now; }
    if (count($asked) > 200) { asort($asked); $asked = array_slice($asked, -200, null, true); }   // 1.8.8: was 60 (the site takes up to 500 in one call)
    if ($fetch && ($new || $now - (int)@filemtime($af) >= 60)) { @file_put_contents("$af." . getmypid(), json_encode($asked)); @rename("$af." . getmypid(), $af); }
    $b = @json_decode((string)@file_get_contents($bf), true);
    $age = (is_array($b) && isset($b['t'])) ? $now - (int)$b['t'] : 99999;
    $has = is_array($b) && isset($b['nodes'][$n]);
    $lastTry = $now - (int)@filemtime(RUN . '/fbatch-try');
    if ($fetch && ($age >= 10 || (!$has && $lastTry >= 4)) && $now - (int)@filemtime($pz) >= max(300, (int)@file_get_contents($pz))
        && !($now - (int)@filemtime(RUN . '/fstats-pause') < 300) && !($now - (int)@filemtime('/run/connect-lookup/stats-429') < 300) && stats_slot(RUN . '/asks-batch', 8)) {
        @touch(RUN . '/fbatch-try');
        $ctx = stream_context_create(['http' => ['method' => 'POST', 'timeout' => 8, 'ignore_errors' => true,
            'header' => "User-Agent: StumpyWare\r\nContent-Type: application/json\r\nAccept: application/json\r\nAccept-Encoding: " . (function_exists('gzdecode') ? 'gzip' : 'identity') . "\r\n",
            'content' => json_encode(['nodes' => array_map('intval', array_keys($asked))])]]);
        $http_response_header = [];
        $raw = @file_get_contents(getenv('CL_BATCHURL') ?: 'https://api.allstarlink.org/v1/stats/multi-nodes', false, $ctx);
        $code = 0;
        $ra = 0;
        foreach ((array)($http_response_header ?? []) as $hl) {
            if (preg_match('#^HTTP/\S+\s+(\d{3})#', $hl, $m)) $code = (int)$m[1];
            if (preg_match('#^Retry-After:\s*(\d{1,6})#i', $hl, $m)) $ra = (int)$m[1];
        }
        // a refusal (429): nothing here asks the batch again for 5 minutes or for the time the site names (Retry-After), whichever is longer
        if ($code === 429) { @file_put_contents($pz, (string)max(300, $ra)); @touch($pz); @touch(RUN . '/fstats-pause'); }
        elseif ($code === 200 && $raw !== false) {
            $j = json_decode((string)stats_gunzip($raw), true);
            if (is_array($j) && isset($j['nodes']) && is_array($j['nodes'])) {
                $out = [];
                foreach ($j['nodes'] as $k => $e) {
                    $st = is_array($e) ? ($e['stats'] ?? null) : null;
                    if (is_array($e) && $st === null && array_key_exists('stats', $e)) { $out[(string)$k] = ['off' => 1, 'wt' => !empty($e['webtransceiver']) ? 1 : 0]; continue; }   // the node exists but has not posted stats lately
                    if (!is_array($st) || !array_key_exists('keyed', $st) || !isset($st['link_count'])) continue;
                    $out[(string)$k] = ['k' => !empty($st['keyed']) ? 1 : 0, 'l' => (int)$st['link_count'], 'ku' => (int)($st['totalkeyups'] ?? 0), 'tt' => (int)($st['totaltxtime'] ?? 0),
                        'up' => (int)($st['apprptuptime'] ?? 0), 'kt' => (isset($st['keytime']) && is_numeric($st['keytime'])) ? (int)$st['keytime'] : -1, 'wt' => !empty($e['webtransceiver']) ? 1 : 0, 'u' => (string)($st['updated_at'] ?? ''),
                        'lk' => (is_int($st['lastkeyup'] ?? null) && $st['lastkeyup'] > 0 && $st['lastkeyup'] <= $now + 60) ? (int)$st['lastkeyup'] : 0];
                }
                $out = fav_track($out, $now); cf_hits($j['nodes'], $now);
                $b = ['t' => $now, 'nodes' => $out];
                if (@file_put_contents("$bf." . getmypid(), json_encode($b)) !== false) @rename("$bf." . getmypid(), $bf);
                $age = 0; $has = isset($out[$n]);
            }
        }
    }
    if (!$has || $age > 90) return null;
    $e = $b['nodes'][$n];
    $e['bt'] = (int)($b['t'] ?? 0);   // 1.8.8: when this batch was taken (the page paints a favorite only when this changes)
    if (empty($e['off'])) {
        $ts = strtotime((string)($e['u'] ?? '')); $e['act'] = ($ts && $now - $ts <= 600) ? 1 : 0;
    }
    return $e;
}
if (isset($_GET['callnames'])) { header('Content-Type: application/json'); header('Cache-Control: no-store'); echo json_encode(same_site() ? cf_names_fill() : ['names' => (object)[], 'more' => 0]); exit; }
if (isset($_GET['wideclaim'])) { header('Content-Type: application/json'); header('Cache-Control: no-store'); echo json_encode(same_site() ? wide_claim(time(), (string)($_GET['sid'] ?? '')) : ['go' => 0]); exit; }
if (isset($_GET['wideids'])) { header('Content-Type: application/json'); header('Cache-Control: no-store'); $wi = @json_decode((string)@file_get_contents(RUN . '/wide-ids.json'), true); echo json_encode(same_site() && is_array($wi) && is_array($wi['ids'] ?? null) ? ['lh' => wide_ids_hash($wi['ids']), 'ids' => $wi['ids']] : ['lh' => '', 'ids' => []]); exit; }   // test15: the page scans exactly the hub list of its grant, taken from here (no hub list request to the stats site from the page any more)
if (isset($_GET['widepost']) && ($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') { header('Content-Type: application/json'); header('Cache-Control: no-store'); echo json_encode(['r' => same_site() ? wide_post(time()) : 'refused']); exit; }
if (isset($_GET['widestats'])) { header('Content-Type: application/json'); header('Cache-Control: no-store'); echo (string)@file_get_contents(RUN . '/wide-stats.json') ?: '{}'; exit; }
if (isset($_GET['callfavs'])) {
    // 1.9.0-test: where the callsign favorites are now, and when each was last seen. Reads the batch the Favorites already use (this node is added to it); the page also says which callsigns are linked to this node right now.
    header('Content-Type: application/json'); header('Cache-Control: no-store');
    $cl = cf_list(); $now = time(); $res = []; $chg = false;
    $more = []; if ($cl) { foreach (cf_hubs_read() as $c0 => $rows) if (in_array($c0, $cl, true)) foreach ((array)$rows as $r) $more[(string)$r[0]] = true; $more = array_slice(array_keys($more), 0, 40); fav_batch(NODE, $more, true); }
    $bc = @json_decode((string)@file_get_contents(RUN . '/fbatch-calls.json'), true);
    $fresh = is_array($bc) && $now - (int)($bc['t'] ?? 0) <= 90 && (int)($bc['t'] ?? 0) - $now <= 5;
    $el = $cl ? cf_elogins($cl, $now) : null;
    $elm = cf_elmap(); $here = [];
    // who is linked to this node comes from the node's own status file (written by the panel service), never from the page
    $sj = @json_decode((string)@file_get_contents(RUN . '/status.json'), true);
    $stt = is_array($sj) ? (int)($sj['t'] ?? 0) : 0;   // the panel service's own time: after 0, at most 30 s old, at most 5 s ahead (c = 1 means the link is still CONNECTING, checked in the 1.8.9 status writer)
    if ($stt > 0 && $now - $stt <= 30 && $stt - $now <= 5 && is_array($sj['links'] ?? null)) foreach ($sj['links'] as $lk0) {
        if (!is_array($lk0) || !empty($lk0['c'])) continue;   // a link that is still connecting does not count
        $x = strtoupper(trim((string)($lk0['n'] ?? ''))); if (!preg_match('#^[A-Z0-9/-]{1,16}$#', $x)) continue;
        foreach ($cl as $c) if (cf_match($x, $c) || ($elm[$x] ?? '') === $c) $here[$c] = true;
    }
    $seen = @json_decode((string)@file_get_contents(CALLSEEN), true); if (!is_array($seen)) $seen = [];
    $wc = @json_decode((string)@file_get_contents(RUN . '/wide-calls.json'), true);
    $whits = []; $wel = []; $wfresh = false; $ev = wide_every();
    if (is_array($wc)) foreach (['head' => 3 * $ev + 30, 'tail' => 480] as $part => $maxage) {
        if (!is_array($wc[$part] ?? null) || $now - (int)($wc[$part]['t'] ?? 0) > $maxage || (int)($wc[$part]['t'] ?? 0) - $now > 5) continue;
        $wfresh = true;
        foreach ((array)($wc[$part]['hits'] ?? []) as $c1 => $ns) foreach (cf_fresh_hubs($ns, $now) as $n1) $whits[$c1][] = (string)$n1;   // each hit is checked again against its hub's own updated_at
        foreach ((array)($wc[$part]['el'] ?? []) as $c1 => $v1) $wel[$c1] = 1;
    }
    $unfound = [];
    foreach ($cl as $c) {
        $on = [];
        if (isset($here[$c])) $on[] = NODE;
        if ($fresh && !empty($bc['hits'][$c])) foreach (cf_fresh_hubs($bc['hits'][$c], $now) as $k) if (!in_array((string)$k, $on, true)) $on[] = (string)$k;
        $wide = 0;
        if (!$on && !empty($whits[$c])) { foreach (array_slice(array_unique($whits[$c]), 0, 5) as $k) $on[] = (string)$k; $wide = 1; }
        if (!$on) $unfound[] = $c;
        $ee = $el ? (array)($el['hits'][$c] ?? []) : [];
        $first = $on ? $on[0] : ($ee ? 'EchoLink' : '');
        if ($first !== '') { $on1 = [$first]; $o = $seen[$c] ?? null; if (!is_array($o) || $now - (int)$o[0] >= 60 || (string)$o[1] !== $on1[0]) { $seen[$c] = [$now, $on1[0]]; $chg = true; } }
        $s = $seen[$c] ?? null;
        $res[] = ['c' => $c, 'on' => $on, 'el' => (!empty($bc['el'][$c]) || ($wide && !empty($wel[$c]))) ? 1 : 0, 'w' => $wide, 'e' => $el ? array_map(fn($r) => ['c' => $r[0], 'l' => $r[1], 's' => $r[2], 'n' => $r[3], 'cn' => $r[4] ?? 0], (array)($el['hits'][$c] ?? [])) : null, 'seen' => is_array($s) ? (int)$s[0] : 0, 'seenon' => is_array($s) ? (string)$s[1] : ''];
    }
    $found = []; foreach ($res as $r0) if (!empty($r0['on'])) $found[$r0['c']] = $r0['on'];
    if ($found) cf_hubs_note($found, $cl, $now);
    if ($chg && count($seen) <= 200 && ($lk1 = cf_lock(CFLOCK))) { try { $disk = @json_decode((string)@file_get_contents(CALLSEEN), true); if (!is_array($disk)) $disk = []; $keep = []; $current = cf_list(); foreach ($current as $c) { $a1 = $seen[$c] ?? null; $b1 = $disk[$c] ?? null; $pick = (is_array($a1) && (!is_array($b1) || (int)$a1[0] >= (int)$b1[0])) ? $a1 : $b1; if (is_array($pick)) $keep[$c] = $pick; } cf_atomic_json(CALLSEEN, $keep); } finally { cf_unlock($lk1); } }
    if (is_dir(RUN) && is_writable(RUN)) cf_atomic(RUN . '/wide-need.txt', implode(',', $unfound));
    $out = json_encode(['elmod' => trim((string)@file_get_contents(RUN . '/elmod.txt')) === '1' ? 1 : 0, 'calls' => $res, 'elok' => $el ? 1 : 0, 'fresh' => $fresh ? 1 : 0, 'wide' => $wfresh ? 1 : 0, 'search' => $unfound ? 1 : 0, 't' => $now]);
    // the answer goes out first; the wide search step (a question to the stats site) runs after it, so the page never waits for it
    ignore_user_abort(true); header('Content-Length: ' . strlen($out)); header('Connection: close'); echo $out; @ob_flush(); @flush();
    if ($unfound && function_exists('flock')) {
        // a round (about 15 questions, 1.5 s apart) runs here, once at a time; the page has its answer already
        $lk = wide_node_acquire(time());   // test14: the node becomes the owner under wide-claim.lock (see "ONE OWNER OF THE SEARCH"); null = a page owns it or is here
        if ($lk) {
            @set_time_limit(60);
            try { for ($i = 0; $i < 30; $i++) { if (wide_browser_here(time()) || wide_lease_active(time())) break; if (wide_step($unfound, time()) !== 'ok') break; usleep(1500000); } } catch (Throwable $e) {}   // stops at the first failure or wait: nothing is retried every 1.5 s
            @flock($lk, LOCK_UN); @fclose($lk);
        }
    }
    exit;

}
if (isset($_GET['fstats']) && $_GET['fstats'] === 'all') {
    // 1.8.8: ASL stats for ALL favorites in one request, from the one batch (the page asks this every 5 seconds; the stats site is asked only when the batch is 10 seconds old).
    // A favorite the batch does not hold is left out; if the batch does not work at all, 'n' is 0 and the page asks one favorite at a time as before (1.8.7 and older).
    header('Content-Type: application/json'); header('Cache-Control: no-store');
    $ns = [];
    foreach (explode(',', (string)($_GET['nodes'] ?? '')) as $x) { $x = trim($x); if (preg_match('/^[0-9]{4,7}\z/', $x) && (int)$x >= 2000 && (int)$x < 2000000) $ns[$x] = true; if (count($ns) >= 200) break; }
    $ns = array_map('strval', array_keys($ns));
    $all = [];
    if ($ns) {
        fav_batch($ns[0], array_slice($ns, 1), true);
        foreach ($ns as $n) {
            $b = fav_batch($n, [], false);
            if (!$b) continue;
            $all[$n] = !empty($b['off']) ? ['node' => $n, 'active' => '0', 'keyed' => '0', 'keyups' => 0, 'txtime' => 0, 'busyPct' => '-', 'linkCnt' => '-', 'wt' => $b['wt'], 'bt' => $b['bt']]
               : ['node' => $n, 'active' => (string)$b['act'], 'keyed' => (string)$b['k'], 'keyups' => $b['ku'], 'txtime' => $b['tt'],
                  'busyPct' => ($b['up'] > 60 && $b['tt'] > 10) ? round(100 * $b['tt'] / $b['up']) : '-', 'linkCnt' => $b['l'], 'wt' => $b['wt'],
                  'ka' => !empty($b['last']) ? max(0, time() - (int)$b['last']) : -1, 'bt' => $b['bt']];
        }
    }
    echo json_encode(['all' => (object)$all, 'n' => count($all), 'asked' => count($ns)]); exit;
}
if (isset($_GET['fstats'])) {
    // ASL stats for one favorite (the Rx% and # Links columns, and the activity color of the # column), asked by the page one favorite at a time
    header('Content-Type: application/json'); header('Cache-Control: no-store');
    $n = (string)$_GET['fstats'];
    if (!preg_match('/^[0-9]{4,7}\z/', $n) || (int)$n < 2000 || (int)$n >= 2000000) { echo json_encode(['status' => "Node $n is not a public node, so the stats site has nothing on it"]); exit; }
    // a good answer is kept for a while in the panel's RAM folder: reused for 60 s (fewer asks of the stats site),
    // and shown for up to an hour when the stats site does not answer, so the columns do not go empty
    $b = fav_batch($n);
    if ($b) {
        $s = !empty($b['off']) ? ['node' => $n, 'active' => '0', 'keyed' => '0', 'keyups' => 0, 'txtime' => 0, 'busyPct' => '-', 'linkCnt' => '-', 'wt' => $b['wt']]
           : ['node' => $n, 'active' => (string)$b['act'], 'keyed' => (string)$b['k'], 'keyups' => $b['ku'], 'txtime' => $b['tt'],
              'busyPct' => ($b['up'] > 60 && $b['tt'] > 10) ? round(100 * $b['tt'] / $b['up']) : '-', 'linkCnt' => $b['l'], 'wt' => $b['wt'],
              'ka' => !empty($b['last']) ? max(0, time() - (int)$b['last']) : -1];
        echo json_encode(['status' => "$n Rx%=" . $s['busyPct'] . ' LCnt=' . $s['linkCnt'], 'stats' => $s, 'batch' => 1]); exit;
    }
    $keep = RUN . '/fstats-' . $n . '.json';
    $old = @json_decode((string)@file_get_contents($keep), true);
    $age = is_array($old) ? time() - (int)@filemtime($keep) : 99999;
    // rc7: every reused answer says how old it is ('age', seconds), so the page counts the red fade from when the answer was really fetched, not from when it was shown again
    if (is_array($old) && isset($old['stats']) && $age < 60) { $old['stats']['age'] = $age; echo json_encode($old); exit; }
    $code = 0; $raw = false;
    // after the stats site says "slow down" (429) to the page or to the node's own lookups, nobody on this node asks it again for 60 s. 1.7.34: only then (one slow answer
    // for one node no longer stops the others), and a favorite that has to wait is reported as 429, so the page keeps its place in the list instead of skipping it
    $pause = RUN . '/fstats-pause';
    clearstatcache();
    $p429 = time() - (int)@filemtime($pause) < 300 || time() - (int)@filemtime('/run/connect-lookup/stats-429') < 300;   // 1.7.39: 5 minutes after any refusal, for every kind of question
    $held = $p429 || !stats_slot(RUN . '/asks-fav', stats_rate(0));
    $urls = $held ? [] : (getenv('CL_STATSURL') ? [getenv('CL_STATSURL')] : ['https://api.allstarlink.org/v1/stats/', 'https://stats.allstarlink.org/api/stats/', 'http://stats.allstarlink.org/api/stats/']);   // 1.8.7: new address first
    foreach ($urls as $ui => $u) {
        if ($ui > 0 && !stats_slot(RUN . '/asks-fav', stats_rate(0))) break;   // 1.8.7: every further try takes its own place in the limit
        $ctx = stream_context_create(['http' => ['timeout' => 8, 'ignore_errors' => true, 'header' => "User-Agent: StumpyWare\r\nAccept-Encoding: " . (function_exists('gzdecode') ? 'gzip' : 'identity') . "\r\n"]]);
        $http_response_header = [];
        $raw = @file_get_contents($u . $n, false, $ctx);
        if ($raw !== false) $raw = stats_gunzip($raw);
        $code = 0;
        foreach ((array)($http_response_header ?? []) as $hl) if (preg_match('#^HTTP/\S+\s+(\d{3})#', $hl, $m)) $code = (int)$m[1];
        if ($code > 0 && $code < 500) break;   // the site answered (good, not found, or 429): do not ask again the other way; no answer or a server error (5xx): next address
    }
    if ($raw === false || $code !== 200) {
        $why = !$urls ? ($p429 ? 'site asked us to slow down (waiting a few minutes before asking again)' : 'waiting its turn (only so many questions a minute)') : ($code ? "HTTP return code $code" : 'Network response timeout');
        if ($code === 404) @unlink($keep);
        if ($code === 429 && is_dir(RUN) && is_writable(RUN)) @touch($pause);
        if (is_array($old) && isset($old['stats']) && $age < 3600 && $code !== 404) {
            $old['status'] = 'ASL stats ' . $why . '; showing the numbers from ' . max(1, (int)round($age / 60)) . ' min ago';
            $old['saved'] = 1; $old['stats']['age'] = $age; echo json_encode($old); exit;
        }
        echo json_encode(['status' => 'ASL stats ' . $why, 'node' => $n, 'retcode' => $held ? 429 : $code]); exit;
    }
    $r = json_decode($raw);
    if (!is_object($r)) { echo json_encode(['status' => 'ASL stats invalid response', 'node' => $n, 'retcode' => 0]); exit; }   // 1.8.7: a 200 that is not a JSON answer (a proxy page, a cut-off reply) is not shown as zeros and not saved
    $s = ['node' => $n, 'active' => 0, 'keyed' => '0', 'keyups' => 0, 'txtime' => 0, 'busyPct' => '-', 'linkCnt' => '-', 'wt' => 0];
    if (isset($r->stats->data)) {
        $d = $r->stats->data; $up = (int)($d->apprptuptime ?? 0); $tt = (int)($d->totaltxtime ?? 0);
        $s['keyups'] = (int)($d->totalkeyups ?? 0); $s['txtime'] = $tt;
        $s['busyPct'] = ($up > 60 && $tt > 10) ? round(100 * $tt / $up) : '-';
        $s['linkCnt'] = is_countable($d->links ?? null) ? count($d->links) : (is_object($d->links ?? null) ? count((array)$d->links) : 0);
        $s['keyed'] = !empty($d->keyed) ? '1' : '0';
    }
    if (isset($r->node)) { $s['active'] = stats_active($r); $s['wt'] = $r->node->access_webtransceiver ?? 0; }
    $out = json_encode(['status' => "$n Rx%=" . $s['busyPct'] . ' LCnt=' . $s['linkCnt'], 'stats' => $s]);
    if (is_object($r) && (isset($r->stats->data) || isset($r->node)) && is_dir(RUN) && is_writable(RUN) && @file_put_contents("$keep." . getmypid(), $out) !== false) @rename("$keep." . getmypid(), $keep);
    echo $out;
    exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST' && isset($_POST['Submit']) && !isset($_GET['cmd'])) {
    // Add / Delete / Edit Favorite: only on Full control, only from this node's own page. The page is then shown again (as a fresh GET).
    $fm = !full_on() ? 'Favorites can be changed only on Full control.' : (!same_site() ? 'Bad request.' : fav_post());
    $here = strtok((string)($_SERVER['REQUEST_URI'] ?? '/connect-lookup/panel/'), '?');
    if (!preg_match('#^/[A-Za-z0-9/_.-]*$#', $here)) $here = '/connect-lookup/panel/';
    header('Location: ' . $here . '?m=' . rawurlencode(substr($fm, 0, 200)), true, 303);
    exit;
}

if (isset($_GET['cmd'])) {
    // a button press (Connect, Disconnect, Monitor, Local Mon, DTMF). It is checked here, then left in the panel service's folder;
    // the service checks it again and gives it to Asterisk. Only on Full control.
    header('Content-Type: application/json'); header('Cache-Control: no-store');
    $res = function ($ok, $m) { echo json_encode(['ok' => $ok, 'msg' => $m]); exit; };
    if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST' || ($_SERVER['HTTP_X_CL_CMD'] ?? '') !== '1') $res(false, 'Bad request.');
    if (!full_on()) $res(false, 'The buttons work only on Full control.');
    $a = (string)($_POST['a'] ?? ''); $n = trim((string)($_POST['n'] ?? '')); $pm = ($_POST['p'] ?? '') === '1';
    $what = ['connect' => 'Linking', 'monitor' => 'Monitoring', 'localmonitor' => 'Local-monitoring'];
    if (isset($what[$a])) {
        if (!preg_match('/^[1-9][0-9]{0,6}$/', $n)) $res(false, 'That node number is not valid.');
        $m = $what[$a] . ' ' . $n . ' on ' . NODE . ($pm ? ' (permanent)' : '') . '...';
    } elseif ($a === 'disconnect') {
        if (!preg_match('/^[A-Za-z0-9]{1,7}$/', $n)) $res(false, 'That node number or callsign is not valid.');
        $m = $n === '0' ? 'Dropping every link of ' . NODE . '...' : 'Dropping ' . $n . ' from ' . NODE . '...';
    } elseif ($a === 'dtmf') {
        $n = strtoupper($n);
        if (!preg_match('/^[0-9A-D*#]{1,10}$/', $n)) $res(false, 'Invalid DTMF command');
        $m = 'DTMF ' . $n . ' on ' . NODE . '...';
    } elseif ($a === 'restart') {
        $n = '';
        $m = 'Restart Asterisk on ' . NODE . '...';
    } else $res(false, 'Bad request.');
    // the service must be running (it writes the status every half second while this panel is open)
    $mt = @filemtime(RUN . '/status.json');
    if ($mt === false || time() - $mt > 8) $res(false, 'The panel service on the node is not answering, so nothing was sent.');
    $id = sprintf('%.6f', microtime(true)) . '-' . bin2hex(random_bytes(4));
    $t = RUN . '/.cmd-' . $id . '.tmp';
    $j = json_encode(['a' => $a, 'n' => $n, 'p' => $pm ? 1 : 0, 't' => time()]);
    if (@file_put_contents($t, $j) === false) $res(false, 'Could not hand the command to the panel service.');
    @chmod($t, 0644);
    if (!@rename($t, RUN . '/cmd-' . $id . '.json')) { @unlink($t); $res(false, 'Could not hand the command to the panel service.'); }
    $res(true, $m);
}
if (isset($_GET['temp'])) { header('Content-Type: application/json'); header('Cache-Control: no-store'); echo json_encode(['t' => cpu_temp()]); exit; }

[$call, $desc, $loc] = own_info();
$title = trim($call . ' ' . $loc);
if ($title === '') $title = 'Node ' . NODE;
$title2 = $title . ($desc !== '' ? ' - ' . $desc : '');
$temp = cpu_temp();
$full = full_on();
// the Favorites table: sorted by the column chosen in its heading (?fs=num|node|name|desc|loc, ?fso=a|d), first column by default
$favs = fav_list();
$rows = [];
if ($favs) foreach ($favs as $i => $f) { [$nm, $long, $de, $lo] = fav_cols($f[0], $f[1]); $rows[] = [$i, $f[0], $nm, $de, $lo, $long]; }
$keys = explode(' ', 'num node name desc loc');
$fs = in_array($_GET['fs'] ?? '', $keys, true) ? $_GET['fs'] : 'num';
$asc = ($_GET['fso'] ?? '') !== 'd';
if (count($rows) > 1) {
    $ci = array_search($fs, $keys, true);
    $by = array_column($rows, $ci);
    $how = $ci === 0 ? SORT_REGULAR : SORT_FLAG_CASE | SORT_STRING;
    $asc ? asort($by, $how) : arsort($by, $how);
    $sorted = [];
    foreach (array_keys($by) as $k) $sorted[] = $rows[$k];
    $rows = $sorted;
}
$msgIn = substr((string)($_GET['m'] ?? ''), 0, 200);
?>
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Node <?php echo h(NODE); ?></title>
<meta name="viewport" content="initial-scale=0.6, width=device-width">
<style>
/* The base look of the panel. The StumpyWare page adds its own panel styling on top of this (panel.css), exactly as it does for the connect app. */
html{background-color:#1c1c2a;width:100%}
body{color:#edc;font-family:Verdana,Arial,Helvetica,sans-serif;font-size:12px;font-style:normal;font-weight:normal;line-height:1.25;margin:0 auto 7px;max-width:1800px;min-width:350px;padding:0 5px;text-align:center}
textarea,input,select{font-family:Verdana,Arial,Helvetica,sans-serif;font-size:12px;font-style:normal;font-weight:normal;line-height:1.25}
a,a:link,a:visited,.nodeNum{color:#70cc80;text-decoration:none}
a:hover,a:active,.nodeNum:hover{color:#a8e0b2}
.nodeNum{cursor:pointer}
header{background-color:rgba(51,51,119,.75);border-bottom-left-radius:10px;border-bottom-right-radius:10px;color:#a3b3c7;display:inline-block;font-size:125%;padding:3px 7px 4px}
h2{color:#a3a3c7;font-size:16px;font-style:italic;margin-bottom:.4em;margin-top:.5em}
p{font-size:13px;margin:.5em auto;max-width:90%}
small{font-family:"Helvetica Narrow","Arial Narrow",Verdana,Arial,Helvetica,sans-serif;font-size:11px;font-style:normal;font-weight:normal;line-height:1.25}
table{border-collapse:separate;border-radius:10px;border-spacing:0;clear:both;margin:0 auto;overflow:hidden}
td{max-width:32em}
table tr th,table tr td{border-bottom:1px solid #555;border-right:1px solid #555}
table tr th:first-child,table tr td:first-child{border-left:1px solid #555}
table tr:first-child th{border-top:1px solid #555}
table tr:first-child th:first-child{border-top-left-radius:10px}
table tr:first-child th:last-child{border-top-right-radius:10px}
table tr:last-child td:first-child{border-bottom-left-radius:10px}
table tr:last-child td:last-child{border-bottom-right-radius:10px}
div.twrap{border:2px solid #666;border-radius:12px;display:inline-block;padding:0}
table.grid{min-width:460px}
table.grid thead tr{line-height:100%}
table.grid th,table.grid td{padding:4px}
table.grid tr.cColor td{background-color:purple;color:yellow}
table.grid tr.rColor td,table.grid tr.rColor td a{background-color:maroon;color:yellow}
table.grid tr.lColor td{background-color:green}
table.grid tr.bColor td{background-color:#660}
input[type=button],input[type=submit]{border-radius:3px;background-color:#444;color:#fff;margin:2px 1px}
input[type=button]:hover,input[type=submit]:hover{background-color:#777}
input[type=button].small,input[type=submit].small,label{font-size:11px}
input[type=text],input[type=number]{background-color:#262673;border:2px;color:#fff;margin:1px 4px;padding:2px 4px;width:95%}
input[type=number]{-moz-appearance:textfield}
#node{border:2px solid hsl(240 40% 60%);font-size:14px;margin:2px;padding:0 2px;width:6em}
table.favs{margin:0 auto .5em}
table.favs thead tr{background-color:rgba(51,51,119,.75)}
table.favs tbody tr{line-height:100%}
table.favs th,table.favs td{padding:3px}
@media (max-width:360px){body{min-width:0}}
table.favs tbody tr:hover,table.grid tbody tr:hover{background-color:rgba(51,51,119,.67)}
table.grid thead tr{background-color:rgba(51,51,119,.75)}
h3{color:hsl(270,20%,60%);font-size:14px;margin-bottom:0;margin-top:.75em}
/* the box for changing a favorite */
.cl-fe-back{align-items:center;background-color:rgba(0,0,0,.72);display:flex;inset:0;justify-content:center;padding:12px;position:fixed;z-index:1000}
.cl-fe-back[hidden]{display:none}
.favEditPanel{background-color:hsl(240,25%,12%);border:3px solid #337;border-radius:10px;box-shadow:0 8px 30px rgba(0,0,0,.75);box-sizing:border-box;padding:12px 16px;text-align:left;width:min(420px,95vw)}
.favEditPanel h3{color:hsl(240,30%,70%);font-size:16px;margin:0 0 10px;text-align:center}
.favEditPanel label{color:#edc;display:block;margin-top:7px}
.favEditPanel input[type=text]{border:2px solid hsl(240 40% 60%);box-sizing:border-box;font-size:14px;margin:2px 0 5px;padding:5px 7px;width:100%}
#nodeForm .favEditPanel #cl-fe-desc{width:calc(100% - 8px) !important}
.cl-fe-btns{margin-top:10px;text-align:center}
.cl-fe-btns button{border-radius:3px;background-color:#444;color:#fff;font-family:Verdana,Arial,Helvetica,sans-serif;font-size:12px;font-style:normal;font-weight:normal;line-height:1.25;margin:2px 1px}
.cl-fe-btns button:hover{background-color:#777}
form,fieldset{display:inline-block}
fieldset{border:3px solid #337;border-radius:10px;margin:3px;padding:3px}
form + h2{margin-top:3px}
#statmsg{border:3px solid #337;border-radius:10px;color:#ccc;display:inline-block;font-size:.9em;height:4.5em;line-height:1.2;margin:2px;max-width:750px;min-width:460px;overflow-y:scroll;padding:3px;white-space:pre-line}
#scanmsg{color:#999;font-family:"Lucida Console",Courier,monospace;font-size:.9em;line-height:1.2;margin:2px auto;max-width:95%}
/* StumpyWare marker: only this built-in panel has it */
#sw-mark{-webkit-user-select:none;bottom:2px;color:#3a3a3a;font-family:system-ui,sans-serif;font-size:10px;font-style:normal;font-weight:normal;pointer-events:none;position:fixed;right:4px;user-select:none}
.cl-now{text-decoration:underline}
</style>
</head>
<body>
<header>
<a href="./" class="title"><?php echo h($title); ?></a>
</header>
<br>
<h2 class="cl-sec">Connection Status</h2>
<div class="twrap"><table id="table_<?php echo h(NODE); ?>" class="grid">
<thead><tr><th colspan="6"><i><?php echo h($title2); ?></i></th></tr>
<tr><?php foreach (['&nbsp;&nbsp;Node&nbsp;&nbsp;', 'Node Info', 'Received', 'Dir', 'Connected', 'Mode'] as $th) echo '<th>' . $th . '</th>'; ?></tr></thead>
<tbody><tr><td colspan="6">Waiting for the node...</td></tr></tbody>
</table></div><br>
<?php if ($full) { ?>
<form action="./" method="post" id="nodeForm"><fieldset>
<input name="fav_old" id="cl-fav-old" type="hidden" value=""><input name="fav_desc" id="cl-fav-desc" type="hidden" value=""><input name="fav_pos" id="cl-fav-pos" type="hidden" value="">
<label for="node">Node#</label><input id="node" name="node" type="text" maxlength="10" placeholder="Node#" aria-label="Node number" inputmode="tel" pattern="[0-9A-Da-d*#]*" value="">
<input data-a="connect" type="button" value="Connect">
<input data-a="disconnect" type="button" value="Disconnect">
<input data-a="monitor" type="button" value="Monitor">
<input data-a="localmonitor" type="button" value="Local Mon">
<br>
<input class="small" type="submit" value="Add Favorite" name="Submit">
<input class="small" type="button" value="Edit Favorite" id="favedit">
<input class="small" type="submit" value="Delete Favorite" name="Submit" id="favdel">
<input data-a="dtmf" type="button" value="DTMF">
<span id="cl-permwrap" style="white-space:nowrap"><input type="checkbox" id="permanent"><label for="permanent">Permanent</label></span>
<br>
<span style="display:none"><input id="autodisc" type="checkbox"><label for="autodisc">Drop links first</label>&nbsp;
<input id="automondisc" type="checkbox"><label for="automondisc">Drop links before monitoring</label></span>

<div id="cl-fe" class="cl-fe-back" hidden>
<div role="dialog" aria-label="Change a favorite" aria-modal="true" class="favEditPanel">
<h3>Change a favorite</h3>
<label for="cl-fe-node">Node</label>
<input id="cl-fe-node" type="text" maxlength="8" inputmode="numeric" pattern="[0-9]*">
<label for="cl-fe-pos">Position in the list</label>
<input id="cl-fe-pos" type="number" step="1" min="1">
<label for="cl-fe-desc">Description</label>
<input id="cl-fe-desc" type="text" maxlength="120" placeholder="Empty = the AllStarLink description">
<div class="cl-fe-btns">
<button id="favsave" class="small" name="Submit" value="Edit Favorite" type="submit">Save &amp; Close</button>
<input id="favcancel" class="small" value="Cancel" type="button">
</div></div></div>
</fieldset></form>
<?php } ?>
<h2>Favorites</h2>
<?php
if ($favs === null) echo '<p>The favorites list (' . h(FAVS) . ') could not be read. Check its layout and permissions.</p>' . "\n";
elseif (!$rows) echo '<p>No Favorites have yet been added</p>' . "\n";
else {
    // heading: the first five columns sort the list (the page is shown again sorted); Rx% and LCnt sort it here in the browser
    $hd = explode('|', '#|Node|Name|Desc|Location');
    echo '<table id="favs" class="favs"><thead><tr>';
    foreach ($hd as $k => $t) {
        if (count($rows) > 1) {
            $cur = $fs === $keys[$k];
            $t = '<a href="./?fs=' . $keys[$k] . '&amp;fso=' . (($cur && $asc) ? 'd' : 'a') . '">' . h($t) . '</a>' . ($cur ? '<span class="arrow">' . ($asc ? '&#9650;' : '&#9660;') . '</span>' : '');
        }
        echo '<th>' . $t . "</th>\n";
    }
    foreach ([5 => 'Rx%', 6 => 'LCnt'] as $col => $word) echo '<th><small><a data-sort="' . $col . '" href="#">' . $word . '<span id="cl-arrow' . $col . '"></span></a></small></th>' . "\n";
    echo "</tr></thead>\n";
    foreach ($rows as $r) {
        [$i, $n, $nm, $de, $lo, $long] = $r;
        $nmh = h($nm) . ($long ? '&hellip;' : '');
        $pos = array_search($i, array_keys($favs), true) + 1;
        echo '<tr><td>' . h($i) . "</td>\n";
        echo '<td class="nodeNum" data-fav-desc="' . h($de) . '" data-fav-pos="' . $pos . '" data-s1="' . h($n) . '" data-s2="' . h($nm) . '" data-s4="' . h($lo) . '">' . h($n) . "</td>\n";
        echo '<td>' . (((int)$n >= 2000 && (int)$n < 3000000) ? '<a href="https://www.allstarlink.org/stats/' . h($n) . '" target="stats">' . $nmh . '</a>' : $nmh) . "</td>\n";
        // 1.7.4: a favorite with no description shows an empty Description cell (before: a dash); the Location keeps its dash
        echo '<td>' . ($de === '' || $de === '-' ? '' : h($de)) . "</td>\n<td>" . ($lo === '' ? '-' : h(fav_loc($lo))) . "</td>\n<td>&nbsp;</td>\n<td>&nbsp;</td>\n</tr>\n";
    }
    echo "</table>\n";
}
?>
<div id="cl-cf" data-full="<?php echo $full ? '1' : '0'; ?>" data-node="<?php echo h(NODE); ?>">
<style>
#cl-cf{margin:6px 0 0;padding:10px 16px 10px;background:#141d29;border:1px solid var(--cl-line,#1b2633);border-radius:12px;color:var(--cl-txt,#d3d8df);font-size:14px}
#cl-cf h2{margin:0 0 4px !important;padding:0 !important;background:none !important;border:0 !important;font-size:16px}
#cl-cf small{color:#8a97a8}
#cl-cf table.cl-cft{width:100% !important;margin:0 !important;border-collapse:collapse;background:transparent}
#cl-cf .cl-cft th{text-align:left;font-size:11px;letter-spacing:.06em;text-transform:uppercase;color:#a9b5c5;font-weight:600;padding:6px 8px;border-bottom:1px solid var(--cl-line,#1b2633)}
#cl-cf .cl-cft td{padding:5px 8px;border-bottom:1px solid var(--cl-line,#1b2633)}
#cl-cf table.cl-cft{table-layout:fixed}#cl-cf .cl-cft th:nth-child(1){width:7.5em}#cl-cf .cl-cft td.st{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}#cl-cf .cl-cft td.ts{width:13em;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}#cl-cf .cl-cft th:last-child:not(.cl-hts),#cl-cf .cl-cft td:last-child:not(.ts){width:5.5em}@media (max-width:440px){#cl-cf .cl-cft td.ts,#cl-cf .cl-cft th.cl-hts{display:none}}#cl-cf a.cl-ela{color:inherit;text-decoration:underline dotted;cursor:pointer}#cl-cf .on{color:var(--cl-gt,#35d07f);font-weight:700}#cl-cf .off{color:#8a97a8}#cl-cf .ls{color:#f2c94c;font-size:12px}
#cl-cf form{display:inline;margin:0}#cl-cf .cl-add{margin:6px 0}
#cl-cf{max-width:min(100%,calc(100vw - 16px));box-sizing:border-box;overflow:hidden}#cl-cf input[type=text]{width:9em;max-width:60%;font-size:16px;padding:4px 8px;box-sizing:border-box}#cl-cf .cl-add button{padding:5px 14px}#cl-cf table.cl-cft{table-layout:auto}#cl-cf .cl-cft th.cl-hst,#cl-cf .cl-cft td.st,#cl-cf .cl-cft th.cl-hts,#cl-cf .cl-cft td.ts{display:none}#cl-cf .cl-cft th.cl-nm,#cl-cf .cl-cft td.cl-nm{padding-left:.05in}#cl-cf .cl-cft th.cl-nm,#cl-cf .cl-cft td.cl-nm,#cl-cf .cl-cft th.cl-lc,#cl-cf .cl-cft td.cl-lc{text-align:left;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:0;width:40%}#cl-cf .cl-cft th.cl-lc,#cl-cf .cl-cft td.cl-lc{padding-left:.15in}#cl-cf .cl-cft th.cl-nm{width:45%}#cl-cf .cl-cft td.cl-nm,#cl-cf .cl-cft td.cl-lc{color:var(--cl-txt,#d3d8df);font-size:13px}@media (max-width:440px){#cl-cf .cl-cft th.cl-lc,#cl-cf .cl-cft td.cl-lc{display:none}#cl-cf .cl-cft th.cl-nm,#cl-cf .cl-cft td.cl-nm{width:100%}}#cl-cf .cl-cft th:nth-child(1){width:auto}#cl-cf .cl-cft th.cl-nd,#cl-cf .cl-cft td.cl-nd{white-space:nowrap;width:1%;padding-right:.1in}#cl-cf .cl-cft td.cl-nd{font-size:13px}@media (max-width:440px){#cl-cf .cl-cft td.cl-nd{white-space:normal;width:1%;font-size:12px}#cl-cf .cl-cft td.cl-nd a{display:block;white-space:nowrap}#cl-cf .cl-cft td.cl-nd .cl-sep{display:none}#cl-cf .cl-cft th,#cl-cf .cl-cft td{padding-left:4px;padding-right:4px}#cl-cf .cl-cft th.cl-nm,#cl-cf .cl-cft td.cl-nm{padding-left:4px}}#cl-cf .cl-cft td.cl-nd a{color:var(--cl-gt,#35d07f);text-decoration:underline dotted}#cl-cf small{overflow-wrap:anywhere}#cl-cf .cl-cfmsg{margin:4px 0;padding:4px 10px;border-radius:8px;background:rgba(242,201,76,.15);color:#f2c94c;font-size:13px}html[data-cl-day] #cl-cf .cl-cfmsg{color:#7a5a00}
#cl-cf .cl-ebs{display:flex;justify-content:center;gap:10px}#cl-cf .cl-cfh{display:grid;grid-template-columns:1fr auto 1fr;align-items:center;gap:8px;margin:0 0 6px}#cl-cf .cl-cfh h2{margin:0 !important;white-space:nowrap}#cl-cf .cl-ebs a.cl-eb{display:inline-block;margin:0;padding:6px 18px;min-width:2.6em;border-radius:999px;border:1px solid #4a5d75;background:rgba(120,150,190,.08);color:#c6d2e0 !important;font-size:16px;font-weight:600;line-height:1.2;text-decoration:none;transition:background .15s,color .15s}#cl-cf .cl-ebs a.cl-eb:hover{background:#4a5d75;color:#fff !important}
#cl-cf .cl-ebs a#cl-cfrm{border-color:#9277e6;background:rgba(146,119,230,.12);color:#c5b2ff !important}#cl-cf .cl-ebs a#cl-cfrm:hover,#cl-cf .cl-ebs a#cl-cfrm[aria-pressed=true]{background:#7a5cd6;border-color:#9277e6;color:#fff !important}
html[data-cl-day] #cl-cf .cl-ebs a.cl-eb{border-color:#8794a5;background:#fff;color:#33404f !important}html[data-cl-day] #cl-cf .cl-ebs a.cl-eb:hover{background:#5d6b7d;color:#fff !important}html[data-cl-day] #cl-cf .cl-ebs a#cl-cfrm{border-color:#6a4bc4;color:#5535ad !important}html[data-cl-day] #cl-cf .cl-ebs a#cl-cfrm:hover,html[data-cl-day] #cl-cf .cl-ebs a#cl-cfrm[aria-pressed=true]{background:#6a4bc4;color:#fff !important}
#cl-cf[data-full="1"] #cl-cfedit:not(.cl-rm) .cl-cft tr>*:nth-child(7){display:none}
#cl-cf .cl-cft tbody tr[data-c]:hover{background:#1e2a3b !important}#cl-cf .cl-cft tbody tr[data-c]:hover td{background:transparent !important}html[data-cl-day] #cl-cf .cl-cft tbody tr[data-c]:hover{background:#e5e0d2 !important}
#cl-cf .cl-eb{display:block;margin:2px 0;padding:13px 8px;font-size:15px;font-weight:400;color:#8a97a8;text-decoration:underline dotted;cursor:pointer;text-align:center}#cl-cf .cl-wo{display:inline-block;margin:3px 8px 3px 0;color:#8a97a8}#cl-cf .cl-chip{display:inline-block;margin:3px 8px 3px 0;padding:3px 12px;border-radius:999px;background:rgba(255,159,46,.2);border:1px solid rgba(255,159,46,.7);color:#ff9f2e;font-weight:700;text-decoration:none;cursor:pointer}#cl-cf span.cl-chip{cursor:default}#cl-cf a.cl-chip,#cl-cf a.cl-chip:visited{color:#ff9f2e !important}html[data-cl-day] #cl-cf a.cl-chip,html[data-cl-day] #cl-cf a.cl-chip:visited{color:#a84f00 !important}#cl-cf .cl-chip:hover{background:rgba(255,159,46,.3)}#cl-cf .cl-rowon,#cl-cf a.cl-rowon,#cl-cf a.cl-rowon:visited{color:#ff9f2e !important;font-weight:700;text-decoration:none}#cl-cf a.cl-rowon{cursor:pointer;text-decoration:underline dotted}html[data-cl-day] #cl-cf .cl-rowon,html[data-cl-day] #cl-cf a.cl-rowon,html[data-cl-day] #cl-cf a.cl-rowon:visited{color:#a84f00 !important}html[data-cl-day] #cl-cf .cl-chip{color:#a84f00;background:rgba(200,100,0,.12);border-color:rgba(168,79,0,.6)}html[data-cl-day] #cl-cf .cl-eb,html[data-cl-day] #cl-cf .cl-wo{color:#666}
html[data-cl-day] #cl-cf{background:#f1eee6}html[data-cl-day] #cl-cf .ls{color:#7a5a00}html[data-cl-day] #cl-cf small,html[data-cl-day] #cl-cf .off{color:#666}html[data-cl-day] #cl-cf .cl-cft th{color:#444}
</style>
<div class="cl-cfh"><h2>App Users</h2><?php if ($full) echo '<div class="cl-ebs"><a href="#" id="cl-cfrm" class="cl-eb" style="display:none" aria-pressed="false" title="Show or hide the Remove buttons">Edit</a><a href="#" id="cl-cfeb" class="cl-eb">Open list</a></div>'; ?></div>
<?php $cfm = (string)($_GET['m'] ?? ''); $cfm = ($cfm !== '' && preg_match('#^(Added callsign [A-Z0-9/-]{3,16}\. It shows|[A-Z0-9/-]{3,16} (is not a valid callsign|is already in the callsign list)|Could not check the callsign [A-Z0-9/-]{3,16} right now|That is not a valid callsign|The callsign list )#', $cfm)) ? substr($cfm, 0, 200) : ''; echo '<div class="cl-cfmsg" id="cl-cfmsg"' . ($cfm === '' ? ' style="display:none"' : '') . '>' . h($cfm) . '</div>'; ?>
<div id="cl-cfchips"><span class="off">Watching:</span></div>
<?php if (!$full) echo '<div class="off cl-ro" style="text-align:center;margin:8px 0 2px;font-size:13px">To add or remove names, switch to Full control.</div>'; ?>
<div id="cl-cfedit" style="display:none">
<?php if ($full) { ?>
<form method="post" action="./" class="cl-add"><input type="text" name="call" maxlength="16" placeholder="Callsign" autocapitalize="characters" autocorrect="off" autocomplete="off" spellcheck="false" size="9"> <button class="small" name="Submit" value="Add Callsign" type="submit">Add</button></form>
<?php } ?>
<table class="cl-cft"><thead><tr><th class="cl-nd">Node</th><th>Callsign</th><th class="cl-nm">Name</th><th class="cl-lc">Location</th><th class="cl-hst">Status</th><th class="cl-hts">Last seen</th><?php if ($full) echo '<th></th>'; ?></tr></thead><tbody>
<?php
$cfl = cf_list(); $cfs = @json_decode((string)@file_get_contents(CALLSEEN), true); if (!is_array($cfs)) $cfs = []; $cfn = cf_names();
foreach ($cfl as $c) {
    $sn = isset($cfs[$c]) ? $cfs[$c] : null;
    echo '<tr data-c="' . h($c) . '"><td class="cl-nd"></td><td>' . h($c) . '</td><td class="cl-nm">' . h((string)($cfn[$c]['n'] ?? '')) . '</td><td class="cl-lc">' . h((string)($cfn[$c]['l'] ?? '')) . '</td><td class="off st">checking...</td><td class="ls ts" data-t="' . ($sn ? (int)$sn[0] : 0) . '" data-n="' . h($sn ? $sn[1] : '') . '"></td>';
    if ($full) echo '<td><form method="post" action="./"><input type="hidden" name="call" value="' . h($c) . '"><button class="small" name="Submit" value="Remove Callsign" type="submit">Remove</button></form></td>';
    echo "</tr>\n";
}
if (!$cfl) echo '<tr><td colspan="7" class="off">No callsigns yet.' . ($full ? '' : ' (Adding needs Full control.)') . "</td></tr>\n";
?>
</tbody></table>
<small>Seen only on nodes that report to AllStarLink, and on this node. Not seen does not always mean not online.</small><br><small id="cl-cfn"></small>
</div>
<script>
(function(){
  var box = document.getElementById('cl-cf'); if (!box) return;
  var rows = box.querySelectorAll('tbody tr[data-c]');
  var eb = document.getElementById('cl-cfeb'), ed = document.getElementById('cl-cfedit'), chips = document.getElementById('cl-cfchips');
  var nmTries = 0, nmTm = null;
  function fillNames(){ if (nmTm || nmTries >= 40 || ed.style.display === 'none') return; var need = box.querySelectorAll('td.cl-nm'), miss = 0; Array.prototype.forEach.call(need, function(c){ if (!c.textContent) miss++; }); if (!miss) return;
    nmTries++; nmTm = true; fetchT('?callnames=1', {cache: 'no-store', credentials: 'same-origin'}, 15000, 'json').then(function(d){
      Array.prototype.forEach.call(box.querySelectorAll('tbody tr[data-c]'), function(r){ var n = d.names && d.names[r.getAttribute('data-c')], c = r.querySelector('td.cl-nm'), lc = r.querySelector('td.cl-lc'); if (n && c && !c.textContent) c.textContent = n; var lo = d.locs && d.locs[r.getAttribute('data-c')]; if (lo && lc && !lc.textContent) lc.textContent = lo; });
      nmTm = null; if (d.more > 0) nmTm = setTimeout(function(){ nmTm = null; fillNames(); }, 5000); }).catch(function(){ nmTm = null; }); }
  var rm = document.getElementById('cl-cfrm');   // 1.9.4: the Remove buttons show only after "Edit" (beside Close) is tapped
  function showRm(o){ ed.classList.toggle('cl-rm', o); if (rm) rm.setAttribute('aria-pressed', o ? 'true' : 'false'); }
  if (rm) rm.addEventListener('click', function(ev){ ev.preventDefault(); showRm(!ed.classList.contains('cl-rm')); });
  function showEdit(o){ if (rm) rm.style.display = o ? '' : 'none'; if (!o) showRm(false); ed.style.display = o ? '' : 'none'; if (eb) eb.textContent = o ? 'Close' : 'Open list'; try { sessionStorage.setItem('cl-cfedit', o ? '1' : ''); } catch (e) {} if (o) fillNames(); }
  if (eb) eb.addEventListener('click', function(ev){ ev.preventDefault(); showEdit(ed.style.display === 'none'); });

  // add / remove: asked in the background so the button always shows something ('Checking...', then the answer) and the page never just sits there
  var cfm = document.getElementById('cl-cfmsg');
  // every request has a time limit that covers the WHOLE answer (headers and body): mode 'json' gives the parsed answer, mode 'full' gives {r: response, j: parsed body or null}, no mode gives the response (headers only; the caller reads no body).
  // Without AbortController the wait still ends at the limit (the request itself just finishes in the background), so a stuck node can never leave the page waiting.
  function fetchT(u, o, ms, mode){ o = o || {}; var ac = ('AbortController' in window) ? new AbortController() : null, tm = null; if (ac) o.signal = ac.signal;
    var timer = new Promise(function(res, rej){ tm = setTimeout(function(){ if (ac) { try { ac.abort(); } catch (e) {} } rej(new Error('timeout')); }, ms); });
    var p = fetch(u, o).then(function(r){ if (!mode) return r; return r.json().then(function(j){ return mode === 'full' ? {r: r, j: j} : j; }, function(e){ if (mode === 'full') return {r: r, j: null}; throw e; }); });
    p.catch(function(){});
    return Promise.race([p, timer]).then(function(v){ clearTimeout(tm); return v; }, function(e){ clearTimeout(tm); throw e; }); }
  var sayTm = null;
  function say(t){ if (!cfm) return; cfm.textContent = t; cfm.style.display = t ? '' : 'none'; if (sayTm) { clearTimeout(sayTm); sayTm = null; } if (t) sayTm = setTimeout(function(){ sayTm = null; cfm.textContent = ''; cfm.style.display = 'none'; }, 10000); }   // 1.9.2: every note ("Added callsign ..." too) goes away after 10 seconds
  if (cfm && cfm.textContent) say(cfm.textContent);
  try { var sm = sessionStorage.getItem('cl-cfmsg'); if (sm) { sessionStorage.removeItem('cl-cfmsg'); say(sm); showEdit(true); } } catch (e) {}
  function bindForm(f){
    f.addEventListener('submit', function(ev){
      ev.preventDefault();
      var inp = f.querySelector('input[name=call]'), btn = f.querySelector('button'), isAdd = f.classList.contains('cl-add'), call = (inp.value || '').trim().toUpperCase();
      if (!call) { say('Type a callsign first.'); return; }
      var old = btn.textContent; btn.disabled = true; btn.textContent = isAdd ? 'Checking...' : 'Removing...'; say(isAdd ? 'Checking ' + call + '...' : 'Removing ' + call + '...');
      var ac = ('AbortController' in window) ? new AbortController() : null, to = setTimeout(function(){ if (ac) ac.abort(); }, 25000);
      var body = new URLSearchParams(); body.set('call', call); body.set('Submit', isAdd ? 'Add Callsign' : 'Remove Callsign');
      fetch(f.getAttribute('action') || './', {method: 'POST', body: body, credentials: 'same-origin', redirect: 'follow', signal: ac ? ac.signal : undefined}).then(function(r){
        var m = ''; try { m = new URL(r.url).searchParams.get('m') || ''; } catch (e) {}
        if (!m) m = 'No answer from the node. Try again.';
        if (/^(Added|Removed) callsign/.test(m)) {
          // 1.9.2: the list changes in place (no reload, so the page stays where it is); only a list that was empty when the page loaded still reloads (its chips are not started yet)
          if (rows.length && ed.querySelector('table.cl-cft tbody')) { inplace(m, call, isAdd, f); return; }
          try { if (/^Added/.test(m)) sessionStorage.setItem('cl-cfmsg', m); sessionStorage.setItem('cl-cfedit', '1'); sessionStorage.setItem('cl-cfy', String(window.parent.scrollY || 0)); } catch (e) {} location.reload(); return; }
        say(m);
      }).catch(function(){ say('The node did not answer in time. Try again.'); }).then(function(){ clearTimeout(to); btn.disabled = false; btn.textContent = old; });
    });
  }
  function inplace(m, call, isAdd, f){
    var tb = ed.querySelector('table.cl-cft tbody'); if (!tb) return;
    if (isAdd) { Array.prototype.forEach.call(tb.querySelectorAll('tr:not([data-c])'), function(x){ x.parentNode.removeChild(x); });
      var tr = document.createElement('tr'); tr.setAttribute('data-c', call);
      function td(cls, t){ var c = document.createElement('td'); if (cls) c.className = cls; if (t) c.textContent = t; tr.appendChild(c); return c; }
      td('cl-nd', ''); td('', call); td('cl-nm', ''); td('cl-lc', ''); td('off st', 'checking...'); var ts = td('ls ts', ''); ts.setAttribute('data-t', '0'); ts.setAttribute('data-n', '');
      if (box.getAttribute('data-full') === '1') { var rc = td('', ''), rf = document.createElement('form'), hi = document.createElement('input'), rb = document.createElement('button'); rf.method = 'post'; rf.setAttribute('action', './'); hi.type = 'hidden'; hi.name = 'call'; hi.value = call;
        rb.className = 'small'; rb.name = 'Submit'; rb.value = 'Remove Callsign'; rb.type = 'submit'; rb.textContent = 'Remove'; rf.appendChild(hi); rf.appendChild(rb); rc.appendChild(rf); bindForm(rf); }
      tb.appendChild(tr); var inp0 = f.querySelector('input[name=call]'); if (inp0) inp0.value = ''; say(m); fillNames();
    } else { var row = tb.querySelector('tr[data-c="' + call + '"]'); if (row) row.parentNode.removeChild(row);
      if (!tb.querySelector('tr[data-c]')) { var er = document.createElement('tr'), ec = document.createElement('td'); ec.colSpan = 7; ec.className = 'off'; ec.textContent = 'No callsigns yet.'; er.appendChild(ec); tb.appendChild(er); }   // the last one removed: the table says so, as after a reload
      say(m); }
    setTimeout(tick, 300);   // the watching line follows the list at once
  }
  Array.prototype.forEach.call(box.querySelectorAll('form'), bindForm);
  try { var yy = sessionStorage.getItem('cl-cfy'); if (yy !== null) { sessionStorage.removeItem('cl-cfy'); [0, 200, 600, 1200].forEach(function(ms){ setTimeout(function(){ try { window.parent.scrollTo(0, Number(yy) || 0); } catch (e) {} }, ms); }); } } catch (e) {}
  if (!rows.length) { if (eb) { showEdit(true); chips.style.display = 'none'; } else box.style.display = 'none'; return; }
  // 1.9.4: the list is open unless "Close" was tapped in this browser tab
  if (eb) { var clo = false; try { clo = sessionStorage.getItem('cl-cfedit') === '' && !(document.getElementById('cl-cfmsg') || {}).textContent; } catch (e) {} if (!clo) showEdit(true); }
  function ago(t){ var s = Math.max(0, Math.floor(Date.now() / 1000) - t); if (s < 90) return 'just now'; if (s < 5400) return Math.round(s / 60) + ' min ago'; if (s < 172800) return Math.round(s / 3600) + ' h ago'; return Math.round(s / 86400) + ' days ago'; }
  function setLast(r, t, n){ var c = r.querySelector('.ts'); if (!c) return; c.setAttribute('data-t', t); c.setAttribute('data-n', n); c.textContent = t > 0 ? ('last seen ' + (n ? 'on ' + n + ', ' : '') + ago(t)) : ''; }
  Array.prototype.forEach.call(rows, function(r){ setLast(r, Number(r.querySelector('.ts').getAttribute('data-t')) || 0, r.querySelector('.ts').getAttribute('data-n') || ''); });

  var busy = false;
  function localNames(){ var o = []; (window.clLinks || []).forEach(function(x){ o.push(String(x.n).toUpperCase()); }); return o; }
  function tick(){
    if (busy || document.hidden) return; busy = true;
    fetchT('?callfavs=1', {cache: 'no-store'}, 10000, 'json').then(function(d){
      var m = {}, elAny = false; (d.calls || []).forEach(function(x){ m[x.c] = x; });
      Array.prototype.forEach.call(box.querySelectorAll('tbody tr[data-c]'), function(r){   // 1.9.2: the rows as they are NOW (a callsign added without a reload is included, a removed one is not)
        var x = m[r.getAttribute('data-c')], st = r.querySelector('.st'); if (!x) return;
        var parts = document.createDocumentFragment(), any = false, me = box.getAttribute('data-node'), nb = document.getElementById('node');
        function txt(t){ parts.appendChild(document.createTextNode(t)); }
        if (x.on && x.on.length) { any = true; txt('\u25CF On ');
          x.on.forEach(function(n, i){ if (i) txt(', '); if (n === me) { txt('this node'); return; }
            if (nb && /^[0-9]{4,7}$/.test(n)) { var a = document.createElement('a'); a.href = '#'; a.textContent = n; a.title = 'Put ' + n + ' in the Node# box (it does not connect)'; a.style.color = 'inherit'; a.style.textDecoration = 'underline dotted';
              a.addEventListener('click', function(ev){ ev.preventDefault(); nb.value = n; try { nb.dispatchEvent(new Event('input', {bubbles: true})); nb.dispatchEvent(new Event('change', {bubbles: true})); } catch (e) {} try { nb.scrollIntoView({block: 'center'}); } catch (e) {} }); parts.appendChild(a); }
            else txt(n); }); if (x.el) txt(' (EchoLink user)'); }
        if (x.e && x.e.length) { any = true; if (x.on && x.on.length) txt('  '); var e0 = x.e[0];
          function elink(label, num){ if (d.elmod && nb && num > 0 && num < 1000000) { var v = '3' + ('000000' + num).slice(-6), a = document.createElement('a'); a.href = '#'; a.className = 'cl-ela'; a.textContent = label; a.title = 'Put ' + v + ' in the Node# box (it does not connect)';
              a.addEventListener('click', function(ev){ ev.preventDefault(); nb.value = v; try { nb.dispatchEvent(new Event('input', {bubbles: true})); nb.dispatchEvent(new Event('change', {bubbles: true})); } catch (e) {} try { nb.scrollIntoView({block: 'center'}); } catch (e) {} }); parts.appendChild(a); } else txt(label); }
          txt('\u25CF '); elink('EchoLink ' + e0.c, e0.n); txt((e0.s === 'BUSY' ? ' busy' : ' online'));
          var cm = /^(?:In Conference|Connect to)\s*(\*[^*]+\*)/i.exec(e0.l);
          if (cm) { txt(', ' + (/^Connect/i.test(e0.l) ? 'connected to ' : 'in conference ')); elink(cm[1], e0.cn); } else if (e0.l && /^In Conference|^Connect to/i.test(e0.l)) txt(', ' + e0.l);
          if (x.e.length > 1) txt(' (+' + (x.e.length - 1) + ' more)'); elAny = true; }
        (function(){ var nc = r.querySelector('td.cl-nd'); if (!nc) return; nc.textContent = '';   // 1.9.7: the node this user is on, in front of the callsign (like Connected now and Favorites); a link to its AllStarLink stats page (nothing when not seen online)
          if (x.on && x.on.length) x.on.forEach(function(n, i){ if (i) { var sp = document.createElement('span'); sp.className = 'cl-sep'; sp.textContent = ', '; nc.appendChild(sp); }
            if (n === me) nc.appendChild(document.createTextNode('this node'));
            else if (/^[0-9]{4,7}$/.test(n) && Number(n) >= 2000 && Number(n) < 3000000) { var a = document.createElement('a'); a.href = 'https://www.allstarlink.org/stats/' + encodeURIComponent(n); a.target = 'stats'; a.rel = 'noopener noreferrer'; a.textContent = n; a.title = 'Open node ' + n + ' on the AllStarLink stats page'; nc.appendChild(a); }
            else nc.appendChild(document.createTextNode(n)); });
          else if (x.e && x.e.length) nc.appendChild(document.createTextNode('EchoLink')); })();
        if (any) { st.className = 'on st'; st.textContent = ''; st.appendChild(parts); st.title = st.textContent; r.querySelector('.ts').textContent = ''; }
        else { st.className = 'off st'; st.textContent = '\u25CB not seen' + (d.elok ? '' : ' (EchoLink list not read yet)') + (d.fresh ? '' : ' (waiting for the stats site)'); setLast(r, x.seen, x.seenon); }
      });
      (function(){ var nb = document.getElementById('node'), me = box.getAttribute('data-node'), any = false, list = d.calls || []; chips.textContent = '';
        var lab = document.createElement('span'); lab.className = 'off'; chips.appendChild(lab);
        var linked = {}; (window.clLinks || []).forEach(function(l){ linked[String(l.n)] = 1; });
        list.forEach(function(x, idx){
          var num = '', tip = '', here = false, on = false;
          if (x.on && x.on.length) {
            var hh = x.on.filter(function(n){ return n === me || linked[n]; })[0];
            var h = x.on.filter(function(n){ return n !== me && /^[0-9]{4,7}$/.test(n) && !linked[n]; })[0];
            if (hh) { on = here = true; if (hh !== me && /^[0-9]{4,7}$/.test(hh)) { num = hh; tip = 'Already connected here (on ' + hh + '). Click puts ' + hh + ' in the Node# box (you press Connect).'; } else tip = 'Already connected here (on this node).'; }
            else if (h) { on = true; num = h; tip = 'Connect: on ' + h + (x.el ? ' (EchoLink user)' : '') + '. Click puts ' + h + ' in the Node# box (you press Connect).'; } }
          else if (x.e && x.e.length) { var e0 = x.e[0]; on = true; if (d.elmod && e0.n > 0 && e0.n < 1000000) { num = '3' + ('000000' + e0.n).slice(-6); tip = 'Connect: on EchoLink' + (e0.s === 'BUSY' ? ' (busy)' : '') + '. Click puts ' + num + ' in the Node# box (you press Connect).'; } else tip = 'On EchoLink' + (e0.s === 'BUSY' ? ' (busy)' : '') + '. This node has no EchoLink, so it cannot be put in the Node# box.'; }
          var el;
          if (!on) { el = document.createElement('span'); el.className = 'cl-wo'; el.textContent = x.c;
            var ls = x.seen > 0 ? x.c + ': last seen ' + (x.seenon ? 'on ' + x.seenon + ', ' : '') + ago(x.seen) + '.' : x.c + ': not seen yet.'; el.title = ls; el.style.cursor = 'pointer';
            el.addEventListener('click', function(){ say(ls); setTimeout(function(){ if (cfm && cfm.textContent === ls) say(''); }, 8000); }); }
          else { any = true;
            if (num && nb) { el = document.createElement('a'); el.href = '#'; el.addEventListener('click', function(ev){ ev.preventDefault(); nb.value = num; try { nb.dispatchEvent(new Event('input', {bubbles: true})); nb.dispatchEvent(new Event('change', {bubbles: true})); } catch (e) {} try { nb.scrollIntoView({block: 'center'}); } catch (e) {} }); }
            else el = document.createElement('span');
            el.className = 'cl-chip' + (here ? ' cl-here' : ''); el.textContent = x.c; el.title = tip; el.setAttribute('data-hub', num); }
          chips.appendChild(el);
          (function(){ var rr = box.querySelector('tbody tr[data-c="' + x.c + '"]'), c0 = rr && rr.cells[1]; if (!c0) return;   // 1.9.2: the callsign in the Add favorite list is orange too while they are on, and works like the chip above (a tap puts the hub in Node#, never connects)
            c0.textContent = x.c; if (!on) return; var q;
            if (num && nb) { q = document.createElement('a'); q.href = '#'; q.addEventListener('click', function(ev){ ev.preventDefault(); nb.value = num; try { nb.dispatchEvent(new Event('input', {bubbles: true})); nb.dispatchEvent(new Event('change', {bubbles: true})); } catch (e) {} try { nb.scrollIntoView({block: 'center'}); } catch (e) {} }); }
            else q = document.createElement('span');
            q.className = 'cl-rowon' + (here ? ' cl-here' : ''); q.textContent = x.c; q.title = tip; c0.textContent = ''; c0.appendChild(q); })(); });
        lab.textContent = d.fresh ? 'Watching: ' : 'Checking... Watching: '; })();
      var fn = document.getElementById('cl-cfn'); if (fn) fn.textContent = (elAny && !d.elmod) ? 'This node has no EchoLink, so EchoLink stations are shown but cannot be put in the Node# box.' : '';
    }).catch(function(){}).then(function(){ busy = false; });
  }
  // sits right under the Favorites list (the page builds that box a moment after loading), before the Quick actions row
  var placeTries = 0, placeTm = null;
  function place(){ var fw = document.getElementById('cl-favscroll'); if (fw && fw.parentNode) { if (fw.nextSibling !== box) fw.parentNode.insertBefore(box, fw.nextSibling); placeTm = null; return; }   // placed: no timer keeps running
    if (++placeTries < 120) placeTm = setTimeout(place, 500); }   // the Favorites box is not there yet: look again every half second, for one minute at most
  place();
  document.addEventListener('cl-redraw', function(){ var fw = document.getElementById('cl-favscroll'); if (fw && fw.parentNode && fw.nextSibling !== box) fw.parentNode.insertBefore(box, fw.nextSibling); });   // the page redraws its lists: put the box back if it was moved

  // ---- the search done by this PC's browser ----
  // The page asks the node for a LEASE (?wideclaim=1) and gets a one-time token; it renews the lease before every batch (heartbeat) and stops at once if the node says it no longer holds it. Only a PC-size, fine-pointer page asks; a phone never does.
  function capableNow(){
    try { var c = navigator.connection; if (c && (c.saveData || c.type === 'cellular' || /^(slow-2g|2g|3g)$/.test(c.effectiveType || ''))) return false;   // extra caution where the browser tells (iPhone Safari does not, and is kept out by its width and touch pointer)
      var w = (window.top && window.top.innerWidth) || window.innerWidth; return w >= 900 && window.matchMedia('(pointer: fine)').matches; } catch (e) { return false; }
  }
  var scanning = false, curTok = '', scanSid = '';
  try { scanSid = sessionStorage.getItem('cl-wide-sid') || ''; } catch (e) {}
  if (!/^[a-f0-9]{32}$/.test(scanSid)) { var ab = new Uint8Array(16); try { (window.crypto || window.msCrypto).getRandomValues(ab); } catch (e) { for (var q = 0; q < 16; q++) ab[q] = Math.floor(Math.random() * 256); }
    scanSid = Array.prototype.map.call(ab, function(x){ return ('0' + x.toString(16)).slice(-2); }).join(''); try { sessionStorage.setItem('cl-wide-sid', scanSid); } catch (e) {} }
  function sleep(ms){ return new Promise(function(r){ setTimeout(r, ms); }); }
  function wpost(o){ o.tok = curTok; o.sid = scanSid; return fetchT('?widepost=1', {method: 'POST', body: JSON.stringify(o), cache: 'no-store'}, 10000, 'json').catch(function(){ return null; }); }
  // the hub list is the one the node gave this grant (same hash); a list kept from an earlier grant is used only if its hash is the same, otherwise it is fetched again
  function hubIds(lh){
    try { var c = JSON.parse(sessionStorage.getItem('cl-wide-ids2') || 'null'); if (lh && c && c.lh === lh && Array.isArray(c.ids) && c.ids.length > 1000) return Promise.resolve(c.ids); } catch (e) {}
    return fetchT('?wideids=1', {cache: 'no-store'}, 20000, 'json').then(function(j){
      if (!j || !lh || j.lh !== lh || !Array.isArray(j.ids) || j.ids.length < 1000) throw 'bad';   // the node's list changed meanwhile: the round is given back (abort), the next grant brings the new list
      try { sessionStorage.setItem('cl-wide-ids2', JSON.stringify({lh: lh, ids: j.ids})); } catch (e) {}
      return j.ids; });
  }
  function maybeScan(){
    if (scanning || document.hidden || !scanSid || !capableNow()) return;
    scanning = true; curTok = '';
    fetchT('?wideclaim=1&sid=' + scanSid, {cache: 'no-store'}, 10000, 'json').then(function(g){
      if (!g || !g.go) return;
      curTok = String(g.tok || '');
      var t0 = performance.now(), cpu = 0, calls = g.calls || [], elmap = g.elmap || {}, HEAD = g.head || 2000, kind = g.full ? 'full' : 'head';
      var skew = (Number(g.now) > 0) ? Number(g.now) * 1000 - Date.now() : 0;   // the node's clock is the reference for every updated_at (this PC's clock may be wrong)
      return hubIds(String(g.lh || '')).then(function(ids){
        var limit = g.full ? ids.length : Math.min(HEAD, ids.length), pos = 0, hits = {}, hitsT = {}, el = {}, elT = {}, n = 0;
        function step(){
          if (document.hidden) throw 'hid';   // page went to the background: stop, the next look starts when it is back
          if (pos >= limit) { var fin = {op: 'done', kind: kind, lh: String(g.lh || ''), hits: hits, el: el, hitsT: hitsT, elT: elT, n: n, ms: Math.round(performance.now() - t0), cpu: Math.round(cpu)};
            var send = function(i){ return wpost(fin).then(function(r){ if ((!r || r.r === 'busy') && i < 3) return sleep(1500).then(function(){ return send(i + 1); }); return r; }); };   // 'busy' = the node could not write just now: the same results are sent again (it never writes one grant twice)
            return send(0); }
          var slice = ids.slice(pos, Math.min(pos + 500, limit)), base = pos;
          return wpost({op: 'hb'}).then(function(r){
            if (!r || r.r !== 'ok') throw 'lost';   // the node no longer gives this page the round: stop
            return fetchT('https://api.allstarlink.org/v1/stats/multi-nodes', {method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify({nodes: slice})}, 15000, 'full'); }).then(function(x){
            if (x.r.status === 429) return wpost({op: 'abort', code: 429}).then(function(){ throw 'stop'; });
            if (!x.r.ok) throw 'bad';
            var j = x.j;
            // test14: the answer must be an object with a "nodes" object; only hubs that were asked about count; at least 95% of them must be in the answer (the stats site lists a hub it does not know as null), and n counts only those
            if (!j || typeof j.nodes !== 'object' || j.nodes === null || Array.isArray(j.nodes)) throw 'bad';
            var c0 = performance.now(), idx = {}, ref = Date.now() + skew, k, got = 0;
            slice.forEach(function(id, i){ idx[String(id)] = i; });
            for (k in j.nodes) { if (!Object.prototype.hasOwnProperty.call(j.nodes, k)) continue; if (!Object.prototype.hasOwnProperty.call(idx, k)) continue; got++; }
            if (got < 0.95 * slice.length) throw 'bad';
            for (k in j.nodes) {
              if (!Object.prototype.hasOwnProperty.call(j.nodes, k) || !Object.prototype.hasOwnProperty.call(idx, k)) continue;   // an unexpected hub number is ignored
              var s2 = j.nodes[k] && j.nodes[k].stats; if (!s2 || typeof s2.nodes !== 'string') continue;
              var ts = Date.parse(s2.updated_at); if (!ts || ref - ts > 600000 || ts - ref > 60000) continue;   // a real time, at most 10 minutes old, not from the future
              var tu = Math.floor(ts / 1000), tail = (base + idx[k]) >= HEAD, H = tail ? hitsT : hits, E = tail ? elT : el;
              s2.nodes.split(',').forEach(function(tk){
                var tt = tk.trim(); if (!/^[A-Za-z][A-Za-z0-9\/-]{1,16}$/.test(tt)) return; var nm = tt.slice(1);
                if (/^[0-9]+$/.test(nm)) { var cc = elmap[nm]; if (cc) { (H[cc] = H[cc] || []); if (H[cc].length < 5) { H[cc].push([String(k), tu]); E[cc] = 1; } } return; }
                nm = nm.toUpperCase();
                calls.forEach(function(c){ if (nm === c) { (H[c] = H[c] || []); if (H[c].length < 5) H[c].push([String(k), tu]); } });
              });
            }
            n += got; pos += 500; cpu += performance.now() - c0; return sleep(600).then(step); });
        }
        return step();
      });
    }).catch(function(e){ if (e === 'stop' || e === 'lost') return; if (curTok) return wpost({op: 'abort', code: e === '429' ? 429 : 0}); }).then(function(){ scanning = false; curTok = ''; }, function(){ scanning = false; curTok = ''; });
  }
  var lastSig = '', lastRun = 0;
  function sigNow(){ return localNames().join(','); }
  var tk0 = tick; tick = function(){ lastRun = Date.now(); lastSig = sigNow(); tk0(); maybeScan(); };
  // every 5 seconds (a small page-side question that reads files only; the stats sites are asked by the Favorites batch and, for EchoLink, once in 2 minutes), and at once when the node's own links change
  document.addEventListener('cl-redraw', function(){ if (sigNow() !== lastSig && Date.now() - lastRun > 1500) tick(); });
  setTimeout(tick, 1500); setInterval(tick, 5000);
  // when the page comes back from a minimized or background tab, look at once (browsers slow a hidden page's timers down to one a minute)
  document.addEventListener('visibilitychange', function(){ if (!document.hidden) { busy = false; tick(); } });
})();
</script>
</div>
<p id="scanmsg"></p><div id="statmsg"><?php echo h($msgIn); ?></div><br>
<?php if ($temp !== '') echo '<span id="cputemp">' . $temp . '</span>&ensp;|&ensp;' . "\n"; ?>
<input class="small" type="button" value="Node Stats" id="cl-nstats">
<?php if ($full) { $ipa = (string)($_SERVER['SERVER_ADDR'] ?? ''); if ($ipa === '' || $ipa === '::1' || strpos($ipa, '127.') === 0) { $ipa = (string)preg_replace('/:\d+$/', '', (string)($_SERVER['HTTP_HOST'] ?? ''));
    // 1.9.4: reached by the Tailscale name (Tailscale Serve) from a device in the same Tailscale network: the node's Tailscale address, because Linux Admin does not open by that name
    $tsr = '/^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+$/';
    if (preg_match('/\.ts\.net$/i', $ipa) && preg_match($tsr, trim(explode(',', (string)($_SERVER['HTTP_X_FORWARDED_FOR'] ?? ''))[0])) && function_exists('net_get_interfaces'))
        foreach ((array)@net_get_interfaces() as $ifn => $ifc) if (strpos((string)$ifn, 'tailscale') === 0) foreach ((array)($ifc['unicast'] ?? []) as $ifu) if (preg_match($tsr, (string)($ifu['address'] ?? ''))) { $ipa = $ifu['address']; break 2; } }   // 1.9.3: the address this page was reached on (an IP; a name only when a proxy hides the IP)
  if ($ipa !== '' && preg_match('/^[A-Za-z0-9.:\[\]-]{3,80}$/', $ipa)) { $ipu = (strpos($ipa, ':') !== false && $ipa[0] !== '[') ? '[' . $ipa . ']' : $ipa; echo '<input class="small" type="button" value="' . h($ipa) . '" id="cl-ipp" data-u="https://' . h($ipu) . '/" title="Open the AllStarLink web page of this node in a new tab">' . "\n"; }
  echo '<input class="small" type="button" value="Restart Asterisk" id="astrestart">' . "\n"; } ?>
<div id="sw-mark">SW <?php echo h(VER); ?></div>
<script>
(function(){
  var NODE = '<?php echo h(NODE); ?>';
  var $ = function(id){ return document.getElementById(id); };
  var tb = document.querySelector('table.grid > tbody');
  var logBox = $('statmsg');
  var sig = '', lastState = '';
  var rnode = $('node'), perm = $('permanent'), nf = $('nodeForm');
  var ns = $('cl-nstats'); if (ns) ns.addEventListener('click', function(){ window.open('https://www.allstarlink.org/stats/' + NODE, 'stats'); });
  function esc(s){ return String(s).replace(/[&<>"']/g, function(c){ return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]; }); }
  function two(n){ return (n < 10 ? '0' : '') + n; }
  // seconds since the station last transmitted, as hours:minutes:seconds, or Never
  function ago(t){ t = Number(t); if (!(t >= 0)) return 'Never'; return two(Math.floor(t / 3600)) + ':' + two(Math.floor(t / 60) % 60) + ':' + two(t % 60); }
  // the message box keeps a short log (newest at the bottom); the connection state is noted only when it changes
  function say(t){
    if (!logBox) return;
    var lines = (logBox.textContent ? logBox.textContent.split('\n') : []).concat([t]);
    logBox.textContent = lines.slice(Math.max(0, lines.length - 50)).join('\n');
    logBox.scrollTop = 1e9;
  }
  function state(t){ if (t !== lastState) { lastState = t; say(t); } }
  // 1.7.27: the link quality dot (colored by the page's own script, from window.clLQ); it holds no text, so the node number cell still reads as the number
  function LQD(k){ return '<span class="lqd ' + (k === 'own' ? 'i' : 'g') + '" data-lq="' + esc(k) + '"></span>'; }
  function modeText(m){ return m === 'R' ? 'Receive only' : m === 'T' ? 'Transceive' : m === 'C' ? 'Connecting' : String(m); }
  function draw(d){
    var L = Array.isArray(d.links) ? d.links : [];
    // the table is built again only when something other than the two times changed; otherwise just the times are updated
    var s = JSON.stringify([d.rx, d.tx, d.nl, d.na, L.map(function(x){ return [x.n, x.own, x.info, x.st, x.ip, x.dir, x.k, x.m, x.c, Number(x.lk) >= 0]; })]);
    if (s !== sig) {
      sig = s;
      var h = '', cos = d.rx == 1, ptt = d.tx == 1;
      if (cos && ptt) h += '<tr class="bColor"><td>' + LQD('own') + esc(NODE) + '</td><td colspan="2">Receiving and transmitting</td><td colspan="3"></td></tr>';
      else if (cos) h += '<tr class="lColor"><td>' + LQD('own') + esc(NODE) + '</td><td>Receiving</td><td colspan="4"></td></tr>';
      else if (ptt) h += '<tr class="tColor"><td>' + LQD('own') + esc(NODE) + '</td><td>Transmitting</td><td colspan="4"></td></tr>';
      else h += '<tr class="gColor"><td>' + LQD('own') + esc(NODE) + '</td><td>Idle</td>' + '<td colspan="4"></td></tr>';
      if (!L.length) h += '<tr><td colspan="6">Not linked to any node</td></tr>';
      L.forEach(function(x, i){
        var n = String(x.n);
        h += '<tr' + (x.k == 1 ? ' class="rColor"' : (x.m === 'C' ? ' class="cColor"' : '')) + '>';
        h += '<td id="t' + esc(NODE) + 'c0r' + i + '" class="nodeNum' + (x.own ? ' cl-own" data-own="' + esc(x.own) : '') + '">' + LQD(n) + (x.own ? '<span class="cl-ln">' + esc(n) + '</span>' : esc(n)) + '</td>';
        if (x.info) h += '<td>' + (x.st == 1 ? '<a href="https://www.allstarlink.org/stats/' + encodeURIComponent(n) + '" target="stats">' + esc(x.info) + '</a>' : esc(x.info)) + '</td>';
        else h += '<td>' + esc(x.ip) + '</td>';
        h += '<td id="lkey' + i + '">' + ago(x.lk) + '</td><td>' + esc(x.dir) + '</td><td id="elap' + i + '">' + esc(x.el) + '</td><td>' + esc(modeText(x.m)) + '</td></tr>';
      });
      if (L.length > 0) h += '<tr' + (L.length == 1 ? ' class="cl-one"' : '') + '><td colspan="6">' + L.length + (L.length == 1 ? ' node' : ' nodes') + ' linked (' + esc(d.na) + ' direct, ' + esc(d.nl) + ' adjacent)</td></tr>';
      tb.innerHTML = h;
    } else {
      L.forEach(function(x, i){
        var a = document.getElementById('lkey' + i), b = document.getElementById('elap' + i), t1 = ago(x.lk), t2 = String(x.el);
        if (a && a.textContent !== t1) a.textContent = t1;
        if (b && b.textContent !== t2) b.textContent = t2;
      });
    }
  }
  var busy = false;
  function poll(){
    if (busy || document.hidden || !tb) return;
    busy = true;
    fetch('?st=1', {cache: 'no-store'}).then(function(r){ return r.json(); }).then(function(d){
      if (d && d.err) state('Error: ' + d.err);
      else if (d && d.wait) state('Waiting for the panel service on the node...');
      else if (d && d.node) { state('Live'); selfTx = d.tx == 1; window.clLQ = d.lq || null; window.clLinks = Array.isArray(d.links) ? d.links : []; draw(d); favLinked(Array.isArray(d.lnodes) ? d.lnodes.map(String) : [], Array.isArray(d.links) ? d.links : []); // 1.7.23: the page's finishing touches (hidden Mode column, callsign links, "nodes linked" line, tags) are applied in this same moment, so the rebuilt table never shows for a split second without them (that made the right side jump on every key / un-key)
        try { document.dispatchEvent(new Event('cl-redraw')); } catch (e) {} }
      nowLinks = (d && d.node && !d.err && !d.wait) ? (Array.isArray(d.links) ? d.links : []) : null; selSeen(); showMode();
    }).catch(function(){ state('Could not reach the node.'); nowLinks = null; showMode(); }).then(function(){ busy = false; });
  }
  // The mode the node reports (status.json, the Mode column) for the link whose number is in the Node# box: its button keeps a faint tint
  // (panel.css): T Transceive = Connect, R Receive only = Monitor, L Local Monitor = Local Mon, N not connected = Disconnect.
  // No tint while the box is empty, holds this node's own number or anything that is not a link name, while that link is still
  // connecting, or while the status is not live. Checked at every status update and whenever the box changes.
  var nowLinks = null;
  // 1.9.5: an EchoLink station can be linked under somebody else's number (status: n), while its own one (own) is shown and goes into the Node# box, so that a new call and Add Favorite use the
  // right one. What is done to the link as it is now (Disconnect, the lit button, switching mode) needs n. linkOf(what the box holds) gives: the number of the link meant; '' = no such link;
  // '?' = it fits more than one link, or the station linked under it has another number of its own: nothing is chosen; '-' = the row that was clicked is not linked any more. A clicked row (sel) counts until the box is changed.
  var sel = null;
  function pickRow(c){ var o = c.getAttribute('data-own') || '', n = c.textContent.trim(); sel = {v: o || n, n: n, own: o, t: Date.now()}; (nowLinks || []).forEach(function(x){ if (String(x.n) === n) { sel.ok = !!x.ok; sel.info = x.info; } }); rnode.value = sel.v; }
  // is this link still the row that was clicked? An AllStar number is the node itself. An EchoLink number can pass to somebody else, so what the row said must still be the same
  function isSel(x){ return String(x.n) === sel.n && String(x.own || '') === sel.own && (!/^3[0-9]{6}$/.test(sel.n) || !!x.ok === !!sel.ok && x.info === sel.info && !sel.gone); }
  // seen gone once (or not watched for 3 s, as in a hidden tab), and never known whose number it was: whoever is under it now may be somebody else
  function selSeen(){ if (!sel || !nowLinks) return; var t = Date.now(); if (!sel.own && !sel.ok && (t - sel.t > 3000 || !nowLinks.some(isSel))) sel.gone = true; sel.t = t; }
  function linkOf(v){
    var L = nowLinks || [], hit = {}, k, i;
    if (sel && sel.v === v) {
      for (i = 0; i < L.length; i++) if (isSel(L[i])) return sel.n;
      if (sel.own) for (i = 0; i < L.length; i++) if (String(L[i].own || (L[i].ok ? L[i].n : '')) === v) return String(L[i].n);   // he may be back under another number: only a link known to be his
      return '-';
    }
    for (i = 0; i < L.length; i++) { if (String(L[i].n) === v || String(L[i].own || '') === v) hit[String(L[i].n)] = 1; if (String(L[i].n) === v && L[i].own) return '?'; }
    k = Object.keys(hit); return k.length > 1 ? '?' : k[0] || '';
  }
  // is somebody else (or somebody not known) linked under the number that is about to be called? Asterisk would then change THAT link instead of making a call
  function taken(v, lk){ return (nowLinks || []).some(function(x){ return String(x.n) === v && v !== lk && !x.ok; }); }
  var TAKEN = ' is the number another station is linked under right now, so nothing was sent: it would have changed that link.';
  if (rnode) ['input', 'change'].forEach(function(t){ rnode.addEventListener(t, function(){ sel = null; }); });
  // 1.7.2: every tint (Connect, Disconnect, Monitor, Local Mon) fades out about 5 s after it appears (1.7.1: Disconnect only, after 30 s);
  // another number in the box, or another mode, starts the 5 s again.
  var nKey = null, nTimer = 0, nDone = false;
  function showMode(){
    if (!nf) return;
    var v = rnode ? rnode.value.trim() : '', md = '', key = '';
    if (nowLinks && v !== '') {
      var dg = /^[0-9]{1,7}$/.test(v), hit = null; key = dg ? String(Number(v)) : v; var lk = linkOf(key); if (lk && lk !== '-') key = lk;
      for (var i = 0; i < nowLinks.length; i++) if (String(nowLinks[i].n) === key) { hit = nowLinks[i]; break; }
      if (hit) md = (hit.c == 1 || hit.m === 'C') ? '' : hit.m === 'T' ? 'T' : hit.m === 'R' ? 'R' : hit.m === 'Local Monitor' ? 'L' : '';
      else if (dg && lk !== '?' && Number(v) >= 1 && key !== NODE) md = 'N';
    }
    if (md !== '') {
      if (nKey !== key + '|' + md) { nKey = key + '|' + md; nDone = false; clearTimeout(nTimer); nTimer = setTimeout(function(){ nDone = true; showMode(); }, 5000); }
      if (nDone) md = '';
    } else if (nKey !== null) { nKey = null; nDone = false; clearTimeout(nTimer); }
    if (nf.hasAttribute('data-cl-nf') !== nDone) { if (nDone) nf.setAttribute('data-cl-nf', '1'); else nf.removeAttribute('data-cl-nf'); }
    if ((nf.getAttribute('data-cl-mode') || '') !== md) { if (md) nf.setAttribute('data-cl-mode', md); else nf.removeAttribute('data-cl-mode'); }
  }
  if (rnode) rnode.addEventListener('input', showMode);
  // 1.7.39: Enter in the Node# box connects that node (like the Connect button); it used to send the form with its first button, Add Favorite. The form is only on Full control.
  if (rnode) rnode.addEventListener('keydown', function(e){ if (e.key === 'Enter') { e.preventDefault(); press('connect'); } });
  // the buttons (only there on Full control). The answer goes to the message box under the panel, as in the connect app.
  // 1.7.1-rc8: done (optional) is called after the node's answer, with true when the press was taken; a request with no answer
  // after 10 s is given up (counts as an error), so nothing can wait on it for ever
  function send(a, n, done){
    var b = new URLSearchParams(); b.set('a', a); b.set('n', n); b.set('p', perm && perm.checked && a !== 'disconnect' && a !== 'dtmf' ? '1' : '0');
    var ac = window.AbortController ? new AbortController() : null, to = ac ? setTimeout(function(){ ac.abort(); }, 10000) : 0;
    fetch('?cmd=1', {method: 'POST', cache: 'no-store', credentials: 'same-origin', headers: {'X-CL-Cmd': '1'}, body: b, signal: ac ? ac.signal : undefined})
      .then(function(r){ return r.json(); }).then(function(j){ clearTimeout(to); say(j && j.msg ? j.msg : 'No answer from the node.'); if (j && j.ok) soon(); if (done) done(!!(j && j.ok)); })
      .catch(function(){ clearTimeout(to); say('Error response from server.'); if (done) done(false); });
  }
  // 1.7.1: after a press the node's answer is looked for a little sooner than the usual half-second refresh (three extra looks, then as before)
  function soon(){ [250, 600, 1100].forEach(function(ms){ setTimeout(poll, ms); }); }
  // 1.7.1-rc8: Connect / Monitor / Local Mon on a node whose link is already up in another mode (same links[] data as showMode();
  // a link still connecting does not count) first sends that node's Disconnect; once the node has taken it, about 1 s later the
  // chosen command (so the two files reach the service in that order). Other presses (and Restart) are ignored until the node has
  // answered the second one; a watchdog frees the buttons after 25 s whatever happens. switching = the running sequence's number, 0 = none.
  var switching = 0, swSeq = 0, WANT = {connect: 'T', monitor: 'R', localmonitor: 'L'};
  function upMode(v){
    if (!nowLinks || !/^[0-9]{1,7}$/.test(v)) return '';
    var key = linkOf(String(Number(v)));
    for (var i = 0; i < nowLinks.length; i++) { var x = nowLinks[i]; if (String(x.n) === key) return (x.c == 1 || x.m === 'C') ? '' : x.m === 'T' ? 'T' : x.m === 'R' ? 'R' : x.m === 'Local Monitor' ? 'L' : ''; }
    return '';
  }
  function press(a){
    if (!rnode) return;
    if (switching) { say('Switching mode...'); return; }
    var v = rnode.value.trim();
    if (a === 'dtmf') { if (!v) { alert('Type a DTMF code in the Node# box first.'); return; } }
    else if (a === 'disconnect') { if (!v) { alert('Type the node number to disconnect in the Node# box first.'); return; } }
    else if (Number(v) < 1) { alert('Type a valid node number in the Node# box first.'); return; }   // as in the connect app: other wrong entries are refused by the node
    var lk = a === 'dtmf' ? '' : linkOf(/^[0-9]{1,7}$/.test(v) ? String(Number(v)) : v);   // 1.9.5
    if (lk === '?') { alert(v + ' can mean more than one station right now. If you mean one that is linked, click its row in the table above, then press the button again.'); return; }
    if (lk === '-' && a === 'disconnect') { say('The station you clicked is not linked any more, or its row has changed. Nothing was sent. Click the row you mean.'); return; }
    if (lk === '-') { lk = ''; if (WANT[a] && (nowLinks || []).some(function(x){ return String(x.n) === (/^[0-9]{1,7}$/.test(v) ? String(Number(v)) : v); })) { alert(v + TAKEN); return; } }
    var vn = /^[0-9]{1,7}$/.test(v) ? String(Number(v)) : v;
    if (WANT[a] && !(lk && upMode(v) === WANT[a]) && taken(vn, lk)) { alert(vn + TAKEN); return; }
    var up = WANT[a] ? upMode(v) : '';
    if (up && up !== WANT[a]) {
      var id = ++swSeq, k = lk;   // the number as the status lists it (no leading zeros: the node refuses those for a link)
      switching = id; say('Switching mode...');
      var wd = setTimeout(function(){ if (switching === id) { switching = 0; say('Switching mode stopped: no answer from the node.'); } }, 25000);
      var end = function(){ clearTimeout(wd); if (switching === id) switching = 0; };
      send('disconnect', k, function(ok){
        if (!ok || switching !== id) { end(); return; }
        setTimeout(function(){ if (switching !== id) return; if (taken(vn, k)) { end(); say(vn + TAKEN); return; } send(a, vn, end); }, 1000);
      });
      return;
    }
    send(a, lk || v);   // a link that is there: the number it has in the node
  }
  // Restart Asterisk (under the Favorites list, Full control only): Asterisk restarts and the node's links drop; the status table comes back by itself
  var ipp = document.getElementById('cl-ipp'); if (ipp) ipp.addEventListener('click', function(){ var u = ipp.getAttribute('data-u') || ''; if (/^https:\/\/[A-Za-z0-9.:\[\]-]+\/$/.test(u)) { try { window.open(u, '_blank', 'noopener'); } catch (e) {} } });   // 1.9.3
  var rst = document.getElementById('astrestart');
  if (rst) rst.addEventListener('click', function(){ if (switching) { say('Switching mode...'); return; } if (!window.confirm('Restart Asterisk?\n\nAll links on this node will drop for a moment and come back by themselves.')) return; send('restart', ''); });   // 1.8: asks first
  var form = document.getElementById('nodeForm');
  if (form) form.addEventListener('click', function(e){ var t = e.target; if (t && t.getAttribute && t.getAttribute('data-a')) press(t.getAttribute('data-a')); });
  // a node number in the Connection Status table: one click puts it in the Node# box, a double click disconnects it
  if (tb) {
    tb.addEventListener('click', function(e){ var c = e.target.closest ? e.target.closest('td.nodeNum') : null; if (c && rnode) { pickRow(c); nKey = null; showMode(); } });
    tb.addEventListener('dblclick', function(e){ var c = e.target.closest ? e.target.closest('td.nodeNum') : null; if (c && rnode) { pickRow(c); showMode(); press('disconnect'); } });
  }
  // ---------- Favorites ----------
  var ftbl = $('favs'), scanBox = $('scanmsg');
  var fcells = ftbl ? ftbl.querySelectorAll('td.nodeNum') : [];
  // the Node column: this node itself dark blue, a favorite that is linked right now green;
  // 1.7.1: amber instead of green while its link is in Monitor (Receive only, R) or Local Monitor (L) mode, a slightly different amber for each
  // (the mode comes from the same status.json links[].m as the Mode column and showMode()); the # column's keyed red is a different cell
  var lastLinked = null, FAMB = {R: '#6a5014', L: '#724a14'};
  function favLinked(ln, links){
    var md = {}, k;
    (links || []).forEach(function(x){ if (x && x.c != 1) { var m = x.m === 'R' ? 'R' : x.m === 'Local Monitor' ? 'L' : ''; if (m) md[String(x.n)] = m; } });
    k = ln.join(',') + '|' + JSON.stringify(md);
    if (k === lastLinked) return;
    lastLinked = k;
    for (var i = 0; i < fcells.length; i++) {
      var n = fcells[i].textContent.trim(), key = /^[0-9]{1,7}$/.test(n) ? String(Number(n)) : n, a = n !== NODE && md[key] ? md[key] : '';
      fcells[i].style.backgroundColor = n === NODE ? '#003377' : (a ? FAMB[a] : (ln.indexOf(n) >= 0 ? '#005010' : 'transparent'));
      if (a) fcells[i].setAttribute('data-cl-fm', a); else fcells[i].removeAttribute('data-cl-fm');
    }
  }
  // one click on a favorite's node number puts it in the Node# box (and remembers it for Edit Favorite); a double click connects it
  var picked = null;
  function pick(c){ if (!rnode) return; sel = null; rnode.value = c.textContent.trim(); picked = c; nKey = null; showMode(); }  // 1.7.21-rc4: nKey = null starts the 5 s tint again on every click of the same row
  if (ftbl) {
    ftbl.addEventListener('click', function(e){
      var a = e.target.closest ? e.target.closest('a[data-sort]') : null;
      if (a) { e.preventDefault(); sortStats(Number(a.getAttribute('data-sort'))); return; }
      var a5 = e.target.closest ? e.target.closest('th a[href^="./?fs="]') : null;
      if (a5) { e.preventDefault(); sortMain(a5); return; }
      var c = e.target.closest ? e.target.closest('td.nodeNum') : null; if (c) pick(c);
    });
    ftbl.addEventListener('dblclick', function(e){ var c = e.target.closest ? e.target.closest('td.nodeNum') : null; if (c && rnode) { pick(c); press('connect'); } });
  }
  // Rx% and LCnt headings: sort the rows here (largest first, a second click turns it round); rows with no number stay at the end
  var sCol = -1, sAsc = true;
  function sortStats(col){
    if (!ftbl || !ftbl.tBodies.length || ftbl.tBodies[0].rows.length < 2) return;
    if (sCol === col) sAsc = !sAsc; else { sCol = col; sAsc = false; }
    var tb2 = ftbl.tBodies[0], list = Array.prototype.slice.call(tb2.rows).map(function(r, i){ var v = parseFloat(r.cells[col] ? r.cells[col].textContent.trim() : ''); return {r: r, i: i, v: v, x: isNaN(v)}; });
    list.sort(function(a, b){ if (a.x || b.x) return a.x && b.x ? a.i - b.i : (a.x ? 1 : -1); return a.v === b.v ? a.i - b.i : (sAsc ? a.v - b.v : b.v - a.v); });
    list.forEach(function(o){ tb2.appendChild(o.r); });
    [5, 6].forEach(function(k){ var sp = $('cl-arrow' + k); if (sp) sp.textContent = k === col ? (sAsc ? '\u25B2' : '\u25BC') : ''; });
    var oa = ftbl.querySelectorAll('thead th span.arrow'); for (var oi = 0; oi < oa.length; oi++) oa[oi].parentNode.removeChild(oa[oi]); mCol = -1;   // 1.7.26: only one heading shows an arrow
  }
  // 1.7.26: the five main headings (#, Node, Name, Desc, Location) sort the list here in the browser, with no page reload: the typed Node#, the picked row and the scroll position stay.
  // Same order as the page's own ?fs= / ?fso= sort (the # column by number, the others by text without regard to capitals; equal values keep their list order); a second click on the
  // same heading turns it round. The choice is remembered in this browser (localStorage "cl-favsort") and applied again when the panel is shown again. Nothing is written to the favorites file and nothing re-sorts by itself.
  var FSK = ['num', 'node', 'name', 'desc', 'loc'], mCol = 0, mAsc = true;
  function mainArrows(col, asc){
    var ths = ftbl ? ftbl.querySelectorAll('thead th') : [];
    for (var i = 0; i < ths.length; i++) { var o = ths[i].querySelector('span.arrow'); if (o) o.parentNode.removeChild(o); }
    [5, 6].forEach(function(k){ var sp = $('cl-arrow' + k); if (sp) sp.textContent = ''; });
    if (col >= 0 && col < 5 && ths[col]) { var ar = document.createElement('span'); ar.className = 'arrow'; ar.textContent = asc ? '\u25B2' : '\u25BC'; ths[col].appendChild(ar); }
    for (var j = 0; j < 5 && j < ths.length; j++) { var lk = ths[j].querySelector('a'); if (lk) lk.setAttribute('href', './?fs=' + FSK[j] + '&fso=' + (j === col && asc ? 'd' : 'a')); }
  }
  function applyMain(col, asc){
    if (!ftbl || !ftbl.tBodies.length) return;
    var tb2 = ftbl.tBodies[0], list = Array.prototype.slice.call(tb2.rows).map(function(r){ var i = parseFloat(r.cells[0] ? r.cells[0].textContent : ''), t = col === 0 ? '' : String(col === 3 ? (r.cells[1].getAttribute('data-fav-desc') || '') : (r.cells[1].getAttribute('data-s' + col) || '')).toLowerCase(); return {r: r, i: isNaN(i) ? 0 : i, t: t}; });   // the keys are the same ones the page's own sort uses (the favorite's own values, not what the panel shows after dressing)
    list.sort(function(a, b){
      var c = col === 0 ? (a.i - b.i) : (a.t < b.t ? -1 : (a.t > b.t ? 1 : 0));
      if (c === 0) return a.i - b.i;
      return asc ? c : -c;
    });
    list.forEach(function(o){ tb2.appendChild(o.r); });
    mCol = col; mAsc = asc; sCol = -1; mainArrows(col, asc);
  }
  function sortMain(a){
    var m = /[?&]fs=([a-z]+)/.exec(a.getAttribute('href') || ''), col = m ? FSK.indexOf(m[1]) : -1;
    if (col < 0 || !ftbl || !ftbl.tBodies.length || ftbl.tBodies[0].rows.length < 2) return;
    var asc = col === mCol ? !mAsc : true;
    applyMain(col, asc);
    try { localStorage.setItem('cl-favsort', col + (asc ? 'a' : 'd')); } catch (e) {}
  }
  (function(){
    if (!ftbl || !ftbl.tBodies.length || ftbl.tBodies[0].rows.length < 2) return;
    var cur = ftbl.querySelector('thead th span.arrow'), th = cur ? cur.parentNode : null, ths = ftbl.querySelectorAll('thead th');
    for (var i = 0; i < ths.length; i++) if (ths[i] === th) { mCol = i; mAsc = cur.textContent.indexOf('\u25B2') >= 0; }
    if (/[?&]fs=/.test(location.search)) return;   // a sort chosen through the old address stays as the page made it
    var sv2 = ''; try { sv2 = localStorage.getItem('cl-favsort') || ''; } catch (e) {}
    var mm = /^([0-4])([ad])$/.exec(sv2); if (mm && !(Number(mm[1]) === mCol && (mm[2] === 'a') === mAsc)) applyMain(Number(mm[1]), mm[2] === 'a');
  })();
  // Edit Favorite: a box to change the node number, its place in the list and its description
  var modal = document.getElementById('cl-fe'), deWas = '';
  function findPicked(){
    var v = rnode ? rnode.value.trim() : '';
    if (picked && v && picked.textContent.trim() === v) return true;
    for (var i = 0; i < fcells.length; i++) if (v && fcells[i].textContent.trim() === v) { pick(fcells[i]); return true; }
    return false;
  }
  function closeEdit(){ if (modal) modal.hidden = true; }
  var eb = document.getElementById('favedit');
  if (eb && modal) eb.addEventListener('click', function(){
    if (!findPicked()) { alert('Click a favorite\'s node number first, then Edit Favorite.'); return; }
    var en = document.getElementById('cl-fe-node'), el = document.getElementById('cl-fe-desc'), eo = document.getElementById('cl-fe-pos');
    en.value = picked.textContent.trim(); el.value = picked.getAttribute('data-fav-desc') || ''; eo.value = picked.getAttribute('data-fav-pos') || '';
    deWas = el.value.trim();
    modal.hidden = false; en.focus(); en.select();
  });
  if (modal) modal.addEventListener('click', function(e){ if (e.target === modal) closeEdit(); });
  var cb = document.getElementById('favcancel'); if (cb) cb.addEventListener('click', closeEdit);
  window.onkeydown = function(ev){ if (ev.key !== 'Escape' || !modal || modal.hidden) return; closeEdit(); };
  var sv = document.getElementById('favsave');
  if (sv) sv.addEventListener('click', function(e){
    var nn = document.getElementById('cl-fe-node').value.trim(), nl = document.getElementById('cl-fe-desc').value.trim(), no = document.getElementById('cl-fe-pos').value.trim();
    if (!/^[0-9]{4,8}$/.test(nn)) { e.preventDefault(); alert('The node number needs 4 to 8 digits.'); return; }
    // the description may be empty (then the AllStarLink one is shown); one shown unchanged is always accepted
    if (nl !== deWas && (Array.from(nl).length > 120 || /[\u0000-\u001f\u007f-\u009f\u2028\u2029\u202a-\u202e\u2066-\u2069\ufeff]/.test(nl))) { e.preventDefault(); alert('The description can be up to 120 characters, with no line breaks or other control characters.'); return; }
    if (!/^[1-9][0-9]*$/.test(no)) { e.preventDefault(); alert('The position needs to be a whole number of 1 or more.'); return; }
    document.getElementById('cl-fav-old').value = picked ? picked.textContent.trim() : '';
    document.getElementById('cl-fav-desc').value = nl; document.getElementById('cl-fav-pos').value = no;
    rnode.value = nn;
  });
  var db = document.getElementById('favdel');
  if (db) db.addEventListener('click', function(e){ var v = rnode ? rnode.value.trim() : ''; if (!v || !confirm('Remove node ' + v + ' from the Favorites list?')) e.preventDefault(); });
  // ASL stats for the favorites, one node at a time (the stats site allows about 30 questions a minute from a node):
  // quickly at first, then more slowly the longer the page stays open, and never the same node more than about every 30 seconds
  var sIdx = 0, sCnt = 0, tx = {}, mark = null;
  // 1.7.39: the red "active" mark of the # column is gone (Jerry, Dec 26: the stats site's numbers come up to a minute late, and a node already shows keyed on the left if it is linked).
  // The # column keeps only the row's usual color from the stats answer (baseC).
  var baseC = {};
  function txColor(n){ return baseC[n] || 'transparent'; }
  // 1.8.1: a faint amber bar on the left of a favorite that transmitted in the last 5 minutes: orange fading over the first 3 minutes, then blue fading completely out over the next 2 (the time comes from the stats site's lastkeyup,
  // else from a rise in the node's key-up count; it is up to about a minute late and can not tell an ID from talking). Not red: red means keyed right now on the left side.
  var recent = {};
  // 1.8.1-rc4: a favorite that the left list shows keyed right now (red = a direct link that is transmitting, orange = a station the page names behind a link) or this node itself
  // transmitting gets the same color on its row, twice a second, and loses it the moment the left list does. Only what the left list shows is used (no stats numbers, no minimum time);
  // a favorite that is not in the left list keeps only the faint amber bar above.
  var liveK = {}, liveSig = '', selfTx = false, liveSeen = {}, KEYMIN = 5, GAP = 3;
  // the key timing is kept in the main page (it survives a reload of this panel), else here
  var KS; try { KS = parent.__clKS = parent.__clKS || { keyAt: {}, lastOn: {}, lastKind: {} }; } catch (e) { KS = { keyAt: {}, lastOn: {}, lastKind: {} }; }
  var keyAt = KS.keyAt, lastOn = KS.lastOn, lastKind = KS.lastKind;
  // a station must be keyed 10 seconds before its row lights (so IDs of a few seconds never show); it clears the instant the left list clears it. The same 10 seconds decide the
  // thin line for a favorite the left list shows: it is dated by the last moment its row was lit, never by the stats numbers (they cannot tell an ID from talking).
  function liveTick(){
    var rs = null, k = {}, seen = {}, nowS = Date.now() / 1000;
    try { rs = parent.document.querySelectorAll('#nowBody tr[data-node]'); } catch (e) { rs = null; }
    if (rs) for (var i = 0; i < rs.length; i++) {
      var dn = rs[i].getAttribute('data-node'); seen[dn] = 1;
      if (rs[i].classList.contains('keyed')) k[dn] = rs[i].classList.contains('talker') ? 't' : 'k';
    }
    if (rs) seen[NODE] = 1;
    if (selfTx) k[NODE] = 'k';
    liveSeen = rs ? seen : {};
    var lit = {};
    // 1.8.1-rc7: a short gap in the key (up to 3 s: a pause in speech, or the node's keyed report dropping for a moment) does not restart the 6 second count and does not switch a lit row off;
    // only a gap longer than 3 seconds ends the key
    for (var n in k) { lastOn[n] = nowS; lastKind[n] = k[n]; if (!keyAt[n]) keyAt[n] = nowS; }
    for (var m in keyAt) { if (!k[m] && nowS - lastOn[m] > GAP) { delete keyAt[m]; delete lastOn[m]; delete lastKind[m]; continue; } if (lastOn[m] - keyAt[m] >= (m === String(NODE) ? 0 : KEYMIN)) { lit[m] = lastKind[m]; recent[m] = lastOn[m]; } }
    var sig = JSON.stringify(lit);
    if (sig !== liveSig) { liveSig = sig; liveK = lit; favTxPaint(); }
  }
  function favTxPaint(){
    var nowS = Date.now() / 1000;
    for (var i = 0; i < fcells.length; i++) {
      var n = fcells[i].textContent.trim(), c0 = fcells[i].parentNode.cells[0], c = txColor(n);
      if (c0 && c0.getAttribute('data-cl-c') !== c) { c0.style.backgroundColor = c; c0.setAttribute('data-cl-c', c); }
      if (!c0) continue;
      var lk = liveK[n] || '';
      if (c0.getAttribute('data-cl-lk') !== lk) {
        c0.setAttribute('data-cl-lk', lk);
        var lc = lk === 'k' ? 'rgb(107,32,32)' : 'rgb(150,92,10)';
        if (lk) c0.style.setProperty('background-image', 'linear-gradient(' + lc + ',' + lc + ')', 'important'); else c0.style.removeProperty('background-image');
      }
      var age = lk ? 9999 : (recent[n] ? nowS - recent[n] : 9999), sh = '', tip = '';
      if (lk) { sh = 'inset 3px 0 0 ' + (lk === 'k' ? '#e04646' : '#ffa21f'); tip = 'Keyed now'; }
      if (age >= 0 && age < 300) { sh = age < 180 ? 'inset 3px 0 0 rgba(255,162,31,' + (1 - 0.45 * age / 180).toFixed(2) + ')' : 'inset 3px 0 0 rgba(80,150,230,' + (0.5 * (1 - (age - 180) / 120)).toFixed(2) + ')'; tip = 'Transmitted ' + (age < 90 ? 'about a minute' : Math.round(age / 60) + ' minutes') + ' ago (stats site, can be a minute late)'; }
      if (c0.getAttribute('data-cl-sh') !== sh) { c0.setAttribute('data-cl-sh', sh); if (sh) c0.style.setProperty('box-shadow', sh, 'important'); else c0.style.removeProperty('box-shadow'); }
      if ((c0.title || '') !== tip && (tip || c0.getAttribute('data-cl-tip'))) { c0.title = tip; if (tip) c0.setAttribute('data-cl-tip', '1'); else c0.removeAttribute('data-cl-tip'); }
    }
  }
  if (ftbl) setInterval(function(){ if (!document.hidden) favTxPaint(); }, 2000);
  if (ftbl) setInterval(function(){ if (!document.hidden) liveTick(); }, 500);
  function favNodes(){ var a = []; for (var i = 0; i < fcells.length; i++) { var n = Number(fcells[i].textContent.trim()); if (n >= 2000 && n < 3000000) a.push(String(n)); } return a; }
  function gap(total){ return sCnt > 9000 ? 10000 : sCnt > 4000 ? 6000 : sCnt > 600 ? 4000 : sCnt > 200 ? 3000 : (sCnt > 2 * total || sCnt > 20) ? 2000 : 1000; }
  function hsl(hue, sat, light){ return 'hsl(' + hue + ' ' + sat + '% ' + light + '%)'; }
  function shade(v, lo, hi){ v = Math.max(0, Math.min(100, v)); return Math.round(v * (hi - lo) / 100 + lo); }
  function nextStats(ms){ setTimeout(askFavStats, ms); }
  // 1.8.8: ALL favorites in one request (?fstats=all), every 5 seconds, from the batch the node keeps (the stats site itself is asked only when that batch is 10 seconds old).
  // A favorite is painted only when its batch is a new one. If the batch does not answer twice in a row, the page goes back to asking one favorite at a time (askFavStats, as in
  // 1.8.7 and older) and tries the one-request way again every 30 seconds.
  var allMode = true, allLast = {}, allFails = 0, singleOn = false;
  function askAll(){
    var list = favNodes(); if (!list.length) { setTimeout(askAll, 5000); return; }
    if (document.hidden) { setTimeout(askAll, 2000); return; }
    fetch('?fstats=all&nodes=' + list.join(','), {cache: 'no-store'}).then(function(r){ if (!r.ok) throw r.status; return r.json(); }).then(function(j){
      if (!j || !j.all || !j.n) throw 'none';
      allFails = 0; allMode = true;
      for (var i = 0; i < list.length; i++) {
        var s = j.all[list[i]]; if (!s || allLast[list[i]] === s.bt) continue;
        allLast[list[i]] = s.bt; paint(s, s.node + ' Rx%=' + s.busyPct + ' LCnt=' + s.linkCnt);
      }
      setTimeout(askAll, 5000);
    }).catch(function(){
      allFails++;
      if (allFails >= 2 && allMode) { allMode = false; if (!singleOn) askFavStats(); }
      setTimeout(askAll, allMode ? 5000 : 30000);
    });
  }
  function askFavStats(){
    if (allMode) { singleOn = false; return; }
    singleOn = true;
    var list = favNodes(); if (!list.length) return;
    if (document.hidden) { nextStats(2000); return; }
    if (sIdx >= list.length) sIdx = 0;
    var n = list[sIdx]; sCnt++;
    fetch('?fstats=' + encodeURIComponent(n), {cache: 'no-store'}).then(function(r){ if (!r.ok) throw r.status; return r.json(); }).then(function(j){
      if (!j.stats) {
        if (j.retcode == 404) { if (scanBox) scanBox.textContent = 'The stats site does not know node ' + j.node + '.'; sIdx++; nextStats(gap(list.length)); return; }
        if (j.retcode != 429) { if (scanBox) scanBox.textContent = (j.status || '') + ' (asking again in 15 s)'; sIdx++; }
        nextStats(15000); return;
      }
      sIdx++;
      paint(j.stats, j.status);
      var t = gap(list.length);
      if (t * list.length < 15000 && sCnt >= 2 * list.length) t = 15000 / list.length;
      nextStats(t);
    }).catch(function(e){ say('The stats site did not answer (' + e + '); asking again in 15 s.'); nextStats(15000); });
  }
  // the # column: red when the favorite is transmitting (fading as its activity drops), dark green when it is up, plain when it is not;
  // Rx% (green) and LCnt (blue) get deeper colors for bigger numbers
  function paint(st, status){
    var now = Math.floor(Date.now() / 1000), n = String(st.node);
    for (var i = 0; i < fcells.length; i++) {
      if (fcells[i].textContent.trim() !== n) continue;
      var row = fcells[i].parentNode, c0 = row.cells[0], o = tx[n];
      if (!o || st.keyups < o.cnt || st.txtime < o.tt) o = tx[n] = {cnt: st.keyups, tt: st.txtime, t: 0, avg: 0};
      var kd = st.keyups - o.cnt, td = st.txtime - o.tt, dt = now - o.t;
      if (td > 2 * dt || kd > dt / 3) kd = td = 0;
      o.t = now;
      var p = dt > 0 ? Math.min(Math.round(td / dt * 100), 100) : 0;
      o.avg = st.keyed == 1 ? 100 : (o.avg + p > 2 ? Math.round(o.avg / 2 + p / 2) : 0);
      // 1.8.1: the underline that moved down the Node column while the # Links column filled in is gone (scanBox below is kept)
      if (scanBox) scanBox.textContent = c0.textContent + ': ' + status + ((st.keyed != 1 && o.avg) ? ' Tx%=' + o.avg + ' ' + kd + '/' + td : '');
      if (!liveSeen[n]) { if (st.ka >= 0) recent[n] = now - st.ka; else delete recent[n]; }   // 1.8.1-rc6: a favorite the left list shows is dated by the live view only
      baseC[n] = st.active != 1 ? 'transparent' : hsl(150, 50, st.wt == 1 ? 20 : 15);
      favTxPaint();
      var bc = row.cells[5], lc = row.cells[6];
      bc.textContent = st.busyPct; bc.style.backgroundColor = st.busyPct > 2 ? hsl(125, 40, shade(2 * st.busyPct, 10, 30)) : 'transparent';
      lc.textContent = st.linkCnt; lc.style.backgroundColor = st.linkCnt > 2 ? hsl(240, 40, shade(3 * st.linkCnt, 15, 30)) : 'transparent';
      o.cnt = st.keyups; o.tt = st.txtime;
    }
  }
  if (ftbl) setTimeout(askAll, 250);
  poll();
  setInterval(poll, 500);
  document.addEventListener('visibilitychange', function(){ if (!document.hidden) poll(); });
  // the CPU temperature line is read again once a minute
  var ct = document.getElementById('cputemp');
  if (ct) setInterval(function(){ if (document.hidden) return; fetch('?temp=1', {cache: 'no-store'}).then(function(r){ return r.json(); }).then(function(j){ if (j && typeof j.t === 'string' && j.t) ct.innerHTML = j.t; }).catch(function(){}); }, 60000);
})();
</script>
</body>
</html>
CL_EOF_FB_PAGE
}

emit_fb_ami() { cat <<'CL_EOF_FB_AMI'
#!/usr/bin/php
<?php
// connect-lookup-installer-v1
// StumpyWare - Copyright (C) 2026 K4JLB. Free software under the GNU General Public License,
// version 3 or (at your option) any later version, WITHOUT ANY WARRANTY. See the LICENSE file,
// or https://www.gnu.org/licenses/
// StumpyWare built-in panel, status reader (used ONLY on a node where the connect app is not installed).
// Runs as the asterisk user. It logs in to this node's Asterisk Manager port with the login in /etc/asterisk/manager.conf
// (the same way other node panels do) and, every half second while the built-in panel is open in a browser, asks Asterisk
// for this node's link status (RptStatus XStat and SawStat). The answer is written to /run/connect-lookup-panel/status.json,
// which the panel page reads. Nothing is sent to Asterisk while no panel is open (it checks again every half second).
// It also runs the panel's buttons (Connect, Disconnect, Monitor, Local Mon, DTMF): the page leaves each press in that folder
// as a small file; it is checked again here and runs only while the switch is on Full control.
declare(strict_types=1);
error_reporting(E_ALL & ~E_WARNING & ~E_NOTICE & ~E_DEPRECATED);
const NODE = '@NODE@';
$RUN = getenv('CL_FBRUN') ?: '/run/connect-lookup-panel';
$MGR = getenv('CL_MGR') ?: '/etc/asterisk/manager.conf';
$DBS = array_map(function ($d) { return $d . '/astdb.txt'; }, ['/var/lib/asterisk', '/var/log/asterisk']);
$SETDB = getenv('CL_FBDB') ?: '/var/lib/connect-lookup/panel/settings.db';   // the switch's own setting (2 = Full control)
$FAVS = getenv('CL_FBFAVS') ?: '/var/lib/connect-lookup/panel/favorites.ini';   // the panel's Favorites list (only read here)
// 1.7.2: on a node that also has the connect app, the list named in favorites-file.txt (the app's own list, shared with it)
if (!getenv('CL_FBFAVS')) { $fp0 = trim((string)@file_get_contents('/var/lib/connect-lookup/panel/favorites-file.txt', false, null, 0, 600));
    if (preg_match('#^/[A-Za-z0-9._/-]+\.ini$#', $fp0) === 1 && strpos($fp0, '..') === false && is_file($fp0)) $FAVS = $fp0; }

// manager.conf: the port and address from [general]; the login: skips templates, follows #include and template inheritance,
// prefers a login that may run commands (admin first), else the first one with a secret (as before)
function mgr_read(string $f, array &$secs, array &$order, ?string &$cur, int $depth): bool {
    $t = @file($f, FILE_IGNORE_NEW_LINES);
    if ($t === false) return false;
    foreach ($t as $l) {
        $l = trim(preg_replace('/(?<!\\\\);.*$/', '', $l));
        if ($l === '') continue;
        if ($l[0] === '#') {
            if ($depth < 4 && preg_match('/^#(?:try)?include\s+(.+)$/i', $l, $m)) {
                $a = trim(trim($m[1]), '"<>');
                if ($a !== '' && $a[0] !== '/') $a = '/etc/asterisk/' . $a;
                $g = glob($a) ?: [];
                sort($g);
                foreach ($g as $p) mgr_read($p, $secs, $order, $cur, $depth + 1);
            }
            continue;
        }
        if (preg_match('/^\[([^\]]+)\]\s*(?:\(([^)]*)\))?/', $l, $m)) {
            $n = trim($m[1]);
            if (!isset($secs[$n])) { $secs[$n] = ['tmpl' => false, 'uses' => [], 'v' => []]; $order[] = $n; }
            foreach (explode(',', $m[2] ?? '') as $x) { $x = trim($x); if ($x === '!') $secs[$n]['tmpl'] = true; elseif ($x !== '' && $x !== '+') $secs[$n]['uses'][] = $x; }
            $cur = $n;
            continue;
        }
        if ($cur === null || !preg_match('/^([A-Za-z0-9_]+)\s*=>?\s*(.*)$/', $l, $m)) continue;
        $secs[$cur]['v'][strtolower($m[1])] = trim($m[2]);
    }
    return true;
}
function mgr_val(array $secs, string $n, string $k, int $d = 0): string {
    if (!isset($secs[$n]) || $d > 5) return '';
    if (isset($secs[$n]['v'][$k])) return $secs[$n]['v'][$k];
    foreach (array_reverse($secs[$n]['uses']) as $u) { $r = mgr_val($secs, $u, $k, $d + 1); if ($r !== '') return $r; }
    return '';
}
function mgr_cfg(string $f): array {
    $secs = []; $order = []; $cur = null;
    if (!mgr_read($f, $secs, $order, $cur, 0)) return ['err' => "Cannot read $f"];
    $g = $secs['general']['v'] ?? [];
    $best = null;
    foreach ($order as $i => $n) {
        if ($n === 'general' || $secs[$n]['tmpl']) continue;
        $pw = mgr_val($secs, $n, 'secret');
        if ($pw === '') continue;
        $rights = array_map(function ($x) { return strtolower(trim($x)); }, explode(',', mgr_val($secs, $n, 'write')));
        $ok = in_array('all', $rights, true) || in_array('command', $rights, true);
        $key = [$ok ? 0 : 1, $n === 'admin' ? 0 : 1, $i];
        if ($best === null || $key < $best[0]) $best = [$key, $n, $pw];
    }
    if (isset($g['enabled']) && !preg_match('/^(yes|true|y|t|1|on)$/i', $g['enabled'])) return ['err' => 'The Asterisk Manager is turned off in manager.conf'];
    $host = $g['bindaddr'] ?? '127.0.0.1';
    if ($host === '' || $host === '0.0.0.0' || $host === '::') $host = '127.0.0.1';
    $port = (int)($g['port'] ?? 5038);
    if ($best === null || $port < 1 || $port > 65535) return ['err' => 'No Asterisk Manager login was found in manager.conf'];
    return ['host' => $host, 'port' => $port, 'user' => $best[1], 'pass' => $best[2]];
}

// one request; returns the lines of the answer that carries our ActionID, or false (connection lost or no answer in 5 seconds)
function ami_req($fp, array $lines) {
    static $n = 0;
    $id = 'clfb' . getmypid() . '-' . (++$n);
    $out = '';
    foreach ($lines as $l) $out .= $l . "\r\n";
    if (@fwrite($fp, $out . 'ActionID: ' . $id . "\r\n\r\n") === false) return false;
    $t0 = time();
    while (time() - $t0 < 6) {
        $pk = [];
        while (true) {
            $l = @fgets($fp, 8192);
            if ($l === false) { $md = stream_get_meta_data($fp); if ($md['timed_out'] || $md['eof']) return false; continue; }
            $l = rtrim($l, "\r\n");
            if ($l === '') { if ($pk) break; continue; }
            $pk[] = $l;
            if (count($pk) > 2000) return false;
        }
        if (in_array('ActionID: ' . $id, $pk, true)) return $pk;
        // anything else (an event, or an answer to an older request) is skipped
    }
    return false;
}

function ami_open(array $c) {
    $fp = @fsockopen($c['host'], $c['port'], $en, $es, 5);
    if (!$fp) return [null, 'Could not connect to the Asterisk Manager at ' . $c['host'] . ':' . $c['port']];
    stream_set_timeout($fp, 5);
    @fgets($fp, 512);   // the greeting line
    $r = ami_req($fp, ['Action: Login', 'Username: ' . $c['user'], 'Secret: ' . $c['pass'], 'Events: off']);
    if ($r === false || !in_array('Response: Success', $r, true)) { @fclose($fp); return [null, 'The Asterisk Manager did not accept the login in manager.conf']; }
    return [$fp, ''];
}

// node list from astdb.txt (node|call|description|location), read again when the file changes
function astdb(array $files): array {
    static $db = [], $src = '', $mt = 0;
    $f = ''; $m = 0;
    foreach ($files as $x) { $y = @filemtime($x); if ($y !== false && $y > $m && @filesize($x) > 100) { $f = $x; $m = $y; } }
    if ($f === '' || ($f === $src && $m === $mt)) return $db;
    $db = []; $src = $f; $mt = $m;
    $fh = @fopen($f, 'r');
    if ($fh) {
        while (($l = fgets($fh)) !== false) {
            $p = explode('|', rtrim($l, "\r\n"));
            if (count($p) >= 4 && ctype_digit($p[0])) $db[$p[0]] = [$p[1], $p[2], $p[3]];
        }
        fclose($fh);
    }
    return $db;
}

// an EchoLink station's callsign from this node's EchoLink list ('-' if it is not known); kept 5 minutes (30 seconds when not known)
function el_call($fp, string $e): string {
    static $el = [];
    // 1.9.4: the callsign the station itself signed in with (elown.txt, kept by announce.py while it is linked), before the one the EchoLink list has for its number
    $own = '/run/connect-lookup/elown.txt';
    if (is_readable($own) && time() - (int)@filemtime($own) < 200) foreach (@file($own, FILE_IGNORE_NEW_LINES) ?: [] as $l) if (preg_match('~^3([0-9]{6}) (-|[A-Z0-9/-]{3,16}) [0-9]+(?: [0-9]+)?$~', $l, $m) && (int)$m[1] === (int)$e) return $m[2];
    if (!isset($el[$e]) || $el[$e][0] < time()) {
        $c = '-';
        $r = ami_req($fp, ['Action: Command', 'Command: echolink dbget nodename ' . $e]);
        if ($r !== false) foreach ($r as $l) {
            if (preg_match('/^(?:Output: )?' . $e . '\|([^|]*)\|/', $l, $m) && trim($m[1]) !== '') { $c = trim($m[1]); break; }
        }
        $el[$e] = [time() + ($c === '-' ? 30 : 300), $c];
        if (count($el) > 200) array_shift($el);
    }
    return $el[$e][1];
}

// 1.9.5: the EchoLink number that belongs to a callsign (elnum.txt, kept by names.sh), 6 digits, '' if not known
function el_num(string $c): string {
    static $o = [], $mt = -1;
    $f = '/var/log/asterisk/node-history/elnum.txt'; clearstatcache(true, $f); $m = (int)@filemtime($f);
    if ($m !== $mt) { $mt = $m; $o = []; if (is_readable($f)) foreach (@file($f, FILE_IGNORE_NEW_LINES) ?: [] as $l) if (preg_match('~^([A-Z0-9]{3,9}(?:/[A-Z0-9]{1,4})?(?:-[A-Z])?)\|([0-9]{6})\|~', $l, $x)) $o[$x[1]] = $x[2]; }
    return $o[strtoupper(trim($c))] ?? '';
}

// what the Node Info column shows for a connected station: [text, 1 if it gets the stats-site link]
function info($fp, string $n, array $db): array {
    if (isset($db[$n])) return [trim($db[$n][0] . ' ' . $db[$n][1] . ' ' . $db[$n][2]), ((int)$n >= 2000 && (int)$n < 3000000) ? 1 : 0];
    if (ctype_digit($n) && (int)$n >= 3000000) {
        $e = (string)(int)substr($n, 1);
        $c = el_call($fp, $e); $o = el_num($c);
        return [$c . ' [EchoLink ' . ($o !== '' ? (int)$o : $e) . ']', 0, $o !== '' && (int)$o !== (int)$e ? '3' . $o : '', $o !== '' && (int)$o === (int)$e];
    }
    if (ctype_digit($n)) return ['Unknown node', 0];
    if (filter_var($n, FILTER_VALIDATE_IP)) return ['Phone portal or web transceiver', 0];
    if (preg_match('/-P$/', $n)) return ['AllStar phone portal', 0];
    return ['IaxRpt or web transceiver', 0];
}

function status($fp, array $x, array $s, array $db): array {
    $conns = []; $modes = []; $ln = []; $rx = 0; $tx = 0; $nl = ''; $na = '';
    foreach ($x as $l) {
        if (strpos($l, 'Conn: ') === 0) {
            $a = preg_split('/\s+/', trim(substr($l, 6)));
            if (ctype_digit($a[0]) && (int)$a[0] > 3000000) array_splice($a, 1, 0, ['']);   // EchoLink stations have no address
            $conns[] = $a;
        } elseif (preg_match('/^Var: RPT_RXKEYED=(.)/', $l, $m)) $rx = $m[1] === '1' ? 1 : 0;
        elseif (preg_match('/^Var: RPT_TXKEYED=(.)/', $l, $m)) $tx = $m[1] === '1' ? 1 : 0;
        elseif (preg_match('/^Var: RPT_NUMLINKS=(.*)$/', $l, $m)) $nl = trim($m[1]);
        elseif (preg_match('/^Var: RPT_NUMALINKS=(.*)$/', $l, $m)) $na = trim($m[1]);
        elseif (preg_match('/^LinkedNodes: (.*)$/', $l, $m)) {
            foreach (preg_split('/,\s*/', trim($m[1])) as $e) {
                if (strlen($e) < 2) continue;
                $n = substr($e, 1); $modes[$n] = $e[0];
                if (ctype_digit($n) && (int)$n >= 2000 && (int)$n < 1000000) $ln[] = $n;
            }
        }
    }
    $keys = [];
    foreach ($s as $l) {
        if (strpos($l, 'Conn: ') !== 0) continue;
        $a = preg_split('/\s+/', trim(substr($l, 6)));
        if (count($a) >= 3) $keys[$a[0]] = [$a[1] === '1' ? 1 : 0, is_numeric($a[2]) ? (int)$a[2] : -1, is_numeric($a[3] ?? '') ? (int)$a[3] : -1];
    }
    $heard = []; $never = []; $links = [];
    foreach ($conns as $a) {
        $n = (string)$a[0];
        if ($n === '' || isset($links[$n])) continue;
        if (count($a) >= 6) { $dir = $a[3]; $el = $a[4]; $st = strtoupper($a[5]); }
        else { $dir = $a[2] ?? ''; $el = $a[3] ?? ''; $st = (($modes[$n] ?? '') === 'C') ? 'CONNECTING' : 'ESTABLISHED'; }
        $if = info($fp, $n, $db); [$it, $sl] = $if;
        $k = $keys[$n] ?? [0, -1, -1];
        $links[$n] = ['n' => $n, 'info' => $it, 'st' => $sl, 'ip' => (string)($a[1] ?? ''), 'dir' => (string)$dir, 'el' => (string)$el,
            'lk' => $k[1], 'uk' => $k[2], 'k' => $k[0], 'm' => $modes[$n] ?? 'Local Monitor', 'c' => $st === 'CONNECTING' ? 1 : 0,
            'rc' => (count($a) >= 6 && ctype_digit((string)$a[2])) ? (int)$a[2] : null];
        if (($if[2] ?? '') !== '') $links[$n]['own'] = $if[2]; if (!empty($if[3])) $links[$n]['ok'] = 1;   // 1.9.5: own = the callsign's number is another one; ok = it is known to be this one
        if ($k[1] < 0) $never[$n] = $n; else $heard[$n] = $k[1];
    }
    // most recently heard first, then the ones never heard (by node number)
    asort($heard, SORT_NUMERIC);
    ksort($never, SORT_NATURAL);
    $out = [];
    foreach (array_keys($heard) as $n) $out[] = $links[(string)$n];
    foreach (array_keys($never) as $n) $out[] = $links[(string)$n];
    return ['t' => time(), 'node' => NODE, 'rx' => $rx, 'tx' => $tx, 'nl' => $nl, 'na' => $na, 'lnodes' => $ln, 'links' => $out];
}

// true only while the switch is on Full control (the settings file is read, never changed, here)
function full_on(string $db): bool {
    try {
        $p = new PDO('sqlite:' . $db, null, null, [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::SQLITE_ATTR_OPEN_FLAGS => PDO::SQLITE_OPEN_READONLY]);
        $p->exec('PRAGMA busy_timeout=2000');
        return (string)$p->query('select val from cfg where cfg_id = 1')->fetchColumn() === '2';
    } catch (Throwable $e) { return false; }
}

// button presses waiting in the folder, oldest first; each file is removed as it is read (at most 20 at a time, the rest are dropped)
function take_cmds(string $run): array {
    $fs = glob($run . '/cmd-*.json') ?: [];
    if (!$fs) return [];
    sort($fs, SORT_STRING);
    $out = [];
    foreach ($fs as $i => $f) {
        $j = ($i < 20) ? @file_get_contents($f, false, null, 0, 2000) : false;
        @unlink($f);
        $o = ($j !== false) ? json_decode((string)$j, true) : null;
        if (is_array($o)) $out[] = $o;
    }
    return $out;
}

// the Asterisk command for one press, or null if anything about it is not right (or it is older than 15 seconds)
function cmd_line(array $o): ?string {
    $a = (string)($o['a'] ?? ''); $n = (string)($o['n'] ?? ''); $pm = (int)($o['p'] ?? 0) === 1; $t = (int)($o['t'] ?? 0);
    if (abs(time() - $t) > 15) return null;
    // app_rpt link functions: 3/13 connect (transceive), 2/12 monitor, 8/18 local monitor (the second number of each pair is the permanent one),
    // 11 disconnect one node, 6 disconnect all
    $k = ['connect' => [3, 13], 'monitor' => [2, 12], 'localmonitor' => [8, 18]];
    if (isset($k[$a])) return preg_match('/^[1-9][0-9]{0,6}$/', $n) ? 'rpt cmd ' . NODE . ' ilink ' . $k[$a][$pm ? 1 : 0] . ' ' . $n : null;
    if ($a === 'disconnect') return preg_match('/^[A-Za-z0-9]{1,7}$/', $n) ? 'rpt cmd ' . NODE . ' ilink ' . ($n === '0' ? 6 : 11) . ' ' . $n : null;
    if ($a === 'restart') return 'core restart now';
    if ($a === 'dtmf') return preg_match('/^[0-9A-D*#]{1,10}$/', $n) ? 'rpt fun ' . NODE . ' ' . $n : null;
    return null;
}

// the callsigns of the EchoLink stations in the panel's Favorites list, for the panel page (echolink.json; node => callsign or '-')
function put_el_favs($fp, string $run, string $favs): void {
    $ini = @parse_ini_file($favs, true);
    $out = [];
    if (is_array($ini)) foreach ($ini as $sec) {
        if (!is_array($sec)) continue;
        foreach ((array)($sec['cmd'] ?? []) as $c) {
            if (!preg_match('/[0-9]{4,8}/', (string)$c, $m) || strlen($m[0]) !== 7 || $m[0][0] !== '3' || isset($out[$m[0]])) continue;
            $out[$m[0]] = el_call($fp, (string)(int)substr($m[0], 1));
            $on = el_num($out[$m[0]]); if ($on !== '' && '3' . $on !== $m[0]) $out[$m[0]] = '-';   // 1.9.5: somebody else is connected under this number just now
            if (count($out) >= 50) break 2;
        }
    }
    $f = $run . '/echolink.json'; $t = $run . '/.echolink.tmp'; @unlink($t);   // 1.9.9: never write through a link left at this name
    if (@file_put_contents($t, json_encode($out)) !== false) { @chmod($t, 0640); @rename($t, $f); }
}

function put_status(string $run, array $o): void {
    $f = $run . '/status.json'; $t = $run . '/.status.tmp'; @unlink($t);   // 1.9.9: never write through a link left at this name
    if (@file_put_contents($t, json_encode($o, JSON_INVALID_UTF8_SUBSTITUTE)) !== false) { @chmod($t, 0640); @rename($t, $f); }
}

// ---------- 1.7.27: link quality (green / orange / red dot) ----------
// Every 21 seconds, only while a panel is open and a link exists: one read-only Asterisk command, "iax2 show netstats", gives for every IAX
// call the round trip (ms) and, with the jitter buffer on (the AllStarLink standard), jitter, lost packets and loss percent, as seen by this
// node and as reported by the other end. Each line is matched to a link by the link's IP address (XStat); a line that cannot be matched
// with certainty is not used (the dot stays gray), never guessed. The reconnect counter comes from XStat (Conn: ... reconnects ...).
// 1.7.34: Jerry's rule: a true reading, to please no one. Green = measured in both directions and clean. Any real chance of broken-up audio = orange. Clearly bad = red. Not measured = gray.
// AllStarLink's own figures come first; a voice standard only where AllStarLink publishes none. Change the limits here only.
//  LOSS. AllStarLink manual, troubleshooting, choppy audio: packet loss "should be zero", checked with 100 or more pings (written for VOTER boxes, the only figure they publish).
//    1.9.8: only packets that Asterisk counts as LOST are counted, by this node itself (lq_count). Not used any more: (a) its "dropped" number (it throws packets away on purpose to shorten its buffer; on a
//    perfect line that read as up to a few percent lost), (b) its loss % (a running average that jumps after every un-key of a sender that does not mark the end, and then stands still).
//    What we receive: counted only between two reads with the same talker keyed all the way through, so the 10 packets Asterisk counts as lost after an un-key never get in. 0.5 % or more = orange.
//    5 or more = red: AllStarLink publishes no figure; ITU-T G.107 with the G.113 numbers for G.711 rates 5 % lost R 42 (gaps not hidden) to 77 (hidden), where 93 is perfect.
//  ARRIVAL SPREAD (Asterisk calls it jitter) = slowest minus fastest arrival over about 10 seconds of talking. AllStarLink publishes no limit. Cisco's voice guide: jitter buffers are usually only
//    effective on delay variation under 100 ms. Asterisk's own buffer code run on made-up audio: at 100 ms up to 0.6 % of the audio can come too late while the loss still shows 0.
//    Real readings, 684972, Dec 22: all 5 readings with loss had a spread of 99 ms or more. So 100 or more = orange. Never red by itself: what is really missing shows in the loss.
//  DELAY. AllStarLink publishes no limit. ITU-T G.114: 400 ms one way at most. Estimate = half the round trip (one ping, every 21 seconds) plus the buffer delay of the side that listens. Over = orange,
//    never red: delay does not break up the sound, it makes people talk over each other.
//  The other end's numbers come back with each ping answer; it sends zeros when it has measured nothing. Loss and spread stand still when nobody talks: the pop-up shows how old they are.
const LQ_EVERY = 21;          // seconds between two netstats reads: the ping pace of Asterisk, so one ping is not counted twice
const LQ_LOSS_O = 0.5; const LQ_LOSS_R = 5;     // percent lost, own count: this much or more = shaky / bad
const LQ_CNT_N = 2000;        // what we receive: judged over at least this many packets (40 seconds of steady talk)
const LQ_CNT_K = 10;          // what they receive, from their report: over at least this many thousand (their packet number comes in whole thousands)
const LQ_OLD = 600;           // seconds: loss and spread older than this do not count
const LQ_BACK = 10;           // the lost number going back by more than this = Asterisk started it again (a few back are normal: a late packet is taken off again)
const LQ_FAST = 3;            // seconds between two counts while somebody on a link is talking
const LQ_JIT_O = 100;         // arrival spread ms: this much or more = shaky
const LQ_JIT_X = 85;          // 1.9.9: a dot that is orange because of the arrival spread stays orange until it falls under this (a spread hovering at 100-116 ms made the dot flip green/orange)
const LQ_JIT_F = 130;         // 1.9.9: a spread this high turns the dot orange at once; between 100 and 130 it takes 3 of the last 5 readings, like other changes
const LQ_DLY_O = 400;         // estimated one-way delay ms: over = shaky
const LQ_RC_WIN = 1800;       // reconnects counted in the last 30 minutes: only 4 or more within 30 seconds = shaky (the count is real, the cut-off is the owner's choice)
const LQ_HOLD = 3;            // a dot changes color only after the same new reading three reads in a row (about a minute)

function lq_netstats($fp) {
    $r = ami_req($fp, ['Action: Command', 'Command: iax2 show netstats']);
    if ($r === false) return null;
    if (in_array('Response: Error', $r, true)) return null;
    foreach ($r as $l) if (stripos($l, 'No such command') !== false || stripos($l, 'Unknown command') !== false) return null;   // 1.7.28-rc1: the IAX commands can be missing for a moment while the module loads (right after a start): that is "no answer", not "no numbers"
    $rows = [];
    foreach ($r as $l) {
        if (strpos($l, 'Output: ') === 0) $l = substr($l, 8);
        $t = preg_split('/\s+/', trim($l));
        if (count($t) < 16 || strncmp($t[0], 'IAX2/', 5) !== 0) continue;
        $v = [];
        for ($i = 1; $i <= 15; $i++) { if (!preg_match('/^-?[0-9]{1,9}$/', $t[$i])) continue 2; $v[] = (int)$t[$i]; }
        // the order Asterisk prints: round trip; this node: jitter, delay, lost, loss %, dropped, out of order, thousand packets; the other end: the same seven
        // 1.7.28-rc1: who made the call: FirstMsg Tx:NEW = this node called (an OUT link), Rx:NEW = the other end called (an IN link)
        $fm = ''; foreach (array_slice($t, 16) as $w) { if ($w === 'Tx:NEW') { $fm = 'OUT'; break; } if ($w === 'Rx:NEW') { $fm = 'IN'; break; } }
        $rows[] = ['fm' => $fm, 'ch' => $t[0], 'rtt' => $v[0], 'jl' => $v[1], 'dl' => $v[2], 'll' => $v[4], 'kl' => $v[7], 'jr' => $v[8], 'dr' => $v[9], 'lr' => $v[11], 'kr' => $v[14], 'xl' => $v[3], 'xr' => $v[10],   // 1.9.8: lost only. 'Dropped' is Asterisk shortening its own buffer on purpose, not the network
           
            'sl' => implode(' ', array_slice($v, 1, 7)), 'sr' => implode(' ', array_slice($v, 8, 7))];   // 1.7.34: buffer delay, and each side's seven numbers as one text (a change means audio was measured)
    }
    return $rows;
}

// 1.7.33: several links (or lines) on one address, for example two home nodes behind one router: ask Asterisk which node each line belongs to. Read-only and only in that case.
// "core show channels concise" names the called node on a line this node called (the extension, set by app_rpt) and the calling node on a line that called us (the caller number, which
// is also what app_rpt itself goes by). Where that does not name a link this node called, "rpt lookup" gives the port that node listens on (kept 10 minutes).
function lq_ident($fp, array &$links, array &$rows): void {
    static $ports = [];
    $byip = [];
    foreach ($links as $n => $L) if (filter_var((string)($L['ip'] ?? ''), FILTER_VALIDATE_IP)) $byip[$L['ip']][] = (string)$n;
    $need = [];
    foreach ($byip as $ip => $ns) {
        $hit = 0; foreach ($rows as $row) if (lq_on_ip($row['ch'], (string)$ip)) $hit++;
        if ($hit > 0 && (count($ns) > 1 || $hit > 1)) $need[$ip] = $ns;
    }
    if (!$need) return;
    $r = ami_req($fp, ['Action: Command', 'Command: core show channels concise']);
    $ch = [];
    if (is_array($r)) foreach ($r as $l) {
        if (strpos($l, 'Output: ') === 0) $l = substr($l, 8);
        $f = explode('!', $l);
        if (count($f) >= 14 && strncmp($f[0], 'IAX2/', 5) === 0) $ch[] = [$f[0], $f[2], $f[7]];
    }
    foreach ($rows as $i => $row) {
        // netstats cuts the name off at 25 characters: a line is named only when exactly one channel fits it
        $fit = []; foreach ($ch as $c) if (substr($c[0], 0, 25) === $row['ch']) $fit[] = $c;
        if (count($fit) !== 1) continue;
        $w = $row['fm'] === 'OUT' ? $fit[0][1] : ($row['fm'] === 'IN' ? $fit[0][2] : '');
        if (preg_match('/^[1-9][0-9]{3,6}$/', $w) && $w !== (string)NODE) $rows[$i]['who'] = $w;
    }
    $named = []; foreach ($rows as $row) if (isset($row['who'])) $named[$row['who']] = true;
    foreach ($need as $ip => $ns) foreach ($ns as $n) {
        if (isset($named[$n]) || !preg_match('/^[1-9][0-9]{3,6}$/', $n) || strtoupper((string)($links[$n]['dir'] ?? '')) !== 'OUT') continue;
        if (!isset($ports[$n]) || time() - $ports[$n][0] > 600) {
            $p = 0; $r = ami_req($fp, ['Action: Command', 'Command: rpt lookup ' . $n]);
            if (is_array($r)) foreach ($r as $l) if (preg_match('#@([0-9.]+):([0-9]{1,5})/' . $n . '(?![0-9])#', $l, $m) && $m[1] === (string)$ip) $p = (int)$m[2];
            $ports[$n] = [time(), $p];
        }
        if ($ports[$n][1] > 0) $links[$n]['port'] = $ports[$n][1];
    }
}
function lq_on_ip(string $ch, string $ip, int $port = 0): bool { return (bool)preg_match('/(?<![0-9.])' . preg_quote($ip, '/') . ($port ? ':' . $port . '(?![0-9])/' : '(?![0-9.])/'), $ch); }

// which netstats line belongs to which link: by IP address when one line and one link carry it; several on one address: by the node or port lq_ident() found, then by who called
function lq_match(array $links, array $rows, ?array &$why = null): array {
    $why = [];
    $byip = [];
    foreach ($links as $n => $L) {
        $n = (string)$n; $ip = (string)($L['ip'] ?? '');
        if (filter_var($ip, FILTER_VALIDATE_IP) || preg_match('/^[0-9.]+$/', $ip)) $byip[$ip][] = $n;
        else $why[$n] = 'this link has no IAX address (an EchoLink, web or app link is not measured by the node)';
    }
    $out = [];
    foreach ($byip as $ip => $ns) {
        $hit = [];
        foreach ($rows as $row) if (lq_on_ip($row['ch'], (string)$ip)) $hit[] = $row;
        if (!$hit) { foreach ($ns as $n) $why[$n] = 'the node lists no IAX line for ' . $ip . ' (not an IAX link, or the line is not there yet)'; continue; }
        if (count($hit) === 1 && count($ns) === 1) { $out[$ns[0]] = $hit[0]; continue; }
        // 1.7.33: first the lines whose node is known, then the lines to the port a called node listens on; a line is used once
        $all = $ns; $nhit = count($hit);
        foreach ($ns as $k => $n) {
            $rs = []; foreach ($hit as $i => $row) if (($row['who'] ?? '') === $n && $row['fm'] === strtoupper((string)($links[$n]['dir'] ?? ''))) $rs[] = $i;
            if (count($rs) === 1) { $out[$n] = $hit[$rs[0]]; unset($hit[$rs[0]], $ns[$k]); }
        }
        foreach ($ns as $k => $n) {
            $p = (int)($links[$n]['port'] ?? 0); if (!$p) continue;
            $same = 0; foreach ($ns as $m2) if ((int)($links[$m2]['port'] ?? 0) === $p) $same++;
            $rs = []; foreach ($hit as $i => $row) if (!isset($row['who']) && $row['fm'] === 'OUT' && lq_on_ip($row['ch'], (string)$ip, $p)) $rs[] = $i;
            if ($same === 1 && count($rs) === 1) { $out[$n] = $hit[$rs[0]]; unset($hit[$rs[0]], $ns[$k]); }
        }
        // 1.7.28-rc1: what is left: tell the lines apart by who called, from the link's IN / OUT and the line's FirstMsg (never a line known to be another node's)
        foreach ($ns as $n) {
            $d = strtoupper((string)($links[$n]['dir'] ?? ''));
            $same = 0; foreach ($ns as $m2) if (strtoupper((string)($links[$m2]['dir'] ?? '')) === $d) $same++;
            $rs = []; foreach ($hit as $row) if ($row['fm'] === $d && $d !== '' && ($row['who'] ?? $n) === $n) $rs[] = $row;
            if ($same === 1 && count($rs) === 1) $out[$n] = $rs[0];
            else $why[$n] = count($all) > 1 ? ($nhit < count($all) ? 'the node lists no IAX line for this link yet (it shares the address ' . $ip . ' with link ' . implode(' and ', array_diff($all, [$n])) . ')' : 'links ' . implode(' and ', $all) . ' share the address ' . $ip . ' and the node cannot tell their lines apart') : 'the node lists ' . $nhit . ' IAX lines for ' . $ip . ' and this link cannot be told from them';
        }
    }
    foreach ($links as $n => $L) {
        $n = (string)$n; if (isset($out[$n]) || !ctype_digit($n)) continue;
        $hit = [];
        foreach ($rows as $row) if (preg_match('#^IAX2/(?:[^/]*/)?' . $n . '-#', $row['ch'])) $hit[] = $row;
        if (count($hit) === 1) { $out[$n] = $hit[0]; unset($why[$n]); }
    }
    return $out;
}
// 1.7.35: the most reconnects seen inside any 30 seconds; only 4 or more of those count against a link
function lq_burst(array $ts): int { sort($ts); $best = 0; for ($i = 0, $j = 0; $i < count($ts); $i++) { while ($ts[$i] - $ts[$j] > 30) $j++; $best = max($best, $i - $j + 1); } return $best; }
function lq_rank($g) { return $g === 'r' ? 3 : ($g === 'o' ? 2 : ($g === 'g' ? 1 : 0)); }

// the raw reading of one link: [grade g/o/r/n, reasons]
function lq_cause(?string $ownG): string {
    // what the node's own internet check says about where the problem is (only what that check shows; nothing is assumed)
    if ($ownG === 'g') return ' This node\'s own internet reads good. If the other node\'s does too, the trouble is most likely on the way between them.';
    if ($ownG === 'o' || $ownG === 'r') return ' This node\'s own internet also reads weak, so the cause may be here.';
    return ' This node\'s own internet has no reading yet, so the cause cannot be placed.';
}
// 1.7.31-rc1: a brand-new call has not had its first PONG yet: Asterisk shows its placeholder DEFAULT_RETRY_TIME of 1000 ms with no jitter and no packets (chan_iax2.c new_iax / iax2_start_transfer, pingtime set at call creation, replaced at the first PONG). That is not a measurement.
function lq_fresh(?array $m): bool { return $m !== null && (int)$m['rtt'] === 1000 && $m['jl'] <= 0 && $m['jr'] <= 0 && $m['kl'] <= 0 && $m['kr'] <= 0; }
// 1.7.34: has this side ('l' = we receive, 'r' = they receive) measured any audio? No buffer (-1), or no thousand packets yet and only zeros = not measured, never "good".
// A buffer delay over 40 ms says so too (40 is where Asterisk starts, before any audio), and for our side a key-up of theirs since the link was made (kn, from SawStat)
function lq_heard(array $m, string $d): bool { return $m['j' . $d] >= 0 && $m['l' . $d] >= 0 && ($m['k' . $d] > 0 || $m['j' . $d] > 0 || $m['l' . $d] > 0 || ($m['d' . $d] ?? 0) > 40 || ($d === 'l' && !empty($m['kn']))); }
// estimated one-way delay: half the round trip, plus the listening side's buffer delay when it measured audio
function lq_oneway(array $m, string $d): int { return (int)round($m['rtt'] / 2) + (lq_heard($m, $d)  ? max(0, (int)($m['d' . $d] ?? 0)) : 0); }
function lq_grade(?array $m, bool $connecting, int $rcRecent, string $nomatch = '', ?string $ownG = null, bool $jitOn = false): array {
    $g = 'g'; $why = [];
    $up = function (string $to, string $t) use (&$g, &$why) { $why[] = $t; if (lq_rank($to) > lq_rank($g)) $g = $to; };
    $c = lq_cause($ownG);
    if ($connecting) $up('r', 'the link is still connecting: there is no audio path yet.');
    $rt = function ($n) { return 'reconnected ' . $n . ($n === 1 ? ' time' : ' times') . ' within 30 seconds: the link dropped and came back, and audio was cut off each time. The node cannot say which side caused it.'; };
    if ($rcRecent >= 4) $up('o', $rt($rcRecent));
    if ($m === null) { if ($g === 'g') return ['n', [$nomatch !== '' ? 'no network numbers: ' . $nomatch : 'no network numbers for this link (not matched, or the jitter buffer is off)']]; return [$g, $why]; }
    $un = []; $nc = []; $fresh = lq_fresh($m);
    if ($m['rtt'] >= 0 && !$fresh) {
        $a = lq_oneway($m, 'l'); $b = lq_oneway($m, 'r'); $v = max($a, $b);
        $t = function ($l) use ($v, $a, $b, $m, $c) { return 'one-way delay about ' . $v . ' ms is over ' . $l . ' ms (estimate for ' . ($a === $b ? 'both directions' : ($a > $b ? 'what we receive' : 'what they receive')) . ': half the ' . $m['rtt'] . ' ms round trip plus the buffer): the audio sounds the same but arrives late, so people talk over each other. This number alone cannot say which side is slow.' . $c; };
        if ($v > LQ_DLY_O) $up('o', $t(LQ_DLY_O)); }
    foreach (['l' => ['we receive', 'packets from them are lost on the way here, so their audio has gaps or drop-outs.', 'what we receive'], 'r' => ['they report', 'packets we send are lost on the way to them, so our audio has gaps or drop-outs at their end.', 'what we send, from their report']] as $d => $q) {
        if (!lq_heard($m, $d)) { $un[] = $d; continue; }
        $v = $m['m' . $d] ?? null; $of = $d === 'l' ? 'the last 40 seconds or more of steady talk' : 'about the last ' . LQ_CNT_K . ',000 packets';
        if ($v === null) $nc[] = $d;
        elseif ($v >= LQ_LOSS_O) { $lim = $v >= LQ_LOSS_R ? LQ_LOSS_R : LQ_LOSS_O; $up($v >= LQ_LOSS_R ? 'r' : 'o', 'lost packets ' . $v . ' % is at or over ' . $lim . ' % (' . $q[0] . ', counted over ' . $of . '): ' . $q[1] . $c); }
        $j = $m['j' . $d];
        if (($j >= LQ_JIT_O || ($jitOn && $j >= LQ_JIT_X)) && ($m['a' . $d] ?? null) !== null && $m['a' . $d] <= LQ_OLD) $up('o', 'jitter (arrival spread) ' . $j . ' ms is ' . ($j >= LQ_JIT_O ? 'at or over ' . LQ_JIT_O . ' ms' : 'still shaky: it was over ' . LQ_JIT_O . ' ms and stays orange until it falls under ' . LQ_JIT_X . ' ms') . ' (' . $q[2] . '): the packets arrive so unevenly that some can come too late to be played, so the audio may break up or sound pixelated now and then, even when the loss still shows 0.' . $c); }
    if ($fresh && $g === 'g') return ['g', ['No reading yet, so it starts green: the link was just made and has not been checked. It is graded after a few readings, about a minute.']];
    if ($g === 'g' && $m['rtt'] < 0) return ['g', ['No reading yet, so it starts green: the round trip has not been measured, so this link has not been checked.']];
    if ($g === 'g' && $un) return ['g', [count($un) === 2 ? 'Good connection: it answers in good time. The audio is not graded yet, because none has gone either way since the link was made.'
        : 'Good connection: it answers in good time. The audio is graded in one direction so far; the other has had no audio yet.']];
    if ($g === 'g' && $nc) return ['g', ['Good connection: it answers in good time and the audio arrives evenly. Lost packets are ' . (count($nc) === 2 ? 'still being counted: that takes about 40 seconds of steady talk in the last 10 minutes.' : 'counted in one direction so far, and those are fine.')]];
    return [$g, $why];
}

$LQ = ['at' => 0, 'out' => ['t' => 0, 'ok' => false, 'own' => 'n', 'links' => (object)[]], 'st' => [], 'rc' => [], 'au' => [], 'ct' => [], 'fast' => 0, 'mk' => [0, false]];
// 1.7.34: how old are the loss and spread numbers? They stand still when nobody talks. For what we receive the node knows it (keyed now, or seconds since the last key-up); for the other
// end the numbers changing between two reads says so. Returns the line with al / ar = age in seconds (null = not known yet, the page was just opened)
// 1.9.8: percent of packets lost, counted here. $c = what is kept for one link; returns [we receive, they receive], null = not enough talk counted in the last 10 minutes.
// An IAX voice packet is 20 ms, so a stretch of T seconds of talk is T * 50 packets (the node's own packet number comes in whole thousands, too coarse).
function lq_count(?array &$c, array $m, array $L, float $now, bool $marks): array {
    if ($c === null || $c['ch'] !== $m['ch'] || $m['jl'] < 0) $c = ['ch' => $m['ch'], 'p' => null, 'l' => [], 'r' => []];
    // the numbers started again under the same (cut-off) line name: nothing from before counts, and this reading is the new starting point
    if ($c['p'] !== null && ($m['kl'] < $c['p']['kl'] || $m['xl'] < $c['p']['x'] - LQ_BACK)) { $c['p'] = null; $c['l'] = []; }
    if ($m['xr'] > 0x7fffff) $m['xr'] -= 0x1000000;   // late packets can take the lost number below zero; the other end sends it in 24 bits
    $k = !empty($L['k']); $uk = (int)($L['uk'] ?? -1); $p = $c['p'];
    if ($p !== null && $p['k'] && $k) {
        $t = $now - $p['at'];
        if ($t > 0 && $t <= 30 && ($uk < 0 || $uk > $t + 1)) $c['l'][] = [$t * 50, $m['xl'] - $p['x'], $now];   // keyed at both reads and not un-keyed in between
    }
    $c['p'] = ['k' => $k, 'x' => $m['xl'], 'kl' => $m['kl'], 'at' => $now];
    $c['l'] = array_values(array_filter($c['l'], function ($e) use ($now) { return $now - $e[2] < LQ_OLD; }));
    $n = array_sum(array_column($c['l'], 0));
    while ($c['l'] && $n - $c['l'][0][0] >= LQ_CNT_N) { $n -= $c['l'][0][0]; array_shift($c['l']); }
    $l = $n >= LQ_CNT_N ? round(100 * max(0, array_sum(array_column($c['l'], 1))) / $n, 1) : null;
    // the other end's report: their count of our audio; right only when this node marks the end of a transmission (app_rpt 3.4.1 and newer)
    $e = $c['r'] ? end($c['r']) : null;
    if (!$marks || ($e !== null && ($m['kr'] < $e[0] || $m['xr'] < $e[1] - LQ_BACK || $m['xr'] - $e[1] > 100000))) $c['r'] = [];
    if ($marks && ($e === null || !$c['r'] || $m['kr'] !== $e[0] || $m['xr'] !== $e[1])) $c['r'][] = [$m['kr'], $m['xr'], $now];
    while ($c['r'] && $now - $c['r'][0][2] >= LQ_OLD) array_shift($c['r']);
    $r = null;
    if ($c['r']) {
        $e = end($c['r']);
        while (count($c['r']) > 2 && $e[0] - $c['r'][1][0] >= LQ_CNT_K) array_shift($c['r']);
        $d = $e[0] - $c['r'][0][0]; if ($d >= LQ_CNT_K) $r = round(max(0, $e[1] - $c['r'][0][1]) / $d / 10, 1);
    }
    return [$l, $r];
}
// does this node mark the end of a transmission? app_rpt does since 3.4.1; without the mark the other end counts 10 lost packets at every un-key
function lq_marks(?array $r): bool {
    if (is_array($r)) foreach ($r as $l) if (preg_match('/app_rpt version: ([0-9]+\.[0-9]+\.[0-9]+)/', $l, $v)) return version_compare($v[1], '3.4.1', '>=');
    return false;
}
function lq_age(array &$au, array $m, array $L, int $now): array {
    foreach (['l', 'r'] as $d) {
        $cur = (string)($m['s' . $d] ?? ''); $a = $au[$d] ?? null;
        if ($a === null || ($a['ch'] ?? '') !== $m['ch']) $a = ['ch' => $m['ch'], 's' => $cur, 't' => $now, 'sure' => false];
        elseif ($a['s'] !== $cur) $a = ['s' => $cur, 't' => $now, 'sure' => true] + $a;
        $au[$d] = $a; $age = $now - $a['t']; $sure = $a['sure'];
        $lk = (int)($L['lk'] ?? -1);
        if ($d === 'l' && (!empty($L['k']) || $lk >= 0)) { $k = !empty($L['k']) ? 0 : $lk; if (!$sure || $k < $age) $age = $k; $sure = true; $m['kn'] = true; }
        $m['a' . $d] = $sure ? $age : null;
    }
    return $m;
}
// 1.7.28-rc1: the hold rule in one place (links and the own internet check): a new color must be read three times in a row before it is shown (the first reading is shown at once).
// 'sw' keeps the reasons of the reading that set the shown color, so a held color never shows an empty reason list.
// 1.7.34: loss, arrival spread and reconnects are already counted over many packets, so a worse color from them is shown at the first reading ($fact); one slow ping still needs 3 of 5
function lq_fact(string $raw, array $why): bool { foreach ($why as $t) if (preg_match('/^(lost packets|reconnected)/', $t) || ($raw === 'o' && preg_match('/^jitter \(arrival spread\) (\d+) ms/', $t, $jm) && (int)$jm[1] >= LQ_JIT_F)) return true; return false; }
function lq_jit_on(?array $s): bool { return $s !== null && ($s['shown'] ?? '') === 'o' && is_array($s['sw'] ?? null) && (bool)preg_grep('/^jitter \(arrival spread\)/', $s['sw']); }
function lq_hold(?array $s, string $raw, array $why, bool $fact = false): array {
    if ($s === null) return ['shown' => $raw, 'cand' => $raw, 'cnt' => 0, 'sw' => $why, 'hist' => [], 'ncnt' => 0];
    $s += ['hist' => [], 'ncnt' => 0];
    $sh = $s['shown'];
    // 1.7.30-rc1: a color that was red only because the link was still connecting, or only because no ping came back (the internet was down), clears at once when that is over
    if ($sh === 'r' && $raw !== 'r' && is_array($s['sw']) && $s['sw']) {
        $only = true; foreach ($s['sw'] as $t) if (strpos($t, 'the link is still connecting') !== 0 && strpos($t, 'no ping came back') !== 0) $only = false;
        if ($only) { $s['shown'] = $raw; $s['sw'] = $why; $s['hist'] = []; $s['ncnt'] = 0; return $s; }
    }
    // 1.9.8: a color that came only from lost packets follows the count at once (it is already counted over 40 seconds or more of talk), so the dot and the number in the box always agree
    if (lq_rank($sh) >= 2 && $raw !== 'n' && lq_rank($raw) < lq_rank($sh) && is_array($s['sw']) && $s['sw'] && !preg_grep('/^lost packets/', $s['sw'], PREG_GREP_INVERT)) return ['shown' => $raw, 'cand' => $raw, 'cnt' => 0, 'sw' => $why, 'hist' => [], 'ncnt' => 0];
    if ($raw === $sh) { $s['cand'] = $raw; $s['cnt'] = 0; $s['sw'] = $why; $s['ncnt'] = 0; $s['hist'][] = [$raw, $why]; $s['hist'] = array_slice($s['hist'], -5); if ($raw === 'n') $s['hist'] = []; return $s; }
    if ($fact && $raw !== 'n' && lq_rank($raw) > lq_rank($sh)) return ['shown' => $raw, 'cand' => $raw, 'cnt' => 0, 'sw' => $why, 'hist' => [], 'ncnt' => 0];
    // gray (no data): leaving it takes three real readings in a row (the worst of them is shown); going to gray takes three gray readings in a row
    if ($sh === 'n') {
        $s['hist'][] = [$raw, $why]; $s['hist'] = array_slice($s['hist'], -3); $s['ncnt'] = 0;
        if (count($s['hist']) >= LQ_HOLD) { $pick = $s['hist'][0]; foreach ($s['hist'] as $r) if (lq_rank($r[0]) > lq_rank($pick[0])) $pick = $r; $s['shown'] = $pick[0]; $s['sw'] = $pick[1]; $s['hist'] = []; }
        return $s;
    }
    if ($raw === 'n') {
        // a gray reading is neutral for the colors (it neither confirms nor clears one); three in a row make the dot gray
        $s['ncnt']++; $s['cand'] = 'n'; $s['cnt'] = $s['ncnt'];
        if ($s['ncnt'] >= LQ_HOLD) { $s['shown'] = 'n'; $s['sw'] = $why; $s['hist'] = []; $s['ncnt'] = 0; }
        return $s;
    }
    $s['ncnt'] = 0; $s['hist'][] = [$raw, $why]; $s['hist'] = array_slice($s['hist'], -5); $s['cand'] = $raw;
    $rk = lq_rank($sh);
    // worse: at least 3 of the last 5 real readings are worse than the shown color (the mildest of those is shown); a single blip or two never changes it
    $worse = []; foreach ($s['hist'] as $r) if (lq_rank($r[0]) > $rk) $worse[] = $r;
    if (count($worse) >= LQ_HOLD) {
        $pick = $worse[0]; foreach ($worse as $r) if (lq_rank($r[0]) < lq_rank($pick[0])) $pick = $r;
        $s['shown'] = $pick[0]; $s['sw'] = $pick[1]; $s['hist'] = []; $s['cnt'] = 0; return $s;
    }
    // better: the last 3 real readings in a row are all better than the shown color (the worst of them is shown)
    $last = array_slice($s['hist'], -LQ_HOLD);
    if (count($last) >= LQ_HOLD) {
        $allb = true; foreach ($last as $r) if (lq_rank($r[0]) >= $rk) $allb = false;
        if ($allb) { $pick = $last[0]; foreach ($last as $r) if (lq_rank($r[0]) > lq_rank($pick[0])) $pick = $r; $s['shown'] = $pick[0]; $s['sw'] = $pick[1]; $s['hist'] = []; $s['cnt'] = 0; return $s; }
    }
    $s['cnt'] = count($worse);
    return $s;
}
// the reasons to show with the shown color: the current reading's when it agrees, else those of the reading that set the color
function lq_shown_why(array $s, string $raw, array $why): array { return $raw === $s['shown'] ? $why : (is_array($s['sw'] ?? null) ? $s['sw'] : []); }
function lq_update($fp, array $links, ?string $ownG = null): array {
    global $LQ;
    $now = time();
    $ls = [];
    foreach ($links as $L) $ls[(string)$L['n']] = $L;
    if (!$ls) { $LQ['st'] = []; $LQ['rc'] = []; $LQ['au'] = []; $LQ['ct'] = []; $LQ['out'] = ['t' => $now, 'ok' => true, 'own' => 'n', 'links' => (object)[]]; return $LQ['out']; }
    if ($now - $LQ['at'] < LQ_EVERY) {
        // 1.9.8: while a link is talking (or was at the last look) the lost packets are counted every 3 seconds, so short transmissions count too
        $talk = false; foreach ($ls as $n => $L) if (isset($LQ['ct'][$n]) && (!empty($L['k']) || !empty($LQ['ct'][$n]['p']['k']))) $talk = true;
        if ($talk && $now - $LQ['fast'] >= LQ_FAST && ($rows = lq_netstats($fp)) !== null) {
            $LQ['fast'] = $now; $by = []; foreach ($rows as $row) $by[$row['ch']][] = $row;
            foreach ($ls as $n => $L) { $ch = $LQ['ct'][$n]['ch'] ?? null; if ($ch !== null && count($by[$ch] ?? []) === 1) lq_count($LQ['ct'][$n], $by[$ch][0], $L, microtime(true), $LQ['mk'][1]); }
        }
        return $LQ['out'];
    }
    $reset = $LQ['at'] > 0 && $now - $LQ['at'] > 3 * LQ_EVERY + 5;   // 1.7.30-rc1: the page was closed for a while (3 missed rounds): start from fresh readings (no old color); the reconnect history is kept, only the counter jump during the gap is not counted as new
    if ($reset) $LQ['st'] = [];
    $LQ['at'] = $now; $LQ['fast'] = $now;
    if ($now - $LQ['mk'][0] >= 600) { $mv = ami_req($fp, ['Action: Command', 'Command: rpt show version']); $LQ['mk'] = [$now, lq_marks($mv === false ? null : $mv)]; }
    $rows = lq_netstats($fp);
    $ok = $rows !== null;
    if (!$ok) $LQ['at'] = $now - LQ_EVERY + 5;   // 1.7.28-rc1: no answer (for example right after a start): ask again in 5 seconds, not a full round
    if ($ok) lq_ident($fp, $ls, $rows);   // 1.7.33
    $mwhy = []; $match = $ok ? lq_match($ls, $rows, $mwhy) : [];
    $out = [];
    foreach ($ls as $n => $L) {
        // reconnects seen going up in the last 30 minutes (the counter itself counts since the link was made)
        $rc = isset($L['rc']) ? (int)$L['rc'] : null;
        $h = $LQ['rc'][$n] ?? ['last' => $rc, 'ts' => []];
        if ($reset) $h['last'] = $rc;
        if ($rc !== null && $h['last'] !== null && $rc > $h['last']) for ($i = $h['last']; $i < $rc && $i < $h['last'] + 20; $i++) $h['ts'][] = $now;
        if ($rc !== null && $h['last'] !== null && $rc < $h['last']) $h['ts'] = [];
        $h['last'] = $rc;
        $h['ts'] = array_values(array_filter($h['ts'], function ($t) use ($now) { return $now - $t < LQ_RC_WIN; }));
        $LQ['rc'][$n] = $h;
        $m = $match[$n] ?? null;
        if ($m !== null) { if (!isset($LQ['au'][$n])) $LQ['au'][$n] = []; $m = lq_age($LQ['au'][$n], $m, $L, $now);
            if (!isset($LQ['ct'][$n])) $LQ['ct'][$n] = null; [$m['ml'], $m['mr']] = lq_count($LQ['ct'][$n], $m, $L, microtime(true), $LQ['mk'][1]); }   // 1.9.8
        [$raw, $why] = $ok ? lq_grade($m, !empty($L['c']), lq_burst($h['ts']), (string)($mwhy[$n] ?? ''), $ownG, lq_jit_on($LQ['st'][$n] ?? null)) : ['n', ['the node did not answer the network-numbers command (it may still be starting); trying again in a few seconds']];
        $s = lq_hold($LQ['st'][$n] ?? null, $raw, $why, lq_fact($raw, $why));
        $LQ['st'][$n] = $s;
        $o = ['g' => $s['shown'], 'why' => lq_shown_why($s, $raw, $why), 'now' => $raw, 'nw' => ($raw === $s['shown'] ? [] : $why), 'rc' => $rc, 'rcr' => count($h['ts']), 'dir' => (string)($L['dir'] ?? ''), 'el' => (string)($L['el'] ?? '')];
        if ($m !== null) $o += ['fresh' => lq_fresh($m), 'rtt' => lq_fresh($m) ? -1 : $m['rtt'], 'jl' => $m['jl'], 'jr' => $m['jr'], 'll' => $m['ll'], 'lr' => $m['lr'], 'kl' => $m['kl'], 'kr' => $m['kr'],
            'wl' => lq_fresh($m) || $m['rtt'] < 0 ? -1 : lq_oneway($m, 'l'), 'wr' => lq_fresh($m) || $m['rtt'] < 0 ? -1 : lq_oneway($m, 'r'), 'hl' => lq_heard($m, 'l'), 'hr' => lq_heard($m, 'r'), 'al' => $m['al'], 'ar' => $m['ar'], 'ml' => $m['ml'], 'mr' => $m['mr']];   // 1.7.34
        $out[$n] = $o;
    }
    foreach (array_keys($LQ['st']) as $n) if (!isset($ls[$n])) { unset($LQ['st'][$n]); unset($LQ['rc'][$n]); unset($LQ['au'][$n]); unset($LQ['ct'][$n]); }
    $own = 'n';
    foreach ($out as $o) if (lq_rank($o['g']) > lq_rank($own)) $own = $o['g'];
    $LQ['out'] = ['t' => $now, 'ok' => $ok, 'own' => $own, 'links' => $out];
    return $LQ['out'];
}


// ---------- 1.7.27-rc3: the node's own internet check (the dot beside the node's own number) ----------
// Every 15 seconds, only while a panel is open: 4 pings (0.3 s apart, about 1 second) to a public resolver (1.1.1.1, or 8.8.8.8 after a round with no answer at all),
// started in the background and read on later rounds, so the panel is never held up. Round trip (average / worst), spread (the ping program's own "mdev") and lost pings
// (counted over the last 5 rounds = 20 pings) are graded with their own limits (NET_* below); like the links, a new color is shown after 3 equal readings.
// The numbers are a PROPOSAL: not proven against real audio. Also the whole node's network traffic from /proc/net/dev (main interface, the route to the internet): all
// programs on the node, not only AllStar. No ping program, no permission or no internet: "not measured", never an error.
const NET_EVERY = 15;
const NET_RTT_O = 800;   // 1.7.34: ping round trip ms: over = shaky (400 ms one way, the same limit as the links). 
const NET_JIT_O = 30;   // 1.7.34: spread of the pings (standard deviation) ms: over = shaky. 30 goes with an arrival spread of about 100 ms in the test with Asterisk's buffer code (see LQ_JIT_O)
const NET_TARGETS = ['1.1.1.1', '8.8.8.8'];
const NET_WIN = 5;
const NET_FLAP_N = 10;   // 1.7.30-rc2: rounds kept to spot an on/off outage
const NET_LOSS_O = 5; const NET_LOSS_R = 15;   // 1.7.30-rc1: lost pings counted over at least 20: ONE lost ping (5 %) is ignored, 2 or 3 lost = orange, 4 or more = red (the links keep their own 1 / 5 % limits)
$NET = ['p' => null, 'pipe' => null, 'start' => 0, 'at' => 0, 'ti' => 0, 'buf' => '', 'win' => [], 'dead' => [], 'res' => null, 'why' => 'waiting for the first reading', 'st' => null, 'smp' => [], 'tat' => 0, 'tr' => null, 'ifc' => ''];
function net_iface(): string {
    $best = ''; $bm = PHP_INT_MAX;
    foreach (@file('/proc/net/route', FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: [] as $i => $l) {
        if ($i === 0) continue;
        $f = preg_split('/\s+/', trim($l));
        if (count($f) >= 7 && $f[1] === '00000000' && ctype_digit($f[6]) && (int)$f[6] < $bm && preg_match('/^[A-Za-z0-9_.@-]{1,20}$/', $f[0])) { $best = $f[0]; $bm = (int)$f[6]; }
    }
    return $best;
}
function net_bytes(string $ifc): ?array {
    foreach (@file('/proc/net/dev', FILE_IGNORE_NEW_LINES) ?: [] as $l) {
        $l = trim($l);
        if (strpos($l, $ifc . ':') !== 0) continue;
        $f = preg_split('/\s+/', trim(substr($l, strlen($ifc) + 1)));
        if (count($f) >= 9 && ctype_digit($f[0]) && ctype_digit($f[8])) return [(float)$f[0], (float)$f[8]];
    }
    return null;
}
function net_traffic(): void {
    global $NET;
    $now = microtime(true);
    if ($now - $NET['tat'] < 3) return;
    $NET['tat'] = $now;
    $ifc = net_iface(); $b = $ifc !== '' ? net_bytes($ifc) : null;
    if ($b === null) { $NET['tr'] = null; $NET['smp'] = []; return; }
    if ($ifc !== $NET['ifc']) { $NET['smp'] = []; $NET['ifc'] = $ifc; }
    $NET['smp'][] = [$now, $b[0], $b[1]];
    while (count($NET['smp']) > 6) array_shift($NET['smp']);
    $o = $NET['smp'][0]; $dt = $now - $o[0];
    if ($dt >= 3 && $b[0] >= $o[1] && $b[1] >= $o[2]) $NET['tr'] = ['if' => $ifc, 'in' => ($b[0] - $o[1]) / $dt, 'out' => ($b[1] - $o[2]) / $dt];
    elseif ($dt >= 3) { $NET['smp'] = [[$now, $b[0], $b[1]]]; $NET['tr'] = null; }   // a counter went back (interface reset): start again
}
function net_ping_start(): void {
    global $NET;
    $t = NET_TARGETS[$NET['ti'] % count(NET_TARGETS)];
    $p = @proc_open('export LC_ALL=C; o=$(timeout -k 1 11 ping -n -q -c 4 -i 0.3 -W 2 -w 8 ' . escapeshellarg($t) . ' 2>&1); echo "$o"; case "$o" in *" 0 received"*|*nreachable*|*"is down"*) timeout 3 bash -c "exec 3<>/dev/tcp/' . $t . '/443" >/dev/null 2>&1 && echo tcp-ok || echo tcp-fail;; esac', [1 => ['pipe', 'w'], 2 => ['file', '/dev/null', 'w']], $pipes);
    if (!is_resource($p)) { $NET['res'] = null; $NET['why'] = 'the ping program could not be started'; return; }
    stream_set_blocking($pipes[1], false);
    $NET['p'] = $p; $NET['pipe'] = $pipes[1]; $NET['start'] = time(); $NET['buf'] = ''; $NET['tgt'] = $t;
}
// 1.7.30-rc2: an on/off outage (nothing came back in at least 3 of the last 10 rounds, in at least 2 separate stretches) is not hidden by leaving dead rounds out of the loss window; returns the number of dead rounds or 0
function net_flap(array $dead): int { $n = 0; $runs = 0; $prev = 0; foreach ($dead as $d) { if ($d) { $n++; if (!$prev) $runs++; } $prev = $d; } return ($n >= 3 && $runs >= 2) ? $n : 0; }
function net_loss(array $win): array { $ts = 0; $tr = 0; foreach ($win as $w) { if ($w[1] === 0) continue; $ts += $w[0]; $tr += $w[1]; } return [round(100 * ($ts - $tr) / max($ts, 20), 1), max($ts, 20)]; }
// 1.7.30-rc1: the grading of one ping round (pure, so it can be replayed in a test): [raw color, reasons]
function net_reasons(array $res, int $recv, bool $blocked, int $flap = 0): array {
    $why = []; $raw = 'g';
    $up = function ($c, $t) use (&$raw, &$why) { $why[] = $t; if (lq_rank($c) > lq_rank($raw)) $raw = $c; };
    if ($blocked) { $raw = 'n'; $why[] = 'pings are blocked on this network (the internet itself answers on port 443), so the round trip and lost pings cannot be measured here; the own dot stays gray'; }
    elseif ($recv === 0) $up('r', 'no ping came back in this round: this node could not reach the internet test server (the internet looks down), so audio to every link may fail. Likely this node\'s connection, its router or its provider.');
    if ($blocked) return [$raw, $why];
    if ($flap > 0 && $recv > 0) $up('r', 'the internet dropped out completely in ' . $flap . ' of the last ' . NET_FLAP_N . ' rounds (nothing came back from the test server, then it came back again): this node\'s connection keeps cutting out, so audio to every link may fail now and then. Likely this node\'s connection, its router or its provider.');
    $nl = function ($lim) use ($res) { return 'lost pings ' . $res['loss'] . ' % is over ' . $lim . ' % (pings from this node to the internet): packets are lost between this node and the internet, so audio on every link may have gaps. Likely this node\'s connection, its router or its provider.'; }; 
    if ($res['loss'] > NET_LOSS_R) $up('r', $nl(NET_LOSS_R)); elseif ($res['loss'] > NET_LOSS_O) $up('o', $nl(NET_LOSS_O));
    if (isset($res['avg'])) {
        $nr = function ($lim) use ($res) { return 'round trip ' . $res['avg'] . ' ms is over ' . $lim . ' ms (pings from this node to the internet): this node\'s connection is slow to answer, so audio on every link arrives late and people talk over each other. Likely this node\'s connection or its provider.'; }; 
        if ($res['avg'] > NET_RTT_O) $up('o', $nr(NET_RTT_O));
        $nj = function ($lim) use ($res) { return 'spread ' . $res['jit'] . ' ms is over ' . $lim . ' ms (how unevenly the pings came back): this node\'s connection delivers packets unevenly, so audio on every link may be choppy. Likely this node\'s connection, Wi-Fi or provider.'; }; 
        if ($res['jit'] > NET_JIT_O) $up('o', $nj(NET_JIT_O));
    }
    return [$raw, $why];
}
function net_ping_poll(): void {
    global $NET;
    if (!$NET['p']) return;
    $r = @stream_get_contents($NET['pipe']); if (is_string($r)) $NET['buf'] .= substr($r, 0, 4000);
    $st = @proc_get_status($NET['p']);
    $over = time() - $NET['start'] > 14;
    if (is_array($st) && !empty($st['running']) && !$over) return;
    if ($over && is_array($st) && !empty($st['running'])) @proc_terminate($NET['p']);
    $r = @stream_get_contents($NET['pipe']); if (is_string($r)) $NET['buf'] .= substr($r, 0, 4000);
    @fclose($NET['pipe']); @proc_close($NET['p']); $NET['p'] = null; $NET['pipe'] = null;
    $b = $NET['buf'];
    if (preg_match('/(\d+) packets transmitted, (\d+) (?:packets )?received/', $b, $m)) { $sent = (int)$m[1]; $recv = (int)$m[2]; }
    elseif (preg_match('/unreachable|network is down|no route to host|temporary failure|name or service not known/i', $b)) { $sent = 4; $recv = 0; }   // 1.7.29-rc1: the internet is down: ping prints an error and no statistics; that is a RED reading, not "not measured"
    else { $NET['res'] = null; $NET['why'] = 'no answer from the ping program (not installed, or not allowed to run)'; $NET['ti']++; return; }
    $res = ['sent' => $sent, 'recv' => $recv, 'tgt' => $NET['tgt']];
    if (preg_match('/= ([\d.]+)\/([\d.]+)\/([\d.]+)\/([\d.]+)/', $b, $q)) $res += ['min' => (float)$q[1], 'avg' => (float)$q[2], 'max' => (float)$q[3], 'jit' => (float)$q[4]];
    $blocked = $recv === 0 && strpos($b, 'tcp-ok') !== false;   // 1.7.30-rc1: no ping came back but a plain TCP connection to the same server on port 443 works: pings are blocked on this network, the internet is not down
    if ($recv === 0 && !$blocked) $NET['ti']++;   // nothing came back: the other public resolver is tried next time
    // 1.7.30-rc1: a round where nothing came back (an outage) is graded on its own (red while it lasts) and is not kept in the loss window, so a one-second drop is not remembered for 5 rounds; the loss is counted over at least 20 pings, so a fresh window after a reopen cannot turn one lost ping into 25 %
    $NET['win'][] = [$sent, $recv]; while (count($NET['win']) > NET_WIN) array_shift($NET['win']);
    [$res['loss'], $res['wn']] = net_loss($NET['win']);
    if (!$blocked) { $NET['dead'][] = $recv === 0 ? 1 : 0; while (count($NET['dead']) > NET_FLAP_N) array_shift($NET['dead']); } else $NET['dead'] = [];
    [$raw, $why] = net_reasons($res, $recv, $blocked, net_flap($NET['dead']));
    $s = $NET['st'];
    $s = lq_hold($s, $raw, $why);
    $NET['st'] = $s; $res['g'] = $s['shown']; $res['why'] = lq_shown_why($s, $raw, $why); $res['now'] = $raw; $res['nw'] = ($raw === $s['shown'] ? [] : $why); $res['t'] = time();
    $NET['res'] = $res;
}
function net_update(): array {
    global $NET;
    net_traffic();
    if ($NET['at'] > 0 && time() - $NET['at'] > 45) {   // 1.7.30-rc2: also when a ping was left unread when the page closed: drop it, its answer is old
        if ($NET['p']) { @proc_terminate($NET['p']); @fclose($NET['pipe']); @proc_close($NET['p']); $NET['p'] = null; $NET['pipe'] = null; $NET['buf'] = ''; }
        $NET['win'] = []; $NET['dead'] = []; $NET['st'] = null; $NET['res'] = null;
    }   // 1.7.30-rc1: no page for 3 rounds: forget the old ping window and color
    net_ping_poll();
    if (!$NET['p'] && time() - $NET['at'] >= NET_EVERY) { $NET['at'] = time(); net_ping_start(); }
    $o = ['ok' => false, 'g' => 'n', 'why' => $NET['why']];
    if (is_array($NET['res']) && time() - $NET['res']['t'] < 60) $o = ['ok' => true] + $NET['res'];
    elseif (is_array($NET['res'])) $o['why'] = 'the last ping reading is more than a minute old';
    if ($NET['tr']) $o['tr'] = $NET['tr'];
    return $o;
}

$fp = null; $last = 0; $used = 0; $errAt = 0; $elAt = 0; $elM = 0; $elmAt = 0;
while (true) {
    $t0 = microtime(true);
    clearstatcache();
    $q = take_cmds($RUN);
    if ($q) {
        if (!full_on($SETDB)) { echo "button press ignored: the switch is not on Full control\n"; $q = []; }
        elseif (!$fp) {
            $c = mgr_cfg($MGR);
            if (!isset($c['err'])) [$fp, $e] = ami_open($c);
            if (!$fp) { echo "button press not run: no Asterisk Manager connection\n"; $q = []; }
        }
        foreach ($q as $o) {
            $cl = cmd_line($o);
            if ($cl === null) { echo "button press ignored: not valid\n"; continue; }
            echo "button press: $cl\n";
            $used = time();
            if (ami_req($fp, ['Action: Command', 'Command: ' . $cl]) === false) { @fclose($fp); $fp = null; echo "  no answer from Asterisk\n"; break; }
            // Asterisk is restarting: this manager connection ends; a new one is made when Asterisk is back (any other press sent in the same instant is dropped)
            if ($cl === 'core restart now') { @fclose($fp); $fp = null; $last = time(); break; }
        }
    }
    $v = @filemtime($RUN . '/viewed');
    if ($v === false || time() - $v > 30) {
        // no panel open: nothing is asked; the manager connection is closed after 5 idle minutes
        if ($fp && time() - $used > 300) { @fwrite($fp, "Action: Logoff\r\n\r\n"); @fclose($fp); $fp = null; }
        usleep(500000);
        continue;
    }
    if (!$fp) {
        if (time() - $last < 3) { usleep(300000); continue; }
        $last = time();
        $c = mgr_cfg($MGR);
        if (isset($c['err'])) { put_status($RUN, ['t' => time(), 'node' => NODE, 'err' => $c['err']]); continue; }
        [$fp, $e] = ami_open($c);
        if (!$fp) { put_status($RUN, ['t' => time(), 'node' => NODE, 'err' => $e]); continue; }
    }
    $used = time();
    $x = ami_req($fp, ['Action: RptStatus', 'Command: XStat', 'Node: ' . NODE]);
    $s = ($x !== false) ? ami_req($fp, ['Action: RptStatus', 'Command: SawStat', 'Node: ' . NODE]) : false;
    if ($x === false || $s === false) {
        @fclose($fp); $fp = null;
        put_status($RUN, ['t' => time(), 'node' => NODE, 'err' => 'Lost the connection to the Asterisk Manager (Asterisk may be restarting)']);
        continue;
    }
    if (in_array('Response: Error', $x, true)) {
        $msg = 'Asterisk did not give the status of node ' . NODE;
        foreach ($x as $l) if (strpos($l, 'Message: ') === 0) $msg .= ': ' . substr($l, 9);
        put_status($RUN, ['t' => time(), 'node' => NODE, 'err' => $msg]);
    } else {
        $so = status($fp, $x, $s, astdb($DBS));
        // 1.7.28-rc1: the node's own internet check is read first, so a link's reasons can say whether the problem is likely here or at the far end
        $nt = null; $ownG = null;
        try { $nt = net_update(); if (!empty($nt['ok'])) $ownG = (string)$nt['g']; } catch (Throwable $e) {}
        try { $so['lq'] = lq_update($fp, $so['links'], $ownG); } catch (Throwable $e) { $so['lq'] = null; }   // 1.7.27: the dots can never stop the panel service
        try {
            // 1.7.28-rc1: the dot beside the node's own number shows ONLY the node's own internet result (gray when it is not measured); the worst link is kept as 'worst' for the popup text only
            if (is_array($so['lq'])) { $so['lq']['net'] = $nt; $so['lq']['worst'] = (string)($so['lq']['own'] ?? 'n'); $so['lq']['own'] = !empty($nt['ok']) ? (string)$nt['g'] : 'n'; }
        } catch (Throwable $e) {}
        put_status($RUN, $so);
        // EchoLink favorites: looked up again every minute, or at once when the list changed
        $fm = (int)@filemtime($FAVS);
        if ($fp && (time() - $elAt >= 60 || $fm !== $elM)) { $elAt = time(); $elM = $fm; put_el_favs($fp, $RUN, $FAVS); }
        // 1.9.0-test: does this node have EchoLink? (asked of Asterisk now and then: a node without the module answers "No such command"); the page uses it to decide whether EchoLink stations can be put in the Node# box
        if ($fp && time() - $elmAt >= 600) { $elmAt = time(); try { $er = ami_req($fp, ['Action: Command', 'Command: echolink dbget nodename 0']); if ($er !== false) { $eo = '1'; foreach ($er as $l) if (stripos($l, 'No such command') !== false || stripos($l, 'Unknown command') !== false) $eo = '0'; @(is_link($RUN . '/elmod.txt') && @unlink($RUN . '/elmod.txt')); @file_put_contents($RUN . '/elmod.txt', $eo); @chmod($RUN . '/elmod.txt', 0644); } } catch (Throwable $e) {} }
    }
    // 1.7.1: the half-second wait is cut into tenths, and ends as soon as a button press is waiting (it is then run at once, not up to half a second later)
    $w = 500000 - (int)((microtime(true) - $t0) * 1000000);
    while ($w > 0) { usleep(min($w, 100000)); $w -= 100000; if ($w > 0 && glob($RUN . '/cmd-*.json')) break; }
}
CL_EOF_FB_AMI
}

emit_unit_fb() { cat <<'CL_EOF_UNIT7'
# connect-lookup-installer-v1
[Unit]
Description=StumpyWare built-in panel (node status for the panel; used only where the connect app is not installed)
After=asterisk.service

[Service]
User=asterisk
# the status folder in RAM: written by this service (asterisk), read by the web server (www-data), which also leaves a "panel is open" mark there
ExecStartPre=+/usr/bin/install -d -m 2770 -o asterisk -g www-data /run/connect-lookup-panel
ExecStart=/usr/bin/php /etc/asterisk/custom/panel-ami.php
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
CL_EOF_UNIT7
}

# ----------------------------------------------------------------------
#  Optional right-hand panel (the node's own connect / favorites page, shown beside StumpyWare)
# ----------------------------------------------------------------------
# Finds the web app on this node that provides it, by what it contains (not by name). Prints its web path, e.g. /something/
find_panel_app() {
  local r
  r=$(as_user www-data "" find_panel_app_w) || return 1
  r=$(printf '%s\n' "$r" | grep -m1 -x '/[A-Za-z0-9._-]*/') || return 1   # only a plain folder name counts
  printf '%s\n' "$r"
}
find_panel_app_w() {
  local d
  for d in /var/www/html/*/; do
    d=${d%/}
    [ "$d" = "$WEB" ] && continue
    case "$(basename "$d")" in *bak*|*.old|*-old|*_old|*.orig|*backup*|*~) continue ;; esac   # a backup copy of the app is not the app
    if [ -f "$d/api/index.php" ] && [ -f "$d/js/main.js" ] && [ -f "$d/include/viewUtils.php" ] \
       && grep -q 'getCpuTemp' "$d/api/index.php" 2>/dev/null; then
      printf '/%s/\n' "$(basename "$d")"
      return 0
    fi
  done
  return 1
}

# The app's own sample list: the file it ships (favorites-Sample.ini) with its long [general] list, never edited
# (the app leaves a before-edit copy beside the file the first time anyone edits the list through it).
is_untouched_sample() { as_user www-data "" is_untouched_sample_w "$@"; }
is_untouched_sample_w() {
  local f=$1 d
  d=$(dirname "$f")
  [ "$(basename "$f")" = "favorites-Sample.ini" ] || return 1
  grep -q '=== SELECT ===' "$f" 2>/dev/null || return 1
  [ "$(grep -c '^[[:space:]]*label\[\]' "$f" 2>/dev/null)" -ge 20 ] || return 1
  [ "$(grep -c '^\[' "$f")" = 1 ] && grep -q '^\[general\]' "$f" || return 1
  ls "$d"/favorites*before-edit* >/dev/null 2>&1 && return 1
  return 0
}

# Default favorites: added once, only when the node has none yet (the app's own untouched sample list does not count as favorites,
# and that sample file is never touched: the defaults go into favorites.ini, which the app shows first). After that they belong to the person: anything they change or delete is never put back (a marker file remembers that this was done).
seed_favorites() {
  local d=$1 mk="$WEB/.favorites-seeded" mk2="$CARDDIR/.favorites-seeded" mk3="$LOGDIR/.favorites-seeded"
  # the second marker is in the folder on the SD card, which an uninstall keeps, so a later reinstall never puts the defaults back either
  # (earlier versions kept it in the log folder, mk3, which is still honoured; that folder can be a RAM disk that a reboot empties)
  if [ -e "$mk" ] || [ -e "$mk2" ] || [ -e "$mk3" ]; then mark_file "$mk"; mark_file "$mk2"; note "default favorites: handled by an earlier install - left alone"; return 0; fi
  # 1.9.9: the folder $d is one the web user can write (the panel's own folder, or the app's): every read and write there is done as that user
  # the markers are written only when the step really ran (else it is tried again on the next install)
  as_user www-data "" seed_favorites_w "$d" || { note "default favorites: could not be added now - tried again on the next install"; return 0; }
  mark_file "$mk"; mark_file "$mk2"
}
seed_favorites_w() {
  local d=$1 f c n=0 empty="" new
  for f in "$d"/favorites*.ini; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue   # a link is neither read nor counted
    if is_untouched_sample "$f"; then continue; fi
    c=$(grep -c '^[[:space:]]*label\[\]' "$f" 2>/dev/null || true)
    n=$(( n + ${c:-0} ))
    [ "${c:-0}" = 0 ] && [ -z "$empty" ] && empty=$f
  done
  if [ "$n" -gt 0 ]; then
    note "default favorites: this node already has favorites - left alone"
  elif [ -n "$empty" ]; then
    if [ -L "$empty" ]; then
      note "default favorites: $empty is a link - left alone"
    elif [ "$(grep -c '^\[' "$empty")" = 1 ] && grep -q '^\[general\]' "$empty"; then
      if emit_fav_entries >> "$empty"; then note "default favorites added to $empty"; else note "default favorites: $empty cannot be written by the web user - left alone"; return 1; fi
    else
      note "default favorites: $empty has an unusual layout - left alone"
    fi
  elif [ ! -e "$d/favorites.ini" ] && [ ! -L "$d/favorites.ini" ]; then
    new="$d/favorites.ini"
    { printf '; Default favorites from the StumpyWare installer. Change or delete them freely - they are not put back.\n'
      printf '; The %%node%% template is replaced with your node number at run time.\n;\n[general]\n;\n'
      emit_fav_entries; } > "$new" && chmod 664 "$new" && note "default favorites written to $new" || return 1
  fi
  for f in "$d"/favorites.ini; do [ -f "$f" ] && [ ! -L "$f" ] && chmod 664 "$f" 2>/dev/null; done
  return 0
}

# The panel's connect / disconnect / monitor / favorites controls only work when the app lets visitors use them.
# The first time the switch is set up on a node (no panel-access.php yet), this sets the app's visitor level to READ-ONLY, so the panel
# only looks until the node owner turns Full control on with the switch password. Later installs and updates never touch the level again.
# The row number and the level are read from the app's own code; the app's settings file is found by what it contains and is written
# as the user who owns it (so the app can keep using it). Nothing else in that file is changed.
PA_DB=""; PA_ID=""; PA_FULL=""; PA_RO=""
# Reads what the visitor level needs from the app's own code and settings file: PA_ID (the settings row), PA_FULL and PA_RO (the
# "full" and "read only" levels) and PA_DB (the settings file). Returns 1 if the row, the full level or the file is missing
# (PA_RO may still be empty: the Full control / Read-only switch needs it, plain full access does not).
panel_access_info() { as_user www-data "PA_DB PA_ID PA_FULL PA_RO" panel_access_info_w "$@"; }
panel_access_info_w() {
  local d=$1 f
  PA_DB=""
  PA_ID=$(sed -n "s/^define('publicPermission', *\([0-9][0-9]*\)).*/\1/p" "$d/include/CfgModel.php" 2>/dev/null | head -n1)
  PA_FULL=$(sed -n "s/^define('PERMISSION_FULL', *\([0-9][0-9]*\)).*/\1/p" "$d/include/UserModel.php" 2>/dev/null | head -n1)
  PA_RO=$(sed -n "s/^define('PERMISSION_READ_ONLY', *\([0-9][0-9]*\)).*/\1/p" "$d/include/UserModel.php" 2>/dev/null | head -n1)
  [ -n "$PA_ID" ] && [ -n "$PA_FULL" ] || return 1
  # the app keeps its settings in a folder under /etc, in a file named after its web folder: /etc/<the app's own folder>/<web folder name>.db
  for f in /etc/*/"$(basename "$d").db"; do
    case "$(basename "$(dirname "$f")")" in *bak*|*backup*|*.old|*-old|*_old|*orig*|*copy*|*before*|*save*|*tmp*|*~) continue ;; esac   # never a backup copy of that folder
    if [ -f "$f" ] && grep -aq 'CREATE TABLE cfg' "$f" 2>/dev/null && grep -aq 'CREATE TABLE user' "$f" 2>/dev/null; then PA_DB=$f; return 0; fi
  done
  # otherwise look only in the app's web folder for a settings file, by what it contains, never a backup copy
  # (other programs' databases elsewhere in /etc and /var/lib are never searched, so they can never be written to)
  for f in "$d"/*.db; do
    [ -f "$f" ] || continue
    case "$(basename "$f")" in *bak*|*backup*|*old*|*orig*|*copy*|*before*|*save*|*tmp*|*~) continue ;; esac
    if grep -aq 'CREATE TABLE cfg' "$f" 2>/dev/null && grep -aq 'CREATE TABLE user' "$f" 2>/dev/null; then PA_DB=$f; break; fi
  done
  [ -n "$PA_DB" ]
}

# app_level_write DB ROW LEVEL : writes the app's visitor level as the user who owns its settings file; prints set, same or error
app_level_write() {
  local db=$1 id=$2 full=$3 owner
  [ -L "$db" ] && { echo error; return 0; }   # 1.9.9: a link is never followed
  owner=$(stat -c %U "$db" 2>/dev/null)
  # 1.9.9: a root-owned settings file inside a folder others can write is not opened as root (a link could be swapped in); a root-only folder is fine
  if [ "$owner" = root ]; then
    local dd dm; dd=$(dirname "$db"); dm=$(stat -c %a "$dd" 2>/dev/null)
    if [ "$(stat -c %U "$dd" 2>/dev/null)" != root ] || [ $(( 8#${dm:-777} & 8#022 )) != 0 ]; then echo error; return 0; fi
  fi
  local code='try { $p = new PDO("sqlite:" . $argv[1]); $p->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION); $p->exec("PRAGMA busy_timeout=5000");
    $s = $p->prepare("select val from cfg where cfg_id = ?"); $s->execute([(int)$argv[2]]); $cur = $s->fetchColumn();
    if ($cur !== false && (string)$cur === (string)(int)$argv[3]) { echo "same"; exit(0); }
    $u = $p->prepare("insert or replace into cfg (cfg_id, val, updated) values (?, ?, ?)"); $u->execute([(int)$argv[2], (string)(int)$argv[3], time()]); echo "set";
  } catch (Throwable $e) { echo "error"; exit(1); }'
  if [ -n "$owner" ] && [ "$owner" != "$(id -un)" ] && command -v runuser >/dev/null 2>&1; then
    runuser -u "$owner" -- php -r "$code" "$db" "$id" "$full" 2>/dev/null
  else
    php -r "$code" "$db" "$id" "$full" 2>/dev/null
  fi
  return 0
}


# ----------------------------------------------------------------------
#  Full control / Read-only switch (top of the panel)
# ----------------------------------------------------------------------
PW_HASH=""
# Asks for the switch password twice, hidden. Sets PW_HASH to its bcrypt hash. Returns 1 if skipped or it could not be made.
ask_switch_password() {
  local p1 p2 h tries=0 re='^\$2y\$[0-9]{2}\$[./A-Za-z0-9]{53}$' y="" o=""
  [ -t 1 ] && { y=$'\033[1;33m'; o=$'\033[0m'; }   # 1.7.36: only the password question itself is yellow
  PW_HASH=""
  say ""
  say "Password for Full control (6 characters or more). Later: sudo bash $0 $NODE --password"
  while [ "$tries" -lt 3 ]; do
    read -r -s -p "${y}  Type a password (Enter to skip): ${o}" p1 </dev/tty || { printf '\n'; return 1; }
    printf '\n'
    [ -n "$p1" ] || return 1
    if [ "${#p1}" -lt 6 ]; then say "  That is too short - use at least 6 characters."; tries=$((tries + 1)); continue; fi
    read -r -s -p "${y}  Type it again: ${o}" p2 </dev/tty || { printf '\n'; return 1; }
    printf '\n'
    if [ "$p1" != "$p2" ]; then say "  The two did not match."; tries=$((tries + 1)); continue; fi
    h=$(printf '%s' "$p1" | php -r 'echo password_hash(stream_get_contents(STDIN), PASSWORD_BCRYPT);' 2>/dev/null)
    if [[ "$h" =~ $re ]]; then PW_HASH=$h; return 0; fi
    warn "could not scramble the password with PHP - the switch password was not set"
    return 1
  done
  say "  Too many tries - no password set."
  return 1
}

# Writes panel-access.php next to index.php: the app's settings file, the row, the two levels and the password hash.
# $1 = a new hash, or empty to keep the hash already there. Only the hash is ever stored, never the password.
write_access_file() {
  local new=$1 f="$WEB/$ACCESS" tmp="$WEB/.ht-$ACCESS.tmp" hash="" asked=0 re='^\$2y\$[0-9]{2}\$[./A-Za-z0-9]{53}$'
  rm -f -- "$tmp"   # 1.9.9: never write through a link left at this name
  [ -n "$PA_DB" ] && [ -n "$PA_ID" ] && [ -n "$PA_FULL" ] && [ -n "$PA_RO" ] || return 1
  [[ "$PA_DB" =~ ^[A-Za-z0-9._/-]+$ ]] || return 1
  if [ -r "$f" ]; then
    hash=$(sed -n "s/^[[:space:]]*'hash'[[:space:]]*=>[[:space:]]*'\([^']*\)'.*/\1/p" "$f" | head -n1)
    grep -q "'asked'[[:space:]]*=>[[:space:]]*1" "$f" && asked=1
  fi
  [[ "$hash" =~ $re ]] || hash=""
  if [ -z "$hash" ] && [ -s "$KEPT/switch-hash" ]; then hash=$(head -n1 "$KEPT/switch-hash"); if [[ "$hash" =~ $re ]]; then asked=1; else hash=""; fi; fi
  if [ -n "$new" ]; then hash=$new; asked=1; fi
  # 1.7.2: the connect app's visitor level, set by the switch too (MI_SET=1: decided by this run; otherwise kept from the file)
  if [ "$MI_SET" != 1 ] && [ -r "$f" ] && command -v php >/dev/null 2>&1; then
    read -r MI_DB MI_ID MI_FULL MI_RO < <(php -r '$c = include $argv[1]; if (is_array($c) && !empty($c["mdb"])) echo $c["mdb"], " ", (int)$c["mid"], " ", (int)$c["mfull"], " ", (int)$c["mro"], "\n";' "$f" 2>/dev/null)
  fi
  [[ "$MI_DB" =~ ^/[A-Za-z0-9._/-]+$ ]] && [[ "$MI_ID$MI_FULL$MI_RO" =~ ^[0-9]+$ ]] && [ -n "$MI_ID" ] && [ -n "$MI_FULL" ] && [ -n "$MI_RO" ] || MI_DB=""
  (
    umask 077
    {
      printf '<?php\n'
      printf '// %s - written by the StumpyWare installer. Settings for the panel'"'"'s Full control / Read-only switch.\n' "$MARK"
      printf '// It holds a password HASH only, never the password. Do not publish or share this file.\n'
      printf 'return [\n'
      printf "  'db' => '%s',\n" "$PA_DB"
      printf "  'id' => %s,\n" "$PA_ID"
      printf "  'full' => %s,\n" "$PA_FULL"
      printf "  'ro' => %s,\n" "$PA_RO"
      printf "  'asked' => %s,\n" "$asked"
      printf "  'hash' => '%s',\n" "$hash"
      [ -n "$MI_DB" ] && printf "  'mdb' => '%s',\n  'mid' => %s,\n  'mfull' => %s,\n  'mro' => %s,\n" "$MI_DB" "$MI_ID" "$MI_FULL" "$MI_RO"
      printf '];\n'
    } > "$tmp"
  ) || return 1
  if id www-data >/dev/null 2>&1; then chown root:www-data "$tmp" && chmod 640 "$tmp"; else chmod 644 "$tmp"; fi
  mv -f "$tmp" "$f" || return 1
  rm -f "$KEPT/switch-hash"; rmdir "$KEPT" 2>/dev/null
  return 0
}

# On install/update: writes the switch's settings and, the first time, offers to set its password.
# An existing password and the current Full/Read-only choice are never touched here.
setup_switch() {
  local f="$WEB/$ACCESS" had=0 back=0
  [ -e "$f" ] && had=1
  [ "$had" = 0 ] && [ -s "$KEPT/switch-hash" ] && back=1
  if [ -z "$PA_RO" ] || [ -z "$PA_DB" ]; then
    [ "$had" = 1 ] || note "Full control / Read-only switch: not available (this version of the app has no read-only level or its settings file was not found)"
    return 0
  fi
  if ! id www-data >/dev/null 2>&1; then
    note "Full control / Read-only switch: not set up (no www-data web user found)"
    return 0
  fi
  write_access_file "" || { warn "could not write the switch settings - the switch stays hidden"; return 0; }
  if [ "$had" = 1 ]; then
    note "Full control / Read-only switch: settings refreshed; your password and current choice were left as they are"
  elif [ "$back" = 1 ] && grep -q "'hash' => '.2y" "$f"; then
    note "Full control / Read-only switch: your password from before the removal is used again (the switch starts on Read-only)"
  elif [ "$YES" = 1 ] || [ ! -r /dev/tty ]; then
    note "Full control / Read-only switch: set up, locked (no password yet). Set one with:  sudo bash $0 $NODE --password"
  else
    if ask_switch_password && write_access_file "$PW_HASH"; then
      note "Full control / Read-only switch: password saved"
    else
      note "Full control / Read-only switch: set up, locked (no password yet). Set one later with:  sudo bash $0 $NODE --password"
    fi
  fi
  if ! runuser -u www-data -- test -w "$PA_DB" 2>/dev/null || ! runuser -u www-data -- test -w "$(dirname "$PA_DB")" 2>/dev/null; then
    warn "the web server cannot write the app's settings file ($PA_DB), so the switch will not be able to change anything"
  fi
}

# Quick actions: the node's saved button list, made once (empty) when the node has none yet.
# After that it belongs to the owner: an update never changes or replaces it. One button per line:  name|kind|value
seed_macros() {
  local f="$MACROS$NODE.txt" tmp="$MACROS$NODE.txt.tmp" old="$CARDDIR/macros-$NODE.txt" rc
  [ -d "$CARDDIR" ] || { warn "quick actions: $CARDDIR is missing, so no button list was written"; return 0; }
  # the lists live in their own folder, owned by the web server, so the Edit macros screen can save them (the service still checks every line)
  if id www-data >/dev/null 2>&1; then install -d -m 755 "$MACRODIR" && chown www-data:www-data "$MACRODIR" || { warn "quick actions: could not make $MACRODIR"; return 0; }
  else install -d -m 755 "$MACRODIR" || { warn "quick actions: could not make $MACRODIR"; return 0; }; fi
  # 1.9.9: everything inside $MACRODIR is done as the web user (it can write that folder): a link there gains nothing
  local mu=root; id www-data >/dev/null 2>&1 && mu=www-data
  as_user "$mu" "" seed_macros_w "$f" "$tmp" "$old"; rc=$?
  # 1.6.0-test kept the list in $CARDDIR itself (a root-owned folder): it was copied here once, and the old copy is removed now
  [ "$rc" = 10 ] && rm -f -- "$old"
  return 0
}
seed_macros_w() {
  local f=$1 tmp=$2 old=$3
  rm -f -- "$tmp"   # never write through a link left at this name
  if [ ! -e "$f" ] && [ ! -L "$f" ] && [ -f "$old" ] && [ ! -L "$old" ]; then
    if cat "$old" > "$f" && chmod 644 "$f"; then note "quick actions: list moved to $f"; return 10; fi
    rm -f -- "$f"; warn "quick actions: the old list $old could not be copied to $f, so it was left where it is"; return 0
  fi
  # a link in this folder (which the web server can write) is never followed: nothing is changed on it or through it
  if [ -L "$f" ]; then warn "quick actions: $f is a link, so it was left alone (remove it and run this installer again to make a normal list)"; return 0; fi
  if [ -e "$f" ]; then chmod 644 "$f" 2>/dev/null; note "quick actions: $f already there - left as it is"; return 0; fi
  # a new list starts empty (no buttons): the owner adds their own with the Edit macros link in the panel
  {
    printf '# StumpyWare Quick actions for node %s: the buttons in the box below the Favorites list in the panel.\n' "$NODE"
    printf '# Add, change, delete or reorder them with the Edit macros link in that box.\n'
    printf '# One button per line:  name|kind|value   kind: dtmf (0-9 A-D * #) or connect (a node number); at most 10.\n'
    printf '# Updates of StumpyWare never change this file.\n'
  } > "$tmp" && chmod 644 "$tmp" && mv -f "$tmp" "$f" || { rm -f "$tmp"; warn "quick actions: could not write $f"; return 0; }
  note "quick actions: empty button list made in $f (add buttons with Edit macros in the panel)"
}

# ----------------------------------------------------------------------
#  Built-in panel (StumpyWare 1.7): used ONLY when the connect app is NOT installed on this node.
#  With the connect app installed, none of this runs and nothing of it is written.
# ----------------------------------------------------------------------
# fb_access_info: points the Full control / Read-only switch at the built-in panel's own settings file (same layout the
# switch already uses: a cfg table with one row). Returns 1 if that file is missing or not right.
fb_access_info_w() { [ -f "$FBDB" ] && [ ! -L "$FBDB" ] && [ -s "$FBDB" ] && grep -aq 'CREATE TABLE cfg' "$FBDB" 2>/dev/null; }
fb_access_info() {
  PA_DB=""; PA_ID=""; PA_FULL=""; PA_RO=""
  as_user www-data "" fb_access_info_w || return 1
  PA_DB=$FBDB; PA_ID=1; PA_FULL=2; PA_RO=1
  return 0
}

# Sets up the built-in panel: its page, its small status service, its own switch settings file, and panel.txt pointing at it.
setup_fallback_panel() {
  local cur ok=1 s
  if [ -n "$APP_PATH" ]; then
    note "StumpyWare's built-in panel is used (1.7.2: also on nodes with the connect app; $APP_PATH itself is not changed and still works on its own)"
  else
    note "the connect app was not found on this node - StumpyWare's built-in panel is used instead"
  fi
  [ "$FBWEB" = /var/www/html/connect-lookup/panel ] && [ "$FBRUN" = /run/connect-lookup-panel ] || { warn "built-in panel: unexpected folder names - not set up"; return 0; }
  id www-data >/dev/null 2>&1 || { warn "built-in panel: no www-data web user was found, so the panel stays off"; return 0; }
  # the switch keeps its setting in a small SQLite file (the StumpyWare page reads it that way), so PHP needs its SQLite part
  if ! php -m 2>/dev/null | grep -qix 'pdo_sqlite'; then
    note "PHP's SQLite part is missing - installing php-sqlite3 (a small, standard package)"
    apt_refresh
    # 1.9.9: the same safety check as for Apache/PHP: only when apt would add nothing but this package (no upgrade, no removal of anything else)
    if ! apt-get -s install php-sqlite3 2>&1 | grep -Eq '^(Remv|Inst [^ ]+ \[[^]]+\] \()' && apt-get install -y php-sqlite3 >/dev/null 2>&1; then
      systemctl reload apache2 >/dev/null 2>&1 || warn "could not reload Apache; run:  sudo systemctl reload apache2"
      for s in $(systemctl list-units --type=service --state=active --no-legend 'php*-fpm.service' 2>/dev/null | awk '{print $1}'); do systemctl reload "$s" >/dev/null 2>&1 || systemctl restart "$s" >/dev/null 2>&1; done
    else
      warn "could not install php-sqlite3, so the built-in panel's Full control / Read-only switch will not work (run:  sudo apt install php-sqlite3  and run this installer again)"
      ok=0
    fi
  fi
  install -d -m 755 "$FBWEB" || { warn "built-in panel: could not make $FBWEB"; return 0; }
  put 644 "$FBWEB/index.php" emit_fb_page
  install -d -m 755 "$CUSTOM" && put 755 "$CUSTOM/panel-ami.php" emit_fb_ami
  put 644 "$UNITDIR/connect-lookup-panel.service" emit_unit_fb
  note "$FBWEB/index.php, $CUSTOM/panel-ami.php, connect-lookup-panel.service"
  # the switch's own settings file (Full control / Read-only), owned by the web server; a new one starts on Read-only
  install -d -m 755 -o www-data -g www-data "$FBDATA" || { warn "built-in panel: could not make $FBDATA"; ok=0; }
  if [ "$ok" = 1 ] && ! fb_access_info; then
    local code='try { $p = new PDO("sqlite:" . $argv[1]); $p->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION); $p->exec("PRAGMA busy_timeout=5000");
      $p->exec("CREATE TABLE IF NOT EXISTS cfg (cfg_id INTEGER PRIMARY KEY, val TEXT NOT NULL, updated INTEGER NOT NULL)");
      $s = $p->prepare("INSERT OR IGNORE INTO cfg (cfg_id, val, updated) VALUES (1, ?, ?)"); $s->execute(["1", time()]); echo "ok";
    } catch (Throwable $e) { echo "error"; exit(1); }'
    [ "$(runuser -u www-data -- php -r "$code" "$FBDB" 2>/dev/null)" = ok ] && as_user www-data "" chmod 644 "$FBDB" || warn "built-in panel: could not make the switch settings file $FBDB"
  fi
  fb_access_info || { PA_DB=""; PA_RO=""; }
  # 1.7.2: coming from the connect app's panel (the switch was set on the app's level): the built-in panel starts on the same choice
  if [ -n "$PA_DB" ] && [ -n "$MI_DB" ] && [ -r "$WEB/$ACCESS" ]; then
    local was lvl
    was=$(sed -n "s/^[[:space:]]*'db'[[:space:]]*=>[[:space:]]*'\([^']*\)'.*/\1/p" "$WEB/$ACCESS" | head -n1)
    if [ "$was" = "$MI_DB" ]; then
      lvl=$(as_user www-data "" php -r 'try { $p = new PDO("sqlite:" . $argv[1]); $s = $p->prepare("select val from cfg where cfg_id = ?"); $s->execute([(int)$argv[2]]); echo (int)$s->fetchColumn(); } catch (Throwable $e) {}' "$MI_DB" "$MI_ID" 2>/dev/null)
      if [ "$lvl" = "$MI_FULL" ]; then app_level_write "$FBDB" 1 2 >/dev/null; note "switch: Full control was on with the app's panel, so it stays on"
      else app_level_write "$FBDB" 1 1 >/dev/null; note "switch: Read-only was set with the app's panel, so it stays Read-only"; fi
    fi
  fi
  rm -f -- "$FBDATA/favorites-file.txt"
  if [ "$ok" = 1 ] && [ -n "$FB_SHARED" ] && [ ! -L "$FB_SHARED" ]; then
    # 1.7.2: the connect app's own list is shared (both panels show and change the same favorites); favorites only the built-in
    # panel's own list had are added to it once
    fb_merge_into_app "$FB_SHARED"
    as_user www-data "" sh -c 'rm -f -- "$2"; printf "%s\n" "$1" > "$2" && chmod 644 "$2"' _ "$FB_SHARED" "$FBDATA/favorites-file.txt" \
      && note "favorites: shared with the connect app ($FB_SHARED)"
  else
    # the built-in panel's Favorites list (in its own settings folder): the same default favorites as with the app, added once only
    # favorites the app's panel had before (its list, or the safety copy of it) come over first, if this list is empty
    [ "$ok" = 1 ] && fb_favs_from_app
    [ "$ok" = 1 ] && seed_favorites "$FBDATA"
  fi
  # panel.txt: the page shows the built-in panel. A path to another page that is really there is the owner's choice and is left alone.
  cur=$(head -n1 "$WEB/panel.txt" 2>/dev/null | tr -d '\r')
  if [ -z "$cur" ] || [ "$cur" = "$FBPATH" ] || [ ! -d "/var/www/html${cur%/}" ] || { [ -n "$APP_PATH" ] && [ "$cur" = "$APP_PATH" ]; }; then
    printf '%s\n' "$FBPATH" > "$WEB/panel.txt" && chmod 644 "$WEB/panel.txt"
    note "built-in panel available ($FBPATH) - it shows on the right of the page"
  else
    note "panel.txt points at $cur, which is there - left alone (the built-in panel is at $FBPATH)"
  fi
  setup_switch
  seed_macros
  systemctl daemon-reload >/dev/null 2>&1
  if systemctl enable connect-lookup-panel.service >/dev/null 2>&1 && systemctl restart connect-lookup-panel.service; then
    note "connect-lookup-panel.service running (node status for the built-in panel)"
  else
    warn "could not start the built-in panel's service (see: journalctl -u connect-lookup-panel.service); the rest of StumpyWare is not affected"
  fi
  # the panel reads the node's status through the Asterisk Manager, with the login in manager.conf
  if ! grep -Eq '^[[:space:]]*secret[[:space:]]*=' /etc/asterisk/manager.conf 2>/dev/null; then
    warn "no Asterisk Manager login was found in /etc/asterisk/manager.conf; the built-in panel's status table will show Waiting... until one is set up (asl-menu can do that)"
  fi
}

# --password on a node that uses the built-in panel
do_password_fb() {
  fb_access_info || die "The built-in panel's settings file ($FBDB) was not found. Run the installer for your node again first."
  [ -r /dev/tty ] || die "This needs a keyboard to type the password. Run it from your SSH window, not from a script."
  ask_switch_password || { say "No password was set. Nothing was changed."; exit 0; }
  write_access_file "$PW_HASH" || die "Could not save the switch settings."
  say ""
  say "Switch password saved. Browsers that had unlocked the switch with the old password"
  say "must enter the new one. Open the panel and use the switch at the top of it."
}


# ---- Favorites kept across a switch between the app's panel and the built-in panel (1.7) ----
# Nothing here ever deletes or empties a favorites list. Each import is a one-time copy, done only into an empty list.
fb_fav_count() { local c; c=$(grep -c '^[[:space:]]*label\[\]' "$1" 2>/dev/null || true); printf '%s' "${c:-0}"; }
# the list the app is using, picked the way the app picks it: favorites.ini in its folder, then the supermon one, then the one in
# its /etc folder (named like its web folder); if none of those is there, the first other favorites*.ini file in either folder
app_favs_file() {
  local ad=$1 ed f LC_ALL=C
  ed=/etc/$(basename "$ad")
  for f in "$ad/favorites.ini" "$(dirname "$ad")/supermon/favorites.ini" "$ed/favorites.ini" "$ad"/favorites*.ini "$ed"/favorites*.ini; do
    [ -f "$f" ] && { printf '%s' "$f"; return 0; }
  done
  return 1
}
# with the app: keep a safety copy of the app's favorites in the built-in panel's settings folder (nothing in the page changes)
fb_save_app_favs() {
  install -d -m 755 -o www-data -g www-data "$FBDATA" 2>/dev/null || return 0
  as_user www-data "" fb_save_app_favs_w "$@"
}
fb_save_app_favs_w() {
  local src cp="$FBDATA/app-favorites-copy.ini"
  src=$(app_favs_file "$1") || return 0
  [ -L "$src" ] && return 0   # 1.9.9: a link is not read as root
  is_untouched_sample "$src" && return 0   # the app's own unedited sample list is not the owner's list
  [ "$(fb_fav_count "$src")" -gt 0 ] || return 0
  [ -L "$cp" ] || ! cmp -s "$src" "$cp" || return 0   # (as the web user: a link at $cp is replaced below, never followed by root)
  rm -f -- "$cp.tmp"; install -m 644 "$src" "$cp.tmp" && mv -f "$cp.tmp" "$cp" && note "favorites: a safety copy of the panel's favorites was saved in $cp"
}
# 1.7.1: app folders that may hold the app's favorites: the app itself first, then copies of it kept under another name (such as allscan.old)
fb_app_dirs() {
  local d pass
  for pass in 1 2; do
    for d in /var/www/html/*/; do
      d=${d%/}
      [ "$d" = "$WEB" ] && continue
      [ -f "$d/api/index.php" ] && [ -f "$d/include/viewUtils.php" ] || continue
      case "$(basename "$d")" in *bak*|*.old|*-old|*_old|*.orig|*backup*|*~) [ $pass = 2 ] && printf '%s\n' "$d" ;; *) [ $pass = 1 ] && printf '%s\n' "$d" ;; esac
    done
  done
}
# built-in panel set up after the app was used: the app's favorites are MERGED into the built-in panel's list (1.7.1; 1.7.0 copied them
# only into an empty list, and only from the supermon list or the safety copy). The list is taken from the app's folder (the list the app
# uses, as app_favs_file picks it), else the safety copy, else the supermon list, else a kept copy of the app (such as allscan.old).
# Only connect favorites (cmd[] = "rpt cmd %node% ilink 3 N") whose node number is not in the built-in list yet are added, at the end,
# each with its own label line. Nothing already in the built-in list is changed or removed; favorites-desc.txt is not touched.
# Done once (marker .favorites-merged-from-app), so favorites the owner deletes later are never put back. The old list is kept as .before-copy.
fb_favs_from_app() { as_user www-data "" fb_favs_from_app_w; }
fb_favs_from_app_w() {
  local src="" dst="$FBDATA/favorites.ini" f d l n lab tmp mk="$FBDATA/.favorites-merged-from-app" add=0 had=0 skip=0
  local -A have=()
  [ -e "$mk" ] && return 0
  while IFS= read -r d; do
    f=$(app_favs_file "$d") || continue
    is_untouched_sample "$f" && continue
    [ "$(fb_fav_count "$f")" -gt 0 ] && { src=$f; break; }
    case "$(basename "$d")" in *bak*|*.old|*-old|*_old|*.orig|*backup*|*~) ;; *) break ;; esac   # the app's own list is empty: no kept copy is used
  done < <(fb_app_dirs)
  if [ -z "$src" ]; then
    for f in "$FBDATA/app-favorites-copy.ini" /var/www/html/supermon/favorites.ini; do
      [ "$(fb_fav_count "$f")" -gt 0 ] && { src=$f; break; }
    done
  fi
  [ -n "$src" ] || return 0
  if [ -L "$src" ] || [ -L "$dst" ]; then note "favorites: $src or $dst is a link - left as it was"; return 0; fi   # 1.9.9: root never reads or writes through a link here
  tmp="$FBDATA/.favorites-merge.tmp"; rm -f -- "$tmp"   # 1.9.9: never write through a link left at this name
  if [ -e "$dst" ]; then
    # a list with no [section] line at all is not one this panel wrote: left alone
    if ! grep -q '^[[:space:]]*\[' "$dst"; then
      # no [section] line: only an empty or comment-only file is treated as an empty list; anything with favorites in it is left alone
      [ "$(fb_fav_count "$dst")" = 0 ] || { note "favorites: $dst has an unusual layout - the earlier panel's favorites were not added"; return 0; }
      cat "$dst" > "$tmp" || return 0
      [ -n "$(tail -c1 "$tmp")" ] && echo >> "$tmp"
      echo '[general]' >> "$tmp"
    else
      cat "$dst" > "$tmp" || return 0
      [ -n "$(tail -c1 "$tmp")" ] && echo >> "$tmp"
    fi
    while IFS= read -r l; do
      [[ $l =~ ^[[:space:]]*cmd\[\] ]] && [[ $l =~ [0-9]{4,8} ]] && { have[${BASH_REMATCH[0]}]=1; had=$((had + 1)); }
    done < "$dst"
  else
    printf '; Favorites of the StumpyWare built-in panel\n[general]\n' > "$tmp" || return 0
  fi
  lab=""
  while IFS= read -r l; do
    l=${l%$'\r'}
    if [[ $l =~ ^[[:space:]]*label\[\][[:space:]]*= ]]; then lab=$l; continue; fi
    [[ $l =~ ^[[:space:]]*cmd\[\][[:space:]]*= ]] || continue
    if [[ $l =~ ^[[:space:]]*cmd\[\][[:space:]]*=[[:space:]]*\"rpt\ cmd\ %node%\ ilink\ 3\ ([0-9]{4,8})\"[[:space:]]*$ ]]; then
      n=${BASH_REMATCH[1]}
      if [ -z "${have[$n]}" ]; then
        have[$n]=1
        lab=${lab#"${lab%%[![:space:]]*}"}; lab=${lab%"${lab##*[![:space:]]}"}
        [[ $lab =~ ^label\[\][[:space:]]*=[[:space:]]*\"[^\"]*\"$ ]] || lab="label[] = \"$n\""
        printf '%s\ncmd[] = "rpt cmd %%node%% ilink 3 %s"\n' "$lab" "$n" >> "$tmp" || { rm -f "$tmp"; return 0; }
        add=$((add + 1))
      fi
    else
      skip=$((skip + 1))
    fi
    lab=""
  done < "$src"
  [ "$skip" -gt 0 ] && note "favorites: $skip favorite(s) of the earlier panel were not brought across (only plain Connect favorites with a 4 to 8 digit node number are; see $src)"
  if [ "$add" = 0 ]; then rm -f "$tmp"; mark_file "$mk"; note "favorites: every favorite of the earlier panel ($src) is already in the built-in panel's list"; return 0; fi
  # the merged list must still read as a favorites list, or nothing is changed
  if ! php -r 'exit(@parse_ini_file($argv[1], true) === false ? 1 : 0);' "$tmp" 2>/dev/null; then rm -f "$tmp"; note "favorites: the earlier panel's favorites ($src) could not be added safely - the built-in list was left as it was"; return 0; fi
  [ -e "$dst" ] && { rm -f -- "$dst.before-copy"; cp -p "$dst" "$dst.before-copy" 2>/dev/null; }
  chmod 664 "$tmp"
  mv -f "$tmp" "$dst" && mark_file "$mk" \
    && note "favorites: $add favorite(s) of the earlier panel ($src) added to the end of the built-in panel's list ($had were there already, left as they were)"
}
# 1.7.2: the built-in panel now shares the connect app's list: favorites only the built-in panel's own list had (from a time without the app)
# are added once at the end of the app's list, each with its own label line. Nothing in the app's list is changed or removed. The app's
# list as it was is kept in the built-in panel's folder (app-favorites-before-merge.ini). Done once (marker .favorites-merged-into-app).
APP_PATH=""; FB_SHARED=""; MI_SET=0; MI_DB=""; MI_ID=""; MI_FULL=""; MI_RO=""
fb_merge_into_app() { as_user www-data "" fb_merge_into_app_w "$@"; }
fb_merge_into_app_w() {
  local dst=$1 src="$FBDATA/favorites.ini" mk="$FBDATA/.favorites-merged-into-app" tmp l n lab add=0
  local -A have=()
  [ -e "$mk" ] && return 0
  if [ -L "$src" ] || [ -L "$dst" ]; then note "favorites: $src or $dst is a link - left as it was"; return 0; fi   # 1.9.9: root never reads or writes through a link here
  [ -f "$src" ] && [ "$(fb_fav_count "$src")" -gt 0 ] || { mark_file "$mk"; return 0; }
  while IFS= read -r l || [ -n "$l" ]; do [[ $l =~ ^[[:space:]]*cmd\[\] ]] && [[ $l =~ [0-9]{4,8} ]] && have[${BASH_REMATCH[0]}]=1; done < "$dst"
  tmp=$(mktemp) || return 0
  cat "$dst" > "$tmp" && { [ -z "$(tail -c1 "$tmp")" ] || echo >> "$tmp"; } || { rm -f "$tmp"; return 0; }
  grep -q '^[[:space:]]*\[' "$tmp" || echo '[general]' >> "$tmp"
  lab=""
  while IFS= read -r l || [ -n "$l" ]; do
    l=${l%$'\r'}
    if [[ $l =~ ^[[:space:]]*label\[\][[:space:]]*= ]]; then lab=$l; continue; fi
    if [[ $l =~ ^[[:space:]]*cmd\[\][[:space:]]*=[[:space:]]*\"rpt\ cmd\ %node%\ ilink\ 3\ ([0-9]{4,8})\"[[:space:]]*$ ]]; then
      n=${BASH_REMATCH[1]}
      if [ -z "${have[$n]}" ]; then
        have[$n]=1
        lab=${lab#"${lab%%[![:space:]]*}"}; lab=${lab%"${lab##*[![:space:]]}"}
        [[ $lab =~ ^label\[\][[:space:]]*=[[:space:]]*\"[^\"]*\"$ ]] || lab="label[] = \"$n\""
        printf '%s\ncmd[] = "rpt cmd %%node%% ilink 3 %s"\n' "$lab" "$n" >> "$tmp"
        add=$((add + 1))
      fi
    fi
    lab=""
  done < "$src"
  if [ "$add" = 0 ]; then rm -f "$tmp"; mark_file "$mk"; return 0; fi
  if ! php -r 'exit(@parse_ini_file($argv[1], true) === false ? 1 : 0);' "$tmp" 2>/dev/null; then rm -f "$tmp"; note "favorites: the built-in panel's own favorites could not be added safely to $dst - left as it was"; return 0; fi
  rm -f -- "$FBDATA/app-favorites-before-merge.ini"; install -m 644 "$dst" "$FBDATA/app-favorites-before-merge.ini" 2>/dev/null
  # written into the same file (its owner and permissions stay as the app made them)
  cat "$tmp" > "$dst" && mark_file "$mk" && note "favorites: $add favorite(s) of the built-in panel's own list added to the end of $dst (the list as it was: $FBDATA/app-favorites-before-merge.ini)" \
    || note "favorites: $dst cannot be written by the web user - the app's list was left as it was"
  rm -f "$tmp"
}
setup_panel() {
  put 644 "$WEB/panel.css"        emit_panel_css
  put 644 "$WEB/panel.js"         emit_panel_js
  put 644 "$WEB/panel-words.txt"  emit_panel_words
  put 644 "$WEB/panel-remove.txt" emit_panel_remove
  put 644 "$WEB/panel-macros.js"  emit_panel_macros
  note "$WEB/panel.css, panel.js, panel-words.txt, panel-remove.txt, panel-macros.js"
  local app ad f
  app=$(find_panel_app) || app=""
  # 1.7.2: StumpyWare's own built-in panel on every node. With the connect app installed, the app stays as it is and keeps working on its
  # own page; the built-in panel shares the app's Favorites list and the switch also sets the app's visitor level, as before.
  APP_PATH=$app; FB_SHARED=""; MI_SET=1; MI_DB=""; MI_ID=""; MI_FULL=""; MI_RO=""
  if [ -n "$app" ]; then
    ad="/var/www/html$(printf '%s' "$app" | sed 's:/$::')"
    seed_favorites "$ad"
    fb_save_app_favs "$ad"
    # (only a plain path the panel accepts: letters, digits, . _ / -, ending in .ini)
    if f=$(app_favs_file "$ad") && ! is_untouched_sample "$f" && [[ $f =~ ^/[A-Za-z0-9._/-]+\.ini$ ]] && [[ $f != *..* ]]; then FB_SHARED=$f; fi
    if panel_access_info "$ad" && [ -n "$PA_RO" ]; then MI_DB=$PA_DB; MI_ID=$PA_ID; MI_FULL=$PA_FULL; MI_RO=$PA_RO; fi
  fi
  setup_fallback_panel; return 0
}

# --password: set or change the switch password on a node that already has StumpyWare.
do_password() {
  [ -f "$WEB/index.php" ] && grep -q "$MARK" "$WEB/index.php" 2>/dev/null \
    || die "StumpyWare is not installed on this node yet. Install it first:  sudo bash $0 YOURNODE"
  command -v php >/dev/null 2>&1 || die "The PHP command-line program is missing. Install it with:  sudo apt install php-cli"
  id www-data >/dev/null 2>&1 || die "No www-data web user was found, so the switch cannot be used on this node."
  local app ad
  app=$(find_panel_app) || app=""
  if [ -f "$FBWEB/index.php" ]; then do_password_fb; return 0; fi   # 1.7.2: the built-in panel is used on every node
  [ -n "$app" ] || die "The connect app was not found on this node, so there is no panel and no switch."
  ad="/var/www/html$(printf '%s' "$app" | sed 's:/$::')"
  panel_access_info "$ad" || die "Could not read the app's access setting or find its settings file."
  [ -n "$PA_RO" ] || die "This version of the app has no read-only level, so the switch cannot be used."
  [ -r /dev/tty ] || die "This needs a keyboard to type the password. Run it from your SSH window, not from a script."
  ask_switch_password || { say "No password was set. Nothing was changed."; exit 0; }
  write_access_file "$PW_HASH" || die "Could not save the switch settings."
  say ""
  say "Switch password saved. Browsers that had unlocked the switch with the old password"
  say "must enter the new one. Open the panel and use the switch at the top of it."
}

# 1.7.9: the package lists are refreshed once, before the first apt install (a new machine often has empty lists, and then even a small
# package such as php-sqlite3 cannot be found). Returns apt-get update's result; a later call does nothing.
APT_FRESH=0
apt_refresh() {
  [ "$APT_FRESH" = 1 ] && return 0
  command -v apt-get >/dev/null 2>&1 || return 1
  DEBIAN_FRONTEND=noninteractive apt-get update >/dev/null 2>&1 || return 1
  APT_FRESH=1
}

# 1.7.5: install the given packages with apt, only if apt would not upgrade or remove anything else; stop in plain words if it cannot.
# 1.7.9: the check for "would upgrade or remove other software" looks only at lines that really upgrade (Inst NAME [old version] (new ...)) or remove (Remv);
# a plain new package line ends in [amd64] too, and was wrongly taken for an upgrade, so a machine without Apache or PHP always stopped here.
install_web_packages() {
  local sim
  export DEBIAN_FRONTEND=noninteractive
  command -v apt-get >/dev/null 2>&1 || die "This node does not use apt, so Apache and PHP cannot be added automatically. Please install the web server and PHP first, then run this again."
  note "checking the internet connection and package lists (apt-get update)"
  apt_refresh || die "Could not reach the package servers. Check that this node is connected to the internet, then run this installer again. Nothing was changed."
  sim=$(apt-get -s install "$@" 2>&1) || die "apt could not work out how to install: $*. Nothing was changed. Try by hand:  sudo apt install $*"
  if printf '%s\n' "$sim" | grep -Eq '^(Remv|Inst [^ ]+ \[[^]]+\] \()'; then
    die "Installing $* would also upgrade or remove other software on this node, so the installer stopped and changed nothing. Install them yourself first (sudo apt install $*), then run this again."
  fi
  note "installing: $*"
  apt-get install -y "$@" >/dev/null 2>&1 || die "Could not install: $*. Check the internet connection and run this installer again, or try by hand:  sudo apt install $*"
  systemctl enable --now apache2 >/dev/null 2>&1 || true
  systemctl reload apache2 >/dev/null 2>&1 || systemctl restart apache2 >/dev/null 2>&1 || true
  note "installed: $*"
}

# ----------------------------------------------------------------------
#  Checks (read-only)
# ----------------------------------------------------------------------
preflight() {
  say "Checking this node..."

  [ -x /usr/sbin/asterisk ] || die "Asterisk was not found at /usr/sbin/asterisk. This installer is for AllStarLink 3 nodes."
  id asterisk >/dev/null 2>&1 || die "There is no 'asterisk' user on this system."
  command -v systemctl >/dev/null 2>&1 || die "systemd was not found."
  /usr/sbin/asterisk -rx "core show version" >/dev/null 2>&1 || die "Asterisk is not running, or cannot be reached from here. Start it and try again."
  note "Asterisk is running"

  [ -f "$RPT" ] || die "$RPT was not found."
  grep -q "^\[$NODE\]" "$RPT" || die "Node $NODE has no [$NODE] section in $RPT. Check the node number. (If your node is set up in a different file, tell the person who gave you this installer.)"
  note "Node $NODE found in rpt.conf"

  # 1.7.5: Apache and PHP are added automatically when they are missing (nothing is asked; nothing is touched when both are already there)
  local WANT=""
  command -v apache2ctl >/dev/null 2>&1 || WANT="apache2"
  if [ -z "$WANT" ]; then
    apache2ctl -M 2>/dev/null | grep -Eqi 'php[0-9._]*_module|proxy_fcgi_module' || WANT="libapache2-mod-php"
  else
    WANT="apache2 libapache2-mod-php"
  fi
  if [ -n "$WANT" ]; then
    if [ "$MODE" = check ]; then
      warn "the web server (Apache) and/or PHP are missing; the installer will install: $WANT"
    else
      say ""
      say "  The web server and/or PHP are not on this node yet. The installer will now add: $WANT"
      say "  (standard Debian packages, installed with apt; nothing else is upgraded or removed). This can take a minute or two."
      install_web_packages $WANT
      CHANGED=1
    fi
  fi
  if [ "$MODE" = check ] && [ -n "$WANT" ]; then :; else
  command -v apache2ctl >/dev/null 2>&1 || die "The Apache web server was not found. StumpyWare needs the web server your node already uses for its web pages."
  [ -d /var/www/html ] || die "/var/www/html was not found."
  if [ -z "$WANT" ]; then
    apache2ctl -M 2>/dev/null | grep -Eqi 'php[0-9._]*_module|proxy_fcgi_module' \
      || die "PHP does not seem to be enabled in Apache. Install it first (for example: sudo apt install php libapache2-mod-php) and run this again."
    note "Apache and PHP are available"
  fi
  fi

  if ! command -v curl >/dev/null 2>&1; then
    if [ "$MODE" = check ]; then
      warn "curl is not installed; the installer will install it (a small, standard package)"
    else
      note "curl is missing - installing it"
      { apt_refresh; apt-get install -y curl >/dev/null 2>&1; } || die "Could not install curl. Run: sudo apt install curl"
      CHANGED=1
    fi
  else
    note "curl is installed"
  fi

  if ! command -v php >/dev/null 2>&1; then
    if [ "$MODE" = check ]; then
      warn "the PHP command-line program is not installed; the installer will install php-cli (a small, standard package)"
    else
      note "php-cli is missing - installing it"
      { apt_refresh; apt-get install -y php-cli >/dev/null 2>&1; } || die "Could not install php-cli. Run: sudo apt install php-cli"
      CHANGED=1
    fi
  else
    note "php command line is installed"
  fi
  STATS_OK=0
  for SU in https://api.allstarlink.org/v1/stats/ https://stats.allstarlink.org/api/stats/; do   # 1.8.7: new address first, old one as the fallback
    if curl -s -m 8 -o /dev/null -w '%{http_code}' $SU$NODE 2>/dev/null | grep -q '^200$' \
       || curl -s -m 8 --tls-max 1.2 -o /dev/null -w '%{http_code}' $SU$NODE 2>/dev/null | grep -q '^200$'; then STATS_OK=1; break; fi
  done
  if [ $STATS_OK = 1 ]; then
    note "AllStarLink stats feed is reachable (used for the 'Connected through' column)"
  else
    warn "could not reach the AllStarLink stats feed (api.allstarlink.org, or the old stats.allstarlink.org) or it has no data for node $NODE; the 'Connected through' column may stay blank"
  fi

  # Never overwrite a hand-made copy or someone else's files.
  local f
  for f in "$CUSTOM/conlog.sh" "$CUSTOM/live.sh" "$CUSTOM/track.sh" "$CUSTOM/names.sh" "$CUSTOM/topology.php" "$CUSTOM/checkver.sh" \
           "$UNITDIR/connect-lookup-live.service" "$UNITDIR/connect-lookup-clean.service" \
           "$UNITDIR/connect-lookup-clean.timer" "$UNITDIR/connect-lookup-checkver.service" \
           "$UNITDIR/connect-lookup-checkver.timer" "$WEB/index.php" "$TMPF" \
           "$CUSTOM/macro.sh" "$CUSTOM/keyed-watch.py" "$CUSTOM/whokeyed.py" "$CUSTOM/announce.py" \
           "$UNITDIR/connect-lookup-macro.service" "$UNITDIR/connect-lookup-keyed.service" "$UNITDIR/connect-lookup-announce.service"; do   # 1.9.9: every file the installer writes
    if { [ -e "$f" ] || [ -L "$f" ]; } && ! grep -q "$MARK" "$f" 2>/dev/null; then
      die "$f already exists and was not created by this installer (it looks like a hand-made StumpyWare). I will not overwrite it."
    fi
  done
  # 1.9.9: the built-in panel's own files in the web folder. Older versions wrote them without the marker, so they count as ours only
  # when this folder's index.php carries it (a StumpyWare install); in any other folder they are somebody else's and stop the install.
  for f in panel.css panel.js panel-words.txt panel-remove.txt panel-macros.js panel-access.php panel.txt; do
    if { [ -e "$WEB/$f" ] || [ -L "$WEB/$f" ]; } && ! grep -q "$MARK" "$WEB/$f" 2>/dev/null && ! grep -q "$MARK" "$WEB/index.php" 2>/dev/null; then
      die "$WEB/$f already exists and was not created by this installer. I will not overwrite it."
    fi
  done
  for f in "$CUSTOM/panel-ami.php" "$UNITDIR/connect-lookup-panel.service" "$FBWEB/index.php"; do
    if { [ -e "$f" ] || [ -L "$f" ]; } && ! grep -q "$MARK" "$f" 2>/dev/null; then
      die "$f already exists and was not created by this installer. I will not overwrite it."
    fi
  done
  if grep -q "$MARK" "$CUSTOM/live.sh" 2>/dev/null; then
    local prev
    prev=$(grep -o 'rpt nodes [0-9]*' "$CUSTOM/live.sh" 2>/dev/null | head -1 | awk '{print $3}')
    if [ -n "$prev" ] && [ "$prev" != "$NODE" ]; then
      die "StumpyWare is already installed here for node $prev. It supports one node per computer. To switch, remove it first:  sudo bash $0 --uninstall"
    fi
    note "An earlier install by this installer was found - it will be updated"
  fi

  # connpgm / discpgm may already be used for something else.
  local stanza other
  stanza=$(awk -v hdr="[$NODE]" 'index($0,hdr)==1{f=1;next} f&&/^\[/{exit} f{print}' "$RPT")
  other=$(printf '%s\n' "$stanza" | grep -E '^[[:space:]]*(connpgm|discpgm)[[:space:]]*=' || true)
  RPT_DONE=0; RPT_NEED_C=1; RPT_NEED_D=1
  if [ -n "$other" ]; then
    if printf '%s\n' "$other" | grep -qv 'conlog\.sh'; then
      die "The [$NODE] section of $RPT already has its own connpgm/discpgm lines:
$other
StumpyWare needs those two settings. Combine them by hand (or ask the person who gave you this installer), then run this again."
    fi
    # 1.7.39: if only one of the two lines is there (somebody deleted the other by hand), only the missing one is put back
    printf '%s\n' "$other" | grep -qE '^[[:space:]]*connpgm[[:space:]]*=.*conlog\.sh' && RPT_NEED_C=0
    printf '%s\n' "$other" | grep -qE '^[[:space:]]*discpgm[[:space:]]*=.*conlog\.sh' && RPT_NEED_D=0
    if [ "$RPT_NEED_C$RPT_NEED_D" = 00 ]; then
      RPT_DONE=1
      note "rpt.conf already has the StumpyWare logging lines"
    else
      note "rpt.conf has only one of the two StumpyWare logging lines; the missing one will be put back"
    fi
  fi
}

# ----------------------------------------------------------------------
#  Optional QRZ login (stored only for the asterisk user)
# ----------------------------------------------------------------------
setup_qrz() {
  local u p g="" o=""
  [ -t 1 ] && { g=$'\033[1;33m'; o=$'\033[0m'; }   # 1.7.36: only the two questions are yellow
  say ""
  say "QRZ.com login (optional, free). You do not need it; StumpyWare works fine without."
  say "It is only good for pulling up the names of callsigns outside the US."
read -r -p "${g}QRZ username (just press Enter to skip): ${o}" u </dev/tty || return 0
  [ -n "$u" ] || { note "QRZ skipped"; return 0; }
  read -r -s -p "${g}QRZ password (nothing shows while you type): ${o}" p </dev/tty || return 0
  echo
  [ -n "$p" ] || { note "QRZ skipped (no password)"; return 0; }
  (
    umask 077
    { printf 'QU=%q\n' "$u"; printf 'QP=%q\n' "$p"; } > "$CUSTOM/qrz.conf"
  )
  chown asterisk:asterisk "$CUSTOM/qrz.conf"
  chmod 600 "$CUSTOM/qrz.conf"
  rm -f "$LOGDIR/peoplemiss.txt"
  note "QRZ login saved"
}

# ----------------------------------------------------------------------
#  Install
# ----------------------------------------------------------------------
# Addresses to open the page at: this node's own addresses, each once (no IPv6, no container bridge 172.17.x), the Tailscale one labeled.
print_addresses() {
  local ip ts=""
  if command -v tailscale >/dev/null 2>&1; then ts=$(tailscale ip -4 2>/dev/null | head -1); fi
  for ip in $(hostname -I 2>/dev/null); do
    case "$ip" in *:*|172.17.*) continue ;; esac
    [ -n "$ts" ] && [ "$ip" = "$ts" ] && continue
    say "    http://$ip/connect-lookup/"
  done
  [ -n "$ts" ] && say "    http://$ts/connect-lookup/   (Tailscale)"
  return 0
}

mig_names_w() {
  local f
  for f in elnames.txt elnum.txt aslnames.txt people.txt peopleloc.txt; do
    [ -s "$LOGDIR/$f" ] && [ ! -L "$LOGDIR/$f" ] && [ ! -e "$CARDDIR/names/$f" ] && [ ! -L "$CARDDIR/names/$f" ] && cp -P "$LOGDIR/$f" "$CARDDIR/names/$f"
  done
  return 0
}
mig_hist_w() {
  local lf hf mc=0
  for lf in "$LOGDIR"/20??-??-??.log; do
    [ -f "$lf" ] && [ ! -L "$lf" ] || continue   # a link in the old log folder is not read
    hf="$HIST/$(basename "$lf")"
    if [ -L "$hf" ]; then warn "$hf is a link, so $lf was not copied (it is left where it is)"
    elif [ -e "$hf" ]; then
      rm -f -- "$hf.tmp"; cat "$lf" "$hf" | sort -s -n -k1,1 > "$hf.tmp" && chmod 644 "$hf.tmp" && mv -f "$hf.tmp" "$hf" && mc=$((mc + 1))
    else
      if cp -n -p "$lf" "$hf" 2>/dev/null && [ -e "$hf" ]; then mc=$((mc + 1)); else warn "could not copy $lf to $HIST (it is left where it is)"; fi
    fi
  done
  note "$mc daily history log(s) copied from $LOGDIR to $HIST (the originals are left where they were)"
  return 0
}

do_install() {
  CHANGED=1
  # 1.7.38: a brand-new install (no earlier StumpyWare files) is asked once for the optional QRZ login; an update never asks again
  NEWINST=0
  [ -e "$CUSTOM/conlog.sh" ] || NEWINST=1

  say ""
  say "[1/6] Log folder"
  install -d -o asterisk -g asterisk -m 755 "$LOGDIR" || die "Could not create $LOGDIR"
  note "$LOGDIR"
  # the daily history logs go to a folder on the SD card ($HIST), because $LOGDIR can be a RAM disk emptied at every boot.
  # The logs already in $LOGDIR are copied there once (in step 4, while the live service is stopped), only if $HIST has none yet.
  MIGRATE=0
  if install -d -m 755 "$CARDDIR" && install -d -o asterisk -g asterisk -m 755 "$HIST" && runuser -u asterisk -- test -w "$HIST"; then
    note "$HIST (daily connection history, kept across reboots)"
    if ! compgen -G "$HIST/20??-??-??.log" >/dev/null && compgen -G "$LOGDIR/20??-??-??.log" >/dev/null; then MIGRATE=1; fi
    if id www-data >/dev/null 2>&1 && ! runuser -u www-data -- test -r "$HIST" 2>/dev/null; then warn "the web server cannot read $HIST; the 24-hour list may stay empty"; fi
  else
    warn "the history folder $HIST could not be made or written; the history logs stay in $LOGDIR (as before)"
  fi
  # 1.7.8: folder on the card for the name lists (kept across reboots); the lists already in $LOGDIR are copied there once, never overwritten
  if install -d -m 755 "$CARDDIR" && install -d -o asterisk -g asterisk -m 755 "$CARDDIR/names"; then
    as_user asterisk "" mig_names_w   # 1.9.9: both folders belong to asterisk: done as asterisk
    note "$CARDDIR/names (name lists, kept across reboots)"
  fi

  say "[2/6] Helper scripts"
  install -d -m 755 "$CUSTOM" || die "Could not create $CUSTOM"
  put 755 "$CUSTOM/conlog.sh" emit_conlog
  put 755 "$CUSTOM/live.sh"   emit_live
put 755 "$CUSTOM/keyed-watch.py" emit_keyedwatch
remove_trials
  put 755 "$CUSTOM/track.sh"  emit_track
  put 755 "$CUSTOM/names.sh"  emit_names
  rm -f "$LOGDIR/peoplemiss.txt" "$LOGDIR/elmiss.txt" "$LOGDIR/aslmiss.txt" "$LOGDIR/peoplelocmiss.txt"   # names an earlier version could not find are looked up again
  put 755 "$CUSTOM/topology.php" emit_topology
  put 755 "$CUSTOM/checkver.sh" emit_checkver
  put 755 "$CUSTOM/macro.sh" emit_macro
  if [ "$KEYED_FEATURE" = yes ]; then put 755 "$CUSTOM/whokeyed.py" emit_whokeyed; put 755 "$CUSTOM/announce.py" emit_announce; else remove_keyed; fi
  note "$CUSTOM/conlog.sh, live.sh, track.sh, names.sh, topology.php, checkver.sh, macro.sh, whokeyed.py, announce.py, keyed-watch.py"
  note "names an earlier version could not find are looked up again"
  if [ -s "$KEPT/qrz.conf" ]; then
    [ -e "$CUSTOM/qrz.conf" ] || { install -o asterisk -g asterisk -m 600 "$KEPT/qrz.conf" "$CUSTOM/qrz.conf" && note "your QRZ login from before the removal is used again"; }
    [ -e "$CUSTOM/qrz.conf" ] && rm -f "$KEPT/qrz.conf"
  fi
  [ "$QRZ" = 1 ] && setup_qrz
  # 1.7.38: first install, no saved QRZ login, someone at the keyboard (not --yes, not a script): offer it once; Enter skips
  if [ "$QRZ" != 1 ] && [ "$NEWINST" = 1 ] && [ "$YES" != 1 ] && [ ! -e "$CUSTOM/qrz.conf" ] && { : </dev/tty; } 2>/dev/null; then setup_qrz; fi

  say "[3/6] Web page"
  install -d -m 755 "$WEB" || die "Could not create $WEB"
  put 644 "$WEB/index.php" emit_index
  [ "$KEYED_FEATURE" = yes ] || sed -i 's/<label><input type="checkbox" id="behindBox">/<label style="display:none"><input type="checkbox" id="behindBox">/' "$WEB/index.php"
  note "$WEB/index.php"
  setup_panel

  say "[4/6] Background service, daily cleanup and daily version check"
  put 644 "$UNITDIR/connect-lookup-live.service"  emit_unit_live
  put 644 "$UNITDIR/connect-lookup-clean.service" emit_unit_clean_service
  put 644 "$UNITDIR/connect-lookup-clean.timer"   emit_unit_clean_timer
  put 644 "$UNITDIR/connect-lookup-checkver.service" emit_unit_ver_service
  put 644 "$UNITDIR/connect-lookup-checkver.timer"   emit_unit_ver_timer
  put 644 "$UNITDIR/connect-lookup-macro.service" emit_unit_macro
  if [ "$KEYED_FEATURE" = yes ]; then put 644 "$UNITDIR/connect-lookup-keyed.service" emit_unit_who; put 644 "$UNITDIR/connect-lookup-announce.service" emit_unit_announce; fi
  install -d -m 755 "$(dirname "$TMPF")" && put 644 "$TMPF" emit_tmpfiles
  systemd-tmpfiles --create "$TMPF" >/dev/null 2>&1
  # 1.7.38: "who is keyed" is ticked by default. An empty file = nobody ever touched the box (1.7.36 and 1.7.37 made it empty); "0" = unticked by somebody, kept until the next boot
  if [ "$KEYED_FEATURE" = yes ] && [ -f "$CARDDIR/keyed-switch" ] && [ ! -L "$CARDDIR/keyed-switch" ] && [ ! -s "$CARDDIR/keyed-switch" ]; then echo 1 > "$CARDDIR/keyed-switch"; fi
  if [ -d "$RUNDIR" ] && runuser -u asterisk -- test -w "$RUNDIR"; then
    note "RAM folder $RUNDIR ready (made again at every boot)"
    if [ ! -f "$RUNDIR/viewed" ]; then warn "the page-open marker could not be made; the node keeps its fast keyed check all the time (as before)"
    elif id www-data >/dev/null 2>&1 && ! runuser -u www-data -- test -w "$RUNDIR/viewed"; then warn "the web server cannot write $RUNDIR/viewed; the red outline may lag up to 3 seconds when no panel is shown"; fi
    if id www-data >/dev/null 2>&1 && ! runuser -u www-data -- test -w "$RUNDIR/web"; then warn "the web server cannot write $RUNDIR/web; the page works as before, only without its small RAM copies"; fi
  else
    warn "the RAM folder $RUNDIR could not be made; the live files stay in $LOGDIR (as before)"
  fi
  if [ "$MIGRATE" = 1 ]; then
    # copy the history logs once from the old log folder, with the live service stopped so nothing is written to the old folder meanwhile.
    # The old logs are never deleted. A day already in $HIST (written by the new connect logger since step 2) is merged, oldest line first.
    systemctl stop connect-lookup-live.service >/dev/null 2>&1
    as_user asterisk "" mig_hist_w   # 1.9.9: both folders belong to asterisk: done as asterisk
  fi
  systemctl daemon-reload || die "systemctl daemon-reload failed"
  systemctl enable connect-lookup-live.service >/dev/null 2>&1 || die "Could not enable the live service"
  systemctl restart connect-lookup-live.service || die "Could not start the live service (see: journalctl -u connect-lookup-live.service)"
  systemctl enable --now connect-lookup-clean.timer >/dev/null 2>&1 || die "Could not enable the cleanup timer"
  systemctl enable --now connect-lookup-checkver.timer >/dev/null 2>&1 || die "Could not enable the version-check timer"
  note "connect-lookup-live.service running, connect-lookup-clean.timer and connect-lookup-checkver.timer scheduled"
  if [ -d "$MACROQ" ] && runuser -u asterisk -- test -w "$MACROQ" && { ! id www-data >/dev/null 2>&1 || runuser -u www-data -- test -w "$MACROQ"; }; then :; else
    warn "the quick-actions folder $MACROQ could not be made for both the web server and Asterisk; the Quick actions buttons will say they are not set up"
  fi
  if systemctl enable connect-lookup-macro.service >/dev/null 2>&1 && systemctl restart connect-lookup-macro.service; then
    note "connect-lookup-macro.service running (Quick actions)"
  else
    warn "could not start the Quick actions service (see: journalctl -u connect-lookup-macro.service); the rest of StumpyWare is not affected"
  fi
if [ "$KEYED_FEATURE" = yes ]; then
  if command -v python3 >/dev/null 2>&1 && systemctl enable connect-lookup-announce.service >/dev/null 2>&1 && systemctl restart connect-lookup-announce.service; then
    note "connect-lookup-announce.service running (tells linked nodes who is talking into this one)"
  else
    warn "could not start the announce service (see: journalctl -u connect-lookup-announce.service); the rest of StumpyWare is not affected"
  fi
fi
  if [ "$KEYED_FEATURE" != yes ]; then :
  elif command -v python3 >/dev/null 2>&1 && systemctl enable connect-lookup-keyed.service >/dev/null 2>&1 && systemctl restart connect-lookup-keyed.service; then
    note "connect-lookup-keyed.service running (who is keyed; the box at the top of the page switches it on and off)"
  else
    warn "could not start the who-is-keyed service (see: journalctl -u connect-lookup-keyed.service); the rest of StumpyWare is not affected"
  fi
  if [ "$VERCHK" = off ]; then : > "$CARDDIR/no-version-check" 2>/dev/null && chmod 644 "$CARDDIR/no-version-check"; elif [ "$VERCHK" = on ]; then rm -f "$CARDDIR/no-version-check"; fi
  if [ -e "$CARDDIR/no-version-check" ]; then
    runuser -u asterisk -- "$CUSTOM/checkver.sh" >/dev/null 2>&1
    note "the daily check for a newer version is switched OFF (file $CARDDIR/no-version-check); to switch it on again run this installer once with --version-check"
  elif runuser -u asterisk -- "$CUSTOM/checkver.sh" 2>&1 | grep -q '^Newest published version' && [ -s "$LOGDIR/latest-version.txt" ]; then
    note "newest published version: $(as_user asterisk "" head -n1 "$LOGDIR/latest-version.txt" 2>/dev/null | tr -cd 'A-Za-z0-9._ -')"
  else
    warn "could not read the newest version from GitHub just now (the daily check will try again); the page works without it"
  fi

  say "[5/6] Connection logging in rpt.conf (last, so nothing points at a missing script)"
  if [ "$RPT_DONE" = 1 ]; then
    note "already in place - left alone"
  else
    local new="$RPT.connect-lookup.new" back="$RPT.bak-connect-lookup-$STAMP"
    cp -p "$RPT" "$back" || die "Could not back up $RPT"
    rm -f -- "$new"   # 1.9.9: never write through a link left at this name
    local add=$(( RPT_NEED_C + RPT_NEED_D ))
    awk -v hdr="[$NODE]" -v l1="connpgm = $CUSTOM/conlog.sh C" -v l2="discpgm = $CUSTOM/conlog.sh D" -v nc="$RPT_NEED_C" -v nd="$RPT_NEED_D" '
      { print }
      !done && index($0, hdr) == 1 { if (nc == 1) print l1; if (nd == 1) print l2; done = 1 }
    ' "$RPT" > "$new" || die "Could not prepare the new rpt.conf"
    [ "$(grep -cE '^[[:space:]]*connpgm[[:space:]]*=.*conlog\.sh' "$new")" = 1 ] && [ "$(grep -cE '^[[:space:]]*discpgm[[:space:]]*=.*conlog\.sh' "$new")" = 1 ] || { rm -f "$new"; die "Safety check failed: the new rpt.conf does not look right. Your rpt.conf was not changed."; }
    [ "$(wc -l < "$new")" -eq $(( $(wc -l < "$RPT") + add )) ] || { rm -f "$new"; die "Safety check failed: unexpected line count. Your rpt.conf was not changed."; }
    # 1.8: the new file takes the owner and permissions of the old one and replaces it in one step (a symbolic link is written through, as before)
    if [ -L "$RPT" ]; then
      cat "$new" > "$RPT" || die "Could not write $RPT"
    else
      chown --reference="$RPT" "$new" 2>/dev/null; chmod --reference="$RPT" "$new" 2>/dev/null
      mv -f "$new" "$RPT" || die "Could not write $RPT"
    fi
    rm -f "$new"
    note "$add line(s) added under [$NODE]; backup: $back"
  fi
  /usr/sbin/asterisk -rx "module reload app_rpt.so" >/dev/null 2>&1 || warn "Could not reload app_rpt. Run: sudo asterisk -rx \"module reload app_rpt.so\""

  say "[6/6] Checking that it works"
  sleep 6
  if systemctl is-active --quiet connect-lookup-live.service; then
    note "live service: running"
  else
    warn "live service is not running. See: journalctl -u connect-lookup-live.service"
  fi
  if systemctl is-active --quiet connect-lookup-macro.service; then
    note "quick actions service: running"
  else
    warn "quick actions service is not running. See: journalctl -u connect-lookup-macro.service"
  fi
  if [ "$KEYED_FEATURE" != yes ]; then :
  elif systemctl is-active --quiet connect-lookup-keyed.service; then
    note "who-is-keyed service: running"
  else
    warn "the who-is-keyed service is not running. See: journalctl -u connect-lookup-keyed.service"
  fi
  if [ -e "$UNITDIR/connect-lookup-panel.service" ]; then
    if systemctl is-active --quiet connect-lookup-panel.service; then note "built-in panel service: running"; else warn "built-in panel service is not running. See: journalctl -u connect-lookup-panel.service"; fi
  fi
  if [ -n "$(find "$RUNDIR/live.txt" -mmin -1 2>/dev/null)" ]; then
    note "live list: being written (in RAM)"
    # the copies earlier versions kept in the log folder are not used any more
    rm -f "$LOGDIR"/links.txt "$LOGDIR"/links.tmp "$LOGDIR"/keyed.txt "$LOGDIR"/keyed.tmp "$LOGDIR"/live.txt "$LOGDIR"/live.tmp "$LOGDIR"/monitor.txt "$LOGDIR"/monitor.tmp "$LOGDIR"/direct.txt "$LOGDIR"/direct.tmp
    rm -rf "$LOGDIR/stats-cache"
  elif [ -e "$LOGDIR/live.txt" ]; then note "live list: being written"
  else warn "live list was not created yet"; fi
  local j
  j=$(curl -s -m 10 -L -k "http://localhost/connect-lookup/?json=1" 2>/dev/null)
  if printf '%s' "$j" | grep -q '"sessions"'; then
    note "web page: answering"
  else
    warn "the page did not answer at http://localhost/connect-lookup/ - check that Apache and PHP are working"
  fi
  if [ -e /var/lib/asterisk/astdb.txt ] && id www-data >/dev/null 2>&1 && ! runuser -u www-data -- test -r /var/lib/asterisk/astdb.txt 2>/dev/null; then
    warn "the web server cannot read /var/lib/asterisk/astdb.txt, so node callsigns will show blank"
  fi

  say ""
  say "Done. StumpyWare is installed for node $NODE."
  say ""
  say "Open it in a browser at one of these addresses:"
  print_addresses
  say ""
  say "Good to know:"
  say "  - Anyone who can reach this node's web server can open the page, like your"
  say "    other node pages. It shows who connected, nothing private."
  say "  - It starts empty and fills in. Connections made before the install show"
  say "    'before logging began'. The 24-hour list builds up over the next day."
  say "  - Names come from callook.info (US FCC records) and EchoLink's node lookup"
  say "    page; neither needs a login. 'Connected through' comes from the public"
  say "    AllStarLink stats feed (nodes that do not report there show a dash)."
  say "  - Callsigns outside the US: name and town / country are looked up on HamDB"
  say "    and RadioID (public lookups, no login; a few per minute, saved on the node;"
  say "    a street address is never used)."
  if [ -r "$CUSTOM/qrz.conf" ]; then
    say "  - Your QRZ login is saved, so callsigns those lookups do not know are looked up there too."
  else
    say "  - Callsigns none of them knows show a dash. A free QRZ.com login can find"
    say "    more of them:  sudo bash $0 $NODE --qrz"
  fi
  say "  - Your original rpt.conf was saved next to it (rpt.conf.bak-connect-lookup-*)."
  if [ "$KEYED_FEATURE" = yes ]; then
  say "  - Optional: at the top of the page there is a checkbox, \"Show who is keyed behind"
  say "    a link\". It comes ticked; one switch for the node."
  say "    On, the station talking behind a link gets an orange line (it asks over AllStar, silently;"
  say "    nothing goes on the air and no sound is recorded). EchoLink and phone users are"
  say "    named when the node they are on runs this version too, with its box ticked."
  fi
  say "  - The panel beside this page is StumpyWare's own (a faint 'SW $VERSION' in its bottom corner)."
  say "    A few default favorites are added once if you have none. Change or delete them freely;"
  say "    they are never put back, and updating this installer never touches your favorites."
  if [ -n "$FB_SHARED" ]; then
    say "  - The connect app ($APP_PATH) is installed here: it is left as it is and still works on its own"
    say "    page. The panel shares its Favorites list ($FB_SHARED), so a favorite added in one shows in both,"
    say "    and the Full control / Read-only switch sets the app's visitor level the same way."
  fi
  if [ -e "$WEB/$ACCESS" ]; then
    say "  - At the top of the panel is a Full control / Read-only"
    say "    switch. Full control is for whoever types the switch password (the browser then remembers it), or for visitors on your own Tailscale: connect,"
    say "    disconnect, monitor, block and favorites. Everybody else can only look. It starts on Read-only."
    say "    Turning it off needs no password and turns it off for everybody."
    say "    To set or change that password:  sudo bash $0 $NODE --password"
  fi
  say "  - Quick actions: a box of saved buttons below the panel's Favorites list. Each node has its own"
  say "    list ($MACROS$NODE.txt). They ask \"Run this?\" first and work only on Full control."
  say "    Change them with the Edit macros button in that box (asks for the switch password once)."
  say "  - Block / Unblock: in the bar above the panel (Full control only). Block takes the number in the Node# box; Unblock lists the blocked nodes, a click unblocks one."
  say "    It uses the AllStarLink deny list of this node (nothing in rpt.conf is changed) and asks \"Are you sure?\" first."
  say "  - Clear history: at the top of \"Last 24 hours\" (Full control only). Type All or a node number, press Enter"
  say "    (or the button); it asks \"Are you sure?\" first. All clears the whole list, a number just that node. A small round icon on the left of the page, beside the outline choice, switches"
  say "    between a night and a day look. The Classic button beside it brings back the old 1.7.19 colors and scrolling."
  say "    Each browser remembers its choices."
  if [ -f "$FBWEB/index.php" ]; then
    [ -n "$APP_PATH" ] || say "  - (The connect app is not installed here; the panel works the same without it.)"
  fi
  say "  - Once a day the node reads one line from GitHub (the newest version number). If a"
  say "    newer version than this one exists, the 'Version' line at the top of the page"
  say "    says so, with a red 'get it on GitHub' link that fades slowly in and out. It only"
  say "    tells you; nothing installs by itself."
  say "    To turn that daily look off, run this installer again with  --no-version-check"
  say "  - To remove everything later:  sudo bash $0 --uninstall"
}

# ----------------------------------------------------------------------
#  Uninstall
# ----------------------------------------------------------------------
do_uninstall() {
  say "Removing StumpyWare..."
  # already removed, and now asked to clear what that removal kept
  if [ ! -e "$CUSTOM/live.sh" ] && [ "$DELHIST" = 1 ] && { [ -d "$HIST" ] || [ -d "$BK" ] || [ -d "$KEPT" ] || [ -e "$CARDDIR/keyed-switch" ] || [ -f "$CARDDIR/.favorites-seeded" ]; }; then
    ask "StumpyWare is already removed. Delete what that removal kept? This cannot be undone." || cancelled
    CHANGED=1
    rm -rf "$LOGDIR" "$HIST"
    if [ "$DELALL" = 1 ]; then rm -rf "$KEPT" "$CARDDIR/keyed-switch" "$CARDDIR/stats-rate.txt" "$MACRODIR" "$FBDATA" "$BK" /var/backups/stumpyware-rollback /var/lib/systemd/timers/stamp-connect-lookup-*.timer; rm -f "$RPT".bak-connect-lookup-*; fi
    rm -f "$CARDDIR/.favorites-seeded"; rmdir "$CARDDIR" 2>/dev/null
    if [ "$DELALL" = 1 ] && [ -e "$CARDDIR" ]; then warn "$CARDDIR still holds files this installer does not know; look at them by hand:"; ls -A "$CARDDIR" >&2; fi
    say "Done. What was kept has been deleted."
    return 0
  fi
  # 1.9.9: an install that stopped before live.sh was written can still be removed: any file of ours with the marker is enough
  local mf ours=0
  for mf in "$CUSTOM/live.sh" "$CUSTOM/conlog.sh" "$WEB/index.php" "$UNITDIR/connect-lookup-live.service"; do grep -q "$MARK" "$mf" 2>/dev/null && ours=1; done
  [ "$ours" = 1 ] \
    || die "StumpyWare was not installed by this installer on this node (no marker found), so I will not remove anything."
  [ "$DELALL" = 1 ] && warn "--everything also deletes StumpyWare's history, Quick actions buttons, its own favorites and every saved backup. This cannot be undone."
  ask "Remove StumpyWare from this node?" || cancelled
  CHANGED=1

  # 1. stop Asterisk calling the logging script, then reload
  if grep -q 'conlog\.sh' "$RPT" 2>/dev/null; then
    cp -p "$RPT" "$RPT.bak-connect-lookup-remove-$STAMP" || die "Could not back up $RPT"
    sed -i --follow-symlinks -e '\|^[[:space:]]*connpgm[[:space:]]*=[[:space:]]*/etc/asterisk/custom/conlog\.sh C[[:space:]]*$|d' \
           -e '\|^[[:space:]]*discpgm[[:space:]]*=[[:space:]]*/etc/asterisk/custom/conlog\.sh D[[:space:]]*$|d' "$RPT"
    grep -q 'conlog\.sh' "$RPT" && warn "Some other line in $RPT still mentions conlog.sh; check it by hand"
    /usr/sbin/asterisk -rx "module reload app_rpt.so" >/dev/null 2>&1 || warn "Could not reload app_rpt"
    note "rpt.conf lines removed (backup: $RPT.bak-connect-lookup-remove-$STAMP)"
  fi

  # 2. services
  local s   # one at a time: when one of them is not on the node (an older install), a single command for all would stop none
  for s in connect-lookup-live.service connect-lookup-clean.timer connect-lookup-checkver.timer connect-lookup-macro.service connect-lookup-keyed.service connect-lookup-announce.service connect-lookup-panel.service; do stop_ours "$s"; done   # 1.9.9: only units that carry our marker
  rm_ours "$UNITDIR/connect-lookup-keyed.service" "$UNITDIR/connect-lookup-announce.service"
  remove_trials
  rm_ours "$UNITDIR/connect-lookup-live.service" "$UNITDIR/connect-lookup-clean.service" "$UNITDIR/connect-lookup-clean.timer" \
        "$UNITDIR/connect-lookup-checkver.service" "$UNITDIR/connect-lookup-checkver.timer" "$UNITDIR/connect-lookup-macro.service"
  rm_ours "$UNITDIR/connect-lookup-panel.service"
  systemctl daemon-reload
  note "services removed"

  # 3. scripts and page; first put aside what a reinstall uses again
  if [ "$DELALL" != 1 ]; then
    local oldhash
    oldhash=$(sed -n "s/^[[:space:]]*'hash'[[:space:]]*=>[[:space:]]*'\([^']*\)'.*/\1/p" "$WEB/$ACCESS" 2>/dev/null | head -n1)
    if [ -n "$oldhash" ] || [ -s "$CUSTOM/qrz.conf" ]; then
      install -d -o root -g root -m 700 "$KEPT" || warn "could not make $KEPT; the switch password and QRZ login must be set again after a reinstall"
      [ -n "$oldhash" ] && ( umask 077; printf '%s\n' "$oldhash" > "$KEPT/switch-hash" )
      [ -s "$CUSTOM/qrz.conf" ] && install -o root -g root -m 600 "$CUSTOM/qrz.conf" "$KEPT/qrz.conf"
    fi
  fi
  rm_ours "$CUSTOM/conlog.sh" "$CUSTOM/live.sh" "$CUSTOM/track.sh" "$CUSTOM/names.sh" "$CUSTOM/topology.php" "$CUSTOM/checkver.sh" "$CUSTOM/macro.sh" "$CUSTOM/whokeyed.py" "$CUSTOM/announce.py" "$CUSTOM/keyed-watch.py" "$CUSTOM/panel-ami.php"
  rm -f "$CUSTOM/qrz.conf"
  rmdir "$CUSTOM" 2>/dev/null
  # the Full control / Read-only switch goes away with the page: leave the panel on Read-only, never on Full control with no switch
  local ro_set=0 adb aid aro
  if [ -r "$WEB/$ACCESS" ] && command -v php >/dev/null 2>&1; then
    read -r adb aid aro < <(php -r '$c = include $argv[1]; if (is_array($c) && isset($c["db"], $c["id"], $c["ro"])) echo $c["db"], " ", (int)$c["id"], " ", (int)$c["ro"], "\n";' "$WEB/$ACCESS" 2>/dev/null)
    if [ -n "$aro" ] && [ -f "$adb" ]; then
      case "$(app_level_write "$adb" "$aid" "$aro")" in
        set|same) ro_set=1; note "panel set to Read-only (visitors can only look)" ;;
        *) warn "could not set the panel to Read-only - check the visitor level in the app's own settings" ;;
      esac
    fi
    # 1.7.2: the connect app's visitor level, which the switch also set, goes to Read-only too
    local mdb mid mro
    read -r mdb mid mro < <(php -r '$c = include $argv[1]; if (is_array($c) && !empty($c["mdb"])) echo $c["mdb"], " ", (int)$c["mid"], " ", (int)$c["mro"], "\n";' "$WEB/$ACCESS" 2>/dev/null)
    if [ -n "$mro" ] && [ -f "$mdb" ]; then
      case "$(app_level_write "$mdb" "$mid" "$mro")" in
        set|same) note "the connect app's visitor level set to Read-only" ;;
        *) warn "could not set the connect app's visitor level to Read-only - check it in the app's own settings" ;;
      esac
    fi
  fi
  if grep -q "$MARK" "$WEB/index.php" 2>/dev/null; then
    # 1.9.9: the files this installer (any version) writes there, by name; anything else in the folder stays, and so does the folder
    local wf
    for wf in index.php panel.css panel.js panel-words.txt panel-remove.txt panel-macros.js "$ACCESS" ".ht-$ACCESS.tmp" .favorites-seeded panel/index.php; do rm -f -- "$WEB/$wf"; done
    # the panel choice is removed only when it is the one this installer set (the built-in panel); a page the owner chose stays
    [ "$(head -n1 "$WEB/panel.txt" 2>/dev/null | tr -d '\r')" = "$FBPATH" ] && rm -f -- "$WEB/panel.txt"
    rmdir "$WEB/panel" "$WEB" 2>/dev/null
    if [ -e "$WEB" ]; then warn "$WEB still holds files that are not StumpyWare's, so the folder was left in place:"; ls -A "$WEB" >&2; else note "web page removed"; fi
  fi

  grep -q "$MARK" "$TMPF" 2>/dev/null && rm -f "$TMPF"
  rm -rf "$RUNDIR"
  rm -rf "$FBRUN"
  rm -rf "$LOGDIR/stats-cache" "$LOGDIR/topology.json" "$LOGDIR/topology.lock" "$LOGDIR/keyed.txt" "$LOGDIR/keyed.tmp" "$LOGDIR/links.txt" "$LOGDIR/links.tmp" "$LOGDIR/monitor.txt" "$LOGDIR/monitor.tmp" "$LOGDIR/latest-version.txt" "$LOGDIR/latest-version.txt.tmp" 2>/dev/null

  rm -rf "$CARDDIR/names"
  [ "$DELALL" = 1 ] && rm -f "$CARDDIR/keyed-switch"
  # 4. history is only deleted when asked (the daily logs are in $HIST; older versions, or a node that could not write there, kept them in $LOGDIR)
  if [ -d "$LOGDIR" ] || [ -d "$HIST" ]; then
    if [ "$DELHIST" = 1 ]; then
      rm -rf "$LOGDIR" "$HIST"; rm -f "$CARDDIR/.favorites-seeded"; rmdir "$CARDDIR" 2>/dev/null; note "history deleted"
    else
      note "history kept in $HIST and $LOGDIR (to delete it too, run the uninstall again with  --delete-history )"
    fi
  fi

  # 5. with --everything nothing of ours stays, not even what a reinstall would use again
  if [ "$DELALL" = 1 ]; then
    rm -rf "$KEPT" "$CARDDIR/keyed-switch" "$CARDDIR/stats-rate.txt" "$MACRODIR" "$FBDATA" "$BK" /var/backups/stumpyware-rollback /var/lib/systemd/timers/stamp-connect-lookup-*.timer
    rm -f "$CARDDIR/.favorites-seeded" "$RPT".bak-connect-lookup-*
    rmdir "$CARDDIR" 2>/dev/null
    if [ -e "$CARDDIR" ]; then warn "$CARDDIR still holds files this installer does not know; look at them by hand:"; ls -A "$CARDDIR" >&2; fi
    say ""
    say "StumpyWare has been removed completely: history, buttons, its own favorites and settings, and all saved copies."
    say "Check:  sudo grep -n conlog $RPT   (no output is correct)"
    return 0
  fi

  say ""
  say "StumpyWare has been removed. Other pages on this node, and your favorites, were not touched."
  [ -d "$KEPT" ] && say "Your Full control password (scrambled) and QRZ login, if you had them, were put aside for a reinstall. To delete them too: --uninstall --everything"
  compgen -G "$MACROS*.txt" >/dev/null && say "Your Quick actions button list was kept in $MACRODIR (it is used again if you reinstall)."
  if [ "$adb" = "$FBDB" ]; then
    [ "$ro_set" = 1 ] && say "The built-in panel was left on Read-only. Its settings file stays in $FBDATA."
  else
  if [ "$ro_set" = 1 ]; then
    say "The app's visitor level was set to Read-only; you can change it in the app's own settings."
  else
    say "The app's visitor level (Full control or Read-only) was left as it is; you can change it in the app's own settings."
  fi
  fi
  say "Check:  sudo grep -n conlog $RPT   (no output is correct)"
}

# ----------------------------------------------------------------------
#  Main
# ----------------------------------------------------------------------
for a in "$@"; do
  case "$a" in
    --yes|-y)          YES=1 ;;
    --qrz)             QRZ=1 ;;
    --password)        PWSET=1 ;;
    --no-version-check) VERCHK=off ;;
    --version-check)   VERCHK=on ;;
    --check)           MODE=check ;;
    --uninstall)       MODE=uninstall ;;
    --delete-history)  DELHIST=1 ;;
    --everything)      DELHIST=1; DELALL=1 ;;
    -h|--help)         usage; exit 0 ;;
    [0-9]*)            case "$a" in *[!0-9]*) echo "The node number must be digits only: $a" >&2; exit 1 ;; esac; NODE="$a" ;;
    *)                 usage; die "Unknown option: $a" ;;
  esac
done

[ "$(id -u)" -eq 0 ] || die "Please run this with sudo, for example:  sudo bash $0 123456"

if [ "$MODE" = uninstall ]; then
  do_uninstall
  exit 0
fi

if [ "$PWSET" = 1 ]; then
  do_password
  exit 0
fi

[ -n "$NODE" ] || { usage; die "Please give your node number, for example:  sudo bash $0 123456"; }
[[ "$NODE" =~ ^[0-9]{3,7}$ ]] || die "'$NODE' does not look like a node number."

say "StumpyWare installer $VERSION - node $NODE"
say ""
preflight

if [ "$MODE" = check ]; then
  say ""
  say "All checks passed. Nothing was changed. Run again without --check to install."
  exit 0
fi

say ""
say "This will:"
say "  1. Put the web page in $WEB, with StumpyWare's control panel beside it"
say "  2. Add seven small helper scripts in $CUSTOM"
say "  3. Add a background service, a daily cleanup job and a daily version check (systemd),"
say "     and a tiny folder in RAM ($RUNDIR) for the files that change every few seconds"
say "  4. Add two lines (connpgm and discpgm) to the [$NODE] section of"
say "     $RPT, after saving a backup copy, and reload app_rpt"
say "  5. Add a Full control / Read-only switch at the top of the panel and offer to set its"
say "     password (press Enter to skip). On a first install the panel starts on Read-only."
say "  6. Add a Quick actions box of saved buttons below the panel's Favorites list (they work only"
say "     on Full control), with a small service that runs them; the list is kept in $MACRODIR"
say "  7. Put StumpyWare's own built-in panel there (a small service reads the node's status). If the"
say "     connect app is installed, it keeps working on its own page; the panel shares its Favorites list"
say "Nothing else is changed. The connect app and your other pages are left alone."
say ""
ask "Install StumpyWare for node $NODE?" || cancelled

do_install
