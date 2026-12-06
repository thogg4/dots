#!/bin/sh
# =============================================================================
# setup.sh — Full machine bootstrap for a fresh macOS install.
# Run once after cloning this repo. Safe to re-run (most steps are idempotent).
# =============================================================================

# Ask for the sudo password once. Caching it with `sudo -v` isn't enough:
# Homebrew resets sudo's cached ticket the first time each brew command needs
# root (.pkg casks), so the next sudo would ask again. Instead every sudo runs
# with -A (brew adds it itself, the sudo function below does it for this
# script) and gets the password from an askpass helper. brew passes
# SUDO_ASKPASS through but strips other env vars, so the password lives in a
# file in a private (0700) temp dir that's removed on exit, with the ticket,
# or as soon as the last step that needs root is done (see the fish section).
# A run that was killed can't clean up, so remove any dir it left first.
sudo() { command sudo -A "$@"; }
_tmp="${TMPDIR:-/tmp}"
rm -rf "${_tmp%/}"/setup-askpass.*
ASKPASS_DIR="$(mktemp -d -t setup-askpass)" || exit 1
trap 'stty echo 2>/dev/null < /dev/tty; rm -rf "$ASKPASS_DIR"; sudo -k' EXIT
trap 'exit 1' INT TERM HUP
printf '#!/bin/sh\ncat "%s/password"\n' "$ASKPASS_DIR" > "$ASKPASS_DIR/askpass"
chmod 700 "$ASKPASS_DIR/askpass"
export SUDO_ASKPASS="$ASKPASS_DIR/askpass"
_tries=0
while true; do
    printf "Password for sudo: "
    stty -echo < /dev/tty
    IFS= read -r _password < /dev/tty || exit 1
    stty echo < /dev/tty
    echo
    (umask 077; printf '%s\n' "$_password" > "$ASKPASS_DIR/password")
    unset _password
    sudo -k
    # -S reads the file once, so a typo costs one failed try; -A would ask the
    # helper (and get the same wrong answer) three times.
    _err="$(command sudo -S -p '' -v < "$ASKPASS_DIR/password" 2>&1)" && break
    _tries=$((_tries + 1))
    if [ "$_tries" -ge 3 ]; then
        echo "$_err" >&2
        exit 1
    fi
    echo "Sorry, try again."
done

# -----------------------------------------------------------------------------
# Homebrew
# Install if missing, then upgrade everything that's already installed.
# The arm64 prefix is /opt/homebrew; shellenv wires up PATH/MANPATH/etc.
# -----------------------------------------------------------------------------
if [ -x /opt/homebrew/bin/brew ]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
fi

if brew --version > /dev/null 2>&1; then
    echo "Homebrew already installed, upgrading packages..."
    brew upgrade
else
    echo "Installing Homebrew..."
    # NONINTERACTIVE skips its "Press RETURN" prompt; it still gets root via SUDO_ASKPASS.
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    # Checked by result, since a failed download still exits 0 (bash -c "").
    if [ -x /opt/homebrew/bin/brew ]; then
        echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> "$HOME/.zprofile"
        eval "$(/opt/homebrew/bin/brew shellenv)"
    else
        echo "Homebrew install failed; later sections that need it will fail too." >&2
    fi
fi

# -----------------------------------------------------------------------------
# rbenv — Ruby version manager
# ruby-build is the plugin that lets rbenv install specific Ruby versions.
# We upgrade ruby-build separately so new Ruby versions stay available.
# -----------------------------------------------------------------------------
if ! brew ls --versions rbenv > /dev/null; then
    echo "Installing rbenv..."
    brew install rbenv
    echo 'eval "$(rbenv init -)"' >> $HOME/.zprofile
    eval "$(rbenv init -)"
else
    echo "rbenv already installed, upgrading..."
    brew upgrade rbenv ruby-build 2>/dev/null || true
fi

RUBY_VERSION="$(rbenv install --list | grep -E '^\s*[0-9]+\.[0-9]+\.[0-9]+$' | tail -1 | tr -d ' ')"
if ! rbenv versions --bare | grep -qx "$RUBY_VERSION"; then
    echo "Installing Ruby $RUBY_VERSION..."
    rbenv install "$RUBY_VERSION"
