# Changelog

Newest first. After you update, `sha256sum install-connect-lookup.sh` should
match the checksum in README.md.

## 2027-01-01 (version 1.9.10)
- **Fixed (installer, missing locale):** an install or update run with a locale the node does not have (for example `LC_ALL=en_US.UTF-8` over ssh on a Raspberry Pi) put bash's locale warning into the app's folder name. On a node with the connect app the panel then stopped sharing the app's favorites, and a fresh install got no default favorites. The installer now finds the folder cleanly whatever the locale. A node that ran 1.9.9 that way is put right by running this installer again.
- **Fixed (default favorites):** the "defaults already added" marker is written only when the step really ran and wrote. If it could not write, it is tried again on the next install.
- **Changed (installer safety):** root no longer opens the connect app's settings database, or the saved newest-version line, itself. Both are read as the folder's own user. A root-owned settings file in a folder others can write is not opened.
- **Small:** the write of the EchoLink module marker in the panel's status loop no longer logs a warning when its folder cannot be written.
- **Unchanged:** link dots, layout, saved lists, the switch and its password.
- **Known, left as is:** a stray temporary file next to an installed file if the installer is killed mid-write; files of the hand-made 1.7.35 trial that lack the installer's marker are kept (with a warning; remove `/usr/local/lib/stumpy-announce` and `/usr/local/src/announce-trial` by hand).

## 2027-01-01 (version 1.9.9)
- **Fixed (link dots flipping):** a link whose jitter hovered at the 100 ms line (103 to 116 ms) flipped between green and orange. Jitter of 100 to 129 ms now goes through the same 3-of-5 hold as everything else, 130 ms or more is orange at once, and a dot that turned orange because of jitter stays orange until the jitter falls under 85 ms. The pop-up says "still shaky" while it waits.
- **Fixed (installer safety):** the installer only removes, stops or replaces files and services it made itself (marked files), checks for links before it writes, and keeps a panel.txt you pointed at another panel. Uninstall works even if one of its files is missing.
- **Changed (installer design):** run as root, the installer no longer opens or writes anything inside a folder the web user or Asterisk can write. That work (favorites, Quick actions, Read-only switch settings, history and name-list copies) is done as that folder's own user, so a link or a race there gains nothing. Your favorites, buttons, password, history and names come out the same as with 1.9.8; two small helper files in the panel folder are now owned by the web user instead of root.
- **Unchanged:** the limits (0.5 % lost = shaky, 5 % = bad, 100 ms jitter to turn orange, 400 ms one way), the left-side display, the layout.
- **Not proven:** the new dot behavior with real jitter over hours on a real node; audio and phone layout were not part of this change.

