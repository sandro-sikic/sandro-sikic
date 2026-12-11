## 📚 Contents

- [🖥️ Text-Based User Interfaces](#️-text-based-user-interfaces)
- [📜 Commands](#-commands)
  - [🐳 Docker TUI](#-docker-tui)
  - [📦 NPM Update](#-npm-update)
  - [📦 NeoVim](#-neovim)
  - [🗄️ Sqlit](#️-sqlit)
  - [📂 cdf](#-cdf)
  - [🎨 PlantUML Theme](#-plantuml-theme)
- [🚀 Installations](#-installations)
  - [🖥️ WezTerm](#️-wezterm)
  - [🛠️ VSCode](#️-vscode)
  - [✍️ NeoVim](#️-neovim)
  - [📂 Portainer](#-portainer)
  - [🛡️ ViolentMonkey](#️-violentmonkey)
- [🛠️ Scripts](#️-scripts)
  - [🐳 Install Aliases](#-installaliasessh)
  - [📂 List Directory](#-listdirsh)
  - [🛡️ Safe Arch Update](#️-safearchupdate)
  - [🌐 Debian Server Setup](#-debianserversetup)

---

# 🖥️ Text-Based User Interfaces

| Program                                                 | Description                                |
| ------------------------------------------------------- | ------------------------------------------ |
| 📁 [Ranger](https://github.com/ranger/ranger)           | A file manager with Vim keybindings.       |
| 🐳 [Docker Dry](https://github.com/moncho/dry)          | TUI for managing Docker containers.        |
| ✨ [NeoVim](https://github.com/neovim/neovim)           | A hyperextensible Vim-based text editor.   |
| 📊 [Bottom](https://github.com/ClementTsang/bottom)     | A cross-platform process/system monitor.   |
| 🌲 [GitUI](https://github.com/extrawurst/gitui)         | A fast terminal UI for Git.                |
| 📈 [KDash](https://github.com/kdash-rs/kdash)           | TUI dashboard for Kubernetes.              |
| 📡 [Termscp](https://github.com/veeso/termscp)          | A terminal-based SCP client.               |
| 📉 [Ncdu](https://dev.yorhel.nl/ncdu)                   | Disk usage analyzer with an intuitive TUI. |
| 🔍 [NPM-Check](https://www.npmjs.com/package/npm-check) | Tool for managing outdated NPM packages.   |
| 🗄️ [Sqlit](https://github.com/Maxteabag/sqlit)          | A user-friendly TUI for SQL databases.     |

# 📜 Commands

### 🐳 Docker TUI

Run Docker's Dry TUI with the following command:

```bash
docker run --rm -it -v /var/run/docker.sock:/var/run/docker.sock -e DOCKER_HOST=$DOCKER_HOST moncho/dry
```

### 📦 NPM Update

To check for outdated packages interactively, use:

```bash
npx npm-check -u
```

### 📦 NeoVim

To run NeoVim from Docker, use the following command:

```bash
docker run --pull=always -v .:/host -w /host -it --rm --cpu-shares=8192 ghcr.io/sandro-sikic/neovim
```

### 🗄️ Sqlit

To run the Sqlit SQL TUI from Docker, mounting the current directory:

```bash
docker run --pull=always --network host -v .:/data -w /data -v /var/run/docker.sock:/var/run/docker.sock -e DOCKER_HOST=$DOCKER_HOST -it --rm ghcr.io/sandro-sikic/sqlit:latest
```

### 📂 cdf

A directory jumper: pick a directory with [fd](https://github.com/sharkdp/fd) + [fzf](https://github.com/junegunn/fzf), both running in Docker, and `cd` into it. A container can't change your shell's directory, so `cdf` is a small shell function (installed by [installAliases.sh](#-installaliasessh)) that runs `ghcr.io/sandro-sikic/cdf` and does the `cd` itself:

```bash
cdf
```

- Lists directories under the current directory first, then the rest of `$HOME`, each shallowest first, without duplicates. Hidden directories are skipped. Running it outside `$HOME` (e.g. in `/srv`) lets you jump to that directory's children too.
- `$HOME` and the current directory are mounted read-only, and the container runs as your user. Only Docker is needed on the host.
- Your `FZF_DEFAULT_OPTS` is passed through. Press `Esc` to cancel without changing directory.

### 🎨 PlantUML Theme

Apply a theme for PlantUML diagrams:

```plantuml
@startuml Tenderi
!theme blueprint from https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/plantuml/themes
```

---

# 🚀 Installations

### 🖥️ WezTerm

- **Windows Configuration**: Place the config file at `/Users/{user}/.wezterm.lua`
- **Linux Configuration**: Place the config file at `~/.config/wezterm/wezterm.lua`

### 🛠️ VSCode

1. Install the [Custom CSS and JS Loader](https://marketplace.visualstudio.com/items?itemName=be5invis.vscode-custom-css) extension.
2. Link the CSS and JS files in the `settings.json` by adding the following configuration:

   ```json
   "vscode_custom_css.imports": [
     "https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/vscode/style.css",
     "https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/vscode/glow.js"
   ]
   ```

3. Run the command `Enable custom CSS and JS`.

🌄 Background Images

To set up custom background images in VSCode:

```json
"background.fullscreen": {
  "images": [
    "https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/images/futuristic_alpha_cat.png",
    "https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/images/retrowave_cat.png",
    "https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/images/retrowave_cat_with_glasses.png",
    "https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/images/sunglasses_at_night.png",
    "https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/images/wip_synthwave_city__gizille_the_cat.png"
  ],
  "opacity": 0.97,
  "size": "cover",
  "position": "center",
  "interval": 900
}
```

### ✍️ NeoVim

- Place the configuration file at `~/.config/nvim/lua/custom/chadrc.lua`.

### 📂 Portainer

To use a custom template, point to the following `template.json` URL in Portainer settings:

```text
https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/portainer/templates/template.json
```

### 🛡️ ViolentMonkey

📝 Installation Instructions

1. **Install ViolentMonkey Extension**  
   Download and install the ViolentMonkey extension for your browser. You can find it in your browser's extension store or on the [official ViolentMonkey website](https://violentmonkey.github.io/get-it/).

2. **Click on a script to install**  
   In the "Import from URL" section, paste the following urls for the matching program.

   | Script                                                                                                       | Description                                           |
   | ------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------- |
   | [IMDb](https://github.com/sandro-sikic/sandro-sikic/raw/main/configs/violentMonkey/imdb/index.user.js)       | Watch movies and series on IMDb.                      |
   | [Youtube](https://github.com/sandro-sikic/sandro-sikic/raw/main/configs/violentMonkey/youtube/index.user.js) | Links from Youtube to TSYoutube.                      |
   | [Fitgirl](https://github.com/sandro-sikic/sandro-sikic/raw/main/configs/violentMonkey/fitgirl/index.user.js) | Open YouTube search from the game title.              |
   | [Plex](https://github.com/sandro-sikic/sandro-sikic/raw/main/configs/violentMonkey/plex/index.user.js)       | Enhances Plex web interface with additional features. |
   | [Twitch](https://github.com/sandro-sikic/sandro-sikic/raw/main/configs/violentMonkey/twitch/index.user.js)   | Twitch improvements like sidebar removal.             |
   | [Stremlist](https://stremlist.com)                                                                           | Bring your IMDb watchlist directly into Stremio.      |

3. **Install the Script**  
   Click **Install** to add it to ViolentMonkey.

4. **Enjoy the Script**  
   The script is now installed and will run automatically on supported pages.

---

# 🛠️ Scripts

Helper scripts maintained in this repository, runnable straight from the public mirror.

### 🚚 dockerMigration.sh

Moves Docker Compose projects — or any plain directory (see directory mode below) — from the current host to another host over SSH. Run it on the **source** host; everything lands at the same paths and names on the target:

```bash
curl -fsSL https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/scripts/dockerMigration.sh -o dockerMigration.sh && chmod +x dockerMigration.sh
./dockerMigration.sh -n user@new-host        # print the plan only
./dockerMigration.sh user@new-host [project...]
```

- Without project names, every compose project on the host is migrated, **plus every other local volume** (data and labels): volumes whose containers were removed (e.g. after `docker compose down`), volumes of skipped projects, and volumes of standalone or swarm containers. No containers are recreated for those; the plan lists each with its size and which container uses it. A standalone container using such a volume is stopped while it is copied and started again afterwards; swarm tasks are copied live and flagged in the summary. Naming projects restricts the run to just those projects.
- For each project it stops the running containers, copies the project directory and compose files, copies bind-mounted host paths, recreates named volumes with their labels and copies their data (rsync, ownership preserved), transfers images that exist only locally, and runs `docker compose up -d` on the target. Registry images are pulled by the target (`--all-images` transfers them too).
- **Migrates everything it can and reports the rest.** Projects are migrated one at a time. A project that can't be — its directory or compose file is gone, it already exists on the target, or a copy/start step fails — is skipped (and started again on the source if it was already stopped), and the run carries on. The summary at the end lists what was migrated, what could not be and why, and what was deliberately not copied; the exit status is 1 if anything could not be migrated. Run with `-n` first to see all of this without changing anything.
- Source containers of migrated projects stay stopped so services never run twice; `--restart-source` starts them again.
- A project whose paths or volumes already exist on the target is skipped unless `--overwrite` is given (which mirrors them with `rsync --delete` — handy for a second, quicker sync).
- Not copied, and listed in the plan and summary: bind mounts of system paths (`/etc/*`, `/var/run/docker.sock`, `/tmp`, …), anonymous volumes, volumes with non-local drivers or driver options, and containers not managed by compose. Variables a project takes from your shell (rather than its `.env`) must be set on the target yourself.
- Other options: `-p` SSH port, `-i` SSH key, `-y` skip the confirmation, `--no-start` copy without starting, `--xattrs` also copy extended attributes.
- Ownership and permissions are always copied. ACLs are copied when both rsync builds support them. Extended attributes are off by default: on an SELinux target (Flatcar, Fedora, …) rsync would try to strip the target's SELinux labels and fail. Before stopping anything, the script makes a test copy with the exact settings and aborts cleanly if it fails.
- **Directory mode** moves any plain directory, no Docker involved:

  ```bash
  ./dockerMigration.sh --dir /srv/photos --dir /opt/tools user@new-host
  ./dockerMigration.sh --dir ./backups --dest /mnt/storage/backups user@new-host
  ```

  Each directory is packed into one compressed tar archive (zstd when both hosts have it, gzip otherwise) with permissions, numeric ownership, symlinks and hardlinks preserved. The archive is sent with rsync (`--partial`, so a broken transfer resumes on retry), unpacked into a staging directory on the target, and only then moved into place at the same path or at `--dest` (single `--dir` only). Like projects, every directory is attempted and the summary reports any that were skipped or failed. Existing target paths are skipped unless `--overwrite` is given, and the old copy is replaced only after the new one unpacked successfully. Temporary archives are removed on both sides, even on failure. Nothing on the source is stopped, so stop whatever writes to the directory first. Needs GNU tar on both hosts and free space for the archive in `$TMPDIR` (default `/var/tmp`) locally and next to the destination on the target.
- Requires root, `docker`, `rsync` and `ssh` locally; Docker with the compose plugin and `rsync` on the target, where the SSH user must be root or have passwordless sudo. Run it as your normal user: it re-execs itself with `sudo` and connects to the target as you, so your SSH keys, config and agent are used — including a forwarded agent (`ssh -A`). If you start it with `sudo`, `sudo -i` or `sudo su`, it recovers the agent from your login session instead.

### 🐳 installAliases.sh

Installs Docker-based shell aliases/functions for `nvim`, `sqlit` and `cdf` (see [📜 Commands](#-commands)). The script auto-detects your shell (`$SHELL`: bash, zsh, or fish) and installs into `~/.bashrc`, `~/.zshrc`, or `~/.config/fish/functions/`, skipping already-installed items and prompting before installing:

```bash
curl -fsSL https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/scripts/installAliases.sh | bash
```

- Pass `-y` to skip all prompts and install unattended:

  ```bash
  curl -fsSL https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/scripts/installAliases.sh | bash -s -- -y
  ```
- Requires Docker. Re-running the script only fills in missing programs.
- `nvim` installs as a shell function (fish and bash/zsh alike), not a plain alias: with no argument it mounts the current directory, a directory argument is mounted at `/host`, a file argument mounts its parent directory and opens that file, and an unknown path errors.
- `cdf` is a shell function that runs `fd` + `fzf` in Docker and then changes directory. An older `cdf` installed by a previous version of this script (which needed local `fd` and `fzf`) is detected and, after a prompt (or automatically with `-y`), replaced.
- After installing, reload your shell (`source ~/.bashrc`, `source ~/.zshrc`) or open a new terminal (fish loads the functions automatically).

### 📂 listDir.sh

Prints an aligned table of a directory's immediate entries — permissions, owner, group, human-readable size, mtime, recursive file count, and name — sorted by file count, with recursive totals at the bottom:

```bash
curl -fsSL https://raw.githubusercontent.com/sandro-sikic/sandro-sikic/main/configs/scripts/listDir.sh -o ~/.local/bin/listdir.sh && chmod +x ~/.local/bin/listdir.sh
listdir.sh <path>
```

- Takes exactly one argument: the directory to inspect.
- Requires GNU coreutils `stat`, `find`, and `sort` (not macOS-safe); `numfmt` is optional and enables human-readable sizes.

### 🛡️ safeUpdateArch.sh

Runs a full Arch Linux upgrade (`pacman -Syu`) while holding back packages listed in the `PINNED_PACKAGES` array at the top of the script. A pinned package is skipped while the repos offer the pinned version (or older); repo versions newer than the pin are allowed through (the comparison ignores the Arch pkgrel):

```bash
sudo ./safeUpdateArch.sh
```

- Arch Linux only — requires `pacman` and `vercmp`.
- Use `-n` / `--dry-run` to print decisions and the pacman command without changing anything.
- The script auto re-execs itself with `sudo` when not run as root.
- Edit `PINNED_PACKAGES` at the top of the script to add pins (`"package=version"`).
- After the upgrade it re-applies Secure Boot maintenance: `limine-enroll-config`, `limine-update`, and re-signs the fwupd EFI binary with `sbctl` — each step best-effort, missing tools are skipped with a warning.
- If a pinned package ends up installed with a version newer than its pin — updated past it now or in an earlier run — the script ends with a prominent warning box naming the package and pin, reminding you to check that it works and then update or remove the pin.

### 🌐 serverSetupDebian.sh

Debian server bootstrap: installs base tools (tmux, ncdu, htop, git, curl, make, vim, …), adds Docker's official apt repository and GPG key, removes conflicting container packages, installs `docker-ce` with the compose plugin, then smoke-tests with `docker run hello-world`:

```bash
sudo ./serverSetupDebian.sh
```

- Debian only — uses `$VERSION_CODENAME` from `/etc/os-release` to pick the apt repository.
- Requires `apt` and network access.
- Run from a root-capable shell block; the script uses inline `sudo`.