else
    echo "Ruby $RUBY_VERSION already installed, skipping."
fi
echo "Setting Ruby $RUBY_VERSION as global..."
rbenv global "$RUBY_VERSION"

if gem list kamal -i > /dev/null 2>&1 && gem outdated | grep -q "^kamal "; then
    echo "Updating kamal gem..."
    gem update kamal
elif gem list kamal -i > /dev/null 2>&1; then
    echo "kamal gem already up to date, skipping."
else
    echo "Installing kamal gem..."
    gem install kamal
fi

# -----------------------------------------------------------------------------
# Base directories (config, Claude, SSH, work)
# mkdir is intentionally without -p so it fails loudly if something unexpected
# is already at that path (e.g. a file instead of a directory).
# -----------------------------------------------------------------------------
for dir in "$HOME/.config" "$HOME/.claude" "$HOME/.ssh" "$HOME/work"; do
    if [ -d "$dir" ]; then
        echo "$dir already exists, skipping."
    else
        echo "Creating $dir..."
        mkdir "$dir"
    fi
done

# -----------------------------------------------------------------------------
# SSH key
# Generate a new ed25519 key if one doesn't already exist. ssh-keygen prompts
# for a passphrase interactively. The key is then added to the agent and to
# macOS Keychain (via ~/.ssh/config) so it's unlocked automatically on login.
# -----------------------------------------------------------------------------
SSH_KEY="$HOME/.ssh/id_ed25519"
if [ -f "$SSH_KEY" ]; then
    echo "SSH key already exists at $SSH_KEY, skipping."
else
    echo "Generating SSH key..."
    ssh-keygen -t ed25519 -C "thogg4@gmail.com" -f "$SSH_KEY"

    if [ ! -f "$HOME/.ssh/config" ] || ! grep -q "UseKeychain" "$HOME/.ssh/config" 2>/dev/null; then
        echo "Adding UseKeychain config to ~/.ssh/config..."
        printf "Host *\n  AddKeysToAgent yes\n  UseKeychain yes\n  IdentityFile %s\n" "$SSH_KEY" >> "$HOME/.ssh/config"
    fi

    eval "$(ssh-agent -s)" > /dev/null
    ssh-add --apple-use-keychain "$SSH_KEY"

    echo "Public key (add this to GitHub, etc.):"
    cat "$SSH_KEY.pub"
fi

# -----------------------------------------------------------------------------
# Config symlinks
# Tracked configs are linked into place here (Sink's is in its own section).
# Add new configs to this section.
# -----------------------------------------------------------------------------
# — Neovim ——————————————————————————————————————————————————————————————————————
# Symlink the whole nvim/ directory. Wipe any existing config first so the
# symlink is clean on re-runs.
# lazy.nvim bootstraps itself on first launch; no separate install needed.
echo "Linking ~/.config/nvim -> ~/dots/nvim..."
rm -rf $HOME/.config/nvim
ln -s $HOME/dots/nvim $HOME/.config/nvim

# — Git config ——————————————————————————————————————————————————————————————————
# .gitconfig holds user identity, push/pull defaults, and the commit template.
# .gitmessage is the commit template referenced by gitconfig.
# The `git config` call writes the absolute path into .gitconfig so it works
# even before the symlink is in place on a fresh clone.
echo "Linking ~/.gitconfig -> ~/dots/gitconfig..."
rm -rf $HOME/.gitconfig
ln -s $HOME/dots/gitconfig $HOME/.gitconfig

echo "Linking ~/.gitmessage -> ~/dots/gitmessage..."
rm -rf $HOME/.gitmessage
ln -s $HOME/dots/gitmessage $HOME/.gitmessage
git config --global commit.template $HOME/.gitmessage

# — Claude Code config ——————————————————————————————————————————————————————————
# ~/.claude itself is NOT symlinked — Claude Code fills it with runtime state
# (history, sessions, caches) that doesn't belong in git. Only skills/ and
# settings.json are tracked and linked individually.
echo "Linking ~/.claude/skills -> ~/dots/claude/skills..."
rm -rf $HOME/.claude/skills
ln -s $HOME/dots/claude/skills $HOME/.claude/skills

