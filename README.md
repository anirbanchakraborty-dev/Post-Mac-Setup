<div align="center">

<a href="https://dranirbanchakraborty.com/blog/post-mac-setup"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/anirbanchakraborty-dev/anirbanchakraborty-dev/output/repo-post-mac-setup-banner-dark.svg"><img alt="Post-Mac-Setup, one idempotent Bash script that sets up a new Mac. Beside the description, a panel lists every section of mac-setup.sh, each with a green tick." src="https://raw.githubusercontent.com/anirbanchakraborty-dev/anirbanchakraborty-dev/output/repo-post-mac-setup-banner-light.svg" width="100%"></picture></a>

[Quick start](#quick-start-on-a-brand-new-mac) · [What gets installed](#what-gets-installed) · [Flags](#cli-flags) · [The shell](#what-it-configures-in-your-shell) · [The editor](#the-editor) · [After the run](#after-the-run) · [The story behind it](https://dranirbanchakraborty.com/blog/post-mac-setup)

</div>

A single, idempotent Bash script that takes a Mac from a fresh install to a working development environment: Homebrew, 91 command-line tools, 25 GUI apps and 11 fonts, a configured zsh and Neovim, and a handful of macOS defaults. It is one file with no dependencies, and rerunning it is safe.

The script is deliberately self-contained. Everything it needs to bootstrap a machine that has nothing on it — no Homebrew, no Xcode Command Line Tools, no `git` identity — is in `mac-setup.sh` itself.

## Quick Start on a Brand-New Mac

The only thing you need is a network connection and `curl`, which ships with macOS. You do not need Homebrew, Xcode, `git`, or `gh` first; the script installs what it needs in the order that works.

```bash
# Download the script.
curl -fsSLO https://raw.githubusercontent.com/anirbanchakraborty-dev/Post-Mac-Setup/main/mac-setup.sh

# Read it before you run it (the note below says why).
less mac-setup.sh

# Run it.
chmod +x mac-setup.sh && ./mac-setup.sh
```

If you would rather have the whole repository:

```bash
curl -fsSL https://github.com/anirbanchakraborty-dev/Post-Mac-Setup/archive/refs/heads/main.tar.gz | tar -xz
cd Post-Mac-Setup-main && bash mac-setup.sh
```

> [!IMPORTANT]
> **Why two steps instead of `curl … | bash`.** The one-liner is shorter and this script is a bad candidate for it. It runs `sudo`, installs system packages, changes your login shell with `chsh`, and rewrites five files in your home directory. All of that is reasonable for a setup script and none of it is something you should agree to sight unseen. Downloading first also means the copy that gets reviewed is the copy that runs, which is not true of a pipe.

### What a run does

The script works through its sections in one fixed order, and each prints its own heading as it starts.

```mermaid
flowchart TB
  subgraph install["Installing"]
    direction LR
    pre["preflight: network, sudo, Xcode tools, Homebrew"] --> taps["brew update and taps"] --> pkgs["formulae, then casks"] --> globals["npm, uv and .NET globals"] --> extras["Verible, GHDL, MCY and Edge from their publishers"]
  end
  subgraph configure["Configuring"]
    direction LR
    shells["login shell, Git LFS, git identity, GitHub CLI"] --> tools["Rust, fzf, MacTeX path"] --> zsh["Oh My Zsh, Powerlevel10k, plugins"] --> blocks["managed blocks in the shell files"] --> nvim["ACH-NEOVIM, Ghostty settings, macOS defaults"]
  end
  install --> configure --> finish["brew cleanup, Brewfile export, summary"]
```

### What the script handles for you

Three things that usually appear as separate manual steps in a new-Mac guide are not steps here.

**Xcode Command Line Tools.** Homebrew and many formulae need them. The script checks `xcode-select -p`, and if the toolchain is absent it runs `xcode-select --install`, which returns immediately and pops a GUI installer. It then polls every five seconds until the toolchain is actually present, rather than asking you to press a key when the window closes. You do not run `xcode-select --install` yourself.

**Homebrew.** If `brew` is not on `PATH`, the script runs the official Homebrew installer, works out whether the prefix is `/opt/homebrew` (Apple Silicon) or `/usr/local` (Intel), activates it for the current session, and leaves new terminals to the shell step: the `HOMEBREW-ENV` block that step writes into `~/.zsh_paths`, which every new shell reads, puts Homebrew on `PATH`. With `--skip-shell` that block is not written, so add `eval "$(/opt/homebrew/bin/brew shellenv)"` (or `/usr/local/bin/brew` on Intel) to your own `~/.zprofile`.

**Your git identity.** A fresh Mac has no `user.name` or `user.email`, and every commit fails until it does. The script prompts for both and sets them globally. If they are already set it shows you what they are and asks whether to change them, so a rerun does not clobber them. It also sets `init.defaultBranch=main`, `pull.rebase=false`, and `core.autocrlf=input`, but only where you have not already chosen something else.

### The one thing it does not finish: GitHub authentication

`gh` is in the formula list, so the GitHub CLI is installed on your machine by the end of the run. Being authenticated is a separate matter, and on this repository's path it stays a manual follow-up.

The reason is structural. The script does not reimplement GitHub login; it delegates that work to a companion script so that several entry points can share one implementation. That companion script is not part of this repository. When it is absent — which is always, if you got here by cloning or downloading this repo — the step detects that, reports itself skipped in the run output, counts itself as skipped in the summary, and moves on. It is not an error and it does not stop the run.

So after the script finishes, log in yourself:

```bash
gh auth login       # opens a browser
gh auth setup-git   # registers gh as git's credential helper
```

> [!WARNING]
> Run both. `gh auth login` authenticates the CLI, and nothing more. Until `gh auth setup-git` has run, `git` itself has no credential helper, so the machine looks fully signed in and still cannot clone a private repository over HTTPS or push to one — and the error it gives you when you try does not mention the real cause. Pass `--skip-github` if you want to skip the step deliberately rather than have it skip itself.

### What it will ask you

The run is mostly unattended but not entirely. Expect a confirmation prompt before any changes are made, your password once for `sudo` (cached up front, with a background keep-alive so a long download does not outlast it), a password prompt from `chsh` when it sets Homebrew zsh as your login shell, and the two git identity questions described above. Set aside real time: MacTeX alone is roughly a 5 GB download.

> [!NOTE]
> A note on `--dry-run` for this case specifically. It is genuinely useful on a machine that already has Homebrew, where the whole detection path runs and reports what it found. On a bare Mac it cannot get far: with no `brew` present it notes that it would install Homebrew, warns that it cannot continue a dry run without it, and exits. That is honest rather than broken — almost every later decision depends on querying Homebrew.

## Rerunning It

Rerunning is the normal case, not a recovery path. Already-installed packages are detected before `brew` is invoked at all and counted as skipped. Shell config is updated in place through marker-bounded blocks, so your own additions survive. Existing dotfiles are backed up with a timestamp before any modification. `brew upgrade` is **not** run unless you pass `--upgrade`, so a rerun to pick up one new package will not quietly move fifty others.

Two detection details are worth knowing because they are where naive "is it installed?" checks go wrong.

**GUI apps are verified on disk, not just in Homebrew's records.** `brew list --cask` reports what Homebrew believes. Drag an app to the Trash instead of running `brew uninstall --cask` and the Caskroom entry survives, so Homebrew keeps listing an app that is gone. For casks that ship an `.app`, the script resolves the artifact names and confirms the bundle exists in `/Applications` or `~/Applications` before believing the record, and repairs a missing one with `brew reinstall --cask` (a plain install refuses a cask Homebrew still thinks it has). A cask can rename its app as it installs it, as `claude-duet` turns `Aibo.app` into `Claude Duet.app`, and the check looks for the installed name. Casks with no app artifact — CLI tools, fonts, `.pkg`-based installs — have nothing to check and are left alone. `--dry-run` performs the same check and tells you what it would repair.

**Aliases and versioned names are resolved before anything is called missing.** `brew list --formula` prints the resolved name, such as `python@3.14`, while the package list declares the stable alias `python@3`. An exact-match check never finds it and reports a reinstall of something already present on every single run. The script settles it with one `brew info --json=v2` query over the apparent misses, keyed off the authoritative `.installed` field.

## What Gets Installed

<picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/anirbanchakraborty-dev/anirbanchakraborty-dev/output/repo-post-mac-setup-packages-dark.svg"><img alt="Bar chart of what the script installs: the Homebrew formulae and casks by category, counted from the tables below and checked against the Brewfile. The tables below hold every package by name." src="https://raw.githubusercontent.com/anirbanchakraborty-dev/anirbanchakraborty-dev/output/repo-post-mac-setup-packages-light.svg" width="100%"></picture>

### CLI tools (91 formulae)

| Category | Packages |
|---|---|
| Shells | `bash`, `zsh` (updated, replacing the macOS system copies) |
| Version control | `git`, `git-lfs`, `gh`, `git-filter-repo` |
| Languages and runtimes | `python@3`, `node`, `pnpm`, `r`, `octave`, `gcc`, `go`, `rustup`, `cargo-deny` |
| Python tooling | `uv` |
| EDA / hardware design | `icarus-verilog`, `yosys`, `sby`, `verilator`, `sv2v`, `surfer`, `nvc`, `icestorm`, `nextpnr-ice40`, `yices2`, `bitwuzla`, `gawk`, `graphviz` |
| OpenSTA and OpenROAD builds | `bazelisk`, `bison`, `flex`, `swig`, `tcl-tk@8`, `make` |
| RISC-V toolchain | `riscv64-elf-gcc`, `dtc`, `boost` |
| Terminal utilities | `tree`, `fzf`, `jq`, `eza`, `zoxide`, `ripgrep`, `coreutils`, `wget`, `curl`, `bat`, `fd`, `htop`, `tlrc`, `dust`, `bottom`, `hyperfine`, `difftastic` |
| Media and audio | `ffmpeg`, `espeak-ng` |
| Music notation and playback | `lilypond`, `fluid-synth` |
| Build tools | `cmake`, `llvm`, `pandoc`, `plantuml`, `poppler`, `pkgconf` |
| Language servers | `basedpyright`, `typescript-language-server`, `bash-language-server`, `vscode-langservers-extracted`, `yaml-language-server`, `asm-lsp`, `dockerfile-language-server`, `lua-language-server`, `ruby-lsp`, `jdtls`, `elixir-ls`, `taplo` |
| Linting and formatting | `ruff`, `prettier`, `shfmt`, `shellcheck` |
| Debugging and project environments | `delve`, `direnv` |
| .NET SDK | `dotnet` |
| Neovim | `neovim`, `stylua`, `tree-sitter-cli`, `lazygit`, `newsboat`, `imagemagick` |
| Homebrew TUI | `bbrew` |

`sby` is the SymbiYosys formal-verification front end for Yosys, `surfer` is a waveform viewer, `nvc` compiles and simulates VHDL, `nextpnr-ice40` with `icestorm` places, routes and times a design for a Lattice iCE40 FPGA, `yices2` and `bitwuzla` are solvers `sby` can call, `gawk` is GNU awk, which the example scripts of MCY call by name, and `tlrc` provides the `tldr` command (the `tldr` formula itself was disabled upstream on 2025-10-24). `poppler` is there for `pdftotext` and friends, `pkgconf` supplies the `pkg-config` command that build scripts use to find C libraries, and `ffmpeg` with `espeak-ng` back an audio narration pipeline. `lilypond` typesets sheet music from a plain-text source file, and `fluid-synth` is a synthesiser that plays MIDI back as audio through a SoundFont, a file of recorded instrument samples. Note that `gcc` is installed but is deliberately not put ahead of the system compiler; see the shell section below. The six OpenSTA and OpenROAD entries are the prerequisites for compiling both programs from source: `bazelisk` launches the Bazel version a project pins, `bison` and `flex` generate parsers and lexers, `swig` generates scripting-language bindings for C and C++ code, `tcl-tk@8` is Tcl/Tk 8.6, and `make` is GNU Make 4.x, which Homebrew installs as `gmake` because macOS ships make 3.81. `bison`, `flex` and `tcl-tk@8` are keg-only, so none of the three is put on `PATH`: macOS ships its own `bison` (2.3) and `flex`, and `tcl-tk@8` is a versioned formula beside the current `tcl-tk`. A build reaches the Homebrew copy through its own flags, the way `llvm` is reached, rather than by replacing the system tool for every other build. `sv2v` converts SystemVerilog to Verilog, because Yosys reads only a small subset of SystemVerilog and a whole core written in it has to be converted first, and `boost` is the collection of C++ libraries that Spike, the RISC-V reference simulator, builds against.

The language-server block exists for the editor described under [The Editor](#the-editor) rather than for the shell, and a few entries are not obvious. `shellcheck` is listed because `bash-language-server` shells out to it and reports almost nothing when it is absent, which looks like a working server rather than a missing dependency. `dotnet` is here for the SDK, which carries the `dotnet tool` installer the next section uses, not because anything builds C# on this machine. The servers for LaTeX, Markdown and CMake, and the grammar checker, are not here at all: the editor installs those itself through Mason, its own package manager. Two runtimes are deliberately absent from the list: `elixir` and `ruby` each arrive as a runtime dependency of the language server above it, so a bare machine gets both without being asked, and Homebrew does not mark a dependency as installed on request.

### GUI apps and fonts (36 casks)

| Category | Casks |
|---|---|
| Editors and IDEs | `visual-studio-code`, `coteditor`, `jetbrains-toolbox` |
| AI | `claude`, `claude-code`, `claude-duet`, `perplexity`, `lm-studio` |
| Productivity | `microsoft-office`, `setapp` |
| LaTeX | `mactex`, `texifier`, `skim` |
| Research and graphics | `zotero`, `inkscape` |
| Photography | `nx-studio` |
| Media and audio | `focusrite-control-2`, `musescore` |
| Terminal | `ghostty` |
| Networking and security | `tailscale-app`, `surfshark` |
| Browser and messaging | `whatsapp` |
| Window management | `loop` |
| Menu bar | `blip` |
| System maintenance | `keyboardcleantool` |
| Fonts (prompt) | `font-meslo-lg-nerd-font`, `font-jetbrains-mono-nerd-font` |
| Fonts (text and display) | `font-inter`, `font-poppins`, `font-archivo`, `font-archivo-black`, `font-anton`, `font-bebas-neue`, `font-caveat`, `font-patrick-hand`, `font-architects-daughter` |

`mactex` is the full TeX Live distribution and is by far the largest item in the run. `nx-studio` installs from a `.pkg` and leaves no `.app` artifact, so it is exempt from the on-disk verification above. The two Nerd Fonts are patched fonts, needed for the Powerlevel10k prompt's icons to render, and Ghostty's settings, which the editor step links into place, name MesloLGS Nerd Font Mono as the terminal's font.

### Taps

None. `TAPS` is empty, so this step does nothing on a clean run, and the machinery below is documented because the array is meant to be filled again rather than because anything fills it today.

<details>
<summary>Why the list is empty, and how a tap is trusted and checked</summary>

Three taps have passed through it and none has stayed. `valkyrie00/bbrew` left when `bbrew` graduated to `homebrew/core` (2026-08-21). `jithin-sabu/tap` left when its only package, the `purge` cask, was uninstalled (2026-09-15) — a tap with nothing installed from it is not free, for the reason the next paragraph gives, so it was untapped rather than left declared. `chipsalliance/verible` left in the worst way, and it is the reason for the check described at the end of this section. It had been abandoned upstream since July 2025, and its formula still called `depends_on macos: :catalina`, a method Homebrew 6.x removed. **Homebrew does not load formulae lazily** — working out what is installable evaluates every formula in every tap on the machine — so that one dead definition made unrelated commands fail outright, including an ordinary `brew install --cask`. An abandoned tap is not dormant. It is a fault waiting for the next unrelated install. Verible moved to a direct download; see below.

Each tap is **trusted** with `brew trust --tap` immediately after it is added. Recent Homebrew sets `$HOMEBREW_REQUIRE_TAP_TRUST` by default and refuses to load formulae from untrusted third-party taps: it prints a skip notice and leaves the package uninstalled, so without this a tapped package silently never arrives and `brew upgrade` ignores it too. Trust is granted at tap level rather than per formula, because the same setting also gates the commands that evaluate every formula and cask, which is what the `brew bundle dump` in the cleanup step does. The step is guarded on `brew trust` existing at all, since older Homebrew lacks the subcommand and does not enforce trust either way. Afterwards each tapped package is resolved with `brew info` as a verification pass, so a typo in a tap name or a tap that failed to clone surfaces as a reported failure instead of a package that quietly never installs. Both the tap list and the verification list are expanded as `${ARR[@]+"${ARR[@]}"}`, not `"${ARR[@]}"`: on a Mac with no Homebrew yet, `/usr/bin/env bash` finds the system bash 3.2, which treats the plain form on an empty array as an unbound variable under `set -u` and kills the run. That is a failure only a clean machine can have, which is exactly the machine this script is for.

Finally, the script **reports every third-party tap on the machine that it does not manage**: it walks `brew tap`, skips anything under `homebrew/`, and warns for each remaining tap missing from `TAPS`. It only reads, so it runs under `--dry-run` too. A script that only ever *adds* taps is blind to the ones it did not add, and that blindness is how a second stale tap went unnoticed on the reference machine — tapped at some point, nothing installed from it, emitting a deprecation warning on every `brew` command. The check warns rather than untapping, because removing a tap can orphan a package that is genuinely in use, and that call belongs to a person.

</details>

### Outside Homebrew

Six globals are installed through other package managers. Three come from `npm install -g`: a schematic renderer for Yosys JSON netlists, an MDX language server, and a PHP language server. Two come from `uv tool install`: Whisper speech recognition ported to Apple's MLX so it transcribes on the Mac's own GPU, and the Python debug adapter, which is a global tool rather than a project dependency because the adapter runs out of its own environment while the program being debugged runs under the project interpreter. One comes from `dotnet tool install -g`: a C# language server, which has no Homebrew formula and lands in `~/.dotnet/tools` rather than on the ordinary path. All six are skipped when already present, and all degrade gracefully — if `npm`, `uv` or `dotnet` is missing, the step warns, records the item in the failure summary, and continues.

Four packages are installed straight from the publisher rather than through Homebrew, all gated behind `--skip-extras`.

<details>
<summary>Verible</summary>

**Verible** is a SystemVerilog parser, linter and formatter, and it is here because it has no working Homebrew source at all — not in `homebrew/core`, and the only tap that ever carried it is the dead one described above. Pinning an older Homebrew or hand-patching the formula would both be undone by the next `brew update`, so the script takes the project's own release instead: it asks the GitHub releases API for the latest tag and its `*macOS.tar.gz` asset, unpacks it, and copies the binaries into `~/.local/bin` with `install -m 0755`. No `sudo` is needed, which is why that destination rather than `/usr/local/bin`, and `~/.local/bin` is added to `PATH` in the managed shell block. Removing the old Homebrew build and untapping the dead tap happen in the same step, both idempotent. The helper behind it, `install_binaries_from_tarball`, mirrors the `.pkg` helper's contract exactly: matching version strings skip, differing ones reinstall, and on an `arm64` host the installed binary is read back with `lipo -archs` and a non-native build is warned about and recorded as a failure. On the reference machine the official tarball turned out to be roughly eighteen months newer than the build the tap had pinned.

</details>

<details>
<summary>GHDL</summary>

**GHDL** compiles and simulates VHDL. Homebrew disabled its cask on 2026-09-01 because the binary fails the Gatekeeper check, since it is signed ad hoc rather than with an Apple Developer ID. The script therefore takes the project's own release from the GitHub releases API, checks the archive against the SHA-256 GitHub publishes for it, and changes no security setting. The whole tree is kept in `~/.local/share/ghdl`, because `ghdl` looks for its VHDL libraries beside its own binary, and a small launcher goes into `~/.local/bin`. The project publishes a build for Apple Silicon only, so an Intel Mac skips this step.

</details>

<details>
<summary>MCY</summary>

**MCY** is the mutation coverage tool for Yosys: it plants small faults in a design and reports which of them the tests miss. It is not in Homebrew and publishes no release, so the script installs it from source at the one commit it was tested with, into `~/.local/share/mcy`, with `mcy` and `mcy-dash` in `~/.local/bin`. It needs `uv`, and the step is recorded as a failure when `uv` is missing.

</details>

<details>
<summary>Microsoft Edge</summary>

**Microsoft Edge** comes as a publisher `.pkg`. That deserves an explanation, because the obvious approach is wrong on Apple Silicon. Microsoft's `fwlink/?linkid=2069148` redirector advertises itself as the canonical "latest" Edge package and serves an x86_64-only build, so a Mac that installs from it ends up running Edge under Rosetta with nothing to indicate anything went wrong. The script therefore takes both the version string and the download URL from Microsoft's EdgeUpdates JSON API (`https://edgeupdates.microsoft.com/api/products`, the Stable / MacOS / universal artifact), so the two cannot disagree. On an `arm64` host, if that API is unreachable or cannot name a universal build, Edge is **skipped and reported** rather than installed from the fallback: a browser missing until the next run is a smaller problem than a browser silently emulated. Intel hosts have no such hazard, so the redirector stays a fine fallback there. The installed bundle is described as `<version> (<arch>)` so a single comparison catches both a stale version and a wrong-architecture build, and the architecture is read with `lipo -archs` rather than `file` — `file`'s output for a universal binary spans three lines, one of which ends in the exact string `Mach-O 64-bit executable x86_64` and would make a correct universal build look Intel-only, forcing a pointless reinstall on every run. After installing, the bundle is re-read and a non-native result is recorded as a failure.

</details>

### A note on batching

Formulae and casks are each installed in a single batched `brew install` call rather than one call per package, which is several times faster, with a per-package fallback if the batch fails. One consequence needed handling: `brew install` refuses the *entire* batch when any single argument is a formula Homebrew has disabled upstream, which turns one fast call into forty-odd sequential ones. So before the batch is built, one `brew info --json=v2` query over the install list drops anything marked disabled and names the casualty in the summary. That query needs `jq`, which is itself installed by the formulae step, so on a first run against a bare machine the prune is a no-op and the per-package fallback is the safety net.

## CLI Flags

```text
--help, -h        Show usage
--dry-run         Show what would be installed (no changes)
--upgrade         Also run 'brew upgrade' (off by default)
--skip-casks      Skip GUI app (cask) installation
--skip-formulae   Skip CLI tool (formula) installation
--skip-extras     Skip direct downloads (Edge, etc.)
--skip-github     Skip GitHub CLI auth + git credential setup
--skip-macos      Skip macOS .DS_Store defaults
--skip-shell      Skip shell config (.zshrc, etc.)
--skip-editor     Skip the Neovim configuration and Ghostty's settings
--no-log          Don't save output to a log file
```

```bash
# See what would happen, on a machine that already has Homebrew
./mac-setup.sh --dry-run

# CLI tools only, no GUI apps
./mac-setup.sh --skip-casks

# Packages only: leave the shell, the editor and macOS settings alone
./mac-setup.sh --skip-shell --skip-editor --skip-macos

# Rerun and also upgrade what is already installed
./mac-setup.sh --upgrade
```

`--dry-run` is not a partial simulation. The entire detection path — `brew list`, `brew info`, checking for app bundles on disk — is read-only, so a dry run actually executes it and reports what it genuinely found, including a GUI app whose bundle has gone missing. An early return that reported "would install" for everything, including packages already present, would make the dry run unable to surface exactly the problem the check exists to catch.

The script insists on running under a real bash, and re-execs itself if it was not. `sh mac-setup.sh` therefore works, but only because of that guard: on macOS `/bin/sh` *is* bash, in POSIX mode, where the process substitution used for logging is disabled. Testing `BASH_VERSION` is not enough to tell the two apart, since `/bin/sh` sets it; the discriminator is whether `set -o posix` reports `on`.

## What It Configures in Your Shell

Skippable in full with `--skip-shell`. Every managed block is wrapped in `### BEGIN <ID>` / `### END <ID>` markers, and anything you write outside those markers is preserved across reruns. Existing files are backed up with a timestamp first. Anything you change *inside* a block is not kept: the next run writes the block back as the script has it, and a block the script no longer writes is taken out. `--skip-shell` also skips the `HOMEBREW-ENV` block, the one that puts Homebrew on `PATH` for new shells.

**Five files, and the split is deliberate.**

```text
~/.zsh_paths     PATH exports and environment variables (edit paths here)
~/.zsh_aliases   aliases and shortcuts (edit aliases here)
~/.zshrc         sources both, plus Oh My Zsh and plugins (interactive shells)
~/.zshenv        sources ~/.zsh_paths for EVERY shell (scripts, zsh -c, cron)
~/.zprofile      re-sources it after the macOS path_helper reorders PATH
```

```mermaid
flowchart LR
  every["every zsh: scripts, zsh -c, cron"] --> zshenv["~/.zshenv"]
  login["a login shell"] --> etc["/etc/zprofile runs path_helper"] --> zprofile["~/.zprofile"]
  inter["an interactive shell"] --> zshrc["~/.zshrc"]
  zshenv --> paths["~/.zsh_paths"]
  zprofile -->|"again, after path_helper"| paths
  zshrc --> paths
  zshrc --> aliases["~/.zsh_aliases"]
```

`~/.zshrc` alone covers interactive shells only, which means a script, `zsh -c`, a cron job, and `ssh host cmd` all get the system `PATH` while your terminal gets the Homebrew one — the same command resolving to a different compiler depending on how it was started. Sourcing from `~/.zshenv` fixes that for every shell. The third copy in `~/.zprofile` is not redundancy: `/etc/zprofile` runs `/usr/libexec/path_helper` for every *login* shell, which rebuilds `PATH` with the system directories near the front and undoes what `~/.zshenv` just did, and zsh reads `/etc/zprofile` before `~/.zprofile`. Re-sourcing is cheap and idempotent because the file declares `typeset -U path PATH` and guards its Homebrew block on `HOMEBREW_PREFIX`.

**PATH policy.** Homebrew `bin` and `sbin` go ahead of the system directories, along with GNU coreutils (so `ls` is GNU `ls`, not `gls`), Homebrew `curl` (keg-only, so without an explicit entry `/usr/bin/curl` keeps winning), Homebrew LLVM, the `rustup` keg plus `~/.cargo/bin`, `$GOPATH/bin`, `/Library/TeX/texbin` when MacTeX is present, and `~/.local/bin`, which is where the direct-download binaries land.

> [!CAUTION]
> Two consequences of that are worth knowing before they surprise you. First, `clang` and `clang++` resolve to Homebrew LLVM, which defaults to `gnu++17` where Apple's `clang++` defaults to `gnu++14`; a handful of ordinary pre-C++17 constructs compile with `/usr/bin/clang++` and fail here, so pin `-std=gnu++14` when that bites. It masks in the other direction too — C++17 code that builds on this machine can fail on a stock Mac. Second, `gcc` is installed but is deliberately *not* put ahead of the system compiler, and that asymmetry is intentional. The Homebrew formula builds its drivers with a version suffix, so there is no unversioned `gcc` to link in the first place; a bare `gcc` stays the Apple clang driver at `/usr/bin/gcc`, which is what Python C extensions, `node-gyp`, and anything touching the Apple frameworks assume. Use `gcc-16` and `g++-16`, or set `CC` and `CXX` per project, and do not "fix" this by symlinking `gcc` into the Homebrew prefix — brew clobbers it on the next upgrade and the breakage shows up in unrelated builds whose errors never mention the symlink. Exactly one driver is unversioned, `gfortran`, so plain `gfortran` already is Homebrew GCC.

LLVM's build flags are exported as `LLVM_LDFLAGS` and `LLVM_CPPFLAGS`, not as bare `LDFLAGS` and `CPPFLAGS`. Under the bare names every `configure` run, make implicit rule, setuptools C-extension build, and `node-gyp` invocation in every login shell would inherit LLVM's header and library search paths whether it wanted them or not. Opt in at the point of use: `LDFLAGS="$LLVM_LDFLAGS" CPPFLAGS="$LLVM_CPPFLAGS" ./configure`.

**Prompt and plugins.** Oh My Zsh is installed unattended (keeping your existing `.zshrc`), with the Powerlevel10k theme and the `git`, `zsh-autosuggestions`, `zsh-syntax-highlighting`, `zsh-completions`, and `fzf` plugins. The prompt's settings ship beside the script as `p10k.zsh`, and the run copies them to `~/.p10k.zsh` only when you have no such file, so a prompt you made with `p10k configure` stays yours. `fzf`'s key bindings and fuzzy completion come from the `fzf` plugin, with `ripgrep` as its default file finder, and fzf's own installer runs with `--no-update-rc`, so nothing loads the bindings a second time. `zoxide` is initialised, giving you `z` and `zi`.

**Aliases.** `eza` replaces `ls` (plus `ll`, `la`, `lt`, and `tree`, all run with `--icons=auto --color=auto`, so piped output carries no colour codes), `bat` replaces `cat`, `fd` replaces `find`, `dust` replaces `du`, `bottom`'s `btm` replaces `top`, and `difftastic`'s `difft` replaces `diff`. There are also directory hops (`..`, `...`, `....`), `mkdir -p` by default, `df -h`, `ports` for listening sockets, `myip`, `reload`, and short git commands (`gs`, `gd`, `gds`, `glog`).

**Login shell and Git LFS.** Homebrew's `bash` and `zsh` are added to `/etc/shells`, Homebrew `zsh` is set as your login shell with `chsh`, and `git lfs install` is run.

**macOS defaults.** One setting, skippable with `--skip-macos`: `.DS_Store` files are prevented on network and USB volumes.

## The Editor

The run sets up [Neovim](https://neovim.io) with [ACH-NEOVIM](https://github.com/anirbanchakraborty-dev/ACH-NEOVIM), the configuration the reference machine uses. After the shell step it clones that repository into `~/.config/nvim`, and links `~/.config/ghostty/config.ghostty`, the settings file of the [Ghostty](https://ghostty.org) terminal, to the copy inside it. Each happens only when nothing is at that path yet, so a configuration you already have is left alone, and `--skip-editor` skips the step. The shell step sets `EDITOR` and `VISUAL` to `nvim` in `~/.zsh_paths`.

The **Neovim** row of the CLI tools table is what that configuration calls. `stylua` formats its Lua, `tree-sitter-cli` builds the parsers it highlights with, `lazygit` and `newsboat` open in a window over the editor, and `imagemagick` lets it draw images inside Ghostty. The language servers, linters and debugger in the rows above serve the same editor, and the servers it needs beyond those it installs itself through Mason, its own package manager.

Some of the languages it supports need a compiler, a runtime or a formatter as well, and the script does not install those up front. It lists them in an array of their own, `ON_DEMAND`, which it declares and never installs from: `coursier` (Scala's installer), `dart-sdk`, `dotnet` (.NET, for C# and F#), `elan-init` (Lean's installer), `elixir`, `erlang`, `fish`, `ghcup` (Haskell's installer), `gleam`, `go`, `julia`, `lilypond` (which engraves music scores), `llvm` (clang and clangd, for C and C++), `nixfmt` (Nix's formatter), `nushell`, `opam` (OCaml's package manager), `openjdk@21`, `php`, `powershell`, `r`, `ruby`, `rustup` (Rust's installer) and `zig`. The first time a file needs one, Neovim asks once, naming the package and its rough size, and on a yes runs `brew install` in the background. Eight are on a new Mac anyway: `dotnet`, `go`, `llvm`, `r` and `rustup` are in the main list because tools in the tables need them from the start, `lilypond` because it is in the music row, and `elixir` and `ruby` arrive as dependencies of their language servers. The other fifteen wait for a yes, and the `Brewfile` leaves them out, so `brew bundle install` never installs one either.

How the configuration is put together, and why, is the subject of [a post of its own](https://dranirbanchakraborty.com/blog/ach-neovim).

## Logs and Output

Unless you pass `--no-log`, everything the script prints is tee'd to a timestamped file under `~/Library/Logs/mac-setup/`. That location is used rather than `/tmp` so logs survive both a reboot and the periodic temp purge.

A summary prints on **every** exit path, including a mid-script failure and Ctrl-C, because it is registered as an `EXIT` trap: newly installed, already present, failures, and elapsed time, with each individual failure named. Individual failures are collected rather than fatal, so one unavailable package does not abandon the rest of the machine. The manual-steps list and the closing message print only when the script reached its natural end, so an aborted run is never mistaken for a complete one.

The cleanup step runs `brew cleanup` and exports a `Brewfile` snapshot of everything installed, written next to the script.

## After the Run

The script prints these itself when it finishes, in this order:

- Open Ghostty and use it from now on, or run `exec zsh`. Its settings, `~/.config/ghostty/config.ghostty`, are a link into `~/.config/nvim` and set MesloLGS Nerd Font Mono, the font the prompt's icons need. With `--skip-editor` there is no link, so set that font in Ghostty yourself.
- Set the Claude desktop app's Code font to MesloLGS Nerd Font Mono, under Settings > Appearance > Code appearance > Code font. The Terminal panel in the app's Code tab draws with that font, and its default has none of the prompt's icons. No dotfile can set it.
- Confirm the Homebrew versions are winning: `which git`, `which python3`, `which zsh`, `which bash` should all point inside the Homebrew prefix.
- Sign in to the apps that need accounts.

And, on this repository's path, the GitHub step from the quick start above: `gh auth login` followed by `gh auth setup-git`.

## File Structure

```text
Post-Mac-Setup/
  mac-setup.sh   the setup script (single file, self-contained)
  README.md      this file
  CLAUDE.md      context for AI coding assistants
  LICENSE        MIT
  Brewfile       generated by the run: a snapshot of installed packages
  p10k.zsh       Powerlevel10k prompt settings, copied to ~/.p10k.zsh when absent
```

Package lists are plain Bash arrays named `TAPS`, `FORMULAE`, `CASKS`, and `ON_DEMAND`, the last of which the script declares and never installs from. Adding or removing a package means editing an array, and nothing else. The exception is the direct downloads, which are a few lines each in the extras section rather than an array entry, because each one needs its own way of finding the current version, or in the case of MCY a commit to pin.

## License and Forking

MIT. This is one person's setup rather than a general-purpose provisioning tool, and the package lists reflect that: they lean heavily toward hardware design, LaTeX, and writing. You are welcome to fork it and cut the arrays down to what you actually use, which is the intended way to adopt it. The machinery around the lists — the idempotent detection, the on-disk cask verification, the batching and the disabled-package prune, the marker-based dotfile injection — is the part worth keeping, and it does not care what is in the arrays.
