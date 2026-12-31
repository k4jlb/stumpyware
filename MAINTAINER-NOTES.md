# Maintainer notes (for K4JLB) - StumpyWare 1.9.8

Two parts: (A) how the program is built, (B) how to publish an update.
Friends just download the new installer and run it again; it updates in place.

## A. How StumpyWare 1.9.8 is put together

**One file does everything.** `install-connect-lookup.sh` contains the web page, the
background scripts and the service files. Running it writes them to the node. It keeps
the old names (`connect-lookup`) for the installer, the folder and the services on purpose,
so updates replace old installs cleanly. The product name is StumpyWare.

**Standalone.** The page is StumpyWare's own built-in panel and shows on every node,
with or without AllScan. AllScan is never changed. If it is there, the favorites list is
shared; the typed Description is not. AllScan is only credited (README) and optional.

**Who is keyed (1.7.36).** Scripts `whokeyed.py`, `keyed-watch.py` and `announce.py` in
`/etc/asterisk/custom/`; services `connect-lookup-keyed` and `connect-lookup-announce`; the box
setting is `/var/lib/connect-lookup/keyed-switch`. The installer's `--uninstall` and the rollback
helper both handle them. Since 1.7.38 the box is ticked by default (tmpfiles: `1` when the file is made, `w!` at every boot; an empty
file becomes `1` at install), `Full control` counts only with the signed `cl_perm` cookie (`macro_full()`, the panel's `full_on()`), and
`hamvoip()` in `whokeyed.py` reads `soft` from `topology.json` to stop asking HamVoIP stations after `MUTE` unanswered questions.

**App Users (1.9.0).** Panel code in `panel/index.php` (`cf_*` functions, `?callfavs=1`, `?wideclaim=1`, `?widepost=1`, `?wideids=1`). Files in `/var/lib/connect-lookup/panel/`: `callfavs.txt` (the list), `callseen.json`, `callhubs.json`, `wide-every.txt`; short-lived state in `/run/connect-lookup-panel/` (`wide-*`, `fbatch-*`, `elogins*`). One owner of the AllStarLink search at a time (page lease or node scan, decided under `wide-claim.lock`); a finished round waits as `cp=1` in `wide-state.json` until it is written; old/future time stamps count as expired (`wide_fresh`, `wide_mt_age`). Add/Remove run behind `full_on()` + `same_site()`. The registered name of the phone app is never used in files or on the page.

**Where things live on a node**
- Web page: `/var/www/html/connect-lookup/` (Apache + PHP; the installer adds them if missing).
- Scripts: `/etc/asterisk/custom/` (`live.sh`, `names.sh`, `track.sh`, `macro.sh`,
  `checkver.sh`, `panel-ami.php`, `topology.php`).
- Services (systemd, names start with `connect-lookup-`): `live`, `panel`, `macro`,
  plus timers `clean` and `checkver` (once a day: reads `VERSION` on GitHub).
- Saved data on the card: `/var/lib/connect-lookup/` with `history/` (24 h list),
  `macros/` (Quick actions buttons), `panel/` (favorites, settings, Full control password
  hash) and `names/` (callsign and name lists). Updates never touch history, macros,
  panel settings or the password.
- Log folder `/var/log/asterisk` holds the working copies. On Pi images it is a small
  RAM disk (tmpfs, about 32 MB) that is emptied at every boot. That is why the name lists
  are also kept on the card (`names/`): `live.sh` restores them at start if they are
  missing and saves them whenever they change (never with a shorter list).

**Blank rows are looked up live (new in 1.7.8).** Every node does this alone, with no
dependence on the history or on an EchoLink module:
- EchoLink stations (3NNNNNN) with no name: asked on echolink.org (`live.sh`).
- AllStarLink nodes with no callsign in the node's own list (`astdb.txt`): asked on
  api.allstarlink.org (`live.sh`; since 1.8.7 the new address first, the old stats.allstarlink.org only as the fallback).
- Names and towns from callsigns: with a QRZ login (`qrz.conf`) QRZ is asked first and its name is kept
  as it is (any number of words; `peopleqrz.txt`, `peopleqrzmiss.txt`, at most 10 a run); without one:
  callook.info, then HamDB and RadioID (a one-word name is asked again about once a day, the longest
  name wins) (`names.sh`). "United States" is never put in a place.
- Looks at Connected now and today's and yesterday's history logs.
- Limits: about 8 EchoLink and 5 AllStar web asks a minute. No answer from the site
  (network down, error) = try again in 5 minutes, never remembered as "unknown". A real
  "nobody knows" = again after 1 h, then 6 h, then once a day (`elmiss.txt`, `aslmiss.txt`,
  `peoplemiss.txt`). The installer deletes these "miss" lists so old blanks are asked again.
- The node must reach echolink.org, api.allstarlink.org (or the old stats.allstarlink.org) and callook.info.

**Rules that must not be broken**
- Left side of the page (the connected-stations display code) stays byte for byte the same
  unless a change is asked for. Check it by comparing the old and new installer text.
- The page never scrolls sideways.
- No node number, login, password or QRZ login of your own goes into any shipped file.
- GPL-3.0, README credits AllScan, keep the "use at your own risk" notice and the AI note.
- Plain wording for users. Fewer, batched releases.

**Phone layout (new in 1.7.18).** Everything is under `@media (max-width:700px)` or gated, so a PC is unchanged:
the page CSS (class `hh` on the "Last 24 hours" heading, search bar and table puts them after the panel;
`#main` becomes `display:contents`), a small script (rows with no call sign get class `nocall` so the node
number shows; `#histBody.cap` hides rows after the 10th; the `#histMore` button toggles it) and the panel
rules in `panel.css`, which apply only under `html[data-cl-ph]` (the page's `dress()` sets that attribute on
the panel only on a phone-sized screen). `index.php` reads `panel.css` with a 60000-byte limit (was 20000: the
file passed 20 KB in 1.7.18 and its tail was cut off). Keep `panel.css` below that.

**1.7.24.** Hide rule in the page JS: `bareNode()`, `csWord()`, `CS_RE` (wide callsign shape), `realCall`, `realName`; `data.sessions` is normalised at the top
of `buildTables()` (callsign from the description start). Clear history IIFE (`pend`): `all` or 1-7 digits only. Block/Unblock/incoming: PHP `?blk=1`
(POST JSON `{a,n}`, header `X-CL-Blk: 1`, needs `macro_full()`) writes a `blk-<id>` request file into `/run/connect-lookup/macro-q`; `macro.sh blk_do()`
runs `database put/del/show denylist/<node>`, `database show allowlist/<node>`, `rpt cmd <node> cop 49|50 x`, and keeps the incoming state only while
Asterisk's start time is unchanged (`/run/connect-lookup/incoming.txt`). Nodes-linked text: span `.cl-lkt` in `.twrap` (outside the table; never change
heading text, `linkCall()` depends on it); the panel emits the row for 1+ links (`tr.cl-one` for one link, hidden on phone). Unproven on a real node: see CHANGELOG.

