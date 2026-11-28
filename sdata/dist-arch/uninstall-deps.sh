# This script is meant to be sourced.
# It's not for directly running.

# Under the names YukiUI gives them, and under the ones they had before it named
# its own packages, for a machine that never updated since. Only what is
# installed is asked about.
for i in yuki-{audio,backlight,basic,bibata-modern-classic-bin,fonts-themes,gtk,hyprland,material-originals-icons,microtex-git,portal,python,screencapture,toolkit,widgets,quickshell,hyprland-plugins} \
    illogical-impulse-{quickshell,quickshell-git,audio,backlight,basic,bibata-modern-classic-bin,fonts-themes,gtk,hyprland,kde,material-originals-icons,microtex-git,portal,python,screencapture,toolkit,widgets} \
    plasma-browser-integration; do
  pacman -Q "$i" > /dev/null 2>&1 || continue
  v yay -Rns $i
done
