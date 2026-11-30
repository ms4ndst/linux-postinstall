#!/usr/bin/env bash
# Set the boot splash (Plymouth) - what you see while the machine boots and at
# the LUKS decrypt prompt. Two choices, both using the same layout: a large
# pixel-art wordmark with a Catppuccin Mocha rainbow gradient in the middle of
# the screen, and the lock icon + password box directly beneath it.
#
#   1) Original splash - the wordmark is the distro name (e.g. "FEDORA")
#   2) Custom text     - the wordmark is whatever you type
#
# The theme ("rice-splash") is an Omarchy-style Plymouth *script* theme
# (github.com/basecamp/omarchy, MIT - its bullet/entry/lock/progress assets and
# .script logic are reused, recolored to Mocha). The wordmark is rendered fresh
# each time: JetBrains Mono ExtraBold at a small size, alpha-thresholded to kill
# anti-aliasing, upscaled nearest-neighbor for hard pixel edges, then filled
# with a mauve -> pink -> red -> peach -> yellow -> green -> teal -> sky ->
# blue -> lavender gradient.
#
# Needs root: Plymouth themes live under /usr/share and the splash is baked
# into the initramfs (dracut), so this calls sudo - run it from a terminal. The
# super+alt+space app menu launches it in kitty for exactly that reason.
#
# Usage:
#   set-boot-splash-text.sh               # interactive menu (1 original / 2 custom)
#   set-boot-splash-text.sh --default     # original splash (distro name)
#   set-boot-splash-text.sh "My Laptop"   # custom text
set -euo pipefail

THEMES=/usr/share/plymouth/themes
RICE="rice-splash"
RICE_DIR="$THEMES/$RICE"
CONF=/etc/plymouth/plymouthd.conf
STATE="$HOME/.config/rice/boot-splash-text"   # last text we rendered (for display)
MAX_W=1400                                    # cap the wordmark width (px)

note()  { printf '\033[1;35m[boot-splash]\033[0m %s\n' "$*"; }
warn()  { printf '\033[1;33m[boot-splash]\033[0m %s\n' "$*" >&2; }
die()   { printf '\033[1;31m[boot-splash]\033[0m %s\n' "$*" >&2; exit 1; }

# ImageMagick 7 is `magick`; 6 is `convert` (+ `identify`).
if command -v magick >/dev/null 2>&1; then IM=(magick); ID=(magick identify)
elif command -v convert >/dev/null 2>&1; then IM=(convert); ID=(identify)
else die "ImageMagick not found (need 'magick' or 'convert'). Install it and retry."; fi

command -v plymouth-set-default-theme >/dev/null 2>&1 \
  || die "plymouth-set-default-theme not found - is Plymouth installed?"

# "Fedora Linux" -> "FEDORA", "OpenMandriva Lx" -> "OPENMANDRIVA".
distro_word() {
  ( . /etc/os-release 2>/dev/null; n="${NAME:-Linux}"; n="${n%% *}"; printf '%s' "${n^^}" )
}

# JetBrains Mono ExtraBold (plain or Nerd), else any bold monospace.
FONT=""
for f in 'JetBrains Mono:style=ExtraBold' 'JetBrainsMono Nerd Font:style=ExtraBold' \
         'JetBrains Mono:style=Bold' 'monospace:style=Bold'; do
  c="$(fc-match -f '%{file}' "$f" 2>/dev/null || true)"
  if [ -n "$c" ] && [ -f "$c" ]; then FONT="$c"; break; fi
done