**1.7.23.** Bounce fix: the built-in panel's `poll()` fires a `cl-redraw` event on its document after `draw()`, `favLinked()` and
`favTxLive()`; the page's `dress()` attaches a listener once per iframe document (`d.__clRd`) and runs itself synchronously, so the hidden Mode
column (`cl-mc`), the `cl-lk` "nodes linked" row, the callsign links and the tags are in place before the next paint (before, the 100 ms timer
did it and the rebuilt table was 18-51 px taller for ~80 ms). Test: wrap `fetch('?st=1')` to flip rx/tx and sample the Favorites box top with
requestAnimationFrame. Night scroll bars: `scrollbar-color:#2e3b4d #10161e` on `.hscroll`, `#nscroll`, the page (when it scrolls) and the panel
(`html:not([data-cl-day]):not([data-cl-cls])`).

**1.7.22.** PC panel only: in the connection table a Node info cell that starts with `a.cl-qrz` gets a hanging indent
(`td:has(> a.cl-qrz:first-child)`, `--cl-cw`-style variable `--cw:5.6em`, `text-indent:-var(--cw)`, the link `min-width:var(--cw)`), so
descriptions start on one line; `th:nth-child(2)` is 52% wide and columns 3+ have `padding-left:12px`. Three CSS rules in panel.css, no JS.