echo "Linking ~/.claude/agents -> ~/dots/claude/agents..."
rm -rf $HOME/.claude/agents
ln -s $HOME/dots/claude/agents $HOME/.claude/agents

echo "Linking ~/.claude/rules -> ~/dots/claude/rules..."
rm -rf $HOME/.claude/rules
ln -s $HOME/dots/claude/rules $HOME/.claude/rules

echo "Linking ~/.claude/settings.json -> ~/dots/claude/settings.json..."
rm -f $HOME/.claude/settings.json
ln -s $HOME/dots/claude/settings.json $HOME/.claude/settings.json

# — Run ————————————————————————————————————————————————————————————————————————
# Config and saved urls are tracked here so they match across machines; history
# is per-machine runtime state and stays local (same reasoning as ~/.claude above).
echo "Linking ~/.config/run/{config,urls} -> ~/dots/run/..."
mkdir -p $HOME/.config/run
ln -sf $HOME/dots/run/config $HOME/.config/run/config
ln -sf $HOME/dots/run/urls $HOME/.config/run/urls

# — Ghostty terminal ——————————————————————————————————————————————————————————
# Symlink the whole ghostty/ directory so all config is tracked here.
echo "Linking ~/.config/ghostty -> ~/dots/ghostty..."
rm -rf $HOME/.config/ghostty
ln -s $HOME/dots/ghostty $HOME/.config/ghostty

# — herdr (terminal agent multiplexer) ————————————————————————————————————————
# Only config.toml is linked — ~/.config/herdr also holds sockets, logs, and
# session state that stay per-machine.
echo "Linking ~/.config/herdr/config.toml -> ~/dots/herdr/config.toml..."
mkdir -p $HOME/.config/herdr
ln -sf $HOME/dots/herdr/config.toml $HOME/.config/herdr/config.toml

# — Fish ———————————————————————————————————————————————————————————————————————
# Symlink the whole fish/ directory (config.fish, functions/, conf.d/).
echo "Linking ~/.config/fish -> ~/dots/fish..."
rm -rf $HOME/.config/fish
ln -s $HOME/dots/fish $HOME/.config/fish

# -----------------------------------------------------------------------------
# Apps
# CLI tools first (mas and claude come with them), then GUI apps. The macos
# section only adds an app to the Dock or login items if it's installed.
# -----------------------------------------------------------------------------
formula() {
    if brew list "$1" > /dev/null 2>&1; then
        echo "  [upgrade] $1"
        brew upgrade "$@"
    else
        echo "  [install] $1"
        brew install "$@"
    fi
}
cask() {
    _name="${1##*/}"
    if brew list --cask "$_name" > /dev/null 2>&1; then
        echo "  [upgrade] $_name"
        brew upgrade --cask "$@"
    else
        echo "  [install] $_name"
        brew install --cask "$@"
    fi
}
# mas needs root to install App Store apps.
mas_install() {
    if ! command -v mas > /dev/null; then
        echo "  [skip] $2 — mas isn't installed (it comes with the CLI tools)"
    # mas list right-aligns IDs, so shorter ones have leading spaces.
    elif mas list | grep -q "^ *$1 "; then
        echo "  [skip] $2 — already installed"
    else
        echo "  [install] $2"
        sudo mas install "$1"
    fi
}

# — CLI tools ————————————————————————————————————————————————————————————————————
# fzf        — fuzzy finder (used standalone and by some nvim plugins)
# ag         — silver searcher, fast code search
# ripgrep    — used by Telescope live_grep inside neovim
# gh         — GitHub CLI (used by create-pr/dependabot-prs/review skills)
# worktrunk  — `wt` worktree CLI (required by the ruby-app-refactor skill)
# herdr      — AI coding agent multiplexer (config linked in the symlinks section)
# wallpaper  — CLI to set the desktop wallpaper (used later in this script)
# defaultbrowser — CLI to set the default browser without a UI prompt
# claude-code and 1password-cli are casks, but only install CLIs.
echo "Installing CLI tools..."
formula fish
formula fzf
formula the_silver_searcher
formula ripgrep
formula nvim
formula mas
formula gh
formula worktrunk
formula herdr
formula libpq
formula openssl@3
formula libiconv
formula freetds
formula npm
formula wallpaper
formula defaultbrowser
formula xcodegen
cask claude-code
cask 1password-cli