# Render <text> as the pixel-art gradient wordmark at <out>.
render_wordmark() {
  local text="$1" out="$2" t w h scale fontargs=()
  [ -n "$FONT" ] && fontargs=(-font "$FONT")
  t="$(mktemp -d)"
  "${IM[@]}" -background none "${fontargs[@]}" -fill white -pointsize 28 \
    label:"$text" -trim +repage -channel A -threshold 50% +channel "$t/small.png" \
    2>/dev/null || { rm -rf "$t"; die "ImageMagick failed to render the wordmark."; }
  w="$("${ID[@]}" -format '%w' "$t/small.png")"
  # 8x pixel scale like the original, smaller for long text so it fits.
  scale=$(( MAX_W / (w > 0 ? w : 1) )); [ "$scale" -gt 8 ] && scale=8; [ "$scale" -lt 2 ] && scale=2
  "${IM[@]}" "$t/small.png" -filter point -resize "$((scale * 100))%" +repage "$t/mask.png"
  read -r w h < <("${ID[@]}" -format '%w %h\n' "$t/mask.png")
  "${IM[@]}" xc:'#cba6f7' xc:'#f5c2e7' xc:'#f38ba8' xc:'#fab387' xc:'#f9e2af' \
    xc:'#a6e3a1' xc:'#94e2d5' xc:'#89dceb' xc:'#89b4fa' xc:'#b4befe' +append \
    -filter triangle -resize "${w}x${h}!" "$t/grad.png"
  "${IM[@]}" "$t/grad.png" "$t/mask.png" -compose CopyOpacity -composite +repage "$out"
  rm -rf "$t"
  [ -s "$out" ] || die "Rendered wordmark is empty."
}