## 2026-12-31 (version 1.9.8)
- **Fixed (link dots, lost packets):** a link could read "shaky" with nothing lost. The count included packets that Asterisk drops on purpose to adjust its buffer, and 10 packets at every un-key of a node with older software. It also never got old: with nobody talking, the same number (for example 1.6 %) could stay for hours. Now only really lost packets count, only while somebody is steadily talking, and only from the last 10 minutes.
- **Fixed (link box):** the box could say "0 / 0 %" beside "lost packets 1.6 %". The dot and the box now use the same number. Not enough talk yet reads "counting", never 0.
- **Changed (own dot):** the dot beside this node's own number (and in the title) is **blue** when its internet is good. Green, orange and red are for links, so a page no longer shows its own node green and the other one orange as if the other node were bad. The link box names both nodes and says the reading is about the connection between them.
- **Changed (marks):** the orange mark for a station talking behind a link, and the orange in the Favorites list, are a little brighter.
- **Unchanged:** the limits (0.5 % lost = shaky, 5 % = bad, 100 ms jitter, 400 ms one way), the layout, the saved lists, the packet filter.
- **Known limits:** Asterisk counts one long gap in the audio as only 10 lost packets, so a link with long drop-outs reads lower than it is (as before). What the other end receives is counted only when this node runs app_rpt 3.4.1 or newer, and needs about 3 to 4 minutes of talk toward them in 10 minutes. A node on an older StumpyWare keeps the old count until it is updated.
- **Not proven:** the new count on a real node with real loss (checked with Asterisk's own buffer code and a pretend node).

## 2026-12-31 (version 1.9.7)
- **Added (App Users box):** a **Node** column in front of the callsign. When a watched user is seen online on a node, the node number shows there as a link that opens that node's page on the AllStarLink stats site in a new tab; it never fills the Node# box and never connects. A user on this node reads "this node"; an EchoLink-only user reads "EchoLink"; a user not seen online shows nothing. Clicking the callsign works as before. The "Watching:" line is unchanged.
- **Unchanged:** everything else (left-side display, saved lists, packet filter, phone layout).

## 2026-12-31 (version 1.9.6)
- **Changed (scrolling):** the main page scrolls like the Classic look. The left side (Connected now, Last 24 hours) and the right side (node panel, buttons, Favorites, App Users) each scroll on their own, depending on where the mouse is. No small inner scroll boxes: the lists simply grow. When the right side reaches its end, the left side no longer moves. Sideways scroll bars stay where a table is wider than its column. Colors, day/night/Classic, the Classic button and the phone layout are unchanged.
- **Fixed (red keyed banner):** an EchoLink station reads in the banner as it does in the list (912367-E, or just EchoLink when its own number is not known), not 3912367. Display only; keyed matching, Disconnect and Block still use the link number.
- **Unchanged:** the left-side rows, the saved lists, the packet filter, the phone layout (Quick actions stay at the bottom; Last 24 hours shows 10 rows with search and Show all).
- **Not proven:** a real keyed EchoLink station with an unknown own number (checked on the expression only), Edge on every screen size, the bare-machine Apache/PHP auto-install (code unchanged).

## 2026-12-30 (version 1.9.5)
- **Fixed (wrong EchoLink number):** a station can be linked under a number that belongs to somebody else. The page now shows the number that belongs to the station's own callsign, everywhere: Connected now, Last 24 hours, the who-is-keyed marks and the connect panel. The node asks echolink.org for it by callsign (at most 8 lookups a run, one a second; a good answer is kept 7 days; an outage changes nothing). When the station's own number is not known and the linked one is somebody else's, the page shows "EchoLink" instead of a wrong number.
- **Fixed (buttons):** Disconnect, Monitor, Local Monitor and Connect act on the station you clicked. If that station has left, or somebody else is now linked under that number, nothing is sent and the page says so. A typed number that could mean two stations asks you to click the row.
- **Fixed (names in Last 24 hours):** an ended visit keeps its callsign when Asterisk logs the end up to 140 seconds after the hub says the station left.
- **Changed (Block):** it uses exactly the number in the box, and warns when the number a station is linked under is not its own. AllStarLink's block list knows only numbers, so a station that comes in under somebody else's number cannot be blocked alone.
- **Unchanged:** the left-side layout, the saved lists, the packet filter.
- **Known limits:** a hub older than 1.9.4 sends no callsign, so name and number both come from the number. Up to 140 seconds after a station leaves, the next one under the same number behind an older hub can be shown as the first in Last 24 hours. If the node's status is not available at that moment, Disconnect on a clicked row sends nothing; type the number instead. Two stations without a callsign that change places within half a second cannot be told apart. When two callsigns were logged under one number, the Clear history question can name only one of them.
- **Not proven:** the buttons with a real EchoLink station on a real node, a real block, a real Raspberry Pi reboot, real iPhone Safari.

## 2026-12-30 (version 1.9.4)
- **Fixed (wrong name for an EchoLink station behind a hub):** only a number travels over a link, and that number can belong to somebody else, so other nodes could show the wrong person. The hub now sends the callsign the station itself signed in with, and the other nodes show that, in Connected now, Last 24 hours and the who-is-keyed marks. **The hub must run 1.9.4 too.** Behind a hub on an older version a new EchoLink station shows only its number for 30 seconds, then the name that goes with the number, as before.
- **Fixed (names of new EchoLink visits):** a new visit is never named by its number in the first 30 seconds, a callsign never carries over to the next station under the same number, and two quick visits under one number get two rows in the history. A node that links to a hub where the station is already connected hears the callsign within seconds. A number that a hub has given a callsign for before waits up to 140 seconds for it instead of showing somebody else's name.
- **Changed (App Users box):** the list is open by itself (Full control). **Edit** and **Close** sit on the title line; the Remove buttons show only after Edit is tapped; the row under the mouse changes shade.
- **Fixed (address button):** on a page opened by its Tailscale name (Tailscale Serve) the green button opens the node's Tailscale address, because Linux Admin does not open by that name.
- **Unchanged:** the left-side display code, the saved lists, the packet filter. Older versions understand the new messages and ignore the callsign.
- **Known limits:** the same number at two hubs at once can make extra history rows; right after updating, a station that is connected already can keep its old name until the hub's next turn (about 2 minutes).
- **Not proven:** a real EchoLink station on a real node, IPv6 links, real iPhone Safari, Firefox, Android.

## 2026-12-30 (version 1.9.3)
- **Added (address button):** in the bottom row of the right side, a green pill with this node's own address sits left of **Restart Asterisk** (same size and shape; Full control only, not on phones). Clicking it opens the node's AllStarLink web page (`https://<address>/`) in a **new tab**. The address is the one the page was reached on.
- **Fixed (names):** a stray " ." after Jr is gone ("James W Tate Jr"), "DeJesus" and a few similar names keep their capital, and dotted initials (A.B.) are capitalised.
- **Changed (bottom row):** the pill, Restart Asterisk, the Quick actions title and EDIT MACROS always stay on one line; the title says just "Quick actions" when "Quick actions for node N" would not fit.
- **Unchanged:** the left-side display, the search, limits and locks, the saved lists.
- **Not proven:** real iPhone Safari, Firefox, Android.

## 2026-12-30 (version 1.9.2)
- **Added (names in the App Users list):** the **Add favorite** list now shows each person's name next to the callsign, a little way (about a quarter inch) to the right. The name comes from the check that is made when a callsign is added (callook.info, HamDB or RadioID), so it costs no second lookup. Callsigns added before this version get their name one at a time (one lookup every few seconds, only while the Add favorite list is open; a callsign with no name on record is not asked again for an hour, then 6 hours, then daily). Names are kept in `/var/lib/connect-lookup/panel/callnames.json` and removed with the callsign. The "Watching:" line is unchanged.
- **Fixed (page jumped to the top):** adding or removing a callsign no longer reloads the page, so it stays where it is (a first-ever add to an empty list still reloads, and then returns to the same spot).
- **Added (town and orange rows):** the town ("Town, ST") shows after the name on every screen except phones, from the same lookup site that gave the name; names and towns look the same whichever site they came from (including entries saved earlier). In the Add favorite list the callsign itself turns orange while that person is on, and tapping it puts the number in the Node# box like the orange name above (never connects). The orange names above and the callsigns in the list work the same, also for someone already connected through another node; the word "(here)" is gone.
- **Fixed:** a callsign added without reloading the page is now watched too; removing the last callsign shows "No callsigns yet."; a valid callsign with no name on any site is accepted and not looked up again for an hour; the lookup keeps checking the other sites when one confirms the callsign but has no usable name; the new code does not need PHP mbstring (accented words keep their capitals when it is missing); the yellow "Added callsign" note goes away after 10 seconds.
- **Changed (hover text):** hovering an orange name now says "Connect: ..." and explains that a click puts the number in the Node# box (you still press Connect).
- **Unchanged:** the search, limits and locks; the saved list is not edited; going back to an older version keeps the list (the older version ignores `callnames.json`).
- **Proven:** practice machine: names stored on Add with exactly one lookup; an old list filled one lookup per request, spaced 4 seconds; a callsign with no name is remembered and not asked again; Remove deletes the name; cross-site requests do nothing; real Chromium (iPhone profile) at 390, 360 and 320 px: Add and Remove keep the page where it is, names appear, no sideways scroll. Fresh install, updates and rollback are in the pull request.
- **Not proven:** real iPhone Safari (emulated only), Firefox, Android.

## 2026-12-30 (version 1.9.1)
- **Fixed (phone keyboard):** tapping an orange name in the App Users box put the cursor in the Node# box, which opened the phone's number keyboard. It now fills Node# without focusing it (no keyboard); the page still scrolls to show Node#. EchoLink names still put 3 plus the six-digit EchoLink number there (when the node has EchoLink). Nothing connects by itself.
- **Unchanged:** everything else in 1.9.0. The only differences from 1.9.0 are three removed `focus()` calls and the version label.
- **Proven:** practice machine with real Chromium (iPhone profile) and real touch taps: a hub name fills 680640, an EchoLink name fills 3123456 (and 3023456 for a short number), and no text box has focus. Fresh install, updates (also from 1.9.0) and going back to 1.8.9 are in the pull request.
- **Not proven:** real iPhone Safari (only emulated).

## 2026-12-30 (version 1.9.0)
- **Added (App Users box):** a small box under Favorites. Add the callsigns of friends with **Add favorite** (Full control only; the callsign is checked against callook.info, HamDB or RadioID first, and only the exact plain callsign counts, never -L, -R or -P radio nodes). A name turns **orange** while that person is on an AllStarLink phone or web app, or on EchoLink, and tapping it puts their server number in the Node# box. It never connects by itself. Names that are not on stay gray; a tap shows when they were last seen. The list is its own file (`/var/lib/connect-lookup/panel/callfavs.txt`); `favorites.ini` is never touched.
- **How it looks (AllStarLink's public statistics):** a page open on a PC (browser) asks AllStarLink's many-nodes call for the 2,000 busiest servers about every minute and for all servers about every 4 minutes; the node only does this itself, at half speed, when no capable page is open. Phones never scan. All of it stays inside AllStarLink's limit (3,600 requests an hour per internet address, 500 nodes a request; a 429 pauses everything for 5 minutes). EchoLink's public login list is read at most every 2 minutes, only while the list has names.
- **Safety:** one owner of the search at a time (page or node, decided under a lock); one-time tokens, a 60 second lease, results checked against the server list; a finished round is never lost or counted twice; old or damaged time stamps can never block the search; Add and Remove need Full control and a same-site request.
- **Fixed (phone):** on a 360 px wide phone the right column and Quick actions were cut off (a 350 px minimum width of the panel page); it now fits from 320 px up. The Add favorite link is a larger tap target (45 px), and in Read-only the box says how to add names.
- **Proven:** practice machine: fresh install 17 of 17 (with and without an AllScan stand-in); updates from 1.8.9, 1.8.8, 1.8.7, 1.7.19 and 1.7.11 all pass; going back to 1.8.9 and forward again keeps favorites.ini and the App Users list byte for byte; real Chromium (iPhone profile) at 320, 360, 375, 390 and 430 px: no sideways scroll and a touch tap opens the box.
- **Not proven:** real iPhone Safari, Firefox and Android; real Raspberry Pi load over many hours; real power loss; several nodes behind one internet address sharing the 3,600 an hour limit. AllStarLink's statistics themselves can be 15 to 60 seconds old, and the server cannot prove that a browser's search results came from AllStarLink (the worst a false result can do is show one orange name for up to 10 minutes; nothing connects).

## 2026-12-29 (version 1.8.9)
- **Switch password is remembered:** a browser that typed the switch password once is remembered (signed cookie, 400 days, HttpOnly, SameSite=Strict, Secure on https; not tied to an internet address) until you change the password with `--password`, which makes every browser type it again. Before, it was forgotten after 8 hours and every time Full control was turned OFF. A browser that never typed the password stays Read-only. The wrong-password limits (5 tries in 10 minutes) are unchanged. Turning Full control OFF still needs no password and turns it off for everybody.
- **Visitors on your own Tailscale follow your switch:** a visitor who comes through Tailscale Serve (your tailnet, or a node shared with them) can use Full control while you have it ON, with no password; when it is OFF they are Read-only, and turning it ON still needs the password. Two ways in: (a) the node's own Tailscale address (100.64.0.0/10 or fd7a:115c:a1e0::/48), accepted only if the local Tailscale service says that address is a device on the tailnet (its whois answer, asked over its own socket; kept 2 minutes, a no kept 30 seconds); (b) Tailscale Serve, which sets the Tailscale-User-Login header (and strips copies from visitors, and sets none for public Funnel visitors), counted only for a request from the node itself (127.0.0.1 / ::1). Both only where Tailscale is installed and running (its control socket exists). A node without Tailscale is not affected. Editing and saving Quick actions still asks for the password.
- **Favorites # Links:** a node that posts no stats now shows **No report** (was Off).
- **Day look only:** the blues are darker and stronger (links, headings, the (M) tag from other stations, the blue pills, Quick actions and Restart Asterisk borders). Night and the default look are unchanged; so is the left-side layout.

## 2026-12-29 (version 1.8.8)
- **Faster (Favorites):** the page now asks the node for ALL favorites in one request, every 5 seconds (`?fstats=all`). Before, it asked for one favorite at a time, and the longer the page stayed open the slower it went (for 35 favorites a pass took about 35 to 70 seconds at first, 105 s after about 6 minutes, 140 s after half an hour, 210 s after about 4 hours and 350 s after half a day). Now every favorite is refreshed together, with data at most about 10 to 15 seconds old, however long the page has been open. A favorite is repainted only when a new batch has arrived.
- **Fewer requests to AllStarLink:** the node keeps ONE answer from AllStarLink's many-nodes call (`POST https://api.allstarlink.org/v1/stats/multi-nodes`, up to 500 nodes, limit 3,600 an hour per internet address) for all favorites. It is taken again when it is 10 seconds old (was 15), at most 8 times a minute (was 5) and only while a page is open. The old one-favorite-at-a-time way (from 1.8.7 and older) is still there as the fallback: if the many-nodes call does not answer twice in a row, the page asks one favorite at a time again and tries the one-request way again every 30 seconds. A 429 pauses everything for 5 minutes, as before. The node's answers are shown for up to 90 seconds when AllStarLink does not answer, then the page goes back to the old way.
- **Faster (names of AllStar stations):** stations in Connected now or Last 24 hours that have no callsign yet are now looked up with ONE many-nodes call for up to 40 stations (own limit, 4 calls a minute) instead of 4 one-at-a-time questions a minute. A station whose label is a callsign is saved at once; a station AllStarLink says does not exist goes in the misses list; labels that are not callsigns (frequencies, places) are still asked one at a time, because the owner's login is needed for them and the many-nodes answer does not carry it.
- **Not changed (on purpose):** "Connected through" and the owner callsigns still use the one-at-a-time question, because the many-nodes answer has no list of linked-node details and no owner login. The left side, its colors and its layout are unchanged (the same fingerprint as 1.8.7 in a real browser).
- **Proven:** practice machines: fresh install 17 of 17; updates from 1.8.7, 1.8.6, 1.8.5, 1.8.1, 1.7.34, 1.7.19 and 1.7.11 (with and without an AllScan stand-in) all pass; town 43 of 43; fill 9 of 9; the 1.8.7 fallback tests 22 of 22; 18 new tests for the many-nodes call (one call for 12 favorites, reuse for 10 s, 429, 503, no answer, at most 8 calls a minute, names batch, misses, fallback); a real browser (Chrome) showed the one-request way in use, the fall back to one-at-a-time when the call fails, and the return to the one-request way when it works again, with no sideways scroll.
- **Not proven here:** real replies from the many-nodes call on a node over many hours (that is the node test).

## 2026-12-29 (version 1.8.7)
- **Changed (AllStarLink's new addresses):** after AllStarLink's stats upgrade on Dec 26 the node's stats questions now go to `https://api.allstarlink.org/v1/stats/NODE` first, as AllScan 1.19 does. The old `https://stats.allstarlink.org/api/stats/NODE` is used only when the new address gives no answer at all or a server error (5xx). The same reply came from both for the nodes compared. This covers the node's own lookups, the name lookups of unknown AllStar stations, the one-at-a-time Favorites question and the installer's connection check.
- **Same limits:** every try, including a fallback try, counts against the same per-minute limit. A 429 from either address pauses everything for 5 minutes and the other address is not asked; a "not found" or other 4xx answer is final.
- **Changed (node pages):** the node number links (title, Connected now names, Favorites) open `https://www.allstarlink.org/stats/N`, where AllStarLink says the node pages now live (the old address only redirects).
- **Fixed (IPv6 nodes):** a node registered over IPv6 now counts as registered (the newer of `regseconds` and `reg6seconds`, as AllScan 1.19 does).
- **Fixed (Favorites):** a 200 reply that is not an AllStarLink answer (a proxy page, a cut-off reply) is shown as "invalid response" and is not saved or shown as zeros.
- **Unchanged:** the node list address `allmondb.allstarlink.org/allmondb.php` (still the one AllStarLink's API docs list), the batch address `api.allstarlink.org/v1/stats/multi-nodes`, the look, the left side and every other behavior.
- **Proven:** practice machines: fresh install 17 of 17 and updates from 1.8.6, 1.8.5, 1.8.1, 1.7.34, 1.7.19 and 1.7.11 (with and without an AllScan stand-in) all pass; a new test with local stand-ins for both addresses (200, 404, 429, 503, no answer, non-JSON) passes 22 of 22 (live 1.8.6 fails 13 of them). Plain requests showed the same reply and about the same speed (0.13 to 0.3 s) from both addresses.
- **Not proven:** real replies from the new address on a node (that is the node test); the node list address could not be reached from the test machine.

## 2026-12-28 (version 1.8.6)
- **Taken away (panel note):** the line "Note: EchoLink favorites only work if EchoLink is installed on this node." under the panel buttons is gone, on every node. The Favorites box below moves up about a quarter inch (24 px measured).
- **Taken away (Favorites heading):** the text "Highlighted number = connected now" at the right of the Favorites heading is gone.
- **Taken away (top bar):** the "Network map for node N" link is gone. The node number in the page title still opens that node's AllStarLink stats page.
- **Changed (day mode only, colors):** the light background is now the warm beige #f6f3ec (was light blue-gray #d9dfe6) and boxes, tables and cards are white #ffffff (were #e6eaef). Input boxes and buttons are beige, row hover is a slightly darker beige. Keyed red, orange, green and the pills keep their colors.
- **Changed (day mode only, print):** table text is a little heavier (weight 500; the Description columns stay at 400), small column headings are 12 px and bold in #1b1b1b, and the light-grey labels (Show who is keyed..., footer, temperature, Quick actions label) are darker (#34404d, were #5f6b7a / #6b7480). Text colors in table cells are not changed, so every row state keeps its own print color.
- **Fixed (day mode only, Favorites):** white print on a pale cell was invisible in three places that already existed in 1.8.5: the # Links number on its pale pill, the node number of a monitor or local-monitor favorite on desktop, and the node number of a linked favorite on a phone; they are dark blue now. The # cell of a lit favorite (red or orange fill, data-cl-lk k or t) had dark print on the dark fill, desktop and phone; it is white now.
- **Unchanged:** the regular (night) look, the left side layout, the phone layout, Classic mode and everything else.
- **Proven:** practice machines: fresh install and update from 1.8.5; real Chromium (day and night; 2194, 1100 and 390 px): no sideways scroll; every changed line outside the version label is a day-only rule; left-side fingerprint identical to 1.8.5; a check of 256 row-state combinations in Favorites (every attribute, class and inline fill the panel script writes, desktop and phone, with hover) found 0 cells under 4.5:1 contrast (1.8.5: 108); connection-table row states unchanged; the three removed texts are gone from the installed page. On the test node 684973 the release candidate was checked in Edge (day mode, lit rows simulated).
- **Not proven:** finger swipe on a real phone and the Classic view were not checked; live keying on a real node was only simulated; the beige and white were sampled from a screenshot of another site's page.
- **Added:** nothing.

## 2026-12-28 (version 1.8.5)
- **Changed (page edges):** the page held back about 31 px at the right edge (16 px padding plus 15 px kept for the scroll bar) and the right panel had its own 15 px bar. The right padding is now 6 px (the left stays 16 px), and the scroll bars of the page, the right panel and the Favorites list are slim (6 px), dim and still draggable, in the night, day and terminal looks. The bar space is still kept from the first paint, so the page does not jump on load. The old scroll-bar color settings were removed because they switch the slim bars off. The width saved goes to the right column.
- **Added (title link):** the node number in the page title (top left) is a link to that node's AllStarLink stats page (https://www.allstarlink.org/stats/YOURNODE), opening in a new tab like the node numbers in Connected now. The title keeps its look (underline only when the mouse is over it).
- **Fixed (mouse wheel over the right side):** when the Favorites box (or the panel inside its frame) reached its end, the next 4 to 6 wheel clicks did nothing before the page moved on, going down and going up (the browser keeps a wheel turn on the box under the mouse). Now a click the box cannot use is passed at once to the next one up: the Favorites box, then the panel page (down to Quick actions and back), then the page. Boxes that can still move, sideways clicks, Ctrl-zoom and the phone layout are left to the browser. Firefox gets the same slim bars through the standard thin scroll bar settings.
- **Proven:** practice machines: fresh install (17/17), updates from 1.8.1 with AllScan (24/24) and 1.7.38 (21/21), a real Chromium check of the bar widths (page 15 px to 6 px, Favorites box 12 px to 6 px in night, day and terminal looks, no sideways scroll at 1366, 1920, 2560 and phone widths), and a click on the title link opening the right address; a real mouse-wheel test (10, 26 and 40 favorites, with and without a Quick actions box, windows 600, 900 and 1300 px high; down to the very bottom and back, no dead click, no sideways scroll, bars at most 8 px) passing 144/144 in Chromium, Firefox and WebKit (1.8.4 fails it with 36 failures). On node 684973 (Edge on Windows): Jerry looked and said it was good.
- **Not proven:** the look on every Windows scaling and monitor size (24, 27, 32 inch); Safari itself (WebKit was tested, on Linux).
- **Added / Taken away:** nothing else.

## 2026-12-27 (version 1.8.4)
- **Changed (Favorites, unlinked favorites):** the stats site now sends `lastkeyup` (the exact time of the node's last key-up) for most nodes with a radio. The thin line now uses it first when it is a valid time; keytime (1.8.3) is the backup for a node that sends no lastkeyup. On the favorites measured on Dec 27 both name the same key within 1 to 8 seconds, and every favorite with lastkeyup also had keytime, so no favorite is gained or lost; the date is exact with no subtraction. Hubs and nodes with no radio send neither, as before.
- **Proven:** practice machines: fresh install, updates from 1.7.38 and 1.8.1 (with and without AllScan), and a check of the rules with sample answers (valid lastkeyup used; none: keytime used; hub, future or pre-boot times ignored).
- **Not proven:** a real key on a real node with lastkeyup (how soon it shows; whether an ID moves lastkeyup - an earlier measurement of one node says no).
- **Added / Taken away:** nothing else.

## 2026-12-27 (version 1.8.3)
- **Changed (Favorites, unlinked favorites):** the stats site's `keytime` field (seconds since a node's own radio last keyed) is back, and the Favorites thin line now uses it for a favorite that is not on the left list: the key is dated at the stats post time minus keytime, so a radio node that talked is shown at the right time. A node with no radio shows a keytime about as large as its uptime; that is ignored, and a keytime of 0 counts only when the keyed flag, a fresh lastkeyup or a counter rise agrees. IDs and network traffic do not move keytime (measured).
- **Changed (Favorites, linked favorites):** a favorite the left list shows keyed lights after 5 seconds, so a short ID does not light it. This node's own transmit still lights at once.
- **Changed (asks the stats site):** one question for all favorites about every 15 seconds while a page is open (was 30), at most 5 a minute. The single-node limits are lowered from 10 and 5 a minute to 6 and 4, so several nodes behind one home address stay under the site's limit. After any refusal (429) nothing asks for 5 minutes, as before.
- **Changed (page layout, right side):** the Favorites list shows up to 25 rows in full, with no scroll bar; from the 26th row it scrolls. Quick actions and the rest sit below it. The phone order is unchanged: Connected now, the panel with Favorites and Quick actions, Last 24 hours.
- **Proven:** practice machines: fresh install (with and without AllScan present), updates from 1.7.11, 1.7.38 and 1.8.1 (each with and without AllScan), the repository's uninstall tests (30 and 38 checks), a real Chromium run with 20, 25, 26 and 30 favorites (day, night, terminal, phone; no sideways scroll), and a check of the keytime rules with sample answers. Measured on the real stats site: keytime is not moved by IDs or by network traffic.
- **Not proven:** how soon a real key shows for an unlinked favorite on a real node (the stats site's own posts come about once a minute); a keytime of 0 with a real key-up on a real node.
- **Added / Taken away:** nothing else.

## 2026-12-27 (version 1.8.2)
- **Changed (Favorites, keyed now):** a favorite's row turns red (orange for a station named behind a link, red for this node's own transmit) the moment the left list shows it keyed, with no wait. 1.8.1 waited 10 seconds first; in real use that was too long, and the row lit late and only briefly. The cost: a short key such as a node ID lights the row for those few seconds.
- **Fixed:** a short break in the key (up to 3 seconds: a pause in speech, or the keyed report dropping for a moment) no longer ends the lit row or restarts its count. A lit row clears up to 3 seconds after the key really ends. The key timing is kept in the main page, so a reload of the Favorites panel does not reset it.
- **Unchanged:** the thin line after a talk (orange fading over 3 minutes, then blue fading out by 5). For a favorite that is not on the left list it still comes only from the stats counters, and only when the transmit time that rose is at least 6 seconds per key-up. For a favorite on the left list it is dated by the lit row, so a short key now also starts that line.
- **Proven:** on the test node (Arduino UNO Q) the row turned red at once and stayed red until the key was released (key held about 20 seconds; the node's keyed signal showed no gaps). On practice machines: fresh install (with and without AllScan present), updates from 1.7.11, 1.7.26, 1.7.38, 1.8 and 1.8.1, the repository's uninstall tests (30 and 38 checks), and a real Chromium run of a key with gaps.
- **Not proven:** a node ID on a real node (whether it lights a row and for how long); the orange behind-a-link row and this node's own transmit row on a real node.
- **Added / Taken away:** nothing else.

## 2026-12-27 (version 1.8.1)
- **Added (Favorites, keyed now):** a favorite that the left list shows keyed gets a red number cell and a red bar on its row (orange for a station the page names behind a link, and for this node's own transmit red). It lights only after the station has been keyed for 10 seconds, so IDs never show, and it clears the moment the left list does. Nothing comes from the stats site for this.
- **Added (Favorites, recent transmit line):** a thin line on the left of a favorite that talked recently: orange fading over the first 3 minutes, then blue fading out over 2 more, gone after 5 minutes. For a favorite on the left list it is dated by the lit row above. For any other favorite it comes only from the stats counters, and only when the transmit time that rose is at least 10 seconds per key-up that rose; the stats site's keyed flag and lastkeyup time are not used because they say nothing about how long a key was down. Where the stats give no counters, or on the first answer after the page opens, there is no line.
- **Added:** Quick actions DTMF buttons accept the letters A to D, as the DTMF box already did.
- **Added:** the daily look at GitHub for a newer version can be switched off: install with `--no-version-check` (switch it on again with `--version-check`). It stays off through updates. The default is unchanged (on).
- **Fixed:** the moving underline that stepped down the Favorites rows while the # Links column filled in is gone.
- **Fixed:** QRZ links drop endings such as /MOBILE, /P or /4 (W8LM/MOBILE opens W8LM); with a prefix in front (VE3/K4JLB) the full callsign part is used.
- **Proven:** fresh install (with and without AllScan present), updates from 1.7.11, 1.7.19, 1.7.26, 1.7.38 and 1.8, and the repository's uninstall test (30 and 38 checks) on practice machines; the Favorites rows, the 10-second rule and the fade colors in a real Chromium on a practice machine; the stats counter rule with fake answers (IDs give no line, a 22 second talk does). The left side of the page is unchanged.
- **Not proven:** the orange behind-a-link row and this node's own transmit row on a real node; the thin line from the stats site on a real node.
- **Taken away:** nothing.

## 2026-12-27 (version 1.8)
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

## 2026-12-26 (version 1.7.38)
- **Fixed:** a web, phone or EchoLink user could be named although somebody else was talking, for example when a hub played an announcement. If the node they are connected to runs StumpyWare and has announced them in the last hour, no name is guessed any more. When another station takes over from such a user, the right name now shows after about 1 second in testing (it was about 2.5 seconds).
- **Changed:** Full control now works only in a browser where the switch password was typed, for 8 hours. Before, one person turning it on opened the controls to everybody who had the page.
- **Changed:** "Show who is keyed behind a link" comes ticked, and is ticked again after a reboot. If you update from 1.7.36 or 1.7.37 and never touched the box, it becomes ticked.
- **Changed:** a station known to run HamVoIP that leaves three questions unanswered is not asked again until the who-is-keyed service restarts. A HamVoIP hub gets 10 questions instead of 40.
- **Added:** a new install asks once for your optional QRZ.com login. Press Enter to skip. Updates do not ask.
- **Known limit:** on a hub without StumpyWare, a web, phone or EchoLink user can still be named while the hub itself plays an announcement, if they are the only such user behind that link. AllStar gives nothing to tell the two apart.
- **Proven:** fresh install, updates from 1.7.11, 1.7.34 and 1.7.37, going back to 1.7.34 and removal on practice machines with this file. On a real node (Arduino UNO Q) the same code with a test label: update, reboot, settings unchanged, and a browser without the password refused.
- **Not proven:** the HamVoIP change with a real HamVoIP station, the controls in an unlocked browser on a real node (they worked on a practice machine), and more than 40 stations with the page open behind one hub.

## 2026-12-25 (version 1.7.37)
- **Changed:** a web, phone or EchoLink user talking behind a link is now named even when the node they are on does not run StumpyWare, as long as they are the only such user behind that link and every node behind it has answered "not me". This is worked out, not reported by the user's node. With two or more such users behind one link no name is shown.
- **Changed:** that name appears in well under a second in testing (it took about 4 seconds), and the word "probably" is no longer shown; the row keeps a faint orange edge.
- **Fixed:** with only one node behind a link, the worked-out name (EchoLink in 1.7.36) could fail to appear at all.
- **Proven:** install, update from 1.7.36, roll back to 1.7.36, uninstall and fresh install on an Arduino UNO Q; update on a Raspberry Pi 5; settings and history unchanged by an update. A web app user was named on the air through a second node that did not answer for them (stand-in for a node without StumpyWare).
- **Not proven:** the same through another owner's node without StumpyWare, on a busy hub, or with EchoLink on the air.

## 2026-12-25 (version 1.7.36)
- **Added: "Show who is keyed behind a link"** (a box at the top of the page, off until you tick it; one switch for the node). The station talking behind a link gets an orange line. It asks over AllStar silently: nothing goes on the air and no sound is recorded. With the box on, your node also tells linked StumpyWare nodes who is talking into it, so EchoLink and phone users can be named when their node runs this version with the box ticked.
- **Added:** "-H" after a callsign marks a HamVoIP node, when an answer already received shows it. No extra questions to the AllStar stats site.
- **Changed:** link dots start green while there is no reading yet; gray only if none arrives within 90 seconds.
- **Changed:** password prompts in the installer and on the page stand out in yellow, with fewer words.
- **Version 1.7.35 was never released;** its changes are all in 1.7.36.
- **Proven:** install, update, uninstall and reinstall with reboots on two nodes (Raspberry Pi 5 and Arduino UNO Q); password, favorites, history and rpt.conf unchanged by an update.
- **Not proven:** how fast names appear on a very busy hub or during a net; very large groups behind one link are named slowly or not at all unless their node runs this version.
- **Fixed:** the rollback helper `stumpyware-rollback.sh` now handles the two new who-is-keyed services.

## 2026-12-23 (version 1.7.34)
- **Changed (# Links and stations behind a link, server side only):**
- The Favorites page and the node each have their own limit on questions to the AllStarLink stats site (10 and 5 a minute; live.sh lookups come out of the node's 5). A higher limit is a per-node setting, off by default: `/var/lib/connect-lookup/stats-rate.txt` (for example `20 6`, at most 28 together; only for a node with its own internet address). When the stats site says "slow down" (429) both sides wait, and the page retries the same row instead of skipping it. Saved answers are used for 5 minutes. live.sh stops its lookups only when topology.php says no question is left (exit code 1).
- A new station behind a link is asked about itself first. With exactly one direct link, every station not placed otherwise comes through that link (only when both lists are under 15 s old). EchoLink, app and private stations are never asked about.

- **Changed (link dots, panel service and pop-up text):** a color only when the evidence says the audio suffers. Lost audio: 1 % or more is orange, 5 % or more is red (or 0.5 % or more counted by the node itself). Arrival spread (jitter): 100 ms or more is orange, never red by itself. One-way delay estimate over 400 ms is orange, never red. Reconnects in 30 minutes: 1 orange, 3 red (unchanged). Loss older than 10 minutes does not count, and the pop-up shows its age. A link not yet measured in both directions is gray with the reason ("only half measured"). Readings are taken every 21 s (Asterisk pings every 21 s). The own-internet dot is orange over 800 ms round trip or over 30 ms ping spread; lost pings and outages are unchanged. The pop-up names the source of each limit.

- **Added / Taken away:** nothing.

- **Known limits:** the list of stations behind a link still comes from the node's `RPT_LINKS`, which AllStar refreshes only when a direct link keys, unkeys, connects or disconnects; no AllStar frame names the talker behind a hub. 1 % loss and 100 ms jitter are where trouble can start, not proof the audio is bad; AllStarLink publishes no limits for them. On a node that has not sent about 20 seconds of audio on a link yet, that link's dot can be gray with "only half measured"; that is correct.

## 2026-12-22 (version 1.7.33)
- Changed (link dots): two links to nodes behind the same internet address (for example two home nodes behind one router) are now told apart, so each gets its own dot instead of both staying gray. When several links or lines share an address, the node is asked read-only which node each line belongs to (`core show channels concise`: the called node on a line this node called, the calling node on a line that called us), then, for links this node called, which port that node is dialed on (`rpt lookup`, kept 10 minutes), then by who called as before. If it is still unclear, the dot stays gray with the reason. Nothing is sent over the air.
- Added / Taken away: nothing.

## 2026-12-22 (version 1.7.32)
- Changed: the own-internet ping now runs under `timeout -k 1 11`, so a ping that hangs can never outlive 11 seconds (before, the node stopped the wrapper at 14 s but the ping itself could keep running).
- Changed: the health-dot pop-up now stays 15 seconds (it was 10): on a computer 15 seconds after the mouse leaves it, on a phone 15 seconds after the tap. On a phone, a tap, drag or scroll inside the box restarts the 15 seconds, so a long text can be read. The dot colors and their 3-reading rule are not changed.
- Added / Taken away: nothing.

## 2026-12-22 (version 1.7.31)
- Changed: the round trip of a brand-new link is not graded: Asterisk shows a placeholder of 1000 ms (no jitter, no packets yet) until the first answer comes back, and that is not a measurement. Such a link is gray with the reason 'just connected: the round trip is not measured yet' and the popup says so; a real 1000 ms after traffic still grades red.
- Includes all of 1.7.30 below (1.7.30 itself was never released). Added / Taken away: nothing.

## 2026-12-22 (version 1.7.30)
- Changed (link dots): a color changes when 3 of the last 5 real readings are worse (the mildest is shown) or the last 3 in a row are all better (the worst is shown); gray readings are neutral, so red/no-data or green/orange alternating no longer stays green; a new link leaves gray after 3 real readings; a link red only because it was connecting clears at once (also with no numbers); the reconnect history is kept across a closed page (only the counter jump is not counted); after about 45 s without a page the dots and the own check start fresh; the link box is redrawn only when its content changed.
- Changed (own internet): a round with nothing back is red alone and not kept in the loss window (a 1-second drop is not remembered; a real outage clears at the first good round); an on/off outage (nothing back in 3 or more of the last 10 rounds, in 2 or more separate stretches) stays red with its own reason; loss is counted over at least 20 pings; one lost ping in 20 is ignored (shaky from 2 lost, bad from 4 lost); if nothing comes back but a TCP connection to port 443 works, pings are blocked and the own dot is gray with that reason, otherwise red.
- Added / Taken away: nothing.
- Proven in a replay of 24 scenarios against 1.7.29 and 1.7.30, the reason test, a fake node with a real browser and live on 684973. Not proven: limits against real audio, Wi-Fi to LAN switch, real EchoLink, a network that really blocks pings.

## 2026-12-22 (version 1.7.29)
- Changed: the shown color of a link dot or the own dot changes after three readings in a row that are all worse (shows the mildest of the three) or all better (shows the worst of the three) than the shown color, instead of three identical readings; a reading equal to the shown color resets the count; gray keeps the three-identical rule. The reasons shown always belong to a reading with the shown color.
- Changed: when the internet is fully down (ping prints "Network is unreachable" and no statistics) the own dot is red with the reason "the internet looks down", not gray. A missing or blocked ping stays gray with its reason.
- Changed: a link red only because it is still connecting shows its real color at once when up; after the page was closed more than 2 minutes the hold state, the ping window and the reconnect counts start fresh; a link with no numbers that keeps reconnecting is orange/red, not gray; popup wording fixes (own box sentences, held-color reasons labeled "from when the color was set", shared-address missing-line text).
- Known, not changed: one lost ping in 20 turns the own dot orange about 75 s; a ping-blocking network shows the own dot red; the link box is redrawn 10 times a second.
- Added / Taken away: nothing.
- Proven in a fake node (hold simulation, reason test, real browser, own-internet test with an internet-down case, installs and updates from 1.7.28 down to 1.7.11) and live on 684973. Not proven: limits against real audio, Wi-Fi to LAN switch, real EchoLink with the module.

## 2026-12-22 (version 1.7.28)
- Added: every orange, red or gray link dot says why in plain words (number and limit, which side measured it, what it does to the audio, where the cause likely is from the own-internet check); a held color keeps the reasons of the reading that set it and says what the latest reading is; a gray box says exactly why it is gray.
- Changed: the dot beside the node's own number shows only the node's own internet check (a weak far link no longer turns it red; gray when not measured); two links on one address are told apart by IN / OUT against the netstats Tx:NEW / Rx:NEW, so both get a dot; no answer from the IAX statistics command counts as "no answer" and is asked again after 5 seconds.
- Taken away: nothing.
- Not changed: the left side, the dot limits, the three-reading hold, the 15-second reading, the own-internet ping target.
- Proven in a fake node (real browser, 12,000-reading reason test, real 684972 data, installs and updates from 1.7.27, 1.7.26, 1.7.25, 1.7.19, 1.7.11) and live on 684973. Not proven: limits against real audio, a Wi-Fi to LAN switch, real EchoLink with the module.

## 2026-12-22 (version 1.7.27)
- Added: link quality dots on the right (and beside the own node number), hover or tap for the numbers; the node's own internet check (4 pings every 15 s while a page is open, round trip, spread, lost pings, whole-node traffic) behind the own-node dot, which turns orange or red when audio would break up; stations behind each link from the node's own link list (RPT_LINKS); node-list (astdb.txt) refresh when missing or older than 12 h; 60 s pause after a 429 from the stats site; connect/disconnect wakes the 3-second loop at once; dot boxes open on hover and close 10 s after the mouse leaves (tap on a phone).
- Changed: the red outline on the left and the right link row come on and go off together (proven in a fake node with a real browser, both edges, numbered and letter-named link, and live on node 684973); right-panel tidy-up only when something changed and not in a hidden tab; panel status answer compressed; keyed check at half rate while the panel feed is fresh (KEYED_HALF switch); a blank EchoLink name is asked with `echolink dbget nodename N`, echolink.org stays the fallback; no false astdb.txt warning on a brand-new node.
- Taken away: the keep-lit-while-the-node-transmits rule and the 2.2 s hold for links named with letters; a mouse click no longer toggles a dot box closed; the old "cannot measure its own internet alone" text; the whole-list EchoLink dump on each run.
- Known limitation: the own-node check pings 1.1.1.1 over the node's normal route, which can differ from the AllStar path on a 44Net split-route node. Follow-up planned: ping the AllStar server over the same route, name the interface in use, show a Wi-Fi/LAN switch.
- Not proven: real pings on every kind of node, a Wi-Fi to LAN switch, real EchoLink with the module, a real phone. The thresholds for the dots and the own-node check are proposals, not tested against real audio.

## 2026-12-20 (version 1.7.26)
- Allow incoming always shows its check mark unless Stop incoming was pressed (never "?"). The node's state is read
  with `rpt stats <node>` ("Incoming connections: ENABLED / DISABLED"); the last command sent is only the fallback;
  after an Asterisk restart incoming is allowed again (the app_rpt source keeps this flag in memory only).
  Proven in a test setup with a fake Asterisk and in the app_rpt source; the exact `rpt stats` wording on a real
  node is not separately proven (on 684973 the check mark showed and Stop went red and fading; whether the check mark came from `rpt stats` or from the fallback was not told apart).
- Favorites sorting in the browser, no page reload, for #, Node, Name, Desc and Location (same order as the page's
  own sort, ties keep list order; second click reverses; choice remembered in this browser). Typed Node#, picked
  row and scroll position stay. Nothing written to the favorites file; no automatic re-sorting.

## 2026-12-20 (version 1.7.25)
- CPU Temp moved to the right end of the page's top bar (PC), same size as the node description line; white-ish
  at night, dark by day; orange from 135 F, bright red and bold from 170 F. A phone keeps it in the panel.
- Names for calls with a slash: `NX3F/L` (also /R /P /M /QRP /MM /AM, a letter or a digit) is looked up and saved
  as `NX3F`; `VE3/NX3F` as `NX3F`; `W1AW/VE3` (two readings) is not looked up. `-L` / `-R` unchanged.
- The faint "SW version" mark is hidden in the panel on a PC (it overlapped the Quick actions row); a phone keeps it.
- Block pill the same size as Unblock (PC and phone).
- Proven in a test setup (fake node, stubbed lookup sites, headless browser): installs and updates, colors at
  134/135/169/170 F in day and night, slash tests. NOT proven on a real hot node or on every screen size.
- Stop incoming / Allow incoming: allowed = check mark on Allow incoming, Stop normal; stopped = Stop turns red and
  fades slowly in and out (day and night); after an Asterisk restart "?" on Allow incoming (the node does not
  report this setting, so the page only knows what this node last sent; what a restart does to the setting is not proven).
- The "N nodes linked" text no longer shifts when someone keys (it is anchored on the fixed callsign slot of a
  row with a callsign link). Proven in a headless browser by changing a row's text; not on a busy real node.

## 2026-12-20 (version 1.7.24)
- Rows with no real callsign or real name are hidden (lists and counts); a callsign at the start of the
  description is used; numbered stations get a 10-minute wait, web logins none; nodes below 2000 always hidden.
- Clear history is a box again: `all` or a node number + Enter; callsigns and names are refused.
- New (Full control only): Block / Unblock (AllStarLink 3 deny list through the Asterisk database, EchoLink
  numbers on the same list) and Stop incoming / Allow incoming (`rpt cmd <node> cop 49` / `cop 50`). Nothing
  in rpt.conf or echolink.conf is edited and no existing list entry is touched.
- "N nodes linked" text moved onto the Node info heading line (PC) and shown for one link too.
- Proven only in a test setup (fake Asterisk): the page, the commands sent, Full control off refusing
  everything. NOT proven on a real node: real Asterisk accepting the database and `cop 49/50` commands,
  whether blocks and "incoming stopped" survive an Asterisk restart or reboot, whether EchoLink 3xxxxxx numbers
  are matched by the deny list, whether an already connected node stays connected after Block.

## 2026-12-20 (version 1.7.23)
- Display only: the right side (connection table and Favorites) no longer bounces on every key / un-key (the
  redrawn table is finished in the same moment instead of 0.08 s later). Proven in a test setup, not yet on a
  busy real node.
- Night look: scroll bars in a dim blue-gray that matches the dark cards. Day and Classic unchanged.

## 2026-12-20 (version 1.7.22)
- Display only (PC panel): in the connection table the description in Node info starts on one straight line
  (fixed-width callsign slot, wrapped descriptions line up under themselves, wider Node info, Received / Dir /
  Connected moved a little right). A phone is unchanged.

## 2026-12-20 (version 1.7.21)
- Looks only (the data the page shows and does is unchanged). On a PC window at least 1101 wide and 640 high
  the page no longer scrolls: Connected now grows then scrolls in its own box, Last 24 hours scrolls in its
  own box and the panel fits the window.
- New Classic button beside the day/night icon: the 1.7.19 colors and scrolling (left side one long page,
  right panel scrolls by itself). One look is active at a time; nothing extra is loaded; remembered per browser.
- Night lettering softer, backgrounds a touch darker; day backgrounds soft gray-blue instead of near white.
- Day/night icon, Outline choice and map link on the summary line; "N nodes linked" beside Full control;
  Restart Asterisk and Edit macros small buttons on the Quick actions heading line; all Quick actions buttons
  the same small size; footer line with the GitHub link.
- Favorites: connected node number as a soft blue tag, "# Links" tag, thin side bar in the "#" column, CPU Temp
  small and gray and red above 120 F, soft row hover, soft shadow under list headings when scrolled.
- Panel connection table: more room for Node info, Mode column hidden.
- Clear history is one button that clears everything (still asks "Are you sure?", Full control only).
- Fix: the 5 second Connect/Disconnect fade starts again on every click of the same node; connected shows
  Disconnect, not connected shows Connect.
- Phone: the panel grows to full height so all Favorites show; the page and panel cannot scroll sideways.
- The faint "SW" version label sits beside Reload at the top of the panel.

## 2026-12-19 (version 1.7.20)
- New look, display only (nothing the page shows or does changed): the title line has the version beside it and
  a green Live dot; the day/night switch, Outline choice and network map link are on one bar; small pills show
  connected, direct, via a link and last 24 hours counts; "Connected now" and "Last 24 hours" are cards with
  small-capital headings and thin row lines; "Direct" is a small green pill; "So far" is lined up on the right.
  On a PC the Search and Clear history boxes sit on the "Last 24 hours" heading line, and the list's heading row
  stays at the top of its box while you scroll. The new-station yellow flash is a little softer.
- Clear history (PC): one small box; type a node number or All and press Enter. The "Are you sure?" question
  still comes first and it is still Full control only. A phone keeps its label and Clear button.
- On a PC the panel on the right is separate cards (connection table and buttons, Favorites, Quick actions) with
  the buttons in one even grid. Only the Favorites list scrolls, in its own box with its heading row kept in view;
  the connection table and buttons stay in place and grow. A connected favorite shows its node number in white on
  a small navy tag (it used to be a green cell). Restart Asterisk and a small Edit macros box sit side by side at
  the bottom; the Quick actions line is one row. Table headings are small capitals with thin row lines, a thin
  silver line separates the connection table from the buttons, and the panel's colors for keyed stations are
  unchanged.
- Pointing the mouse at Connect, Disconnect or Monitor fills the whole button green, red or yellow before you
  click. Local Mon, DTMF and the other buttons are unchanged. The 5 second fade after a click is unchanged.
- Small touches: digits of equal width in the tables, a soft row highlight under the mouse in the two lists, a
  blue outline on the boxes you click into.
- A phone keeps the 1.7.18 layout. The page still never scrolls sideways.

## 2026-12-17 (version 1.7.19)
- Web-app and phone links (names such as K4JLB or W1ABC-P, not plain node numbers) now get the red "keyed"
  outline in "Connected now" while they transmit. Before, the connect panel's keyed list, which only knows
  numbered nodes, replaced the node's own list, so these links never lit. Numbered nodes work exactly as
  before. The page now asks the node for its keyed list four times a second all the time (it already did
  on nodes without the panel). Nothing else on the page changes.

## 2026-12-17 (version 1.7.18)
- Phone layout. On a phone-sized screen only (up to 700 px wide) the page is shorter and tidier; a PC or
  a wide window looks exactly as before (nothing changes above 700 px):
  - The connect panel (Connect, Disconnect, Favorites ...) now sits between "Connected now" and
    "Last 24 hours" instead of at the very bottom.
  - "Connected now" and "Last 24 hours" show one slim line per station: call sign and name (the node
    number when a station has no call sign). The other details stay on the PC page.
  - "Last 24 hours" shows the latest 10 with a "Show all" button under them (while the search box is in
    use, every match is shown).
  - The panel's boxes and buttons are smaller and lined up in even rows, and the node status table fits
    the screen with no cut-off column. Overlapping empty labels on the old phone cards are gone.
- The panel's style file may now be up to 60 KB (the page read only the first 20 KB, which would have cut
  off the new phone rules).

## 2026-12-16 (version 1.7.17)
- Blank towns fixed. A station whose name was saved by an older version never got a town (a saved name was
  never asked again). Now a name with no town is asked again from callook.info, HamDB, RadioID and, if you
  have a QRZ login on the node, QRZ. A lookup that finds nothing is tried again after 1 hour, then 6 hours,
  then once a day, never given up. A name nobody could find is also tried again on that schedule (was 7 days).
  A site that did not answer is retried in an hour. At most 20 favorites-only lookups per minute.
- Favorites list, Location column: a favorite that has no location of its own (or only a dot or dash) shows the
  town of its callsign (for example KN4TRV shows Pikeville, KY even though the hub's description says Black
  Mountain). A location the AllStar node list itself gives is never replaced. Display only: your favorites
  file is never written by any lookup, and a favorite stays until you delete it.
- EchoLink favorites: the callsign is now looked up by the node itself on echolink.org (using the EchoLink
  number without the leading 3), saved on the node, and shown in the Favorites list and used for the town. Up
  to 8 per minute, with the same 1 hour / 6 hours / daily retry. Before, the callsign was found only by your
  browser, so the node could not look up the town of an EchoLink favorite.
- "Connected through": a node whose connection to stats.allstarlink.org stalls on the newest secure
  connection type (TLS 1.3) but works with TLS 1.2 now retries once with TLS 1.2, remembers that for 6 hours,
  and pauses the retry for 10 minutes when both stall, so a slow site is not asked twice every minute.
- Nothing else changed. The Connected now and Last 24 hours tables (left side) are byte for byte the same code
  as 1.7.16. Your favorites, buttons, history, name lists, password and Full control / Read-only choice are not
  touched. Checked against AllScan v1.11 (same permission and detection values as v1.08).

## 2026-12-15 (version 1.7.16)
- Right-side panel boxes: Connect, Disconnect, Monitor, Local Mon, Add Favorite, Edit Favorite, Delete Favorite,
  DTMF and the Node# box are a touch smaller, so Connect, Disconnect, Monitor and Local Mon stay together on one
  row on big screens (since 1.7.12 the narrower panel pushed Local Mon onto a second row). The word "Node#" now
  sits inside the number box as faint text that goes away when you type, and what you type is centered. The box
  is about as wide as Add Favorite and still shows a 7-digit EchoLink number in full.
- Last 24 hours: a small search box right of the Clear history box. Type part of a node number or call sign and
  only the matching rows stay visible (an EchoLink number such as 3510366 also finds its row, which is shown
  without the leading 3). It only hides rows, never changes them; empty box = the list as before. It shows for
  everyone, also in Read-only.
- Favorites list, Location column: shown in the same standard form as Connected now: normal capitals
  (WHITE PINE, TN -> White Pine, TN), a spelled-out US state as its two letters (Rogersville Tennessee ->
  Rogersville, TN), a space after the comma, and ", USA" left off. Display only: your saved favorites are not changed.
- Favorites list, red "#" column: stays full red while that favorite transmits and for 10 seconds after it stops,
  then fades softly and is gone 30 seconds after it stopped (before: a slow fade over 10 minutes). Keying up
  again brings full red back at once. Fixed: an old saved answer from the AllStarLink stats site that said
  "keyed" was treated as new each time it was shown again, which kept restarting the red; saved answers now
  carry their age and the fade counts from when the answer was really fetched.
- Nothing else changed. Your favorites, buttons, history, name lists, password and Full control /
  Read-only choice are not touched.

## 2026-12-15 (version 1.7.15)
- Private AllStar nodes are left off the page. Any node number below 2000 (for example 1100 or 1500) is
  never listed, and a node numbered 2000 to 9999 is left off when no callsign, name, description or place
  was found for it. A node that has just connected stays visible for its first 2 minutes so a lookup that is
  still running does not make it flicker away. This applies to both "Connected now" and "Last 24 hours".
- The counts next to "Connected now" and "Last 24 hours" match what is listed.
- Display only: nothing is deleted, and the saved history still holds every visit.
- Nothing else changed. Your favorites, buttons, history, name lists, password and Full control /
  Read-only choice are not touched.

## 2026-12-14 (version 1.7.14)
- A station that connects while the page is open lights its row in "Connected now" bright yellow, and the
  color fades out completely in 8 seconds, so you can see at a glance that someone just came in. Nothing
  flashes when you first open or reload the page. It is color only: no size or layout change.
- A small orange note, "reconnected 4 times in 24 h", appears under the description of a station that is
  connected now and has left and come back 3 or more times in the last 24 hours. The number matches that
  station's finished rows in "Last 24 hours". The node's log cannot tell a dropped link from a hang-up, so
  the note only counts the returns.
- Nothing else changed. Your favorites, buttons, history, name lists, password and Full control /
  Read-only choice are not touched.

## 2026-12-13 (version 1.7.13)
- Names and towns now all look alike. A name or town that a lookup site wrote in ALL CAPITALS (the FCC
  records do) is shown with normal capitals: JERRY L BOGGS becomes Jerry L Boggs and OWENS CROSS ROADS, AL
  becomes Owens Cross Roads, AL. Jr, Sr, II, III, IV, Mc.., O'.. and hyphenated names are kept right and the
  state letters stay capitals. A name that already has normal capitals is left as it is.
- This is display only: the saved name lists are not changed, callsigns are not changed, and text an owner
  typed on their own node's listing is shown as they typed it.
- Nothing else changed. Your favorites, buttons, history, name lists, password and Full control /
  Read-only choice are not touched.

## 2026-12-13 (version 1.7.12)
- Names: a name no longer drops from the full name to just the first name. A one-word answer never
  replaces a longer name, and one-word names are asked again about once a day. If you added a QRZ login
  (`--qrz`) the name is exactly what QRZ says, one word or four.
- Location: the town and state (from QRZ, callook.info, HamDB or RadioID; never a street address, no
  ZIP) are shown after any special description, and only where your node gives none. "United States" is
  left off; other countries keep theirs.
- The text "Web Transceiver" and "EchoLink node NNNNNN" is no longer written in Description / Location.
  A small -E follows an EchoLink node number (shown without its leading 3) and -W follows a web
  transceiver, in the same color as the node.
- Wide screens (windows 1500 pixels or wider, such as 24, 27 and 32 inch monitors): the Connected now
  and Last 24 hours tables now run out to the right edge of the left side, and the panel stops growing at
  760 pixels. Narrower windows and phones are unchanged.
- Nothing else changed. Your favorites, buttons, history, name lists, password and Full control /
  Read-only choice are not touched.

## 2026-12-07 (version 1.7.11)
- Changed: a new install now starts with eleven default favorites instead of nine. Added: 675840 and
  684974 (686591 was already there). Only new installs are affected: a node that already has favorites,
  or had them before and changed or deleted them, is never touched or given them back.
- Changed: the (M) tag in Connected now has two colors. Yellow (as before) is your own node's monitor
  link; blue is another station whose own report says it is listening. Only the color changed.
- Nothing else changed. Your favorites, buttons, history, name lists, password and Full control /
  Read-only choice are not touched.

## 2026-12-07 (version 1.7.9)
- Fix: on a node that has no web server (Apache) or no PHP yet, the installer stopped with "would also
  upgrade or remove other software" and installed nothing. Its safety check mistook the normal line for
  every new package for an upgrade. It now stops only when apt really would upgrade or remove something.
  (Since 1.7.5. A node that already had Apache and PHP was never affected.)
- Fix: the installer now refreshes apt's package list once before it installs anything. A new machine
  often has an empty list, and then php-sqlite3 (needed for the Full control / Read-only switch) could
  not be found and the switch silently did not work.
- Nothing else changed. Your favorites, buttons, history, name lists, password and Full control /
  Read-only choice are not touched.

## 2026-12-07 (version 1.7.8)
- Blank rows now fill themselves in. If a station in Connected now or in the Last 24 hours list has
  no callsign or name, the node looks it up live: EchoLink stations on echolink.org, AllStarLink
  nodes (that your node's own list does not know) on stats.allstarlink.org, and the name on
  callook.info (then HamDB / RadioID, as before). The station does not have to be connected at
  that moment and nothing has to be in the history first, so a brand-new install behaves the same
  as an old one.
- A lookup that could not reach the site (no internet, error answer) is no longer remembered as
  "unknown". It is tried again after 5 minutes. A station nobody knows is tried again after
  1 hour, then 6 hours, then once a day. Before, callook.info failures were remembered for 7 days.
- The saved callsigns and names are now also kept on the card in /var/lib/connect-lookup/names,
  so they survive a reboot on a node whose log folder is a RAM disk (emptied at every boot). The
  installer copies existing lists there once, and clears the old "not found" lists so blank rows
  are asked again once.
- The node must be able to reach echolink.org, stats.allstarlink.org and callook.info.
  Your favorites, buttons, history, password and Full control / Read-only choice are not touched.

## 2026-12-06 (version 1.7.7)
- "Connected through": a station several hops away (for example a web transceiver at the far end of
  a hub) could show "-" because the page stopped looking after 8 lookups to the AllStarLink stats
  website per round. It now does up to 12, so it can find stations farther out. Each round takes a
  few seconds longer; it still stays under the stats website's limit of 30 lookups a minute.
  Nothing else changes.

## 2026-12-06 (version 1.7.6)
- Small fixes from a fresh review. Nothing you see on the page changes; your favorites, buttons,
  history, password and Full control / Read-only choice are not touched.
- Installer: before an update replaces a file it keeps the old copy in /var/backups/connect-lookup.
  The page's index.php and the built-in panel's index.php had the same backup name, so the panel's
  copy overwrote the page's. The panel's copy is now saved as panel-index.php.
- stumpyware-rollback.sh: `--save --force` did not work (the --force word was lost, so it kept
  refusing). It works now.
- MAINTAINER-NOTES: the checksum check now reads the file from the stumpyware address (it still
  pointed at the old connect-lookup name). README: the password section said "remove command"
  where it meant the password command.

## 2026-12-06 (version 1.7.5)
- On a brand-new node the installer now adds the web server (Apache) and PHP itself when they are
  missing, instead of stopping. It says plainly what it is installing, asks nothing extra, and
  stops with a clear message if there is no internet or if apt would upgrade or remove other
  software. When Apache and PHP are already there, nothing changes.
- README and guide: added a plain "use at your own risk, as is, no warranty, authors not liable"
  notice that matches the GPL-3.0 license, and a note about the automatic Apache/PHP install.
- Wording: the installer's closing text now says "light gray" for the light background instead of
  "parchment". The README "Before you install" section says plainly that StumpyWare is standalone
  and that AllScan is only an optional extra.

## 2026-12-03 (version 1.7.4)
- Quick actions: the whole box (your saved buttons and the **Edit macros** link) is now below the
  Favorites list, so a button cannot be pressed by accident. Nothing of it is above Favorites.
- A small round icon under the page title, beside the outline checkbox, switches the page and the
  panel between the black background and a soft light gray. Each browser remembers its choice.
- **Clear history** (Full control only): a box at the top of "Last 24 hours". Type a node number to
  clear just that node, or All to clear the whole 24-hour list. It asks "Are you sure?" first.
  Stations connected right now stay listed with their Connected at time.
- Favorites: a favorite with no description now shows an empty Description cell instead of a dash.
- New separate helper `stumpyware-rollback.sh` (not part of the installer) that keeps one previous
  version and puts it back. See ROLLBACK.md.
## 2026-12-03 (version 1.7.3)
- Favorites: the red in the "#" column now shows within about a second for a
  favorite linked straight to your node. It is taken from the node's own
  status (the same information that turns its row red in the table at the
  top), not only from the AllStarLink stats site, which can lag a minute or
  more. Bright red while transmitting, then darker for 10 minutes after it
  stops, then the usual color. Same reds as before. Favorites not linked to
  your node still come from the stats site.

## 2026-12-03 (version 1.7.2)
- The panel on the right is now StumpyWare's own built-in panel on every node,
  also on nodes that have AllScan, so every node looks and works the same.
  AllScan stays installed and its files are not changed; its own page still
  works.
- On a node with AllScan, the two share one favorites list: which nodes are
  favorites, their order, and adding or deleting one shows up in both. A
  Description typed in the built-in panel is kept by StumpyWare only (AllScan
  shows its own description, from the AllStarLink database). On the first
  update, favorites that were only in the built-in panel's list are added once
  to the end of the shared list; the list as it was is saved in
  /var/lib/connect-lookup/panel/.
- The Full control / Read-only switch also sets AllScan's visitor level the
  same way. Full control or Read-only, as it was before the update, is kept.
- The color on Connect, Disconnect, Monitor and Local Mon now fades out about
  5 seconds after you click (before: Disconnect only, after about 30 seconds).
- "# Links" and "Rx%" in Favorites: the stats site is asked by https first,
  good answers are kept for a minute, and when the site does not answer the
  last numbers are shown for up to an hour; after a failed ask the panel waits
  a minute before asking again.
- Removing StumpyWare keeps AllScan's favorites and sets its visitor level to
  Read-only.

## 2026-12-02 (version 1.7.1)
- The Callsign column shows only a callsign. Many hubs and repeaters have a
  frequency or a place as their AllStarLink label (for example
  "147.375/Blk Mtn" or "POWELL"), which used to show as the callsign with no
  name. Now the node owner's real callsign is shown, taken from the
  AllStarLink stats record the node already reads for "Connected through"
  (no extra requests); a label that starts with a callsign ("KN4TRV HUB2")
  shows that callsign. The label moves to "Description / Location", so it is
  still shown, and the name (and town) is looked up for the real callsign as
  for any other station, in "Connected now" and "Last 24 hours". Where no real
  callsign is known, the Callsign cell is left empty and the label is shown in
  "Description / Location". EchoLink stations and callsign labels are
  unchanged.
- The owner's callsign is also used when a label only looks like a callsign
  (for example "P0WELL", with a zero, on a node owned by KN4TRV).
- A location that is only punctuation (".", "-", ",") is no longer shown.
- Names and locations for non-US callsigns from HamDB and RadioID (cached,
  polite, optional QRZ stays). Callsigns callook.info does not know are looked
  up on HamDB (api.hamdb.org) and then RadioID (radioid.net): the name, and the
  town / state / country, which the page shows in "Description / Location" only
  where AllStarLink gives no location. At most 6 such callsigns per minute, one
  request a second, nothing more that minute after a rate-limit or error
  answer; answers are saved on the node (not found: asked again after 7 days).
  A street address is never read or stored. The optional QRZ login is still
  asked last, as before.
- Lighter on the node: the background check of who is transmitting (about five
  times a second while a page is open) now reads Asterisk's answer with bash's
  own tools instead of starting grep, tr, tail, sed and sleep every time. It
  starts about 2 processes per check instead of about 12. It writes exactly the
  same keyed.txt as before.
- When no page has been open for 30 seconds that check now runs once every
  3 seconds (was once a second). Opening the page brings it back to five times a
  second within about 3 seconds.
- Lighter on the node: the connection-history check (every 3
  seconds, all the time) now reads Asterisk's answers, the "right now" files and
  the daily logs with bash's own tools instead of starting grep, tr, cut, awk,
  cat, ls, tail, date and sleep every round: about 6 processes per round instead
  of about 50. The history logs and the live, monitor and direct lists it writes
  are byte-for-byte the same as before. Unusual input (anything that is not
  plain text) is still handed to the old commands, and on a very busy node (more
  than 128 KB in the three newest daily logs) the logs are read the old way,
  which is cheaper there.
- Lighter on the node: the Quick actions service waits between its
  looks at the button queue without starting the sleep program (it did that
  about three times a second, all the time). A button press is still picked up
  within 0.3 seconds, as before.
- Lighter on the node: the page remembers the connection history it has read
  (in a small folder in RAM, /run/connect-lookup/web) and reads a daily log
  again only when that log changed. Several tabs or viewers open at the same
  moment share one finished list for up to a second. Any change to the files
  the list is made from is shown at once, as before.
- Less data: the page's updates are sent gzip-compressed when the browser
  accepts it (about 80% smaller). When nothing changed since the last update the
  node sends only a tiny "nothing changed" answer (about 60 bytes instead of
  about 15 KB).
- Clearer "Node isn't answering" message. It now says which part is not
  answering: the page could not reach the node at all (including an update that
  got no answer within 10 seconds); or the node's web page answered but its
  status service has not updated for a while (Asterisk may be restarting or
  stopped). On nodes with the built-in panel it also shows the panel service's
  own reason, for example "The Asterisk Manager did not accept the login in
  manager.conf".
- Built-in panel (nodes without AllScan): Local Mon moved up
  beside Monitor, and the Permanent checkbox moved to the right of DTMF, so the
  panel is about 24 px shorter. Connect has a double green outline, Disconnect
  a double red one, Monitor and Local Mon a single amber one (Local Mon a touch more
  orange). AllScan's panel is not changed.
- Built-in panel (nodes without AllScan): in "Change a favorite"
  (Edit Favorite) the Label box is now a Description box. It shows the
  description from the Favorites table, and what you type there is shown in the
  Description column instead of the AllStarLink one. Leave it empty (or put the
  AllStarLink text back) to show the AllStarLink description again. Up to 120
  characters; quote marks and accented letters are fine. Your descriptions are
  kept in /var/lib/connect-lookup/panel/favorites-desc.txt; favorites.ini keeps
  its usual layout and is not rewritten when only the description or the
  position changes. Delete Favorite also removes the description, and
  changing a favorite's node number takes its own description along.
  AllScan's panel is not changed.
- Built-in panel: the outlines of Connect and Disconnect are a
  little less bright, and those of Monitor and Local Mon softer still.
- Built-in panel: the button of the mode the node reports for the
  node in the Node# box keeps a faint tint: Connect green while that link is
  Transceive, Monitor amber while it is Receive only, Local Mon amber while it
  is Local Monitor, Disconnect red while that node is not connected. It follows
  the node's own status (every half second) and the Node# box, not the last
  button pressed. No tint while the box is empty or holds a DTMF code, while
  the link is still connecting, or while the panel's status is not live.
- AllScan's panel, while it is shown inside the StumpyWare page:
  the same outlines and the same mode tint (read from AllScan's own Connection
  Status table). A button AllScan names differently, or a table it shows
  differently, simply keeps AllScan's own look. No button changes size.
  AllScan opened on its own is not changed.
- Built-in panel: a button press shows sooner. The panel service
  now runs a press as soon as it arrives (it could wait up to half a second),
  and after a press the page looks for the result three times in the next
  second. In a test, press to table update went from about 0.5 s (worst 0.9 s)
  to about 0.2 s (worst 0.26 s), not counting the time the link itself takes.
- Built-in panel set up on a node that had the connect app:
  favorites of the app's list that are not in the built-in list yet are now
  added to the end of it (1.7.0 copied them only into an empty list, so some
  could be left behind). Nothing already in the built-in list is changed or
  removed, and this is done once, so favorites you delete later are not put back.
- Built-in panel and AllScan's panel inside the StumpyWare page: the red
  Disconnect tint (that node is not connected) now fades out about 30 seconds
  after it appears. Another number in the Node# box, or the node dropping
  again, brings it back for another 30 seconds. The Connect, Monitor and
  Local Mon tints stay as long as that mode lasts. The colors are unchanged.
- Favorites list: the node number of a favorite whose link is in Monitor
  (Receive only) or Local Monitor mode is shown amber (Local Monitor a slightly
  more orange amber than Monitor) instead of green. Transceive links stay green as before;
  the red of a station that is transmitting is unchanged. On AllScan's panel
  this is read from AllScan's own Connection Status table and is left out
  (AllScan's own look) when that table shows something it does not recognise.
- Built-in panel: switching a linked node between Connect, Monitor and Local
  Mon no longer needs Disconnect first. Press the button of the new mode: the
  panel drops that link, waits about a second and links it again in the new
  mode (the message box shows "Switching mode..."; other presses are ignored
  for that second). Pressing the mode the link already has, a node that is not
  linked, or a link still connecting works as before. With Permanent ticked the
  new link is made permanent, as before. AllScan's panel is not changed.
- Built-in panel and AllScan's panel inside the StumpyWare page: Local Monitor
  is shown in a slightly different amber than Monitor (a little more orange),
  both on the Local Mon button's outline and on the Favorites node number.
- The left side of the page (Connected now, Last 24 hours) looks and works the
  same. Its page code is unchanged.

## 2026-11-29 (version 1.7.0)
- New: a built-in panel for nodes that do not have the connect app installed.
  The panel on the right is now always there: on nodes with the app it is the
  app, as before; on nodes without it, StumpyWare puts in its own panel with the
  same look and buttons (Connect, Disconnect, Monitor, Local Mon, DTMF,
  Permanent, Node Stats, the status table and Favorites). The Full control /
  Read-only switch and Quick actions work with it the same way. A faint
  "SW 1.7.0" in its bottom right corner shows which panel you have.
- New: a Restart Asterisk button in the built-in panel (Full control only).
  Restarting drops all links for a moment; the node reports to the stats site
  again a few minutes later.
- The installer decides at install time which panel to use. Run it again after
  you add or remove the connect app and it switches panels, taking your
  favorites along (it never overwrites a favorites list that already has
  favorites) and keeping a safety copy in /var/lib/connect-lookup/panel/.
- Fixed: the Full control switch sometimes needed two clicks. A tab that had
  been open a while (or that Edge had put to sleep) could show an old setting.
  The switch now checks the node when you click it, and again when you come
  back to the tab. This is the only change on nodes that have the connect app.
- License: the installer and the built-in panel's files now carry the GPL-3.0
  notice, and README.md has a License section.
- The left side of the page (Connected now, Last 24 hours, logging and look-ups)
  is unchanged.

## 2026-11-29 (version 1.6.0)
- New: Quick actions. A row of your own buttons in the panel, just above
  Favorites. Each button sends a DTMF code to this node (for example `*696`, sent
  as `rpt fun <your node> *696`) or connects this node to another node. Pressing
  one asks "Run this?" first. They work only while the switch is on Full control;
  on Read-only they are greyed out.
- New: Edit macros. Click it at the right end of the Quick actions row to add,
  change, delete or reorder up to 10 buttons. Saving asks for the switch
  password once. Each node keeps its own list, on the SD card, in
  /var/lib/connect-lookup/macros. A new install starts with an empty list;
  updates never change it.
- Safety: the page never sends a command. A small new service
  (connect-lookup-macro.service) runs only lines from the saved list, after
  checking them again (node numbers and the DTMF digits 0-9, * and # only).
- The left side of the page (Connected now, Last 24 hours, logging and look-ups)
  is unchanged.

## 2026-11-29 (version 1.5.26)
- Fixed: the connection history now survives a reboot. On some nodes (for example
  the ASL3 image on a Raspberry Pi) /var/log/asterisk is a small RAM disk that is
  emptied every time the node starts, so the "Last 24 hours" list and the daily
  logs were lost at every reboot. The daily logs (one file per day) are now kept
  on the SD card in /var/lib/connect-lookup/history. The other small files stay in
  /var/log/asterisk/node-history as before.
- Fixed: the folder /var/log/asterisk/node-history is made again at every boot, so
  the background service and the daily cleanup no longer fail after a reboot
  because the folder is missing. The daily cleanup still deletes logs older than
  30 days, now in the new history folder too.
- When you update, the logs you already have are copied once into the new history
  folder (only if it is still empty). The old copies are never deleted. If the
  new folder cannot be used, everything keeps working in the old folder as before.
- Fixed: the note that the default favorites were already added once is now also
  kept on the SD card, so after an uninstall, a reboot and a new install they are
  not added again.
- Fixed: after Asterisk or the service restarts (and after a reboot on nodes whose small files are on the card), "Connected through" (for example via 43136 > 42017)
  no longer shows a dash for several minutes. Each station's last known route is
  remembered for 15 minutes and shown again as soon as its direct link is
  connected again. A remembered route is only used for "Connected through"; it
  never adds a station to Connected now and never changes names.
- Changed: when a route lookup on the stats server fails, it is tried again after
  45 seconds instead of 5 minutes. The limit of 8 lookups each time, with a pause
  between them, is unchanged.
- `--uninstall --delete-history` also deletes the new history folder.
- Nothing else changed. The page looks and works the same. Run this installer
  again to update; your password and your Full control / Read-only level are kept.

## 2026-11-29 (version 1.5.25)
- Fixed: node numbers (with their (M) tag), callsigns, the times (Connected at,
  Connected, Disconnected), Duration, So far, "Connected through" (for example
  via 43136 > 42017) and the column headings stay on one line. The page switches
  this on only when it does not make the page scroll sideways any more than it
  did before; on a window that is too narrow they wrap as they always did.
  Font sizes are unchanged. Phone-width cards are unchanged.
- Changed: the "(cont.)" label is now just "(cont.)", and it is left out whenever it
  would make other columns wrap more or make the page scroll sideways.

## 2026-11-29 (version 1.5.24)
- Fixed: on wide windows the times (Connected at, Connected, Disconnected), Duration, So far, the
  column headings no longer wrap onto a second
  line, so every row stays one line tall. The other columns give up the space.
  Font sizes are unchanged. Phone-width cards are unchanged.

## 2026-11-29 (version 1.5.23)
- New: in Connected now and Last 24 hours, when a Name or a Description / Location
  is too long and runs onto a second line, each extra line gets a small grey label
  ("(cont.)"). Text that fits on one line is shown as
  before, with no label. The labels are not part of the text (copying is not
  affected). On a narrow screen (phone cards) no labels are added. If the labels
  would make other columns wrap more or make the page scroll sideways, they are
  left out.
- Fixed: callsigns and node numbers stay on one line (a callsign such as WA1TDH-L
  no longer breaks at the hyphen).

## 2026-11-28 (version 1.5.22)
- Changed: the page rests while its browser tab is hidden (it stops asking the node
  for updates) and checks again right away when you go back to it.
- Changed: when no page has been open for 30 seconds, the node checks who is
  talking once a second instead of five times a second. It speeds up again within
  about a second when someone opens the page. Connection history is logged the
  same as before.
- Changed: the files that change every few seconds (who is connected and who is
  talking right now, and the saved stats answers) are kept in a tiny folder in
  RAM, /run/connect-lookup, instead of on the SD card. It uses about 20 KB, plus
  the stats answers, which are capped at about 5 MB (usually well under 1 MB).
  The folder is made again at every boot. If it cannot be used, the files stay
  in the log folder as before. Your connection history stays on the card.
- New: a red "Node isn't answering" line at the top of the page when Asterisk on
  the node has not answered for more than 30 seconds, or the page cannot reach the
  node for a few seconds. It goes away by itself when things are working again.
- Nothing else changed. Run this installer again to update; your password and your
  Full control / Read-only level are kept.

## 2026-11-28 (version 1.5.21)
- Changed: in the panel's Favorites list, the "# Links" column now shows "Off"
  instead of a dash for a favorite the stats server has no report for (that node
  is not reporting, usually because it is turned off). A cell that is still blank
  stays blank (not looked up yet, or an EchoLink favorite).
- Nothing else changed. Run this installer again to update; your password and your
  Full control / Read-only level are kept.

## 2026-11-28 (version 1.5.20)
- Changed: the "Desc" heading in the panel's Favorites list now reads
  "Description". Only the word changed.
- Nothing else changed. Run this installer again to update; your password and your
  Full control / Read-only level are kept.

## 2026-11-28 (version 1.5.19)
- Changed: two headings in the panel's Favorites list. "Name" now reads "Callsign"
  and "LCnt" now reads "# Links". Only the words changed; sorting works as before.
- Nothing else changed. Run this installer again to update; your password and your
  Full control / Read-only level are kept.

## 2026-11-28 (version 1.5.18)
- Changed: the Rx% column is no longer shown in the panel's Favorites list.
  Everything else in that list, including LCnt, is unchanged.
- Nothing else changed. Run this installer again to update; your password and your
  Full control / Read-only level are kept.

## 2026-11-28 (version 1.5.17)
- Changed: in the panel's Favorites list, the number column (1, 2, 3 ...) now shows
  red only for a favorite that has transmitted recently. The red still fades after
  someone talks, as before; the faint red then stays for 10 minutes and goes away.
  Before, every favorite that was simply online kept a faint red all day. The colors
  are the same as before; a quiet favorite just shows a plain cell.
- Nothing else changed. Run this installer again to update; your password and your
  Full control / Read-only level are kept.

## 2026-11-25 (version 1.5.16)
- Changed: the name is now StumpyWare (formerly Connect Lookup). The page heading
  shows it in bold, leaning right.
- Changed: the word node-connect is no longer shown at the top of the right-hand
  panel. The panel is part of StumpyWare, so it needs no name of its own.
- Changed: the "Node Connection" heading over the connection table in the panel is
  gone.
- Changed: the "Show the node-connect panel on the right" checkbox is gone. On a
  node that has the connect app, the panel is now always shown on the right (below
  the lists on a narrow screen or a phone). Nodes without that app show no panel,
  as before.
- Changed: this GitHub page is now github.com/k4jlb/stumpyware (the old
  connect-lookup address forwards here). The daily version check reads the new
  address first and falls back to the old one.
- Nothing else changed: same file names, web address, history and settings. If you
  already installed an earlier version, run this installer again. Your password and
  your Full control / Read-only level are kept.

## 2026-11-24 (version 1.5.13)
- Changed: the faded yellow (M) now sits beside the node number on the left, so you
  can see at a glance which station is only listening.
- New: a station further out that is only listening to the node it comes through
  (for example a station on Monitor to one of your linked hubs) now gets the (M) as
  well, found the same way as in 1.5.12, from that station's own report on the
  AllStarLink stats feed. On a busy node this can take a few minutes longer to show.
- If you already installed 1.5.12 or 1.5.11, run this installer again. Your password
  and your Full control / Read-only level are kept.

## 2026-11-24 (version 1.5.12)
- New: a station that is only listening to YOUR node (it connected to you with
  Monitor) now gets the faded yellow (M) too. Your own node sees every incoming link
  as a full link, so the page reads that station's own report on the AllStarLink
  stats feed, where it lists its link to you as listen-only. The (M) can take a few
  minutes to appear or clear. Stations that do not report to the stats feed
  (EchoLink, web transceivers, some private nodes) show as normal connections.
- If you already installed 1.5.11, run this installer again. Your password and your
  Full control / Read-only level are kept.

## 2026-11-24 (version 1.5.11)
- New: stations connected listen-only (Monitor, or a local monitor) now show under
  "Connected now". Before, a local-monitor link did not show at all.
- New: a faded yellow (M) marks the station that is doing
  the listening (your own monitored link, or a far station that is itself on
  monitor). Stations merely heard through a monitored link are not marked.
- Fixed: with the node-connect panel showing, rows could light up red by themselves
  (for example on an ID or courtesy tone) when nobody on any link was talking. Every
  linked station is now outlined only when your own node's receiver is keyed.
- Fixed: the Full control password limit (5 tries, then a 5-minute wait) is now kept
  per address and can no longer be got around by trying several passwords at once.
  One visitor's wrong tries no longer lock out everyone else.
- Fixed: the EchoLink name lookup now makes at most 30 web lookups an hour, so the
  page cannot be used to flood EchoLink's lookup page.
- Fixed: your QRZ password is no longer visible to other programs on the node while
  a name is being looked up.
- Fixed: removing Connect Lookup (--uninstall) now sets the node-connect app back to
  Read-only instead of leaving it on Full control.
- Fixed: the default favorites are no longer added again after you remove and
  reinstall Connect Lookup, if you had deleted them.
- Fixed: the installer finds the node-connect app's settings file more carefully and
  never picks a backup copy.
- If you already installed 1.5.10, run this installer again. Your password and your
  Full control / Read-only level are kept.

## 2026-11-22 (version 1.5.10)
- Fixed: on a node with several direct links, keying lit every direct link on the
  page whenever the panel showed "PTT Keyed", even when only one link was actually
  talking (the others were just being repeated to). Now, when a link is the one
  talking, only that link is outlined (and, with the top box ticked, the stations
  behind it). When nobody on a link is talking (the local microphone), every linked
  station is still outlined, as before.

## 2026-11-22 (version 1.5.9)
- Changed: in the node-connect panel, the red for a keyed (transmitting) station now
  matches the Connect Lookup page: the same faint maroon fill with the same thin red
  outline, in the Node Connection table.
- Changed: the number column of the panel's Favorites list (0, 1, 2 ...) now uses the
  page's reds. It still fades with activity, but between the page's faint red and a
  slightly brighter red, with the thin red outline while that favorite is transmitting
  (it used to be green and plain red).
- Changed: node numbers in the panel (Favorites list and Node Connection table) use the
  same green as the "So far" times on the page, and a linked favorite's lit Node cell
  is a dark fill of that same green (it still fades with activity).
- Changed: the red "transmitting" outline on the Connect Lookup page now shows up
  sooner. The node checks for a keyed station about five times a second instead of
  twice, the page asks and redraws more often, and when the node-connect panel is
  loaded the page follows the keyed station straight from the panel's own Node
  Connection table (a keyed link, or this node's own PTT row, hang time included),
  so both sides switch on and off at the same moment (if the panel is not loaded,
  the page uses its own check as before).
- If you already installed 1.5.8, run this installer again. Your password and your
  Full control / Read-only level are kept.

## 2026-11-21 (version 1.5.8)
- New: the page now fits a phone. On a screen narrower than about 700 pixels
  (an iPhone held upright, for example) each row of the two tables becomes a small
  card with a label in front of each item, so you only scroll down, never sideways.
  On a computer or tablet the page looks exactly as before; nothing changed there.
- If you already installed 1.5.7, run this installer again. Your password and your
  Full control / Read-only level are kept.

## 2026-11-21 (version 1.5.7)
- Fixed: some callsigns outside the US showed a dash instead of a name. For
  certain callsigns QRZ keeps the whole name in the first-name field and leaves the
  last-name field empty, and the lookup threw that answer away. It now uses whatever
  name QRZ returns, with no stray spaces.
- A callsign the lookup could not find is normally tried again after a week. Running
  this installer now clears that list, so names an earlier version missed are looked
  up again right away. To retry just one callsign without reinstalling, run
  `sudo sed -i '/^CALLSIGN /d' /var/log/asterisk/node-history/peoplemiss.txt`
  (put the callsign in place of CALLSIGN).
- If you already installed 1.5.6, run this installer again. Your password and your
  Full control / Read-only level are kept.

## 2026-11-20 (version 1.5.6)
- Fixed: the Full control / Read-only switch could change the wrong settings file.
  On a node that keeps a backup copy of the app's settings next to the real one in
  `/etc/allscan/`, the switch changed the backup, so the node-connect app kept its
  old level. The installer now uses the app's own settings file
  (`/etc/allscan/<app folder name>.db`, for example `allscan.db`) and never picks a
  backup copy. If you already installed 1.5.5, run this installer again: it points
  the switch at the right file and keeps your password.

## 2026-11-20 (version 1.5.5)
- New: a **Full control / Read-only switch** at the very top of the panel, right
  beside the word node-connect. Full control lets visitors connect, disconnect,
  monitor and use favorites; Read-only lets them only look. It changes the app's
  visitor level on the node, so it applies to everyone, not just one browser, and it
  stays as the owner left it through reboots and updates.
- New: the switch is protected by a password chosen by the node owner. The
  installer asks for it once (type it twice, hidden; press Enter to skip). Only a
  scrambled hash is saved (`panel-access.php`, readable only by root and the web
  server); the password is never stored or published. Set or change it any time:
  `sudo bash install-connect-lookup.sh --password`. Without a password the switch
  is greyed out and the panel stays on Read-only.
- New: after 5 wrong passwords in 10 minutes, further tries are held back (one
  per 5 minutes). A browser that gave the right password stays unlocked for up to 8 hours, or until
  Full control is turned OFF. Turning it OFF never asks for the password and locks
  the browser again, so turning it back ON asks for the password.
- Changed: updating no longer resets the choice. Once the switch has been set up,
  an update leaves its current Full control / Read-only setting and password alone.
  On a first install the visitor level is set to Read-only; the owner turns Full
  control on with the switch and the password.
- Changed: the "node-connect" title bar of the panel now holds the switch, and the
  Reload button sits at the right.

## 2026-11-20 (version 1.5.4)
- Changed: the node-connect panel now works right after an install or an update,
  with no login: its connect, disconnect, monitor and favorites controls are
  switched on by the installer. Nothing else in the app's own settings is changed.

## 2026-11-20 (version 1.5.3)
- Changed: in the panel's Favorites list the Name column now shows only the
  callsign (a link to its QRZ page); the words that followed it are left out.
  Other tables are unchanged.
- Changed: the red box around a transmitting station is a touch fainter. In the
  panel, the app's own reds are toned down too: the far-left number column of the
  Favorites list and the "PTT Keyed" and keyed-station rows under Node Connection.
- Changed: default favorites. A node whose favorites are only the long sample list
  that comes with the app (never edited) now gets the defaults, in a new favorites
  list; the sample file is not touched. A list that has been edited, or any
  favorites file with entries of its own, is still never touched.
- Fixed: when the node also has an old backup copy of the connect app (a folder
  whose name says bak, old, orig or backup), the installer no longer picks the
  backup for the panel.

## 2026-11-20 (version 1.5.2)
- New: an optional panel on the right of the page that shows your node's own
  connect / disconnect / monitor / favorites page, restyled to match, so all of it
  is on one page. It has its own checkbox at the top ("Show the node-connect panel
  on the right"), which starts unticked; each browser remembers its choice. The
  installer finds that web app by what it contains; if it is not installed, nothing
  is added. The panel shows EchoLink favorites with their callsigns, a note that
  EchoLink favorites need EchoLink installed on the node, the CPU temperature
  (refreshed every 10 seconds, in your local time), and callsigns in the name
  columns that open their QRZ page in a new tab (EchoLink callsigns in white). The panel fits a phone screen (below Connect Lookup, tables sized to the screen).
- New: default favorites. If the node has no favorites yet, a few defaults are
  added once. They are never put back after you change or delete them, updating
  never touches your favorites, and uninstalling leaves them alone.
- Installer: adds `panel.css`, `panel.js`, `panel-words.txt` and
  `panel-remove.txt` in the Connect Lookup folder, and `panel.txt` when the app is
  found. An existing `panel.txt` is never overwritten.

## 2026-11-20 (version 1.5.1)
- New: update notice. Once a day (a systemd timer, with a random delay of up to
  6 hours) the node reads the one-line file `VERSION` from this repository. If the
  number there is newer than the version you run, the "Version" line at the top
  of the page says which version is available, with a red "get it on GitHub" link
  that fades slowly in and out and goes to the project page (the link address is
  fixed in the page; the version file cannot change it). It is a notice only:
  nothing is downloaded or installed by it, only digits and dots are accepted from
  the file, and if GitHub cannot be reached the page simply shows the plain
  version line. Nodes running 1.5 or older do not have this check until they run
  this installer once.
- Installer: adds `checkver.sh` and the `connect-lookup-checkver` service and
  timer; the uninstall removes them again.

## 2026-11-20 (version 1.5)
Found by checking the numbers on the page against a real day of use.
- New: the version number is shown in faint letters above the page title.
- New: node numbers (AllStarLink nodes) open that node's bubble chart on the
  AllStarLink stats site. EchoLink nodes (3 plus 6 digits) and callsigns are
  unchanged. A "Network map for node ..." link sits under the checkbox line.
- Fixed: after a reboot or an Asterisk restart, stations that came back behind
  a direct link could keep the start time from before the restart. "Connected
  now" then showed them connected longer than the link they come through. A
  visit that is still open in the log from before Asterisk started is now ended
  at the moment Asterisk started, and a new visit begins when Connect Lookup
  first sees the station again. The start time of Asterisk is taken from
  Asterisk itself ("core show uptime seconds"), not from the process list,
  which can be several seconds off on a long-running machine.
- Fixed: a connect could be logged twice within a second or two (once by
  Asterisk's own connect program and once by the tracker), which showed up as an
  extra row of 0 s or 1 s in "Last 24 hours". The tracker no longer logs the
  second one, and the page keeps only the first of two connects logged within
  3 seconds for the same station, which also hides such rows already in the log.
- Known limit: Connect Lookup cannot see the exact second a station came back,
  so a new visit after a restart starts when it first notices the station, a
  few seconds later at most.

## 2026-11-19 (version 1.4.1)
- Fixed: version 1.4 joined two separate visits into one long visit when the
  log showed a connect with no disconnect before the next connect, which is what
  a restart or reboot leaves behind. Each connect now starts a new visit again,
  and the earlier one ends at that time. A doubled disconnect line still adds
  no extra row.

## 2026-11-19 (version 1.4)
Found by an independent review of version 1.3. Each item was reproduced with a
failing test first and passes now.
- Fixed: a link that is still connecting (an outgoing link that has not come
  up yet, or never does) was logged as if a station had connected. It now shows
  up only once the link is really connected.
- Fixed: a station that came back while Connect Lookup was stopped, or that
  stayed on through another link after its direct link dropped, was missing
  from "Last 24 hours" (shown as "before logging began"). Its return is now
  logged.
- Fixed: the disconnect time of a station could keep changing if the node had
  been switched off for more than two days. The tracker now looks at the same
  three daily logs as the page.
- Fixed: a slow or hanging EchoLink name lookup could stall the whole update
  loop and empty "Connected now". The lookup now runs in the background.
- Fixed: if "rpt lstats" failed once, the list of direct links was emptied for
  one round, which could split one visit in two. That round is now skipped.
- Fixed: the page no longer makes up a "before logging began" row from a
  doubled disconnect line.

## 2026-11-19 (version 1.3)
- Fixed: a station could sit in "Connected now" and then in "Last 24 hours"
  with a disconnect time that kept changing. The disconnect was never logged if
  the very last station left (the list was empty), or if the station left while
  Connect Lookup was not running (a reboot, for example). Both are now closed
  out properly. A station that leaves is logged within a few seconds.
- Fixed: your own node could appear in "Connected now" with a dash under
  "Connected through". When another node's link list includes yours, Asterisk
  reports your own node back as connected. Your own node number is now left out
  of the list, and the page ignores it too.
- Hardened: a node listed twice in Asterisk's answer now appears once, and a
  failed or empty answer from Asterisk (during a restart, for example) no longer
  records anyone as having left.

## 2026-11-19 (version 1.2)
- Fixed: a station connected straight to your node could show a dash under
  "Connected through" instead of "Direct". If one direct link (an EchoLink
  station, for example) had an empty address column in the node's link list,
  the page stopped reading the list at that line and lost every link after it.
  The list is now read from the right-hand end of each line, and a line it
  cannot read is skipped instead of stopping the rest.

## 2026-11-19
- New: a checkbox at the top of the page, "Outline the stations behind a link
  while that link is transmitting". It is off until you tick it, and your
  browser remembers your choice. The red box on the link itself is unchanged.
  Nothing to choose when installing.
- Fixed: old short EchoLink nodes (for example 3222 or 49196, shown by ASL
  zero-padded as 3003222 and 3049196) never got a callsign. The lookup now strips
  the leading zeros before asking EchoLink.

## 2026-11-18
- Fixed: a station whose disconnect was never logged could show a disconnect
  time in "Last 24 hours" that kept changing. The tracker now writes the missing
  disconnect itself.

## 2026-11-16
- "Connected through" no longer depends on AllStar Connect; the page has its own
  scanner that uses AllStarLink's public stats feed.
- Added a red box around a station's row while it is transmitting (stations
  linked directly to your node).

## 2026-11-15
- First version: live "Connected now" table, 24-hour history, QRZ links, names
  (Callook, optional QRZ), EchoLink stations in light blue, installer that takes
  only your node number.
