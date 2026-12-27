# StumpyWare for AllStarLink 3 (ASL3) nodes

A web page on your own node that shows, live, **who is connected to your node right now**,
and who connected during the last 24 hours. It also has a panel to connect, disconnect,
monitor and keep favorites. Works on a Raspberry Pi or a VPS. Built by K4JLB.

**To install, you type one thing: your own node number.** You can remove it completely
with one command.

## Install (one line)

> [!TIP]
> **Install: copy this one line.** Log in to your node with SSH, paste it, and press Enter.
>
> ```
> read -rp "Node number: " N; cd /tmp && curl -fLO https://raw.githubusercontent.com/k4jlb/stumpyware/main/install-connect-lookup.sh && sha256sum install-connect-lookup.sh && sudo bash install-connect-lookup.sh $N --check && read -rp "Install on node $N? [y/N] " a && [[ $a =~ ^[Yy]$ ]] && sudo bash install-connect-lookup.sh $N
> ```

This is the one-line install. (Prefer to type each step by hand? See
**Install by hand** further down. Both end in the same place.)

What it does, in order:

1. Asks for **your own node number**.
2. Downloads the installer into `/tmp`.
3. Prints the installer's fingerprint (the long line of letters and numbers).
   **Compare it with the fingerprint shown under Install by hand below.**
4. Runs the look-only check, which changes nothing. (The line does not pause
   before this step. If you want to compare the fingerprint before anything runs,
   use the steps under Install by hand instead.)
5. Asks *Install on node ...? [y/N]*. If the fingerprint did not match, answer
   **n** (or anything but y) and get the file again. Type **y** to go on.
6. The installer itself asks once more (*Install StumpyWare for node ...?*). Type **y** again, and it installs.

The **connect / disconnect password** question (the installer calls it the
**Panel switch password**; see below) comes during step 6, only on
a first install. Type it twice; it is not
shown. Press Enter to skip it, and the panel stays on Read-only until you set one
later (see below). On an update it is not asked, because your saved password is kept. The
password is never part of the one line, on purpose.

To remove it later, see **Remove** below. It is one command (it asks you to type
**y** first, and keeps your saved history).

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Only when you want to remove StumpyWare.**
>
> ```
> sudo bash install-connect-lookup.sh --uninstall
> ```

(Run it from the folder that holds the installer, for example `cd /tmp` first
if you used the one line.)

To update, or to change the connect / disconnect password:

- **Update:** paste the same one line again and give the same node number as
  before. It finds your existing install, updates it in place, and keeps your
  saved history, your password and your Full control / Read-only setting. If the
  connect / disconnect password was already set up, it does not ask for it
  again. You answer the two y questions as before.
- **Change the connect / disconnect password** (the one that lets visitors
  connect, disconnect, monitor and use favorites; the installer calls it the
  panel switch password): the installer is only kept in `/tmp` until
  the node reboots or `/tmp` is cleaned. If it is still there, you can skip the
  download and run just the second command. Otherwise run both, in this order.
  Type the new password twice; it is not shown.

  ```
  cd /tmp && curl -fLO https://raw.githubusercontent.com/k4jlb/stumpyware/main/install-connect-lookup.sh
  ```

  ```
  sudo bash install-connect-lookup.sh --password
  ```

  If the installer is no longer in `/tmp`, run the download command above before
  the password command as well. If curl says it cannot write the file, run this,
  then try again:

  ```
  rm -f /tmp/install-connect-lookup.sh
  ```

## Good to know before you install

**Apache and PHP are installed for you if they are missing.** On a brand-new node the installer
adds the web server and PHP itself, tells you on screen, and asks nothing extra. If they are
already there, it does nothing about them.

**StumpyWare is a standalone program.** It does not need AllScan, and it does
not use AllScan to work. It shows its own built-in panel on the right on every
node.

**AllScan is only an optional extra:** https://github.com/davidgsd/AllScan.
If you already have AllScan on your node, StumpyWare leaves it as it is (its
own page still works) and the two share one favorites list. If you install
AllScan after StumpyWare, run the StumpyWare installer again so the favorites
list is shared.

## What you see on the page

- Node, callsign (click it to open the QRZ page) and the operator's name (names and towns are all shown with normal capitals)
- "Connected through": Direct, or which node the station comes through
- A station that connects while the page is open lights its row bright yellow and fades out completely in 8 seconds
- A small orange note ("reconnected 4 times in 24 h") under the description of a station that is connected now and has left and come back 3 or more times in the last 24 hours (the node cannot tell a dropped link from a hang-up, so it only counts the returns)
- A faded yellow (M) beside the node number marks a station that is only listening
  (monitor): a link your node is only listening to, a station only listening to your
  node, or a station further out only listening to the node it comes through.
  Yellow means your own node's monitor link; blue means another station's own report
  says it is listening
- Description and location, time connected, and how long
- EchoLink stations in light blue, with a small -E after the node number (shown without its leading 3);
  Web Transceiver callsigns work too, with a small -W after the name, in their own blue
- A red box around a station's row while it is transmitting (direct links)
- Node numbers open that node's bubble chart on the AllStarLink stats site (the
  link keeps the normal text color; it underlines when you point at it)
- A "Network map for node ..." link at the top, and the version number in faint
  letters above the title
- A checkbox at the top of the page, "Show who is keyed behind a link", that also marks
  the station talking behind a link (ticked by default)
- A panel on the right where you connect, disconnect, monitor and keep
  favorites, so you can do all of it on one page (always shown). It is
  StumpyWare's own built-in panel on every node; if your node also has the
  connect app, that app stays installed and shares its favorites list
- A count beside each heading; the page refreshes itself every few seconds
- A notice when a newer version is published here: once a day the node reads one
  line from this repository (`VERSION`), and if it is newer than the one you run,
  the "Version" line at the top of the page says so, with a red "get it on GitHub"
  link (to this page) that fades slowly in and out. It only tells you; nothing installs by itself

In plain words: if you are a ham looking for a way to see who is connected to your
AllStar node, a connection log, or a live node dashboard for AllStarLink 3 on a
Raspberry Pi or a VPS, this is it. AllStar and EchoLink stations both show, and it
runs alongside AllScan and Allmon3 without changing them.