# Write the full theme (always - also replaces the older two-step rice-splash).
write_theme() {   # <logo.png>
  local logo="$1" tmp
  tmp="$(mktemp -d)"
  cat > "$tmp/$RICE.plymouth" <<PLYEOF
[Plymouth Theme]
Name=$RICE
Description=Rice boot splash - pixel-art gradient wordmark with the password entry beneath it
ModuleName=script

[script]
ImageDir=$RICE_DIR
ScriptFile=$RICE_DIR/$RICE.script
ConsoleLogBackgroundColor=0x1e1e2e
MonospaceFont=Noto Sans 11
Font=Noto Sans 11
PLYEOF
  cat > "$tmp/$RICE.script" <<'SCRIPTEOF'
# Rice boot splash - Omarchy-style Plymouth script (MIT, github.com/basecamp/omarchy)

Window.SetBackgroundTopColor(0.118, 0.118, 0.180);
Window.SetBackgroundBottomColor(0.118, 0.118, 0.180);

logo.image = Image("logo.png");
logo.sprite = Sprite(logo.image);
logo.sprite.SetX(Window.GetWidth() / 2 - logo.image.GetWidth() / 2);
logo.sprite.SetY(Window.GetHeight() / 2 - logo.image.GetHeight() / 2);
logo.sprite.SetOpacity(1);

# Use these to adjust the progress bar timing
global.fake_progress_limit = 0.7;  # Target percentage for fake progress (0.0 to 1.0)
global.fake_progress_duration = 15.0;  # Duration in seconds to reach limit

# Progress bar animation variables
global.animation_frame = 0;
global.fake_progress = 0.0;
global.real_progress = 0.0;
global.fake_progress_active = 0;
global.fake_progress_start_time = 0.0;  # Track when fake progress started
global.password_shown = 0;  # Track if password dialog has been shown
global.max_progress = 0.0;  # Track the maximum progress reached to prevent backwards movement

fun refresh_callback() {
  global.animation_frame++;

  # Animate fake progress to limit over time with easing
  if (global.fake_progress_active == 1) {
    # Calculate elapsed time since start
    elapsed_time = global.animation_frame / 50.0;  # Convert frames to seconds (50 FPS)

    # Calculate linear progress ratio (0 to 1) based on time
    time_ratio = elapsed_time / global.fake_progress_duration;
    if (time_ratio > 1.0) time_ratio = 1.0;

    # Apply easing curve: ease-out quadratic
    # Formula: 1 - (1 - x)^2
    eased_ratio = 1 - ((1 - time_ratio) * (1 - time_ratio));

    # Calculate fake progress based on eased ratio
    global.fake_progress = eased_ratio * global.fake_progress_limit;

    # Update progress bar with fake progress
    update_progress_bar(global.fake_progress);
  }
}

Plymouth.SetRefreshFunction(refresh_callback);

#----------------------------------------- Helper Functions --------------------------------

fun update_progress_bar(progress) {
  # Only update if progress is moving forward
  if (progress > global.max_progress) {
    global.max_progress = progress;

    width = Math.Int(progress_bar.original_image.GetWidth() * progress);
    if (width < 1) width = 1;  # Ensure minimum width of 1 pixel

    progress_bar.image = progress_bar.original_image.Scale(width, progress_bar.original_image.GetHeight());
    progress_bar.sprite.SetImage(progress_bar.image);
  }
}

fun show_progress_bar() {
  progress_box.sprite.SetOpacity(1);
  progress_bar.sprite.SetOpacity(1);
}

fun hide_progress_bar() {
  progress_box.sprite.SetOpacity(0);
  progress_bar.sprite.SetOpacity(0);
}

fun show_password_dialog() {
  lock.sprite.SetOpacity(1);
  entry.sprite.SetOpacity(1);
}

fun hide_password_dialog() {
  lock.sprite.SetOpacity(0);
  entry.sprite.SetOpacity(0);

  for (index = 0; bullet.sprites[index]; index++) {
    bullet.sprites[index].SetOpacity(0);
  }
}

fun start_fake_progress() {
  global.fake_progress_active = 1;

  # Reset fake progress
  global.animation_frame = 0;
  global.max_progress = 0.0;
  global.fake_progress = 0.0;
  global.fake_progress_start_time = 0.0;
}

fun stop_fake_progress() {
  global.fake_progress_active = 0;
}

#----------------------------------------- Dialogue --------------------------------

lock.image = Image("lock.png");
entry.image = Image("entry.png");
bullet.image = Image("bullet.png");

entry.sprite = Sprite(entry.image);
entry.x = Window.GetWidth() / 2 - entry.image.GetWidth() / 2;
entry.y = logo.sprite.GetY() + logo.image.GetHeight() + 40;
entry.sprite.SetPosition(entry.x, entry.y, 10001);
entry.sprite.SetOpacity(0);

# Scale lock to be slightly shorter than entry field height
# Original lock is 84x96, entry height determines scale
lock_height = entry.image.GetHeight() * 0.8;
lock_scale = lock_height / 96;
lock_width = 84 * lock_scale;

scaled_lock = lock.image.Scale(lock_width, lock_height);
lock.sprite = Sprite(scaled_lock);
lock.x = entry.x - lock_width - 15;
lock.y = entry.y + entry.image.GetHeight() / 2 - lock_height / 2;
lock.sprite.SetPosition(lock.x, lock.y, 10001);
lock.sprite.SetOpacity(0);

# Bullet array
bullet.sprites = [];

fun display_normal_callback() {
  hide_password_dialog();

  # Get current mode
  mode = Plymouth.GetMode();

  # Only show progress bar for boot and resume modes
  if ((mode == "boot" || mode == "resume") && global.password_shown == 1) {
    show_progress_bar();
    start_fake_progress();
  }
}

fun display_password_callback(prompt, bullets) {
  global.password_shown = 1;  # Mark that password dialog has been shown

  # Stop fake progress when password dialog appears
  stop_fake_progress();
  hide_progress_bar();
  show_password_dialog();

  # Clear all bullets first
  for (index = 0; bullet.sprites[index]; index++) {
    bullet.sprites[index].SetOpacity(0);
  }

  # Create and show bullets for current password (max 21)
  max_bullets = 21;
  bullets_to_show = bullets;
  if (bullets_to_show > max_bullets) {
    bullets_to_show = max_bullets;
  }

  for (index = 0; index < bullets_to_show; index++) {
    if (!bullet.sprites[index]) {
      # Scale bullet image to 7x7 pixels
      scaled_bullet = bullet.image.Scale(7, 7);
      bullet.sprites[index] = Sprite(scaled_bullet);
      bullet.x = entry.x + 20 + index * (7 + 5);
      bullet.y = entry.y + entry.image.GetHeight() / 2 - 3.5;
      bullet.sprites[index].SetPosition(bullet.x, bullet.y, 10002);
    }

    bullet.sprites[index].SetOpacity(1);
  }
}

Plymouth.SetDisplayNormalFunction(display_normal_callback);
Plymouth.SetDisplayPasswordFunction(display_password_callback);

#----------------------------------------- Progress Bar --------------------------------

progress_box.image = Image("progress_box.png");
progress_box.sprite = Sprite(progress_box.image);

progress_box.x = Window.GetWidth() / 2 - progress_box.image.GetWidth() / 2;
progress_box.y = entry.y + entry.image.GetHeight() / 2 - progress_box.image.GetHeight() / 2;
progress_box.sprite.SetPosition(progress_box.x, progress_box.y, 0);
progress_box.sprite.SetOpacity(0);

progress_bar.original_image = Image("progress_bar.png");
progress_bar.sprite = Sprite();
progress_bar.image = progress_bar.original_image.Scale(1, progress_bar.original_image.GetHeight());

progress_bar.x = Window.GetWidth() / 2 - progress_bar.original_image.GetWidth() / 2;
progress_bar.y = progress_box.y + (progress_box.image.GetHeight() - progress_bar.original_image.GetHeight()) / 2;
progress_bar.sprite.SetPosition(progress_bar.x, progress_bar.y, 1);
progress_bar.sprite.SetOpacity(0);

fun progress_callback(duration, progress) {
  # Track when fake progress starts
  # Needed because duration and progress freeze during drive decryption
  if (global.fake_progress_start_time == 0.0) {
    global.fake_progress_start_time = duration;
  }

  global.real_progress = progress;

  # Use real progress once its unfrozen and exceeds fake progress
  if (duration > global.fake_progress_start_time && progress > global.fake_progress) {
    stop_fake_progress();
    update_progress_bar(progress);
  }
}

Plymouth.SetBootProgressFunction(progress_callback);

#----------------------------------------- Message --------------------------------

message_sprite = Sprite();
message_sprite.SetPosition(10, 10, 10000);

fun display_message_callback(text) {
  message = Image.Text(text, 1, 1, 1);
  message_sprite.SetImage(message);
  message_sprite.SetOpacity(1);
}

fun hide_message_callback(text) {
  message_sprite.SetOpacity(0);
}

Plymouth.SetDisplayMessageFunction(display_message_callback);
Plymouth.SetHideMessageFunction(hide_message_callback);
SCRIPTEOF
  base64 -d > "$tmp/bullet.png" <<'B64EOF'
iVBORw0KGgoAAAANSUhEUgAAAA4AAAAOBAMAAADtZjDiAAAAIGNIUk0AAHomAACAhAAA+gAAAIDo
AAB1MAAA6mAAADqYAAAXcJy6UTwAAAAkUExURc3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9P///1tQ9skAAAAKdFJOUwAaiNX5WvL+1Pi2UgdyAAAAAWJLR0QLH9fEwAAAAAd0SU1FB+oJ
BAwZKrDY/sgAAAAldEVYdGRhdGU6Y3JlYXRlADIwMjYtMDktMDRUMTI6MjM6NTQrMDA6MDCGuJGg
AAAAJXRFWHRkYXRlOm1vZGlmeQAyMDI2LTA5LTA0VDEyOjIzOjU0KzAwOjAw9+UpHAAAACh0RVh0
ZGF0ZTp0aW1lc3RhbXAAMjAyNi0wOS0wNFQxMjoyNTo0MiswMDowMAKUTSAAAABDSURBVAjXY2Bg
VHYxEmBgYAhbtWpVKgMDa9WqVauWBzCIrQKBRAYtML2IoQtMr2DwAtMrofQSuDhMHUwfzByYuVB7
AECVLwrIOLMnAAAAAElFTkSuQmCC
B64EOF
  base64 -d > "$tmp/entry.png" <<'B64EOF'
iVBORw0KGgoAAAANSUhEUgAAAR4AAAAwBAMAAAA1NggXAAAAIGNIUk0AAHomAACAhAAA+gAAAIDo
AAB1MAAA6mAAADqYAAAXcJy6UTwAAAAPUExURc3W9M3W9M3W9M3W9P///zoVMFEAAAADdFJOUyiV
Db6v0WQAAAABYktHRASPaNlRAAAAB3RJTUUH6gkEDBkqsNj+yAAAACV0RVh0ZGF0ZTpjcmVhdGUA
MjAyNi0wOS0wNFQxMjoyMzo1NCswMDowMIa4kaAAAAAldEVYdGRhdGU6bW9kaWZ5ADIwMjYtMDkt
MDRUMTI6MjM6NTQrMDA6MDD35SkcAAAAKHRFWHRkYXRlOnRpbWVzdGFtcAAyMDI2LTA5LTA0VDEy
OjI1OjQyKzAwOjAwApRNIAAAAFxJREFUWMPt2UEVgDAMRMHgAIgCcNBX/956pgJIDrMK5u31x3F1
2hk5O21EVl/y2Yi83z57eHh4eHh4eHh4eHh4eHgajIeHh4eHh4fnD091Ith7QXVC2XpKs960AMBz
eeQ4rySWAAAAAElFTkSuQmCC
B64EOF
  base64 -d > "$tmp/lock.png" <<'B64EOF'
iVBORw0KGgoAAAANSUhEUgAAAFQAAABgCAMAAAC0XqVIAAAAIGNIUk0AAHomAACAhAAA+gAAAIDo
AAB1MAAA6mAAADqYAAAXcJy6UTwAAAFNUExURc3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W9M3W
9M3W9M3W9M3W9M3W9M3W9P///wWUAcQAAABtdFJOUwACLlqAnq+7C12s7Sic9CGo/gZ798pF71f6
RyPyB82FrnlVRMRRteFMMbIRq50DFPtr3A3AQgj4t0FAb+IBlZm5YcU70SrgIF6m1PAKg93z8QTP
aN46lgzqNvw5okgeECRWZstuQ7ifKclNsBIPqNYOAAAAAWJLR0RuIg9RFwAAAAlwSFlzAAALEwAA
CxMBAJqcGAAAAAd0SU1FB+oJBAwZKrDY/sgAAAAldEVYdGRhdGU6Y3JlYXRlADIwMjYtMDktMDRU
MTI6MjM6NTQrMDA6MDCGuJGgAAAAJXRFWHRkYXRlOm1vZGlmeQAyMDI2LTA5LTA0VDEyOjIzOjU0
KzAwOjAw9+UpHAAAACh0RVh0ZGF0ZTp0aW1lc3RhbXAAMjAyNi0wOS0wNFQxMjoyNTo0MiswMDow
MAKUTSAAAAKeSURBVFjD7dhXV/JAEIDhVVQsWAARUVTsYkEFbETsKBi7Yu8FFJj/f+sRlUyAZBeY
m88vc8ub5+QEzK7LGH+qqk01tXVmc11tjam6SuAC7tQ3NDYBmqbGhvoKSUtzCxRMS7OlArK1zQpF
x9rWWiZps7eD5rTbbWXdpgN0x1HGzXY4gTPOjlLNThfPBHB1lmaarHwTwGoqxewSuM/svXaJm91u
MRPA3S1q9vSKmgC9PYJoX+EX7ekfGBwc6PcU/iT6xExL/gMdGs790G3DQ/mPVexPdkR91eiY+uOx
UfXnIyKmV33N+ER+MDGuLrwC6KTqiilfYeGbUiWTfHN6Bl/g8RVrfB7czExz0Vnc+wPFo4AfV7Nc
NIjzOa1qDldBnjm/gOpF7W4RZQvzHHQJ30JIuwvhbomDSqhdDmt34WUUShx0BbWreuEqClc46Bpq
1/XCdRSucdAN1G7qhZso3OCgW6iN6IURFG5x0G3U7uiFOyjcNlAD/YfRQDS265RlGe+h3LLO4E2M
VZZl524sql4n9vZlIBh5f08xvQcU5Ncc5Nbr0CGVCXD4s1pYjuhMgKPsNuj4hNIEODlmjJ3SmgCn
jIXPqNGzMItTmwBxZqdH7SxGj8aYmR41qzdkNBM00L+Fus7jFxfxc7H/gwXRy6vvt+TVJR16ffP7
Pr+5JkNvlZXnlgy9U9A7MvReQe/J0AcFfTBQAzXQ/wd9VNBHMvRJQZ/IULOCiuySBNeo6K8ZFakF
Uddz9uAn/Cy0nAqv+y+vb2+vL2Lt39uhGGgpaIIeTbAkPZpUHZgSjcTe6dF3xj6ozQ/GWIoaTX29
e9K0Zjr7jsz4Cajc+DM/51aEqj93QpYhewLpDDrtSjkIRHCk8s7lIlIyEaxgEkkpdzD+CVjoSax0
GuV9AAAAAElFTkSuQmCC
B64EOF
  base64 -d > "$tmp/progress_bar.png" <<'B64EOF'
iVBORw0KGgoAAAANSUhEUgAAASwAAAAKAQMAAAA0MfGpAAAAIGNIUk0AAHomAACAhAAA+gAAAIDo
AAB1MAAA6mAAADqYAAAXcJy6UTwAAAAGUExURc3W9P///wcemb4AAAABYktHRAH/Ai3eAAAAB3RJ
TUUH6gkEDBkqsNj+yAAAACV0RVh0ZGF0ZTpjcmVhdGUAMjAyNi0wOS0wNFQxMjoyMzo1NCswMDow
MIa4kaAAAAAldEVYdGRhdGU6bW9kaWZ5ADIwMjYtMDktMDRUMTI6MjM6NTQrMDA6MDD35SkcAAAA
KHRFWHRkYXRlOnRpbWVzdGFtcAAyMDI2LTA5LTA0VDEyOjI1OjQyKzAwOjAwApRNIAAAAA1JREFU
GNNjYBgFAw8AAYYAASpFXpwAAAAASUVORK5CYII=
B64EOF
  base64 -d > "$tmp/progress_box.png" <<'B64EOF'
iVBORw0KGgoAAAANSUhEUgAAASwAAAAKAQMAAAA0MfGpAAAAIGNIUk0AAHomAACAhAAA+gAAAIDo
AAB1MAAA6mAAADqYAAAXcJy6UTwAAAAGUExURSkuQv///8qWyvAAAAABYktHRAH/Ai3eAAAAB3RJ
TUUH6QcEFy0fdJZJQgAAAA1JREFUGNNjYBgFAw8AAYYAASpFXpwAAAAldEVYdGRhdGU6Y3JlYXRl
ADIwMjUtMDctMDRUMjM6NDU6MzErMDA6MDD7tkoMAAAAJXRFWHRkYXRlOm1vZGlmeQAyMDI1LTA3
LTA0VDIzOjQ1OjMxKzAwOjAwiuvysAAAACh0RVh0ZGF0ZTp0aW1lc3RhbXAAMjAyNS0wNy0wNFQy
Mzo0NTozMSswMDowMN3+028AAAAASUVORK5CYII=
B64EOF
  cp "$logo" "$tmp/logo.png"
  chmod 755 "$tmp"; chmod 644 "$tmp"/*
  sudo rm -rf "$RICE_DIR"
  sudo cp -r "$tmp" "$RICE_DIR"
  rm -rf "$tmp"
}

apply_theme() {
  # plymouthd.conf's [Daemon] Theme= overrides the default symlink; set it so
  # the choice is unambiguous.
  if [ -f "$CONF" ] && grep -q '^\s*Theme=' "$CONF"; then
    sudo sed -i "s/^\s*Theme=.*/Theme=$RICE/" "$CONF"
  else
    sudo sh -c "printf '[Daemon]\nTheme=%s\n' '$RICE' >> '$CONF'"
  fi
  note "Rebuilding the initramfs (this can take ~30-60s)..."
  sudo plymouth-set-default-theme -R "$RICE" >/dev/null 2>&1 \
    || { sudo plymouth-set-default-theme "$RICE" >/dev/null 2>&1 || true; sudo dracut -f >/dev/null 2>&1 || warn "dracut -f failed - run 'sudo dracut -f' yourself to apply."; }
}