# — Run (https://github.com/thogg4/run) —————————————————————————————————————————
# Not distributed via Homebrew, so it's installed from a bundled .dmg instead.
if [ -d /Applications/Run.app ]; then
    echo "  [skip] Run.app — already installed"
else
    echo "  [install] Run.app"
    RUN_MOUNT="$(mktemp -d)"
    rmdir "$RUN_MOUNT"
    hdiutil attach "$HOME/dots/run/Run.dmg" -nobrowse -readonly -noverify -quiet -mountpoint "$RUN_MOUNT"
    cp -R "$RUN_MOUNT/Run.app" /Applications/
    hdiutil detach "$RUN_MOUNT" -quiet
fi

# — GUI apps —————————————————————————————————————————————————————————————————————
# aerospace  — tiling window manager (tap required, not in core Homebrew)
# ice        — menu bar management
# orbstack   — lightweight Docker/Linux VM alternative to Docker Desktop
# tailscale-app — Tailscale VPN app (the `tailscale` formula is only the CLI)
cask discord
cask firefox
cask google-chrome
cask 1password
cask microsoft-teams
cask microsoft-outlook
cask slack
cask orbstack
cask nikitabobko/tap/aerospace
cask jordanbaird-ice
cask ghostty
cask krisp
cask linear-linear
cask notion
cask bruno
cask postgres-unofficial
cask tailscale-app

# — App Store apps ———————————————————————————————————————————————————————————————
mas_install 1091189122 "Bear"
mas_install 497799835 "Xcode"
if [ ! -d /Applications/Xcode.app ]; then
    echo "  [skip] Xcode MCP — Xcode isn't installed"
elif ! command -v claude > /dev/null; then
    echo "  [skip] Xcode MCP — claude isn't installed (it comes with the CLI tools)"
else
    claude mcp add --transport stdio xcode -- xcrun mcpbridge
fi

# — Plannotator (plan/code review UI) ————————————————————————————————————————
echo "Installing Plannotator..."
# It doesn't need root, so it doesn't get the sudo password helper.
if ! env -u SUDO_ASKPASS /bin/bash -c "$(curl -fsSL https://plannotator.ai/install.sh)"; then
    echo "Plannotator install script failed, skipping marketplace/plugin setup." >&2
elif ! command -v claude > /dev/null; then
    echo "  [skip] Plannotator plugin — claude isn't installed (it comes with the CLI tools)"
else
    if claude plugin marketplace list | grep -q "backnotprop/plannotator"; then
        echo "Plannotator marketplace already added, skipping."
    else
        echo "Adding Plannotator marketplace..."
        claude plugin marketplace add backnotprop/plannotator
    fi
    if claude plugin list | grep -q "plannotator@plannotator"; then
        echo "Plannotator plugin already installed, skipping."
    else
        echo "Installing Plannotator plugin..."
        claude plugin install -y plannotator@plannotator
    fi
fi

# -----------------------------------------------------------------------------
# GitHub CLI auth
# -----------------------------------------------------------------------------
echo "Checking gh CLI authentication..."
if gh auth status > /dev/null 2>&1; then
    echo "gh already authenticated, skipping."
else
    echo "Authenticating gh CLI..."
    gh auth login
fi

# -----------------------------------------------------------------------------
# Fish shell
# Add fish to /etc/shells so chsh accepts it, then make it the login shell.
# Checks fish exists first, since it's installed with the apps section's CLI tools and
# chsh-ing to a missing binary would break login.
# -----------------------------------------------------------------------------
FISH=/opt/homebrew/bin/fish
if [ ! -x "$FISH" ]; then
    echo "fish isn't installed (it comes with the CLI tools in the apps section), leaving the login shell alone." >&2
elif [ "$(dscl . -read "/Users/$USER" UserShell | awk '{print $2}')" = "$FISH" ]; then
    echo "  [skip] login shell — already fish"
else
    if ! grep -qx "$FISH" /etc/shells; then
        echo "Adding fish to /etc/shells..."
        echo "$FISH" | sudo tee -a /etc/shells > /dev/null
    fi
    if grep -qx "$FISH" /etc/shells; then
        echo "Setting fish as login shell..."
        sudo chsh -s "$FISH" "$USER"
    else
        echo "Couldn't add fish to /etc/shells, leaving the login shell alone." >&2
    fi