(Formerly called Connect Lookup. This GitHub page used to be github.com/k4jlb/connect-lookup,
and that address still forwards here. The file names and the web address on your node
stay the same, so nothing changes for nodes that already have it.)

## Install by hand (step by step)

Run these on your node (log in with SSH first). Replace `123456` with **your**
node number. Each command goes on its own line; wait for it to finish.

Download the installer (use whichever of the two works on your node):

```
wget https://raw.githubusercontent.com/k4jlb/stumpyware/main/install-connect-lookup.sh
```

```
curl -fLO https://raw.githubusercontent.com/k4jlb/stumpyware/main/install-connect-lookup.sh
```

Check the download is intact. It should print exactly this:
`d2a79ec70062ec0707af37171dd43755e3473b594526b827f0834f19039db34c`

```
sha256sum install-connect-lookup.sh
```

Look only, changes nothing:

```
sudo bash install-connect-lookup.sh 123456 --check
```

Install:

```
sudo bash install-connect-lookup.sh 123456
```

It prints the address to open in a browser, for example
`http://192.168.1.50/connect-lookup/`. The page starts empty and fills in as
stations connect.

You can read the whole script in any text editor before running it. It
contains no passwords and nothing that belongs to anyone else's node; your
node number is the only thing that is filled in.

## New in 1.8

