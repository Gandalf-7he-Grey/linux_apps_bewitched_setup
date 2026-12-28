# [Linux Apps Setup Witchcraft](https://github.com/Gandalf-7he-Grey/linux_apps_bewitched_setup/blob/root/README.md#linux-setup-witchcraft) v4.1.0

### [Introduction](https://github.com/Gandalf-7he-Grey/linux_apps_bewitched_setup/blob/root/README.md#introduction) 

This Bash script automates the process of setting up and installing various applications on a Linux system. It performs the following tasks:

1. Updates and upgrades the system.
2. Fixes any broken dependencies.
3. Downloads and installs Google Chrome.
4. Downloads and installs Brave browser.
5. Installs Tor and the Tor Browser launcher.
6. Downloads and installs Yandex browser.
7. Downloads and installs Discord.
8. Downloads and installs Telegram Desktop.
9. Downloads and installs Obsidian Markdown editor.
10. Downloads and installs Sublime Text 3.
11. Installs Terminator.
12. Installs LibreOffice.
13. Installs Flameshot.
14. Installs qBittorrent.
15. Unpacks rockyou.txt.
16. Installs SecLists.
17. Installs Go.
18. Downloads and installs the assetfinder tool.
19. Downloads and installs the Claude Desktop app.
20. Installs Claude Code (if it is not installed yet).
21. Adds [ECC (everything-claude-code)](https://github.com/affaan-m/everything-claude-code) to Claude Code as a plugin.

You do not have to install all of it: [you choose which apps to install](#choosing-what-to-install), in a menu or with `--include` / `--exclude`.

The script also:

- skips apps that are already installed (so it is safe to run it again),
- tries every step a second time if it fails,
- logs any errors encountered during execution in a log file and prints a summary at the end.

---

### [Usage](https://github.com/Gandalf-7he-Grey/linux_apps_bewitched_setup/blob/root/README.md#usage)

1. Make sure you have Bash installed on your Linux system.
    
2. Download the script to your system.
    
3. Open a terminal and navigate to the directory where the script is located.
    
4. Make the script executable with the following command:
    
    > chmod +x linux_apps_setup_wizard.sh
    
5. Run the script with bash & root privileges:
    
    You may be prompted to enter your password for sudo access.
    
    > sudo bash linux_apps_setup_wizard.sh

    A menu opens first, where you choose what to install (see below).

Options (optional):

- `--include LIST` install only these apps.
- `--exclude LIST` install everything except these apps.
- `--all` install everything without opening the menu.
- `--list` shows the app names you can use in a list and exits.
- `--dry-run` shows what would be installed and exits, nothing is installed.
- `--demo` runs fake tasks (one for each chosen app), nothing is installed.
- `--no-animation` plain text output, no progress bar.
- `--no-game` a still picture instead of the game while installing.
- `-h`, `--help` shows the help.

---

### [The Ember Ring](https://github.com/Gandalf-7he-Grey/linux_apps_bewitched_setup/blob/root/README.md#the-ember-ring)

While the apps install, their output scrolls on the left of the terminal and a little game runs on the right, which gets the larger part of the width. You are Orrin Lampwright, an old wizard in grey, with white hair, a long white beard and a long wooden staff that glows blue, in a dwarven forge cave, and you have three hearts. Orcs climb at you out of pits in the floor and gates in the walls.

The cave is much larger than the screen (several screens wide and high), and the view follows Orrin as he runs. A small red mark at the edge shows an orc that is still out of sight. The colour of the floor tells you where you are:

| Part | What is there |
|---|---|
| Middle, where you start | A ring of lava with four bridges |
| North (blue floor) | A hall of columns |
| South (brown floor) | Rows of low tombs |
| West (green floor) | A grove of crystals |
| East (red floor) | A river of lava with three bridges |

Walls, columns and crystals stop both walkers and magic. Lava and tombs stop walkers only, so magic flies over them.

The picture is made of small coloured blocks, so more characters mean that you see more of the cave: make the terminal window large, or make its font smaller (`Ctrl` + `-` in most terminals, also while you play).

| Control | What Orrin does |
|---|---|
| Left click | Shoots a magic ball in that direction |
| Right click | Runs to that spot |
| Arrows or `W` `A` `S` `D` | Also run. Use these if your terminal opens its own menu on a right click (Kali's `qterminal` does) |
| `P` | Pause |
| `Ctrl+C` | Stops the installation, as before |

- Nothing happens until your first click or arrow key. If you never touch the game, the script ends as soon as the installation does.
- If you are playing when the installation finishes, you can go on: `Q` leaves, and it also leaves after 30 seconds without input.
- Like the rest of the script, the game is written in bash only. It needs bash 5 or newer (Debian, Ubuntu and Kali have it), a wide enough terminal and the script started with `sudo` (or `--demo`). Otherwise the right side shows a still picture.
- While you play, the game uses part of one CPU core. It runs at low priority, so the installation comes first.
- To try it without installing anything: `DEMO_DELAY=2 bash linux_apps_setup_wizard.sh --demo --all`

---

### [Choosing what to install](https://github.com/Gandalf-7he-Grey/linux_apps_bewitched_setup/blob/root/README.md#choosing-what-to-install)

**The menu.** If you run the script without `--include`, `--exclude` or `--all`, a dialog box like the ones `apt` shows opens in the terminal: a blue screen, a grey window with a red title, the list of apps and the `< Apply >` / `< Cancel >` buttons.

```
+---------------------| Linux apps setup wizard v4.1.0 |---------------------+
|                                                                            |
|   Which apps should be installed?                                          |
|   Arrows move  Space tick  a all  n none  q quit                           |
|                                                                            |
|     [-] Select all                                                     ^   |
|     [*] System update and upgrade   apt update + apt upgrade           #   |
|     [ ] Google Chrome               web browser                        :   |
|     ...                                                                v   |
|   2 of 20 selected                                                         |
|                                                                            |
|                        < Apply >      < Cancel >                           |
|                                                                            |
+----------------------------------------------------------------------------+
```

- **Up / Down** arrows move the selector, **Enter** (or Space) ticks or unticks the box under it.
- **Select all** is the first entry. Press Enter on it to tick every app (press it again to untick them all). It shows `[-]` while only some apps are ticked. A ticked app shows `[*]`.
- Go down to **Apply** and press Enter to start. **Cancel** (or `q`, Esc, Ctrl+C) leaves without installing anything. Apply does nothing until at least one app is ticked.
- `a` ticks everything, `n` unticks everything, PageUp/PageDown/Home/End jump around. The list scrolls when the window is not tall enough (the scroll bar on its right shows where you are). In a narrow window the descriptions are left out of the list, and the one of the highlighted app is shown under it.
- In a window smaller than 48 columns x 16 rows, or in a terminal that cannot draw the menu (`TERM=dumb`), the same question is asked as plain text: type the numbers of the apps, `all` or `q`.
- If there is no terminal at all (a cron job, a CI run), there is nobody to ask and everything is installed, as in older versions. The menu talks to the terminal directly, so it also works when the script is piped into bash (`curl ... | sudo bash`) or when its output goes to a log (`sudo bash linux_apps_setup_wizard.sh 2>&1 | tee install.log`).

**The options.** Use them when you know what you want (names are separated by commas and are not case sensitive; the options can be repeated):

```
sudo bash linux_apps_setup_wizard.sh --include chrome,brave,tor       # only these three
sudo bash linux_apps_setup_wizard.sh --exclude discord,yandex         # everything except these
sudo bash linux_apps_setup_wizard.sh --all --exclude update           # everything, but no system update
sudo bash linux_apps_setup_wizard.sh --include chrome,brave,tor --exclude brave   # include picks, exclude then removes
sudo bash linux_apps_setup_wizard.sh --dry-run --exclude discord      # only show the result
```

- `--include` starts from the apps you name, otherwise the start is every app. `--exclude` then takes apps out. An unknown name stops the script before anything is done. `--all` (everything) cannot be combined with `--include` (only these).
- The system update is an app of its own (`update`), so installing a single app does not upgrade your whole system unless you include it.
- Some apps need another one: `assetfinder` needs `go` and `ecc` needs `claude-code`. If you choose such an app and the other one is not installed yet, it is added to the list (the script says so). If you excluded the other one, the app is skipped with a warning instead.

| Name | App |
|------|-----|
| `update` | system update and upgrade |
| `chrome` | Google Chrome |
| `brave` | Brave Browser |
| `tor` | Tor and the Tor Browser launcher |
| `discord` | Discord |
| `telegram` | Telegram Desktop |
| `obsidian` | Obsidian |
| `sublime` | Sublime Text |
| `terminator` | Terminator |
| `libreoffice` | LibreOffice |
| `flameshot` | Flameshot |
| `rockyou` | unpacks rockyou.txt |
| `seclists` | SecLists |
| `go` | Go |
| `assetfinder` | assetfinder (needs Go) |
| `qbittorrent` | qBittorrent |
| `yandex` | Yandex Browser |
| `claude-desktop` | Claude Desktop |
| `claude-code` | Claude Code |
| `ecc` | ECC plugin for Claude Code (needs Claude Code) |

`--list` prints the same names. To add an app, add a line to `APP_TABLE` at the top of the script and write an `app_<name>` function for it (see the existing ones).


---

### [Claude Desktop and ECC](https://github.com/Gandalf-7he-Grey/linux_apps_bewitched_setup/blob/root/README.md#claude-desktop-and-ecc)

The last three apps (`claude-desktop`, `claude-code`, `ecc`) set up Claude:

- **Claude Desktop** is Anthropic's official desktop app for Linux (beta). It is installed from Anthropic's apt repository, so `sudo apt update && sudo apt upgrade` keeps it up to date. The repository's signing key is only trusted if it is the one key with the fingerprint Anthropic publishes for it.
    - It needs Debian 12+ or Ubuntu 22.04+ on x86_64 or arm64. Other Debian-based systems (Kali, for example) may work but are not officially tested by Anthropic.
    - It is a large download (well over 100 MB) and also pulls in the QEMU packages that Cowork uses.
    - Start it as your normal user, not as root, and sign in with your Anthropic account.
    - Cowork (inside the app) also needs hardware virtualization and your user in the `kvm` group: run `sudo usermod -aG kvm $USER`, then log out and back in.
- **Claude Code** is installed the same way, from Anthropic's apt repository, if no `claude` command is found on the PATH, in `~/.local/bin` or in `~/.claude/local`. An install found there is left alone. One somewhere else (an npm or nvm prefix, for example) is not detected, so a second copy would be installed.
- **ECC** ([everything-claude-code](https://github.com/affaan-m/everything-claude-code)) is added to Claude Code as a plugin. It is set up for the user who started the script (not for root) with the same two commands you would run by hand (the repository is now named `affaan-m/ECC`, the old address redirects to it):

    > claude plugin marketplace add https://github.com/affaan-m/ECC
    >
    > claude plugin install ecc@ecc

    - Claude Code loads the plugin the next time it starts. `claude plugin list` shows it.
    - Its hooks are switched on by default. Run `/plugin configure ecc@ecc` inside Claude Code to change that.
    - Plugins cannot ship rules, so ECC's rules are not installed. Copy them yourself as described in the ECC README if you want them.

To undo it later: `claude plugin uninstall ecc@ecc`, then `sudo apt remove claude-desktop claude-code`, then delete the apt sources the script added with `sudo rm /etc/apt/sources.list.d/claude-desktop.list /etc/apt/sources.list.d/claude-code.list`. Do not skip that last step if you use `apt purge claude-desktop`: the purge deletes Anthropic's signing key, and the leftover source file would then point at a key that is gone.

---


### [Error Handling](https://github.com/Gandalf-7he-Grey/linux_apps_bewitched_setup/blob/root/README.md#error-handling)

- Any errors encountered during the execution of the script will be logged in a file named `error_log.txt`.
- Errors will be displayed in red text for easy identification.
- A step that fails is tried a second time. If it still fails, it is skipped and listed in the summary at the end.