fi

# That was the last step that needs root, so drop the password now rather
# than keep it on disk through the rest of the run.
rm -f "$ASKPASS_DIR/password"
unset SUDO_ASKPASS

# -----------------------------------------------------------------------------
# Sink (directory sync daemon)
# Its config link lives here rather than in the symlinks section because it
# goes with the launchd agents below.
# -----------------------------------------------------------------------------
echo "Linking ~/.config/sink -> ~/dots/sink/config..."
rm -rf $HOME/.config/sink
ln -s $HOME/dots/sink/config $HOME/.config/sink

echo "Installing sink launchd agents..."
chmod +x $HOME/dots/sink/bin/sink
sed "s|__HOME__|$HOME|g" $HOME/dots/sink/launch_agents/com.sink.server.plist.template \
  > $HOME/Library/LaunchAgents/com.sink.server.plist
sed "s|__HOME__|$HOME|g" $HOME/dots/sink/launch_agents/com.sink.client.plist.template \
  > $HOME/Library/LaunchAgents/com.sink.client.plist
sed "s|__HOME__|$HOME|g" $HOME/dots/sink/launch_agents/com.sink.reconcile.plist.template \
  > $HOME/Library/LaunchAgents/com.sink.reconcile.plist
# The server is installed but stopped and disabled so it never starts on its own. To run it:
#   launchctl enable gui/$(id -u)/com.sink.server
#   launchctl load ~/Library/LaunchAgents/com.sink.server.plist
launchctl bootout "gui/$(id -u)/com.sink.server" 2>/dev/null || true
launchctl disable "gui/$(id -u)/com.sink.server"
launchctl load -w $HOME/Library/LaunchAgents/com.sink.client.plist 2>/dev/null || true
launchctl load -w $HOME/Library/LaunchAgents/com.sink.reconcile.plist 2>/dev/null || true
echo "Sink client and reconcile loaded; server disabled. Edit ~/.config/sink/config.yml to add sync_dirs."

# -----------------------------------------------------------------------------
# macOS System Preferences — close the GUI so defaults writes take effect
# cleanly without the app overwriting them on quit.
# -----------------------------------------------------------------------------
echo "Closing System Preferences..."
osascript -e 'tell application "System Preferences" to quit'

# — Security ——————————————————————————————————————————————————————————————————
# Suppress the "Are you sure you want to open this application?" Gatekeeper
# dialog for apps downloaded from the internet.
echo "Applying macOS defaults: security..."
defaults write com.apple.LaunchServices LSQuarantine -bool false

# — Trackpad ——————————————————————————————————————————————————————————————————
# Tap to click (applies to both the current user and the login screen).
echo "Applying macOS defaults: trackpad tap-to-click..."
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -bool true
defaults -currentHost write NSGlobalDomain com.apple.mouse.tapBehavior -int 1
defaults write NSGlobalDomain com.apple.mouse.tapBehavior -int 1

# Use "natural" scroll direction: false = old-school (scroll up = content moves up).
echo "Applying macOS defaults: scroll direction..."
defaults write NSGlobalDomain com.apple.swipescrolldirection -bool false

# — Audio —————————————————————————————————————————————————————————————————————
# Raise the Bluetooth audio codec bitpool floor so headphones use a higher
# quality codec instead of dropping to the lowest common denominator.
echo "Applying macOS defaults: Bluetooth audio quality..."
defaults write com.apple.BluetoothAudioAgent "Apple Bitpool Min (editable)" -int 40

# — Keyboard ——————————————————————————————————————————————————————————————————
# KeyRepeat: delay between repeated keys when held (lower = faster).
# InitialKeyRepeat: pause before repetition starts.
# These values are lower than the UI allows.
echo "Applying macOS defaults: keyboard repeat rate..."
defaults write NSGlobalDomain KeyRepeat -int 2
defaults write NSGlobalDomain InitialKeyRepeat -int 13

# Disable Spotlight's Cmd-Space and Cmd-Shift-Space shortcuts (keys 64/65)
# so Run can own that hotkey without conflict (see run/config's launcher-hotkey).
echo "Applying macOS defaults: Spotlight shortcuts..."
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 64 '<dict><key>enabled</key><false/></dict>'
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 65 '<dict><key>enabled</key><false/></dict>'

