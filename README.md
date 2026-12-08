# [Linux Apps Setup Witchcraft](https://github.com/Gandalf-7he-Grey/linux_apps_bewitched_setup/blob/root/README.md#linux-setup-witchcraft) v4.0.0

### [Introduction](https://github.com/Gandalf-7he-Grey/linux_apps_bewitched_setup/blob/root/README.md#introduction) 

This Bash script automates the process of setting up and installing various applications on a Linux system. It performs the following tasks:

1. Updates and upgrades the system.
2. Fixes any broken dependencies.
3. Downloads and installs Google Chrome.
4. Downloads and installs Brave browser.
5. Downloads and extracts the Tor Browser.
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

While it works, a picture of the old wizard is shown on the right half of the terminal, the output of the commands scrolls on the left half and a progress bar on the last line shows how much of the script is done. There are 4 pictures: every run shows a random one, but never the same one as the run before (the last one is remembered in `~/.cache/linux_apps_setup_wizard/last_picture`). They are drawn with coloured half-block characters, so they look like small photos in a terminal with true colour (most terminals) and a bit rougher with only 256 colours. The picture is as big as the right half allows. It needs a UTF-8 terminal and at least about 70 columns x 13 rows. In a smaller or simpler terminal only the output and the progress bar are shown.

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

Options (optional):

- `--demo` plays the animation with fake tasks, nothing is installed.
- `--no-animation` plain text output, no picture and no progress bar.

The pictures are made beforehand and stored (compressed) inside the script, so nothing extra is installed to show them. `tools/render_wizard_art.py` (Python 3 with Pillow) makes them again from square photos and writes them into the script, for example: `python3 tools/render_wizard_art.py --source laptop=photo1.jpg --source ak=photo2.jpg --update linux_apps_setup_wizard.sh` (`--source NAME=PHOTO@x0,y0,x1,y1` cuts a photo square first).

---

### [Claude Desktop and ECC](https://github.com/Gandalf-7he-Grey/linux_apps_bewitched_setup/blob/root/README.md#claude-desktop-and-ecc)

The last three steps set up Claude:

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