- **Fixed (Favorites after the stats site upgrade):** the AllStarLink stats site was upgraded on 2026-12-26 and no longer sends the online status, so the green mark in Favorites was lost. Favorites now ask the new multi-node stats call once for all favorites (at most 4 questions a minute) and keep the # Links numbers filling. After any "slow down" (429) answer every question to the stats site pauses for 5 minutes. The red activity mark is gone from Favorites for good (the stats site reports too late; stations linked to your node already show keyed on the left).
- **Changed:** clicking a node number in Favorites opens its page on www.allstarlink.org/stats.
- **Changed (Quick actions, PC view only):** the title sits in a gold-outlined box centered under Favorites, Restart Asterisk (blue outline, hand pointer, asks "Are you sure?") on its left and EDIT MACROS (red outline) on its right. Macros are uniform-width pills in their own card, as many per row as fit, light blue under the mouse. With no macros only the top line shows. A closing line ends the Favorites list. Phone layout is unchanged.
- **Fixed:** the right column of the page no longer jumps about 15 pixels sideways for half a second on every reload (the page measured the panel's scroll bar before the panel was styled).
- **Fixed:** Clear history accepts what the Node column shows (for example 306894, 306894-E, KV4NI, KV4NI-W) and says what was cleared. A callsign that is not in the Node column is refused.
- **Fixed:** Enter in the Node# box connects without touching favorites.
- **Fixed:** the login the node's helper services use to talk to Asterisk is now picked more carefully: templates are skipped, `#include` files are followed, and a login with command rights (admin first) is preferred.
- **Changed (safety):** Favorites changes are refused when the browser sends neither Origin nor Referer unless it says same-origin. rpt.conf is replaced safely with owner and mode kept, and a missing connpgm/discpgm line is put back. The two name-lookup jobs share one lock, the favorites file is backed up before any in-place rewrite, and the who-is-keyed socket timeout now follows the number of links.
- **Proven:** fresh install and updates from 1.7.11, 1.7.19, 1.7.25 and 1.7.26 on practice machines (with and without AllScan present), and the page layout in a real Chromium on a practice machine. The earlier test builds of this code ran on a real node (Arduino UNO Q).
- **Not proven:** an accepted Restart on a real node, anything on a node other than the test node, and accented letters in node names (still shown without accents, unchanged).
- **Added / Taken away:** nothing else.

## New in 1.7.38

- **Fixed:** a web, phone or EchoLink user could be named although somebody else was talking, for example when a hub played an announcement. If the node they are connected to runs StumpyWare and has announced them in the last hour, no name is guessed any more. When another station takes over from such a user, the right name now shows after about 1 second in testing (it was about 2.5 seconds).
- **Changed:** Full control now works only in a browser where the switch password was typed, for 8 hours. Before, one person turning it on opened the controls to everybody who had the page.
- **Changed:** "Show who is keyed behind a link" comes ticked, and is ticked again after a reboot. If you update from 1.7.36 or 1.7.37 and never touched the box, it becomes ticked.
- **Changed:** a station known to run HamVoIP that leaves three questions unanswered is not asked again until the who-is-keyed service restarts. A HamVoIP hub gets 10 questions instead of 40.
- **Added:** a new install asks once for your optional QRZ.com login. Press Enter to skip. Updates do not ask.
- **Known limit:** on a hub without StumpyWare, a web, phone or EchoLink user can still be named while the hub itself plays an announcement, if they are the only such user behind that link. AllStar gives nothing to tell the two apart.

## New in 1.7.37

- **Changed:** a web, phone or EchoLink user talking behind a link is now named even when the node they are on does not run StumpyWare, as long as they are the only such user behind that link and every node behind it has answered "not me". This is worked out, not reported by the user's node. With two or more such users behind one link no name is shown.
- **Changed:** that name appears in well under a second in testing (it took about 4 seconds), and the word "probably" is no longer shown; the row keeps a faint orange edge.
- **Fixed:** with only one node behind a link, the worked-out name (EchoLink in 1.7.36) could fail to appear at all.

## New in 1.7.36

- **Added: "Show who is keyed behind a link"** (a box at the top of the page, off until you tick it; one switch for the node). The station talking behind a link gets an orange line. It asks over AllStar silently: nothing goes on the air and no sound is recorded. With the box on, your node also tells linked StumpyWare nodes who is talking into it, so EchoLink and phone users can be named when their node runs this version with the box ticked.
- **Added:** "-H" after a callsign marks a HamVoIP node, when an answer already received shows it. No extra questions to the AllStar stats site.
- **Changed:** link dots start green while there is no reading yet; gray only if none arrives within 90 seconds.
- **Changed:** password prompts in the installer and on the page stand out in yellow, with fewer words.
- **Version 1.7.35 was never released;** its changes are all in 1.7.36.
- **Proven:** install, update, uninstall and reinstall with reboots on two nodes (Raspberry Pi 5 and Arduino UNO Q); password, favorites, history and rpt.conf unchanged by an update.
- **Not proven:** how fast names appear on a very busy hub or during a net; very large groups behind one link are named slowly or not at all unless their node runs this version.
- **Fixed:** the rollback helper `stumpyware-rollback.sh` now handles the two new who-is-keyed services.

## New in 1.7.34

**Changed (# Links and stations behind a link, server side only):**
- The Favorites page and the node each have their own limit on questions to the AllStarLink stats site (10 and 5 a minute; live.sh lookups come out of the node's 5). A higher limit is a per-node setting, off by default: `/var/lib/connect-lookup/stats-rate.txt` (for example `20 6`, at most 28 together; only for a node with its own internet address). When the stats site says "slow down" (429) both sides wait, and the page retries the same row instead of skipping it. Saved answers are used for 5 minutes. live.sh stops its lookups only when topology.php says no question is left (exit code 1).
- A new station behind a link is asked about itself first. With exactly one direct link, every station not placed otherwise comes through that link (only when both lists are under 15 s old). EchoLink, app and private stations are never asked about.

**Changed (link dots, panel service and pop-up text):** a color only when the evidence says the audio suffers. Lost audio: 1 % or more is orange, 5 % or more is red (or 0.5 % or more counted by the node itself). Arrival spread (jitter): 100 ms or more is orange, never red by itself. One-way delay estimate over 400 ms is orange, never red. Reconnects in 30 minutes: 1 orange, 3 red (unchanged). Loss older than 10 minutes does not count, and the pop-up shows its age. A link not yet measured in both directions is gray with the reason ("only half measured"). Readings are taken every 21 s (Asterisk pings every 21 s). The own-internet dot is orange over 800 ms round trip or over 30 ms ping spread; lost pings and outages are unchanged. The pop-up names the source of each limit.

**Added / Taken away:** nothing.

**Known limits:** the list of stations behind a link still comes from the node's `RPT_LINKS`, which AllStar refreshes only when a direct link keys, unkeys, connects or disconnects; no AllStar frame names the talker behind a hub. 1 % loss and 100 ms jitter are where trouble can start, not proof the audio is bad; AllStarLink publishes no limits for them. On a node that has not sent about 20 seconds of audio on a link yet, that link's dot can be gray with "only half measured"; that is correct.

## New in 1.7.33

**Changed (link dots):** two links to nodes behind the same internet address (for example two home nodes behind one router) are now told apart, so each gets its own dot instead of both staying gray. When several links or lines share an address, the node is asked read-only which node each line belongs to (`core show channels concise`: the called node on a line this node called, the calling node on a line that called us), then, for links this node called, which port that node is dialed on (`rpt lookup`, kept 10 minutes), then by who called as before. If it is still unclear, the dot stays gray with the reason. Nothing is sent over the air.

**Added / Taken away:** nothing.

**Known limits (not changed):** the list of stations behind a link comes from the node's `RPT_LINKS`, which AllStar refreshes only when a direct link keys, unkeys, connects or disconnects. No AllStar frame names the talker behind a hub. Not proven on a real node yet: the real case needs the two links to one address on a live node (VPS 684972); it is proven only in the sandbox with the two real lines copied from 684972.

## New in 1.7.32

**Changed:** the own-internet ping now runs under `timeout -k 1 11`, so a ping that hangs can never outlive 11 seconds (before, the node stopped the wrapper at 14 s but the ping itself could keep running).

**Changed:** the health-dot pop-up now stays 15 seconds (it was 10): on a computer 15 seconds after the mouse leaves it, on a phone 15 seconds after the tap. On a phone, a tap, drag or scroll inside the box restarts the 15 seconds, so a long text can be read. The dot colors and their 3-reading rule are not changed.

**Added / Taken away:** nothing.

**Known limits (not changed):** the list of stations behind a link comes from the node's `RPT_LINKS`, which AllStar refreshes only when a direct link keys, unkeys, connects or disconnects, so a station that arrived or moved behind a link in a quiet period can lack its link until the next such event. The node gets no talker name behind a hub in any frame (proven on a real node).

## New in 1.7.31

**Changed (link dots)**
- A brand-new link is no longer red for a moment: the round trip of a brand-new link is not graded: Asterisk shows a placeholder of 1000 ms (no jitter, no packets yet) until the first answer comes back, and that is not a measurement. Such a link is gray with the reason 'just connected: the round trip is not measured yet' and the popup says so; a real 1000 ms after traffic still grades red.

**Added / Taken away:** nothing.

**Includes everything listed under 1.7.30 below (1.7.30 itself was never released).**

## New in 1.7.30

**Changed (link dots)**
- A dot's shown color changes when 3 of the last 5 real readings are worse (it shows the mildest of those), or the last 3 readings in a row are all better (it shows the worst of those). A gray reading (no data) is neutral for the colors, so a link that alternates red and no-data, or green and orange, no longer stays green. A new link leaves gray after 3 real readings in a row. A single blip or two never change a color.
- A link that was red only because it was still connecting clears at once when it is up, also when it has no network numbers.
- The reconnect history is kept when the page is closed; only the counter jump during the gap is not counted as new. After the page has been closed for about 45 seconds the dots and the own-internet check start from fresh readings (no old color).
- The link box is redrawn only when its content changed (it was redrawn about 10 times a second).

**Changed (your own internet check)**
- A round where no ping came back is red on its own and is not kept in the loss window, so a one-second drop is no longer remembered for about 75 seconds; a real outage stays red and clears at the first good round.
- Lost pings are counted over at least 20 pings, so one lost ping right after a reopen is no longer 25 %. **One lost ping in 20 is ignored**: shaky from 2 lost, bad from 4 lost (the popup says so). The links keep their own limits (1 % and 5 %).
- An on/off outage is not hidden: when nothing came back in at least 3 of the last 10 rounds, in at least 2 separate stretches, the own dot is red with that reason, even on a round where pings came back.
- When nothing comes back, the node also tries a plain TCP connection to the same server on port 443. If that works, pings are blocked on this network: the own dot is gray with that reason, not red. If it fails too, the dot is red ("the internet looks down").

**Added / Taken away:** nothing.

**Not changed:** the left side, favorites, the dot limits for links, the 15-second reading, the own-internet target (1.1.1.1 over the normal route; the known limitation stays).

**Proven:** a replay of 17 link scenarios and 7 own-internet scenarios against 1.7.29 and 1.7.30 (the behavior table is in the project's test folder), on/off outage replays, a 12,000-reading reason test (no orange, red or gray dot without a reason), the hold tests, and live on 684973. **Not proven:** an outage pattern with dead rounds more than 10 rounds (2.5 minutes) apart is read as separate drops; the limits against real audio, a Wi-Fi to LAN switch, real EchoLink with the module, the TCP check on a network that really blocks pings.

## New in 1.7.29

**Changed**
- **A dot's color now follows the real trend.** Before, a color changed only after three identical readings in a row, so a link that kept flipping (orange, red, orange, red) stayed green forever, and one that flipped after red stayed red. Now the shown color changes after three readings in a row that are all worse (it shows the mildest of the three) or all better (it shows the worst of the three) than the shown color. A reading equal to the shown color starts the count again. Gray (no data) still needs three identical readings. The reasons shown always come from a reading that had the shown color, and the box text says when the color changes.
- **When your own internet is fully down, the own dot is red with a plain reason** ("the internet looks down"). Before, the ping program printed only an error, so the dot went gray ("not measured"). A missing or blocked ping program stays gray with its reason.

- A link that was red only because it was still connecting shows its real color at once when it is up (before: about 45 seconds late). After the page has been closed for more than 2 minutes, the old hold state, the old own-internet ping window and the old reconnect counts are dropped, so a reopened page never shows an old color and old reconnects are not counted as new. A link with no network numbers that keeps reconnecting is orange or red with the reconnect reason, not gray.
- Popup wording: sentences in the own-internet box are joined with a space like the link box; a held color labels its reasons "reasons from when the color was set; the numbers above are the latest reading"; a link on a shared address whose line is missing says "the node lists no IAX line for this link yet (it shares the address X with link Y)".

**Known, not changed:** one lost ping in 20 (5 %) turns the own dot orange for about 75 seconds; a network that blocks ping shows the own dot red; the link box is redrawn 10 times a second; the first reading after a start is shown at once.

**Added / Taken away:** nothing.

**Not changed:** the left side, the limits, the 15-second reading, the own-internet target (1.1.1.1 over the normal route; the known limitation stays).

**Proven:** a simulation of the hold rule over many reading sequences, the 12,000-reading reason test, the dots in a fake node with a real browser, the own-internet test including an "internet down" case, fresh installs and updates from 1.7.28, 1.7.27, 1.7.26, 1.7.25, 1.7.19 and 1.7.11, and live on node 684973. **Not proven:** the limits against real audio, a Wi-Fi to LAN switch, real EchoLink with the module.

## New in 1.7.28

**Added**
- Every orange, red or gray dot now says **why**, in plain words: the number and its limit, which side measured it (what we receive here, or what the far end reports), what it does to the audio (delayed, choppy, gaps), and where the cause likely is, using your own internet check ("your own internet reads good, so the cause is likely the far node, its connection, or the path to it"). A color is only changed after three readings in a row agree; while it is held, the box keeps the reasons of the reading that set the color and also says what the latest reading is.
- The gray box says exactly why it is gray: not an IAX link (an EchoLink, web or app link), the address is shared by two links, the node lists no line for that address, or the line has no numbers (jitter buffer off).

**Changed**
- **The dot beside your own node number now shows only your own internet check.** Before, it showed the worst of all links and the pings, so one weak far-away link turned it red although your own internet was perfect. Each link keeps its own dot. The own dot is gray when the pings are not measured.
- Two links on the same address (for example two nodes behind one router) are told apart by who called, the link's IN or OUT against the line's first message (Tx:NEW or Rx:NEW), so both get a dot. A link stays gray only if it still cannot be told apart.
- If the node does not answer the IAX statistics command (for example for a moment right after a start), the dots say so and ask again after 5 seconds, not 15.

**Taken away**
- Nothing.

**Not changed:** the left side, the limits (round trip 150 / 300 ms, lost packets 1 / 5 %, jitter 30 / 80 ms, reconnects), the three-reading hold, the reading every 15 seconds, and the own-internet ping target (1.1.1.1 over the normal route; the known limitation of 1.7.27 stays).

**Proven:** in a fake node with a real browser (dots, reasons, held colors, gray reasons, phone), a random test of 12,000 readings that fails if any orange, red or gray dot has no reason, the real 684972 data (two links behind one address), fresh installs and updates from 1.7.27, 1.7.26, 1.7.25, 1.7.19 and 1.7.11, and live on node 684973. **Not proven:** the thresholds against real audio, a Wi-Fi to LAN switch, real EchoLink with the module.

## New in 1.7.27

**Added**
- **Link quality dots** (green / orange / red / gray) in front of each node number in the right-side table, and one beside your own node number at the top. Hover over a dot (or tap it on a phone) for the numbers: round trip, jitter, lost packets, reconnects. A new color shows after three equal readings (about 45 seconds). The limits are a first proposal, not proven against real audio.
- **Your own node's internet check** behind the own-node dot: four quick pings every 15 seconds, only while a page is open, with the round trip (average and worst), the spread, the lost pings over the last 20, and the whole node's network traffic (all programs, not only AllStar). The own dot is orange or red when those numbers are where audio would break up, or when a link is. No ping program or no internet: it says "Not measured".
  **Known limitation:** the pings go to 1.1.1.1 (8.8.8.8 after a round with no answer) over the node's normal route. On a node whose AllStar traffic takes a different path (for example a 44Net split-route setup), that can differ from the AllStar path. A follow-up release is planned to ping the AllStar server over the same route, to name the interface in use (Wi-Fi, LAN, VPN) and to show a Wi-Fi-to-LAN switch.
- **Stations behind each link** are taken from the node's own link list (Asterisk's RPT_LINKS), so "Connected through" is filled for stations the stats site does not know. It is used only for stations connected now; where the node's list is behind, the stats-site answer stays.
- The node refreshes its AllStarLink node list (astdb.txt) when it is missing or older than 12 hours (at most once an hour).
- After a "slow down" (429) from the stats site, nothing on the node asks it again for 60 seconds and the last good answer is kept.
- Connects and disconnects wake the node's 3-second loop at once.
- The dot boxes open when the mouse is on the dot, stay while the mouse is on the dot or in the box, and close by themselves 10 seconds after the mouse leaves. On a phone a tap opens it and a tap elsewhere, or 10 seconds, closes it.

**Changed**
- **The red outline on the left (Connected now) and the right link row come on and go off together.**
- The right-panel tidy-up runs only when something changed and not in a hidden tab; the panel status answer is compressed; the keyed check runs at half rate while the panel feed is fresh (a one-line switch, KEYED_HALF, turns that off).
- The name of a blank EchoLink row is asked from Asterisk (`echolink dbget nodename N`) instead of the whole list every run; echolink.org stays the fallback (and the only source on a node without the EchoLink module).
- No false "cannot read astdb.txt" warning on a brand-new node.

**Taken away**
- The rule that kept the last talking link lit on the left while the node's own transmitter was still keyed (hang time and courtesy tone), and the extra 2.2 second hold for links named with letters (an app client such as K4JLB).
- A mouse click on a dot no longer closes its box (it used to toggle); moving away for 10 seconds, Esc or a click elsewhere closes it.
- The old text "Your node cannot measure its own internet alone".
- The whole-list EchoLink dump (`dbdump`) on each run.
Nothing else was removed. The left-side display is unchanged.

**What is proven and what is not.** Tested in a fake node with a real headless browser (installs and updates from 1.7.26, 1.7.25, 1.7.19 and 1.7.11, with and without AllScan; red on/off timing for a numbered and a letter-named link; popups on PC and phone; the own-node check with a stand-in ping; EchoLink with a fake Asterisk), and live on node 684973 (the red comes on and goes off at the same instant on both sides, 8 key-ups and 8 un-keys). Not proven: real pings from every kind of node, a Wi-Fi/LAN switch, real EchoLink on a node with the module, a real phone.

## New in 1.7.26

- **Allow incoming** always shows its check mark unless Stop incoming was pressed (never a "?"). The page asks the
  node (`rpt stats`, which prints "Incoming connections: ENABLED / DISABLED") and falls back to the last
  command sent; after an Asterisk restart incoming is allowed again. Stop incoming stays red and fading while stopped.
- **Favorites sorting without a reload:** the headings #, Node, Name, Desc and Location sort the list right in
  the browser (same order as before; a second click turns it round). The typed Node#, the picked row and the
  scroll position stay. The choice is remembered in that browser. Nothing is written to the favorites file and
  nothing re-sorts by itself.

## New in 1.7.25

- **CPU Temp** moved out of the panel box to the right end of the top bar of the page (PC), in the same size
  as the node description line. White-ish at night and dark in day mode; **orange from 135 F, bright red
  (bold) from 170 F**. A phone keeps it in the panel. On a narrower window it sits on its own line at the right.
- **Names for calls with a slash.** `NX3F/L`, `/R`, `/P`, `/M`, `/QRP`, `/7` are looked up and saved under
  the plain call (NX3F); `VE3/NX3F` under NX3F. A call with two possible readings (`W1AW/VE3`) is not looked
  up. `-L` / `-R` endings work as before. The call shown in the Callsign column is unchanged.
- The faint "SW version" mark is no longer drawn in the panel on a PC (it sat on top of the Quick actions
  row); the version is shown at the top of the page and in the footer line. A phone keeps it.
- **Block** is the same size as **Unblock** (PC and phone).
- **Stop incoming / Allow incoming** always show the state: allowed = a check mark on Allow incoming and a normal
  Stop pill; stopped = the Stop pill turns red and slowly fades in and out. (1.7.26: the "?" state is gone, see above.)
- The "N nodes linked" text no longer shifts sideways when someone keys or un-keys.

## New in 1.7.24

- **Rows without a real callsign or name are hidden** in Connected now and Last 24 hours (lists and counts).
  A row stays if it has a callsign-shaped name (also with -W / -L / -R or /L, /R endings) or a real name; a
  callsign at the start of the description counts. Unknown node numbers, EchoLink conferences without a
  callsign and web logins that are not callsigns are hidden. A numbered station gets a 10-minute wait
  (the lookups run about once a minute) before it is hidden; a hidden row comes back as soon as any source
  learns a callsign or name. Nodes below 2000 are always hidden.
- **Clear history** is a box again: type `all` or a node number and press Enter (or the button). A callsign
  or name is refused, because one person can be on several nodes. It asks "Are you sure?" first.
- **Block / Unblock and Stop incoming / Allow incoming** (Full control only), centered in the top bar of the
  panel. Block puts the node number from the Node# box on the AllStarLink 3 deny list (the standard
  `database put denylist/<node>` list); EchoLink numbers go on the same list. Unblock shows the blocked
  nodes (callsign, name, reason) and a click on one unblocks it. Stop / Allow incoming send the standard
  `rpt cmd <node> cop 49` / `cop 50` commands. No config file is edited. Not proven on a real node: see
  CHANGELOG.md.
- The "N nodes linked (x direct, y adjacent)" text sits on the Node info heading line of the panel's
  connection table (PC), and now also shows when only one node is linked.

## New in 1.7.23

- The right side of the page (connection table and Favorites) no longer jumps up and down when a station keys
  up or un-keys. Cause: each time the status changed, the panel redrew its connection table, and for about
  0.08 seconds the new table was taller than the finished one (the Mode column, the "nodes linked" line and
  the callsign links were added a moment later). The page now adds them in the same moment as the redraw.
  Measured in a test setup only; not yet seen on a busy real node.
- In the night look the scroll bars are a dim blue-gray that matches the dark cards (day and Classic keep
  theirs).

## New in 1.7.22

- In the panel's connection table (PC) the description in the Node info column starts on one straight
  line: the callsign has a fixed-width slot, a description that wraps lines up under itself, Node info is
  wider and Received, Dir and Connected moved a little to the right. A phone is unchanged.

## New in 1.7.21 (looks and small fixes only)

- **Fits one screen on a PC.** On a window at least 1101 wide and 640 high the page does not
  scroll: "Connected now" keeps the top (it grows, then scrolls in its own box), "Last 24 hours"
  scrolls in its own box, and the panel on the right fits the window. Smaller windows and phones
  keep their old scrolling.
- **Classic button.** A small "Classic" button beside the round day/night icon switches the page
  to the 1.7.19 colors (plain black, no card tint) and the 1.7.19 scrolling (the left side is one
  long page that scrolls with the whole window; the right panel scrolls by itself). Only one look
  is active at a time, nothing extra is loaded, and each browser remembers its choice. Day mode
  keeps its own soft light gray-blue look.
- Night mode: the lettering is a little softer and the backgrounds a touch darker (same blue tint).
  Day mode backgrounds are a soft gray-blue instead of near white.
- The day/night icon, Outline choice and network map link sit on the summary line. The line "N
  nodes linked" sits beside the Full control pill. Restart Asterisk and Edit macros are small
  buttons on the Quick actions heading line; all Quick actions buttons are the same small size.
- Favorites: a connected favorite's node number is a soft blue tag like the "Direct" pill; the
  "# Links" count has the same tag; the "#" column shows a thin side bar (red while keyed). CPU
  Temp is small and gray and turns **red above 120 degrees F**.
- The connection table in the panel has more room for Node info (the Mode column is hidden).
- Clear history is **one button** that clears the whole 24-hour list (it still asks "Are you
  sure?", and only works on Full control).
- Fixed: the 5 second Connect / Disconnect fade now starts again every time you click the same
  node (before, a second click later showed nothing). A connected node fades Disconnect and a
  node that is not connected fades Connect.
- Phone: the panel now grows to its full height so the whole Favorites list shows, and nothing
  can scroll sideways.

## The look of the page (new in 1.7.20)

The page has a cleaner, more professional look. Nothing it shows or does has changed:

- The title line has the version beside it and a green "Live" dot at the right. The
  day/night switch, the Outline choice and the network map link sit on one bar, and small
  pills show how many stations are connected, how many are direct, how many come through
  a link, and how many were connected in the last 24 hours.
- "Connected now" and "Last 24 hours" are cards with small-capital headings and thin row
  lines. "Direct" is a small green pill and "So far" is lined up on the right. On a PC
  the Search box and the Clear history box sit on the same line as the "Last 24 hours"
  heading (type a node number or All in Clear history and press Enter; it still asks
  "Are you sure?" first, and only works on Full control). The heading row of the list
  stays at the top of its box while you scroll.
- On a PC the panel on the right is drawn as separate cards (connection table and
  buttons, then Favorites, then Quick actions). The buttons are one even grid. Only the
  Favorites list scrolls, inside its own box with its heading row kept in view; the
  connection table and buttons above it stay in place. A favorite that is connected right
  now shows its node number in white on a small navy tag. Restart Asterisk and a small
  Edit macros box sit side by side at the bottom.
- Pointing the mouse at Connect, Disconnect or Monitor fills the whole button green, red
  or yellow before you click. Local Mon, DTMF and the other buttons keep their plain look.
- The yellow flash for a station that has just connected is a little softer.
- A phone keeps the 1.7.18 layout (Connected now, the panel, then Last 24 hours).

## The panel on the right

The page always shows a panel on the right (below the lists on a narrow screen
or a phone) where you connect, disconnect, monitor and keep favorites.

- **Every node gets StumpyWare's own built-in panel** (since 1.7.2), with the
  same look and the same buttons everywhere: Connect, Disconnect, Monitor,
  Local Mon, DTMF, the Permanent checkbox, Node Stats and **Restart Asterisk**
  (the last one only on Full control), the node status table, and Favorites
  (Add, Edit and Delete Favorite, sorted by any column). The page
  shows the version at the top and in the footer line. It uses
  a small service of its own (`connect-lookup-panel.service`) that reads the
  node's status from Asterisk. When you click Connect, Disconnect, Monitor or
  Local Mon, the button's color fades out after about 5 seconds. Since 1.7.20, pointing
  the mouse at Connect, Disconnect or Monitor fills the whole button green, red or yellow
  before you click (Local Mon, DTMF and the other buttons keep their plain look).
- **If your node also has the connect app** (the web app where you connect,
  disconnect, monitor and keep favorites), it stays installed and untouched,
  and its own page still works. The two share **one favorites list**: which
  nodes are favorites, their order, and adding or deleting one shows up in
  both. A **Description** you type in the built-in panel is kept by StumpyWare
  only; the app shows its own description, from the AllStarLink database. On
  the first update to 1.7.2, favorites that were only in the built-in panel's
  list are added once to the end of the shared list (the list as it was is
  saved in `/var/lib/connect-lookup/panel/`). The Full control / Read-only
  switch sets the app's visitor level the same way.
- **Red in the Favorites "#" column:** bright red while that favorite is
  transmitting and for 10 seconds after it stops, then it fades softly and is
  gone 30 seconds after it stopped (keying up again brings full red back). A
  favorite linked straight to your node lights within about a second (from
  your node's own status); any other favorite comes from the AllStarLink
  stats site and can lag a minute or more (its 10 and 30 seconds count from
  when the answer was really fetched).
- **The Location column** of the Favorites list is shown in the same standard
  form as Connected now: normal capitals, a spelled-out US state as its two
  letters, and no ", USA". Display only; your saved favorites are not changed.
- **The "# Links" and "Rx%" columns** come from the AllStarLink stats site. If
  the site does not answer for a while, the panel keeps showing the last
  numbers it got (up to an hour) and waits a minute before asking again.
- In the Favorites list the Name column shows just the callsign, and callsigns
  open their QRZ page in a new tab (EchoLink callsigns are shown in white so they
  are easy to tell apart). EchoLink favorites show the callsign. The CPU
  temperature is shown at the top right and refreshes every 10 seconds, in your
  local time.
- A favorite with no description shows an empty Description cell (not a dash).
- **Default favorites.** If the node has no favorites yet (the long sample list that
  comes with the app, if it was never edited, does not count), a few default ones
  are added once. Change or delete them any way you like: they are never put back,
  and updating this installer never touches your favorites. Removing StumpyWare
  leaves your favorites alone too.

## The Full control / Read-only switch

At the very top of the panel there is a
switch: **Full control: ON** or **Full control: OFF (read-only)**.

- **Read-only:** visitors can only look. This is how a first install starts.
- **Full control:** connect, disconnect, monitor, block and use favorites. Since 1.7.38
  it works only in a browser where the switch password was typed, for 8 hours. Everybody
  else who opens the page sees Read-only and can only look, also while you have it on.
- **The node owner's password.** The installer asks once: *Panel switch password*
  (type it twice; it is not shown; press Enter to skip). Only someone who knows it
  can flip the switch; the box asks for it when you click. A browser that gave the
  right password stays unlocked for up to 8 hours, or until you turn Full control OFF.
  Turning it OFF never asks for the password and locks the browser again, so turning
  it back ON asks for the password. After 5 wrong tries in 10 minutes,
  further tries are held back (one per 5 minutes). Anybody can turn it OFF, and that
  turns it off for everybody.
- **Skipped it?** The switch is greyed out and the panel stays on Read-only.
  Set a password later (or change it):

  ```
  sudo bash install-connect-lookup.sh --password
  ```

- Only a scrambled hash of the password is stored on your node (in
  `/var/www/html/connect-lookup/panel-access.php`, readable only by root and the web
  server). The password itself is never saved, shown or sent anywhere, and it is not
  part of this repository. Forgot it? Run the command above again to choose a new one.
- Updating the installer keeps your password and the current Full control /
  Read-only setting.

## Quick actions (your own buttons)

Below the panel's **Favorites** list there is a box called **Quick actions for node 123456**
with your own buttons. It starts empty. Each node keeps its own list. The box is under
Favorites on purpose, so a button is never pressed by accident.

- **Add your buttons:** turn Full control on, then click **Edit macros** at the top of that
  box. The first time you save, it asks for the switch password
  (the same one as the switch; a browser stays unlocked for up to 8 hours).
- Each button is either a **DTMF code** (digits, `*` and `#`, for example `*696`,
  sent to your node as `rpt fun 123456 *696`) or **Connect to a node** (a node
  number). Up to 10 buttons. Use the arrows to change their order; Edit and
  Delete change one. Nothing changes on the node until you press **Save**.
- Pressing a button asks **Run this?** first. The buttons work only while the
  switch is on Full control; on Read-only they are greyed out.
- The list is kept on the SD card in
  `/var/lib/connect-lookup/macros/macros-123456.txt`. Updates never change it,
  and removing StumpyWare keeps it. A small service runs the buttons; it only ever
  runs a line from that saved list, after checking it again, never anything typed
  on the page.

## Clear history

At the top of **Last 24 hours** there is a small box: **Clear history:** with a short
entry field and a **Clear** button. It appears only while the switch is on **Full control**.

- Type a **node number** to clear the history of just that node, or **All** to clear the
  whole 24-hour list. It asks **Are you sure?** before it does anything.
- Stations that are connected right now stay listed, with their Connected at time, so
  **Connected now** does not change.
- It rewrites only the daily connection logs on your node (the three newest, the ones the
  page reads). Nothing else is touched.

Right of the Clear button there is a small **Search node or call** box (shown to everyone, also
in Read-only). Type part of a node number or call sign and only the matching rows of
**Last 24 hours** stay visible; clear the box to see them all again. It only hides rows.

## Light background (the round icon)

Under the title, beside the "who is keyed" checkbox, there is a small round icon. Click it to
switch the page and the panel between the black background and a soft light gray (not glaring
white). Each browser remembers its own choice.

## Going back to the previous version (rollback)

`stumpyware-rollback.sh` is a small separate script (it is not part of the installer) that keeps
**one** previous version and puts it back. Your favorites, buttons, history and password are
never touched. Full details: [ROLLBACK.md](ROLLBACK.md).

**Before** you update, keep a copy of the version you have now:

```
sudo bash stumpyware-rollback.sh --save
```

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Only if you want the previous version back.**
>
> ```
> sudo bash stumpyware-rollback.sh --restore
> ```

## The "who is keyed" checkbox

There is nothing to choose when you install. At the top of the page there is a
checkbox, and it comes ticked:

**[x] Show who is keyed behind a link**

- **Ticked (the normal setting):** the station you are linked to directly gets a red
  box while it transmits, and the station talking behind that link gets an orange line.
- **Unticked:** only the stations linked directly to your node are marked, and your
  node asks no questions about who is talking.

It is one switch for the whole node, and anybody who opens the page can change it.
Unticked stays unticked, also through an update, until somebody ticks it or the node
is rebooted: a reboot ticks it again.

## Update

Run the same download and install commands again with the new file. It finds
your existing install, updates it in place, and keeps your saved history.
Check [CHANGELOG.md](CHANGELOG.md) to see what changed. If the checksum above
does not match your download, get the file again.

## Remove

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Only when you want to remove StumpyWare. It puts `rpt.conf` back the way it was and keeps your saved history.**
>
> ```
> sudo bash install-connect-lookup.sh --uninstall
> ```

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Removes StumpyWare and also deletes your saved history.**
>
> ```
> sudo bash install-connect-lookup.sh --uninstall --delete-history
> ```

## What it changes on your node (and nothing else)

- Adds the page in `/var/www/html/connect-lookup/`
- Adds eight small scripts in `/etc/asterisk/custom/`
- Adds a background service, a daily cleanup job (deletes logs over 30 days old) and
  a daily version check (reads the one-line `VERSION` file from this repository;
  nothing about your node is sent, and nothing is installed by it)
- Adds a tiny folder in RAM, `/run/connect-lookup`, for the files that change every
  few seconds (who is connected and who is talking right now), so the SD card is not
  written that often. It uses about 20 KB, plus saved stats answers that are capped
  at about 5 MB (usually well under 1 MB). It is made again at every boot
  (`/etc/tmpfiles.d/connect-lookup.conf`). Your connection history stays on the card.
- Adds two lines (`connpgm` and `discpgm`) to your node's section of
  `/etc/asterisk/rpt.conf`, after saving a backup copy next to it
- Adds the built-in panel (`/var/www/html/connect-lookup/panel/`), its service
  (`connect-lookup-panel.service`), its settings and favorites folder
  `/var/lib/connect-lookup/panel/` (kept when you remove StumpyWare), and
  `panel-access.php` (the switch's settings and the password hash) in the page
  folder. It installs `php-sqlite3` only if it is missing
- If the connect app is installed: it does not change any of the app's files
  except its favorites list (shared, as above) and its visitor level (set by
  the Full control / Read-only switch)
- Adds the Quick actions service (`connect-lookup-macro.service`) and your button
  list folder `/var/lib/connect-lookup/macros/` (it starts empty)
- Installs small standard packages only if missing: `curl`, `php-cli`, and on a brand-new node
  the web server and PHP (`apache2`, `libapache2-mod-php`). It says so on screen and asks nothing
  extra; it stops without changing anything if apt would upgrade or remove other software
- Nothing else is installed: the rollback script above is a separate download you run yourself

It refuses to continue if your node already uses `connpgm`/`discpgm` for
something else, or if it finds a hand-made StumpyWare it did not install.

## Requirements

An ASL3 node with Asterisk running, the Apache web server with PHP (added for you if missing), `sudo`, and internet access from the node
("Connected through" uses AllStarLink's public stats feed).

Names come from callook.info (free US FCC records) and EchoLink's public node
lookup page; no login is needed. Callsigns outside the US (and US ones callook
does not know) are looked up on HamDB and RadioID, also without a login; they
give the name and the town / country. For callsigns none of these know you can
optionally add your own free QRZ.com login (a new install asks once; later with `--qrz`); it is stored readable
only by the asterisk user. With a QRZ login the name is shown exactly as QRZ gives it (one, two or
more words) and the town and state are added (never a street address; "United States" is left off).

Blank rows are filled in on their own (since 1.7.8): if a station in Connected now
or in the Last 24 hours list has no callsign or name, the node looks it up live: an
EchoLink station on echolink.org, an AllStarLink node on stats.allstarlink.org, and the
name on callook.info (then HamDB / RadioID). Nothing has to be in the history first, so
a brand-new install works the same as an old one. A lookup that cannot reach the site
is tried again after 5 minutes; a station nobody knows is tried again after 1 hour, then
6 hours, then once a day. The callsigns and names found are saved on the card (in
`/var/lib/connect-lookup/names`), so they survive a reboot even on a node whose log
folder is emptied at every boot. The node must be able to reach echolink.org,
stats.allstarlink.org and callook.info for this to work.

Third-party data: names and locations come from the public lookup services
callook.info, echolink.org, stats.allstarlink.org, HamDB (hamdb.org) and RadioID
(radioid.net) (and QRZ.com if you add your login). The data belongs to those services. StumpyWare asks them only
about callsigns seen on your node, a few at a time (at most 6 new callsigns a
minute, one request a second, and it stops for that minute after a rate-limit
or error answer), and keeps the answers on the node so each callsign is asked
once. Only the name and the town / state / country are kept; a street address
is never used.

## Good to know

- Anyone who can reach your node's web server can open the page, like your other
  node pages. It shows who connected, nothing private. Limit access with your
  firewall or router if your node is open to the internet.
- One node per computer.
- Step-by-step instructions for beginners (copying the file from a PC, what each
  prompt means, troubleshooting) are in
  [docs/STEP-BY-STEP-GUIDE.txt](docs/STEP-BY-STEP-GUIDE.txt).

## License

StumpyWare Copyright (C) 2026 K4JLB. StumpyWare is free software under the
GNU General Public License v3.0 (GPL-3.0), version 3 or (at your option) any
later version. It comes with NO WARRANTY. See the LICENSE file.

> [!WARNING]
> **⚠️ Use at your own risk. StumpyWare is provided "as is", with no warranty of any kind, as
> the GPL-3.0 license says. The authors are not liable for any damage, loss or problem that
> comes from installing or using it. Back up your node first** (the rollback script above, and
> the backup step in [docs/STEP-BY-STEP-GUIDE.txt](docs/STEP-BY-STEP-GUIDE.txt), help with that).

StumpyWare works alongside AllScan (https://github.com/davidgsd/AllScan,
also GPL-3.0) when AllScan is installed on the node, and shares its favorites
list. StumpyWare includes its own built-in panel, used on every node. This panel
was independently implemented for StumpyWare and does not incorporate AllScan
source code. The StumpyWare user interface was inspired by the appearance and
functionality of AllScan. Special thanks to davidgsd and the AllScan project.

Portions of this software were developed with AI-assisted coding tools,
including Claude by Anthropic. All design decisions, testing, review and
release approvals were performed by K4JLB.

All product and project names mentioned (including AllScan, AllStarLink and
Claude) are the property of their respective owners and are named only for
attribution and compatibility; no endorsement or affiliation is implied.

## Contact

K4JLB: [k4jlb@outlook.com](mailto:k4jlb@outlook.com)

## More ham radio tools by K4JLB

- [ASL3 44Net + Tailscale](https://github.com/k4jlb/asl3-44net-tailscale): makes 44Net Connect (WireGuard) and Tailscale work together on an ASL3 node. Script by BUBBA KD4HZN.
- [ASL3 Net Logger](https://github.com/k4jlb/asl3-net-logger): logs AllStar, EchoLink and RF check-ins while you run a net, then prints the roster.