# — Screenshots ———————————————————————————————————————————————————————————————
echo "Applying macOS defaults: screenshots..."
defaults write com.apple.screencapture location -string "${HOME}/Downloads"
defaults write com.apple.screencapture type -string "png"

# — Finder ————————————————————————————————————————————————————————————————————
# Open new windows to Downloads instead of the default "Recents" view.
# PfLo = "Path from Location" (a custom folder), as opposed to PfHm (home).
echo "Applying macOS defaults: Finder..."
defaults write com.apple.finder NewWindowTarget -string "PfLo"
defaults write com.apple.finder NewWindowTargetPath -string "file://${HOME}/Downloads/"

# false = hide extensions (only show them on hover). Set true to always show.
defaults write NSGlobalDomain AppleShowAllExtensions -bool false

# Default view: icon (icnv). Others: list (Nlsv), column (clmv), gallery (glyv).
defaults write com.apple.finder FXPreferredViewStyle -string "icnv"

# Skip the "Are you sure?" prompt when emptying Trash.
defaults write com.apple.finder WarnOnEmptyTrash -bool false

# — Dock ——————————————————————————————————————————————————————————————————————
# "scale" shrinks the window into the app icon rather than doing a genie effect.
echo "Applying macOS defaults: Dock..."
defaults write com.apple.dock mineffect -string "scale"

# Minimise into the app's icon instead of a separate Dock tile.
defaults write com.apple.dock minimize-to-application -bool true

# Auto-hide the Dock; it slides in on hover.
defaults write com.apple.dock autohide -bool true

# Don't show the "Recent Applications" section at the right end of the Dock.
defaults write com.apple.dock show-recents -bool false

# Disable the pinch-to-Launchpad trackpad gesture.
defaults write com.apple.dock showLaunchpadGestureEnabled -int 0

# Reset the persistent-apps list completely, then rebuild it in order.
# persistent-apps = pinned app icons; persistent-others = folder/stack tiles.
defaults write com.apple.dock persistent-apps -array
defaults delete com.apple.dock persistent-others

# Succeeds when the app is in /Applications (its install may have failed).
has_app() {
    [ -d "/Applications/$1.app" ] && return
    echo "  [skip] $1 — not installed"
    return 1
}
# dock_path adds any .app; dock_app <Name> adds a Homebrew/App Store app only
# when has_app says so.
dock_path() {
    defaults write com.apple.dock persistent-apps -array-add "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>file://$1/</string><key>_CFURLStringType</key><integer>15</integer></dict></dict></dict>"
}
dock_app() {
    has_app "$1" && dock_path "/Applications/$1.app"
}
dock_app Bear
dock_app Linear
dock_app Firefox
dock_app Ghostty
dock_path "/System/Applications/Mail.app"
dock_app "Microsoft Teams"
dock_path "/System/Applications/Messages.app"
dock_app Slack

# Dock stacks: Downloads folder and /Applications as right-side tiles.
defaults write com.apple.dock persistent-others -array-add "<dict><key>tile-type</key><string>directory-tile</string><key>tile-data</key><dict><key>arrangement</key><integer>3</integer><key>file-data</key><dict><key>_CFURLString</key><string>file://${HOME}/Downloads/</string><key>_CFURLStringType</key><integer>15</integer></dict><key>showas</key><integer>2</integer></dict></dict>"
defaults write com.apple.dock persistent-others -array-add "<dict><key>tile-type</key><string>directory-tile</string><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>file:///Applications/</string><key>_CFURLStringType</key><integer>15</integer></dict><key>showas</key><integer>2</integer></dict></dict>"

# Apply all Dock changes.
echo "Restarting Dock..."
killall Dock

# — Login items ———————————————————————————————————————————————————————————————
# Clear existing login items, then add the ones we want.
# hidden:false = the app window is visible at login (not launched in background).
echo "Setting login items..."
osascript -e 'tell application "System Events" to delete every login item'
# Same split as the Dock: login_path for any .app, login_item <Name> only
# when has_app says so.
login_path() {
    osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$1\", hidden:false}"
}
login_item() {
    has_app "$1" && login_path "/Applications/$1.app"
}
login_item Firefox
login_path "/System/Applications/Messages.app"
login_path "/System/Applications/Mail.app"
login_item Ghostty
login_item Slack
login_item "Microsoft Teams"
login_item Postgres
login_item Bear
login_item Krisp
login_item Linear
login_item Bruno
login_item Run
login_item Tailscale