**1.7.21 (looks and small fixes).** Page CSS: a PC block `@media (min-width:1101px) and (min-height:640px)` makes `body.wp:not(.cls)` a
100vh flex column (`#cardNow` max 55% with inner `#nscroll`, `#cardHist` fills with `#hscroll`, `#panel` static); every rule in it
is gated `:not(.cls)`. **Classic** = `body.cls` (localStorage `cl-cls`, set by `#clsBtn`; the page's `dress()` sets `data-cl-cls` on the panel):
night-only color overrides (`#111`, `#161616`, `#2a2a2a`...) in the page CSS and in panel.css, plus the old scrolling (the fixed-height block
is off, `.hscroll`/`#nscroll` overflow visible, panel sticky, `#cl-favscroll` overflow visible so the whole panel scrolls). Same DOM and JS in
both looks, so requests are identical (195 per 30 s in the sandbox). Night colors: card `#10161e`, page `#0a0f15`, line `#1b2633`, text `#d3d8df`;
day: card `#e6eaef`, page `#d9dfe6`. The panel's Mode column cells get class `cl-mc` (hidden by CSS, still read by the tint logic). Mode tint
mapping is swapped on purpose: `data-cl-mode="T"` (connected) tints Disconnect, `"N"` (not connected) tints Connect; `pick()` and the
connection-table click set `nKey = null` so every click restarts the 5 s tint. CPU Temp (1.7.21-1.7.24 only; see 1.7.25): `#cl-temp` gets an inline `color !important` above 120 F
(the F number is read from the app's `#cputemp` text). Phone: `dress()` sets the iframe height to the panel body height (no inner vertical
scroll) and `overflow-x:hidden` guards page and panel. The terminal theme tried in rc2 was removed in rc3.

**New look (1.7.20).** Display only; the page's data and the node's scripts are unchanged. In `index.php`: the title,
top bar and summary pills are in `#top` (above `#wrap`); the two lists are `section.card`s (`#cardNow`, `#cardHist`;
`#hscroll` wraps the 24 h table and makes its heading sticky on a PC); `updSum()` fills the summary pills; the
"Direct" text is wrapped in `span.pill`; `syncBar()` lines the panel's top bar up with the panel's scroll bar. The
phone rules (1.7.18) are unchanged apart from flattening the cards. In `panel.css` the whole 1.7.20 block sits just
before the day-mode block and uses CSS variables `--cl-*` (set in `html` and `html[data-cl-day]`) so night and day
share one set of rules; everything is gated by `html:not([data-cl-ph])`, so a phone is untouched. The old `#111`
panel color is now the card color `#161d27`. Hover colors on Connect, Disconnect and Monitor are the last three rules
(double `#nodeForm#nodeForm` to beat the older mode-tint rules). The new-station flash starts at .36 (night) / .32
(day) instead of .55 / .5.
Later in the 1.7.20 work: on a PC the panel's `table.favs` is wrapped by `dress()` in `#cl-favscroll` (the only
scrolling part; `body` is a flex column of height 100vh, `table.favs{overflow:visible}` is needed for the sticky
heading, and the Quick actions box is moved back out below it); `syncBar()` also sets the panel's height. A linked
favorite is detected by the app's own green inline background on `td.nodeNum` (read from the inline style, not the
computed one); the cell is then made transparent by CSS and a navy tag is drawn with `td.cl-gn::before`, its width
from `--clw` (digit count). Edit macros is moved next to `#astrestart` into `#cl-botrow` on a PC only. In the page,
`#cardHist` is a grid on a PC so the search and Clear history boxes (`.histbar`) share the heading line; the Clear
history box shows only the placeholder "Clear history" there (set by script, Enter starts it as before).

**Towns and EchoLink callsigns (new in 1.7.17).** `names.sh` asks again for a saved name that has no
town (`peoplelocmiss.txt`, 1 h / 6 h / daily ladder), and for favorites that are not connected now (reads
the favorites file, never writes it; at most 20 per run). For EchoLink favorites it asks echolink.org with the
ID WITHOUT the leading 3 (at most 8 per run, `elmiss.txt`) and keeps the answer in `elnames.txt`. The
Favorites page shows the callsign's town only where the node list gives no location (`el_town()` and
`el_saved()` in the panel PHP). `topology.php` retries a stalled stats request once with TLS 1.2
(`stats-tls12`, 6 h) and pauses the retry 10 minutes after both stall (`stats-t12fail`).

## B. How to publish an update

