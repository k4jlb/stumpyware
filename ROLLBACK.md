# Going back to the previous version (rollback)

`stumpyware-rollback.sh` is a small separate helper. It is **not** part of the installer.
It keeps **one** previous version of StumpyWare's program files on your node and puts it back
if a new version does not suit you.

## How to use it

Run these on the node (they need `sudo`). Download the helper first (it is not part of the installer):

```
curl -fLO https://raw.githubusercontent.com/k4jlb/stumpyware/main/stumpyware-rollback.sh
```

**1. Before you update**, keep a copy of the version you have now:

```
sudo bash stumpyware-rollback.sh --save
```

This replaces any copy kept earlier, so only one previous version is ever stored
(in `/var/backups/stumpyware-rollback`).

**2. Update** StumpyWare the usual way.

**3. If you want the old version back:**

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Only when you want to go back to the old version.**
>
> ```
> sudo bash stumpyware-rollback.sh --restore
> ```

It puts the kept files back, restarts StumpyWare, and tells you the version that is now
running. Reload the page in your browser (Ctrl+F5).

**To see what is installed and what is kept:**

```
sudo bash stumpyware-rollback.sh --status
```

## What it does not touch

Your favorites, your Quick actions buttons, the connection history, the Full control
password and your node's own settings (`rpt.conf`) are never changed by a rollback.
The kept copy stays after a restore, so you can restore again if you need to.

## Good to know

- Rollback goes back one version of the program files. It is **not** a reinstall: after `--uninstall` the two lines
  StumpyWare added to `rpt.conf` are gone, and `--restore` does not put them back, so connections would not be logged.
  After a removal, install again with the installer instead.
- The kept copy stays when you run `--uninstall` (or `--uninstall --delete-history`). Only `--uninstall --everything`
  deletes it.

- If you run `--save` after you already updated, it warns you and keeps the older copy. Only
  if you really want to throw the older kept copy away and keep the new version instead:

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Throws the older kept copy away.**
>
> ```
> sudo bash stumpyware-rollback.sh --save --force
> ```
- The script only knows the version that was installed when you ran `--save`.
  If you forgot to run it before an update, there is nothing to go back to.
- Newer versions may save extra settings (for example 1.7.4 saves a day/night choice in
  your browser only). Going back simply ignores anything the older version does not know.