# — App Store —————————————————————————————————————————————————————————————————
echo "Applying macOS defaults: App Store..."
defaults write com.apple.appstore WebKitDeveloperExtras -bool true  # WebKit devtools in App Store
defaults write com.apple.appstore ShowDebugMenu -bool true           # Debug menu in App Store

# — Software Update ———————————————————————————————————————————————————————————
echo "Applying macOS defaults: Software Update..."
defaults write com.apple.SoftwareUpdate AutomaticCheckEnabled -bool true  # Check daily
defaults write com.apple.SoftwareUpdate ScheduleFrequency -int 1          # 1 = daily (default is weekly)
defaults write com.apple.SoftwareUpdate AutomaticDownload -int 1           # Download in background
defaults write com.apple.SoftwareUpdate CriticalUpdateInstall -int 1       # Auto-install security patches
defaults write com.apple.commerce AutoUpdate -bool true                    # Auto-update App Store apps
defaults write com.apple.commerce AutoUpdateRestartRequired -bool true     # Allow reboot for OS updates

# — Trackpad gestures —————————————————————————————————————————————————————————
# Drag with lock: lets you drag windows by tapping twice and locking the drag.
echo "Applying macOS defaults: trackpad gestures..."
defaults write com.apple.AppleMultitouchTrackpad Dragging -bool true
defaults write com.apple.AppleMultitouchTrackpad DragLock -bool true

# Trackpad speed (0–3 range; 2.5 is faster than the UI maximum of ~2).
defaults write NSGlobalDomain com.apple.trackpad.scaling -float 2.5

# Disable notification centre swipe (2-finger from right edge).
# 0 = disabled, 1 = swipe with 2 fingers, 2 = swipe with 3 fingers.
defaults write com.apple.AppleMultitouchTrackpad TrackpadTwoFingerFromRightEdgeSwipeGesture -int 0

# 4-finger vertical: Mission Control (2) / Exposé.
defaults write com.apple.AppleMultitouchTrackpad TrackpadFourFingerVertSwipeGesture -int 2
# 4-finger horizontal: switch between full-screen apps.
defaults write com.apple.AppleMultitouchTrackpad TrackpadFourFingerHorizSwipeGesture -int 2
# 3-finger horizontal: swipe between pages / back-forward in apps.
defaults write com.apple.AppleMultitouchTrackpad TrackpadThreeFingerHorizSwipeGesture -int 1

# Same settings mirrored for Bluetooth trackpad (separate pref domain).
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadTwoFingerFromRightEdgeSwipeGesture -int 0
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFourFingerVertSwipeGesture -int 2
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFourFingerHorizSwipeGesture -int 2
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerHorizSwipeGesture -int 1

# Set Firefox as the default browser (defaultbrowser comes with the CLI tools).
if has_app Firefox; then
    echo "Setting Firefox as default browser..."
    defaultbrowser firefox
fi

# — Dictation ————————————————————————————————————————————————————————————————
# Enable dictation triggered by pressing the Fn key.
echo "Applying macOS defaults: dictation..."
defaults write com.apple.HIToolbox AppleDictationAutoEnable -int 1
defaults write com.apple.HIToolbox AppleFnUsageType -int 1

# — Menu bar clock ————————————————————————————————————————————————————————————
echo "Applying macOS defaults: menu bar clock..."
defaults write com.apple.menuextra.clock DateFormat -string "EEE MMM d  h:mm:ss a"
defaults write com.apple.menuextra.clock ShowSeconds -bool true

# Set desktop wallpaper (requires `brew install wallpaper`).
echo "Setting desktop wallpaper..."
wallpaper set wallpaper.jpg

# Let the wallpaper get set
sleep 5

printf "Reboot now? [y/N] "
read REPLY < /dev/tty
case "$REPLY" in
    y|Y) osascript -e 'tell application "System Events" to restart' ;;
esac