1. **Test first on the test node** (not a real one). Copy the new installer there, then:
   `sha256sum install-connect-lookup.sh`, then
   `sudo bash install-connect-lookup.sh YOURNODE --check`, then install it with
   `sudo bash install-connect-lookup.sh YOURNODE --yes` (the node number is required).
   Before installing, make a backup: `sudo tar czf ~/connect-lookup-before-NEW.tgz /var/lib/connect-lookup`.
   Check the page (Ctrl+F5), Connected now, Last 24 hours, a blank EchoLink row, and on a
   Pi image a reboot (names must come back).
2. **Publish** by opening a pull request on a branch (Jerry merges it), or upload to GitHub by hand at https://github.com/k4jlb/stumpyware/upload/main
   (main folder) and https://github.com/k4jlb/stumpyware/upload/main/docs (docs folder):
   - main folder: `install-connect-lookup.sh`, `README.md`, `CHANGELOG.md`, `MAINTAINER-NOTES.md`
     (and `ROLLBACK.md`, `stumpyware-rollback.sh` only if they changed).
   - docs folder: `STEP-BY-STEP-GUIDE.txt` (it must go into `docs`, not the main folder).
   Write a short note in the "Commit message" box and click **Commit changes**.
3. The README and the guide hold the installer's `sha256sum`. They must match the new file.
4. `CHANGELOG.md` gets a dated entry at the top.
5. **Check GitHub really serves the new file** before step 6 (the part after the question
   mark skips GitHub's held copy). The line it prints must equal the checksum in README.md:
   `curl -fsSL "https://raw.githubusercontent.com/k4jlb/stumpyware/main/install-connect-lookup.sh?x=$(date +%s)" | sha256sum`
6. **LAST:** upload/edit `VERSION` to the new number (digits and dots only, one line, for
   example `1.7.8`). Only after the installer is on GitHub, so nobody is told about a
   version they cannot download yet. Once a day each node reads `VERSION`; if it is newer,
   the page shows a red "get it on GitHub" link. To see it right away on a node:
   `sudo -u asterisk /etc/asterisk/custom/checkver.sh` (prints `Newest published version: ...`),
   then Ctrl+F5.
7. **Make the version numbers line up** everywhere: `VERSION="..."` near the top of the
   installer, `VERSION`, README (checksum and the "SW x.y.z" corner note), CHANGELOG,
   `docs/STEP-BY-STEP-GUIDE.txt`, this file.

## C. Rollback

`stumpyware-rollback.sh` (with `ROLLBACK.md`) is a separate helper, not part of the
installer. `sudo bash stumpyware-rollback.sh --save` keeps the program files that are
installed now (one copy, in `/var/backups/stumpyware-rollback`); `--restore` puts them
back; `--status` shows both. It never touches favorites, buttons, history or the
password. Also keep the data backup from step 1 (`.tgz` of `/var/lib/connect-lookup`).

## C2. What is in this repository

- `install-connect-lookup.sh` - the one installer (also does `--uninstall`, `--check`, `--password`, `--qrz`). Its name stays.
- `stumpyware-rollback.sh`, `ROLLBACK.md` - the separate rollback helper.
- `README.md` - short front page (Install, Back up, Remove, then everything else folded under More).
  `CHANGELOG.md` - what changed in each version (the README no longer repeats it).
- `docs/STEP-BY-STEP-GUIDE.txt` - guide for beginners. `VERSION` - the number nodes read once a day.
- `tests/uninstall-test.sh` - installs on a fake node in a throwaway container, then proves what `--uninstall`,
  `--uninstall --delete-history`, `--uninstall --everything` and the rollback helper remove or leave behind
  (`STUMPYWARE_TEST_CONTAINER=yes bash tests/uninstall-test.sh [OLD-INSTALLER.sh]`). Run it before a release.
  Not covered: real systemd, real hardware, real lookup sites.

What each removal leaves (proven by that script): plain `--uninstall` keeps history, Quick actions, panel
favorites/settings, the set-aside password (`kept/`), the `rpt.conf` backups, `/var/backups/connect-lookup`
and the rollback copy; `--delete-history` also deletes the history; `--everything` leaves nothing.

## D. Build notes (for Claude)

The installer is assembled from pieces (page, AMI/panel PHP, shell scripts) into one file.
Test builds are named `-rcN` and tested in a sandbox with a fake node first, then on the
test node, then on the Pi image with the RAM log folder. The final release is the last
`-rc` with only the `VERSION` label changed (check with `diff`). Keep the release folder
with a `SHA256` file. Jerry uploads by hand; copies of the upload files go to
`C:\Users\jlbog\Downloads` and the Library folder `GITHUB-UPLOAD-x.y.z`.

Never put a node number of your own, a login name, a password or a QRZ login in any of
these files. The installer only ever uses the node number its user types.

**1.7.25.** CPU Temp: the panel still builds `#cl-temp` (text, 135/170 F colors) and hides it on a PC (`html:not([data-cl-ph]) header #cl-temp`); the page's `dress()` mirrors its text into `#cl-cpu`, a span appended to `#top` (order 6, right end, white night / dark day, orange from 135 F, red from 170 F; hidden on phone). `#sw-mark` stays in the panel page (CSS keys on `body:has(#sw-mark)`) but is clipped on a PC. Slash calls: names.sh `slashbase()` (one slash: `CALL/SUFFIX` with suffix A-Z, QRP, MM, AM or a digit gives CALL; `PREFIX/CALL` gives CALL; anything else gives nothing) and the page's `cs_key()` give the same key for people.txt / peopleloc.txt. Block and Unblock share `min-width:6.55em`. `.cl-lkt` left is anchored only on rows with a callsign link (td left + padding-left + the space after the link; last value kept when no such row), so a row changing its text cannot move it. Stop/Allow incoming: `incMark()` sets `inc-on` on `#blkStop` (red, `clpulse` fade) when stopped; Allow shows a check when allowed and "?" when unknown. State is only the last command sent (`/run/connect-lookup/incoming.txt`, tied to the Asterisk start time).

**1.7.26.** Incoming state: `macro.sh blk_do` (INC) first reads `rpt stats @NODE@` (line "Incoming connections....: ENABLED|DISABLED", app_rpt `rpt_cli.c`; the flag `noincomingconns` is set by cop 49/50 and lives in memory only), then falls back to the last-command record (`incoming.txt` + Asterisk start time); `incMark()` shows "unknown" as allowed (check mark). Favorites sort: the panel PHP puts `data-s1` (node), `data-s2` (name), `data-s4` (location) on `td.nodeNum` (description = `data-fav-desc`); the panel JS `applyMain()` / `sortMain()` sort `#favs` rows by those keys (col 0 = list number), ties by list number, descending keeps ties in list order, arrows via `mainArrows()`, choice in `localStorage cl-favsort` ("2a" = column 2 ascending). The headings keep their `?fs=` hrefs (updated to the next direction) as a fallback. Rx% / LCnt sort is separate (`sortStats`) and clears the main arrow.

**1.7.34.** Server side only. topology.php: `stats_rate()`/`stats_slot()` (flock count files /run/connect-lookup-panel/asks-fav for the web user and /run/connect-lookup/asks-topo for asterisk, fail-open), `--slot` mode (live.sh stops only on exit 1), 429 marker shared by both sides, newcomer placed by its own stats record, one-direct-link inference, `public_node()`; stats-rate.txt optional per-node cap. panel-ami.php: lq_grade limits per README (loss 1/5 %, spread 100 ms orange, one-way 400 ms orange, half-measured gray), LQ_EVERY 21, loss age 10 min.

**1.7.33.** `lq_ident()` (panel-ami.php) runs only when several links/lines share an address: `core show channels concise` names the node on a line (extension for lines we called, caller number for lines that called us; netstats cuts the channel name at 25 characters, a line is named only when exactly one channel fits), then `rpt lookup <node>` gives the dialed port for links we called (kept 600 s); `lq_match()` uses the node, then the port, then who called. Still unclear = gray with the reason.

**1.7.32.** `net_ping_start` runs `timeout -k 1 11 ping ...` inside the command substitution (proc_terminate of the wrapper does not stop a child ping). `LQ_STAY` 10000 -> 15000 (dot box close delay); on a phone a touchstart/touchmove/scroll/click inside `#cl-lq-pop` calls `lqLater()` again. Known limit: `RPT_LINKS` / links.txt is refreshed by app_rpt only on local connect/disconnect/key (`rpt_update_links`; an incoming "L" frame stores the list but does not refresh the variable), `rpt nodes` and XStat are fresh but sorted. `own_groups` keeps only stations still in live.txt; newcomers fall back to the stats chain. No frame names the talker behind a hub (capture on a real node, Dec 22). The IAX text frames are not encrypted on these nodes.

**1.7.31.** `lq_fresh()`: rtt == 1000 with jitter 0/0 and 0 packets both ways is chan_iax2.c DEFAULT_RETRY_TIME (set at call creation, replaced at the first PONG), not a measurement: `lq_grade` skips it (gray, reason), output carries `fresh` and rtt -1, the popup shows "not measured yet".

**1.7.30.** `lq_hold()` now keeps `hist` (last 5 real readings): worse = 3 of 5 worse than the shown color (mildest shown), better = last 3 in a row better (worst shown); gray readings are neutral (`ncnt`, 3 in a row make it gray); leaving gray = 3 real readings (worst); instant clear for reasons starting "the link is still connecting" or "no ping came back". `lq_update` resets after 45 s without a page but keeps the reconnect timestamps (`last` is re-based). Own check: `net_loss()` (outage rounds kept out of the window, denominator at least 20), `net_reasons()` (pure grading, `NET_LOSS_O/R` = 5 / 15 %), the ping command also runs a TCP 443 check when nothing came back (`tcp-ok` = pings blocked, gray). On/off outages: `net_flap()` over the last 10 rounds (`NET_FLAP_N`). A ping left unread when the page closed is dropped at the 45 s reset. Popup: redrawn only when the signature (`_sig`) changed. Tests: `sim30.php` (replays scenarios against 1.7.29 and 1.7.30, writes behavior-table.md), `reason-test.sh`, `net-test.sh`.

**1.7.29.** `lq_hold()` (panel-ami.php) now keeps a run of readings: three in a row all worse (or all better) than the shown color change it (worse = the mildest of the three, better = the worst of the three; `sw` = that reading's reasons); a reading equal to the shown color resets; gray keeps the three-identical rule. `net_ping_start()` merges ping's stderr into the pipe (`2>&1`); an error such as "Network is unreachable" with no statistics is a red reading (sent 4, received 0, "the internet looks down"); anything else without statistics stays gray. Tests: `hold-t.php` (run by `reason-test.sh`), `net-test.sh` (internet-down case).

**1.7.28.** Link dots (panel-ami.php): `lq_hold()` is the one place for the three-reading hold and keeps `sw` (the reasons of the reading that set the shown color); `lq_shown_why()` picks them. `lq_grade()` writes each reason as number + limit + side + audio effect + `lq_cause()` (from the own-internet check, read first in the loop and passed to `lq_update`). `lq_match()` pairs links that share an address by IN/OUT against the netstats `FirstMsg` (`fm`: Tx:NEW = OUT, Rx:NEW = IN) and returns a reason for every gray one. `lq_netstats()` returns null on "No such command" and `lq_update` then asks again after 5 s. `lq.own` = the own internet check only (`lq.worst` keeps the worst link for reference). Test: `reason-test.sh` in the test harness (12,000 random readings; fails if any orange/red/gray dot has no proper reason).

**1.9.5, numbers of EchoLink stations.** The number a station is linked under (3 + 6 digits) stays the key inside: keyed marks, Disconnect, history. The number shown is looked up by callsign. `names.sh` asks echolink.org (exact match) and keeps `elnum.txt` (`CALL|number|time of last answer|misses in a row`; copy in `/var/lib/connect-lookup/names/`): 7 days after a good answer, else 1 h, 6 h, daily; no answer = 5 minutes quiet, nothing written. In the connect panel a status link carries `own` (3 + own number, when different) and `ok` (the linked number is known to be his own). `linkOf()` turns the Node# box into the link to act on: `?` = more than one station fits, `-` = the clicked station is gone; both send nothing. A clicked EchoLink row whose owner is not known counts as gone once it was missing in one status update, or was not looked at for 3 s. `taken()` refuses a call to a number somebody else is linked under.

**1.9.4, callsigns of EchoLink stations.** A number does not say who it is: Asterisk picks it by the caller's internet address. `announce.py` on the hub reads `echolink show nodes` and sends `K * <number> <1|0> 0 <CALLSIGN>`; when that station leaves, `K * <number> 0 0 -` three times (0, 1 and 5 s). `whokeyed.py` keeps them in `/run/connect-lookup/eltold.txt` (the hub's own are in `elown.txt`): number, callsign or `-`, last heard, first heard. A callsign heard before the station is in Asterisk's lists waits up to 130 s (`RPT_LINKS` is not renewed on a quiet node, so `live.txt` counts too). `live.sh` writes one line per visit to `history/elcalls.txt` (`-` = that callsign is over), puts a D and a C in the history log between two quick visits, and lists the numbers connected for 30 s in `elold.txt`. When a node appears in the hub's `live.txt`, all callsigns are said again after about 1 and 11 s (`Echo.news`; rounds 20 s apart, one message a second at most). The page names a new EchoLink visit by its number only after 30 s without a callsign, and after 140 s when a hub has given a callsign for that number in the last 3 days; this also holds for ended visits, on purpose, or Last 24 hours would show somebody else.

**1.7.27.** Links file: the keyed loop in `live.sh` reads `RPT_LINKS` and the names from `RPT_ALINKS` into `/run/connect-lookup/links.txt` (two lines, rewritten only when they change); `index.php` `own_groups()` turns it into "via <link>" (rules: only stations in live.txt, a station under two links or a link name twice leaves the stats answer alone, keyed.txt must be fresh). Asterisk refreshes RPT_LINKS on link connect, drop, key and un-key, not when a neighbour's list alone changes, so it can lag. Left red: in the panel hook (`window.panelKeyed`) the old `clSrc` keep-lit rule is gone and the panel row alone drives a link (`window.clAll` / `inPanel`; letter names too). Own-node check: `panel-ami.php` `net_update()` (ping -c 4 -i 0.3 started in the background every 15 s while a page is open, 20-ping window, same LQ_ limits, 3-read hold, traffic from /proc/net/dev on the default-route interface; `lq.net`, `lq.own` = worst of links and pings). Dot boxes: `lqShow/lqLater` in the main page (LQ_STAY = 10000 ms). EchoLink: `live.sh` names loop asks `echolink dbget nodename N` (ELMOD flag, one try per run on a node without the module). Test scripts are in the project's TEST-HARNESS (scripts-1.7.27).

**1.9.6, scrolling and banner.** The new look scrolls like Classic: no inner boxes (50-row cap script switched off with `if (false && ...)`; Favorites box rule now for every look). `.hscroll` keeps its sideways bar (no max-height); `#nscroll` gets class `hov` only while wider than its column. In the panel, `wcPass`/`wcDoc` no longer hand wheel clicks to the page while the panel itself can scroll. The keyed banner reads EchoLink numbers like the list (`data-num` now holds the number without the 3; display only). Old 1.8.5 wheel test fails by design. Released as the tested rc2 code with only the label changed.

**1.9.7, App Users node column.** `td.cl-nd` is the first cell of each App Users row (callsign is now cells[1]; the Add-favorite orange mark was moved to cells[1]). It is filled in the `?callfavs=1` status loop from `x.on` (stats link for 2000-2999999, "this node" for this node) or "EchoLink" when only `x.e` is set. Plain link, no click handler.

**1.9.8, lost packets on a link.** `lq_count()` (panel-ami.php) is the only source for loss, both for the dot and for the box. It uses netstats "lost" only. Not used: "dropped" (jitterbuf.c throws frames away on purpose to shorten its buffer) and the loss % (a running average that goes up 2 % at each un-key of a sender without an end mark, then stands still). What we receive: `lost` between two reads with the link keyed at both and no un-key in between (SawStat column 4, `uk`), divided by seconds * 50; read every `LQ_FAST` = 3 s while a link talks; at least 2000 packets, the last 10 minutes only. What they receive: their report, over at least 10 thousand packets, only if `rpt show version` is 3.4.1 or newer (app_rpt sends the end mark, AST_FRAME_CNG, since then). A color that came only from loss clears with the count (`lq_hold`). The own-node dot has its own class `i` (blue = good). Checked with Asterisk's real jitterbuf.c driven by made-up talk: true 0 / 0.2 / 1.6 / 6.8 % read 0.0 / 0.2 / 1.5 / 6.8 % on average; 1.9.7 read a perfect line from an old sender as 1.6 %. Late packets that miss their turn are not in Asterisk's lost number; they show in the jitter. The lost number can start again under the same line name (an IAX transfer calls `jb_reset`; netstats also cuts names at 25 characters): packets going back, or lost going back by more than `LQ_BACK` = 10, clears the history. A few back are normal (a late packet is taken off again). One gap counts as at most 10 lost (maxjitterinterps), so long drop-outs read low. Test: `php tests/link-loss-test.php`.
