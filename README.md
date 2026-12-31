# StumpyWare for AllStarLink 3 (ASL3) nodes

A web page on your own node that shows, live, **who is connected to your node right now**
and who connected in the last 24 hours, with a panel to connect, disconnect, monitor and keep
favorites. Works on a Raspberry Pi or a VPS. Built by K4JLB.

StumpyWare is a standalone program. It is free (GPL-3.0), and you use it at your own risk (see License below).

## What it looks like

Who is connected now, the last 24 hours, your favorites, and App Users:

![StumpyWare page: Connected now, Last 24 hours, Favorites and App Users](docs/screenshots/live-page.png)

Scrolled down, with the full history and the Quick actions buttons:

![StumpyWare page scrolled down: history, App Users and Quick actions](docs/screenshots/history-and-app-users.png)

## Install

Log in to your node with SSH and paste this one line:

> [!TIP]
> **Install: copy this one line.** Log in to your node with SSH, paste it, and press Enter.
>
> ```
> read -rp "Node number: " N; cd /tmp && curl -fLO https://raw.githubusercontent.com/k4jlb/stumpyware/main/install-connect-lookup.sh && sha256sum install-connect-lookup.sh && sudo bash install-connect-lookup.sh $N --check && read -rp "Install on node $N? [y/N] " a && [[ $a =~ ^[Yy]$ ]] && sudo bash install-connect-lookup.sh $N
> ```

1. Paste the line and press Enter. It asks for **your own node number**; type it.
2. It downloads the installer and prints a long fingerprint. It then runs a look-only check that changes nothing.
3. Answer **y** to the two questions (*Install on node ...?* and *Install StumpyWare for node ...?*).
   On a first install it also asks for a **switch password** (it lets visitors connect and disconnect; press Enter to skip, and the panel stays Read-only)
   and for an optional QRZ.com login (press Enter to skip).
4. Open the address it prints in your browser, for example `http://192.168.1.50/connect-lookup/`. The page starts empty and fills in as stations connect.

To **update**, paste the same line again with the same node number. It keeps your history, favorites, buttons and password.
More about each step (the fingerprint, installing by hand, changing the password) is under **More** below.

## Back up

Before you update or remove anything, you can keep a copy of everything StumpyWare saves on your node
(your history, favorites, Quick actions buttons and the scrambled switch password):

```
sudo tar czf ~/stumpyware-backup-$(date +%F).tgz /var/lib/connect-lookup
```

To keep a copy of the program files too (so you can go back one version), see **Going back to the previous version** under More.

## Remove

Remove needs the installer file. If it is no longer in `/tmp`, download it first:

```
cd /tmp && curl -fLO https://raw.githubusercontent.com/k4jlb/stumpyware/main/install-connect-lookup.sh
```

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Only when you want to remove StumpyWare.** It asks you to type **y** first.
> It removes the page, its scripts and services, and the two lines it added to `rpt.conf`.
> It **keeps** your history, favorites, buttons and a set-aside copy of the password, so a later install picks them up again.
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

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Removes StumpyWare and everything it saved.** Deletes the history, Quick actions buttons, its own favorites, the set-aside password and every saved copy listed below. Cannot be undone.
>
> ```
> sudo bash install-connect-lookup.sh --uninstall --everything
> ```

What stays after each kind of removal (checked on a practice machine, see CHANGELOG):

| | `--uninstall` | `--uninstall --delete-history` | `--uninstall --everything` |
|---|---|---|---|
| Page, scripts, services, `rpt.conf` lines | removed | removed | removed |
| Connection history | kept | deleted | deleted |
| Quick actions buttons, panel favorites and settings in `/var/lib/connect-lookup` | kept | kept | deleted |
| Set-aside password and QRZ login (`/var/lib/connect-lookup/kept`) | kept | kept | deleted |
| `rpt.conf` backup copies next to `rpt.conf` | kept | kept | deleted |
| Installer's saved copies of replaced files (`/var/backups/connect-lookup`) | kept | kept | deleted |
| Rollback copy (`/var/backups/stumpyware-rollback`) | kept | kept | deleted |

Your own AllScan, if you have it, is never touched. When the removal ends, check that nothing is left in `rpt.conf`
(no output is correct): `sudo grep -n conlog /etc/asterisk/rpt.conf`

## More

Everything below is folded away. Click a title to open it. What changed in each version is in [CHANGELOG.md](CHANGELOG.md).

<details>
<summary><b>What the one line does, updating, and changing the password</b></summary>