set_splash() {   # <text>
  local text="$1" logo
  [ -n "$text" ] || die "No text given."
  ls /usr/lib*/plymouth/script.so >/dev/null 2>&1 \
    || warn "Plymouth's script plugin (plymouth-plugin-script) looks missing - install it or the splash won't show."
  logo="$(mktemp --suffix=.png)"
  render_wordmark "$text" "$logo"
  write_theme "$logo"
  rm -f "$logo"
  mkdir -p "$(dirname "$STATE")"; printf '%s\n' "$text" > "$STATE" 2>/dev/null || true
  apply_theme
  note "Boot splash set to: $text  (shows on the next boot)"
}

# -------- argument / interactive dispatch --------
case "${1:-}" in
  --default|-d|--stock|-s) set_splash "$(distro_word)"; exit 0 ;;
  "" ) : ;;
  * )  set_splash "$1"; exit 0 ;;
esac

current="$(cat "$STATE" 2>/dev/null || echo "?")"
printf '\n  Boot splash  -  current: %s\n\n' "$current"
printf '  1) Original splash (%s)\n' "$(distro_word)"
printf '  2) Custom text\n\n'
printf '  Choose [1/2]: '
read -r choice
case "$choice" in
  1) set_splash "$(distro_word)" ;;
  2) printf '  Enter the boot-splash text: '; read -r t
     if [ -n "$t" ]; then set_splash "$t"; else warn "Empty - nothing changed."; fi ;;
  *) note "No change." ;;
esac