This is the one-line install. (Prefer to type each step by hand? See
**Install by hand** in this More section. Both end in the same place.)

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

</details>

<details>
<summary><b>Good to know before you install</b></summary>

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

</details>

<details>
<summary><b>What you see on the page</b></summary>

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

</details>

<details>
<summary><b>Install by hand (step by step)</b></summary>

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
`f6ac6b3673262b26671b019f75c776e352a90021704e88a04a539debb69dd16a`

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

</details>

<details>
<summary><b>The look of the page (new in 1.7.20)</b></summary>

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

</details>

<details>
<summary><b>The panel on the right</b></summary>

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

</details>

<details>
<summary><b>The Full control / Read-only switch</b></summary>

At the very top of the panel there is a
switch: **Full control: ON** or **Full control: OFF (read-only)**.

- **Read-only:** visitors can only look. This is how a first install starts.
- **Full control:** connect, disconnect, monitor, block and use favorites. Since 1.7.38
  it works only in a browser where the switch password was typed (since 1.8.9 the browser
  remembers it, see below), or for a visitor on your own Tailscale (see below). Everybody
  else who opens the page sees Read-only and can only look, also while you have it on.
- **The node owner's password.** The installer asks once: *Panel switch password*
  (type it twice; it is not shown; press Enter to skip). Only someone who knows it
  can flip the switch; the box asks for it when you click. A browser that gave the
  right password is remembered (since 1.8.9: a signed cookie, 400 days, HttpOnly,
  SameSite=Strict, and Secure on https) until the switch password is changed with
  `--password`, which makes every browser type it again. It is not tied to an internet address.
  Turning Full control OFF never asks for the password and does not make the browser forget it.
  A browser that never typed the password stays Read-only. Clearing the browser's data, or a
  private window, forgets it. Anyone who uses a remembered browser has full control, so do not
  leave it signed in on a shared computer. After 5 wrong tries in 10 minutes,
  further tries are held back (one per 5 minutes). Anybody can turn it OFF, and that
  turns it off for everybody.
- **Visitors on your own Tailscale (1.8.9):** when the page is opened over Tailscale by someone on
  your tailnet, or on a node that was shared with them, they follow your switch. It works for the
  node's Tailscale address (`http://100.x.y.z/connect-lookup/`; the node asks Tailscale itself whether
  that address is a device on your tailnet) and for Tailscale Serve addresses
  (`https://yournode.tailxxxx.ts.net/connect-lookup/`). No setup step. While you have Full control ON
  they can use it with no password; when it is OFF they are Read-only like everybody else, and
  turning it ON still needs the password. For Serve, Tailscale itself names the visitor in a header and
  removes any copy a visitor sends; public Funnel visitors get no such header and never get control.
  That header counts only for a request that comes from the node itself. All of this works only
  where Tailscale is installed and running on the node. A node without Tailscale just uses the
  remembered browser.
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

</details>

<details>
<summary><b>App Users: see which friends are on a phone or web app</b></summary>

Below Favorites there is a box called **App Users**. It shows only callsigns **you** add.

- **Add:** switch to Full control, type a callsign and tap **Add**. The list is open by itself; **Close** hides it, **Open list** brings it back. The callsign is checked first (callook.info, HamDB, RadioID); one that does not exist is refused. To take one off, tap **Edit**, then the **Remove** button next to it. In Read-only the box only shows the list.
- **Names and town:** the list shows each person's name and (except on phones) town next to the callsign, looked up once when you add it (older entries get theirs one at a time). A callsign in that list turns orange while that person is on, and tapping it does the same as the orange name above: it puts the number in the Node# box (you press Connect).
- **Orange name:** that person is on an AllStarLink phone or web app, or on EchoLink, right now. Only the exact plain callsign counts (not -L, -R or -P radio nodes). Tap the name and their server number goes into the **Node#** box. **Nothing connects by itself**: you press Connect.
- **Gray name:** not seen right now. Tap it to see when they were last seen. **(here)** means they are on this node or on a server already linked to it.
- **How fast:** about a minute for the 2,000 busiest servers, a few minutes for the rest, plus AllStarLink's own delay (their statistics can be up to a minute old). Keep the page open on a computer: the computer does the searching. A phone never searches; the node searches by itself, slower, only when no computer page is open.
- **Limits and your list:** the search uses AllStarLink's public statistics, well inside its limit (3,600 requests an hour per internet address). The list is its own file and is never mixed into `favorites.ini`. Going back to an older version keeps it.

</details>

<details>
<summary><b>Quick actions (your own buttons)</b></summary>

Below the panel's **Favorites** list there is a box called **Quick actions for node 123456**
with your own buttons. It starts empty. Each node keeps its own list. The box is under
Favorites on purpose, so a button is never pressed by accident.

- **Add your buttons:** turn Full control on, then click **Edit macros** at the top of that
  box. The first time you save, it asks for the switch password
  (the same one as the switch; the browser remembers it).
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

</details>

<details>
<summary><b>Clear history</b></summary>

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

</details>

<details>
<summary><b>Light background (the round icon)</b></summary>

Under the title, beside the "who is keyed" checkbox, there is a small round icon. Click it to
switch the page and the panel between the black background and a soft light gray (not glaring
white). Each browser remembers its own choice.

</details>

<details>
<summary><b>Going back to the previous version (rollback)</b></summary>

`stumpyware-rollback.sh` is a small separate script (it is not part of the installer) that keeps
**one** previous version and puts it back. Your favorites, buttons, history and password are
never touched. Full details: [ROLLBACK.md](ROLLBACK.md).

The helper is a separate download:

```
curl -fLO https://raw.githubusercontent.com/k4jlb/stumpyware/main/stumpyware-rollback.sh
```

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

</details>

<details>
<summary><b>The "who is keyed" checkbox</b></summary>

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

</details>

<details>
<summary><b>Update</b></summary>

Run the same download and install commands again with the new file. It finds
your existing install, updates it in place, and keeps your saved history.
Check [CHANGELOG.md](CHANGELOG.md) to see what changed. If the checksum shown under
"Install by hand" does not match your download, get the file again.

</details>

<details>
<summary><b>What it changes on your node (and nothing else)</b></summary>

- Adds the page in `/var/www/html/connect-lookup/`
- Adds eleven small scripts in `/etc/asterisk/custom/`
- Adds background services (`connect-lookup-live`, `-panel`, `-macro`, and the two who-is-keyed ones), a daily cleanup job (deletes logs over 30 days old) and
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
- Keeps saved copies of replaced files in `/var/backups/connect-lookup` on every update
- Nothing else is installed: the rollback script is a separate download you run yourself

It refuses to continue if your node already uses `connpgm`/`discpgm` for
something else, or if it finds a hand-made StumpyWare it did not install.

</details>

<details>
<summary><b>Requirements</b></summary>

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
EchoLink station on echolink.org, an AllStarLink node on api.allstarlink.org, and the
name on callook.info (then HamDB / RadioID). Nothing has to be in the history first, so
a brand-new install works the same as an old one. A lookup that cannot reach the site
is tried again after 5 minutes; a station nobody knows is tried again after 1 hour, then
6 hours, then once a day. The callsigns and names found are saved on the card (in
`/var/lib/connect-lookup/names`), so they survive a reboot even on a node whose log
folder is emptied at every boot. The node must be able to reach echolink.org,
api.allstarlink.org and callook.info for this to work.

Third-party data: names and locations come from the public lookup services
callook.info, echolink.org, api.allstarlink.org (and www.allstarlink.org for the node pages), HamDB (hamdb.org) and RadioID
(radioid.net) (and QRZ.com if you add your login). The data belongs to those services. StumpyWare asks them only
about callsigns seen on your node, a few at a time (at most 6 new callsigns a
minute, one request a second, and it stops for that minute after a rate-limit
or error answer), and keeps the answers on the node so each callsign is asked
once. Only the name and the town / state / country are kept; a street address
is never used.

</details>

<details>
<summary><b>Good to know (more)</b></summary>

- Anyone who can reach your node's web server can open the page, like your other
  node pages. It shows who connected, nothing private. Limit access with your
  firewall or router if your node is open to the internet.
- One node per computer.
- Step-by-step instructions for beginners (copying the file from a PC, what each
  prompt means, troubleshooting) are in
  [docs/STEP-BY-STEP-GUIDE.txt](docs/STEP-BY-STEP-GUIDE.txt).

</details>

## License

StumpyWare Copyright (C) 2026 K4JLB. StumpyWare is free software under the
GNU General Public License v3.0 (GPL-3.0), version 3 or (at your option) any
later version. It comes with NO WARRANTY. See the LICENSE file.

> [!WARNING]
> **⚠️ Use at your own risk. StumpyWare is provided "as is", with no warranty of any kind, as
> the GPL-3.0 license says. The authors are not liable for any damage, loss or problem that
> comes from installing or using it. Back up your node first** (the Back up step and the rollback helper above, and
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
