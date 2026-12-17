#!/usr/bin/env bash
# =============================================================================
# Haval H9 Launcher — Device audit for Carlinkit TBox Plus (Android 13)
#
# Collects REAL information from a connected device over ADB. Nothing here is
# simulated: every value in the output comes from the device itself.
#
# Usage:
#   1. Enable Developer options + USB debugging (or wireless debugging) on the box.
#   2. Connect:   adb connect <ip>:<port>     (wireless)  or plug in USB.
#   3. Run:       ./scripts/device_audit.sh [serial]
#   4. Send back the generated folder  audit-<date>/  (or the .tar.gz).
#
# Read-only: the script does not install, change or delete anything.
# =============================================================================
set -u

ADB=${ADB:-adb}
SERIAL=${1:-}
if [ -n "$SERIAL" ]; then ADB="$ADB -s $SERIAL"; fi

if ! command -v adb >/dev/null 2>&1; then
  echo "adb not found. Install Android platform-tools first." >&2
  exit 1
fi

state=$($ADB get-state 2>/dev/null || true)
if [ "$state" != "device" ]; then
  echo "No authorised device found (state: '${state:-none}')." >&2
  echo "Run 'adb devices' and accept the RSA prompt on the head unit." >&2
  exit 2
fi

OUT="audit-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
SUMMARY="$OUT/SUMMARY.txt"

sh_() { $ADB shell "$@" 2>&1 | tr -d '\r'; }
save() { local name=$1; shift; sh_ "$@" > "$OUT/$name.txt"; }
line() { printf '%-34s %s\n' "$1" "$2" >> "$SUMMARY"; }
prop() { sh_ getprop "$1"; }

echo "Collecting into $OUT ..."
: > "$SUMMARY"

# --- 1. Android version / build -------------------------------------------------
echo "== BUILD ==" >> "$SUMMARY"
for p in ro.build.version.release ro.build.version.sdk ro.build.version.security_patch \
         ro.build.fingerprint ro.build.display.id ro.build.type ro.build.tags \
         ro.product.manufacturer ro.product.model ro.product.brand ro.product.device \
         ro.product.name ro.product.locale persist.sys.locale ro.debuggable ro.secure; do
  line "$p" "$(prop $p)"
done
save getprop getprop

# --- 2. SoC --------------------------------------------------------------------
echo "" >> "$SUMMARY"; echo "== SOC ==" >> "$SUMMARY"
for p in ro.soc.manufacturer ro.soc.model ro.board.platform ro.hardware \
         ro.chipname ro.boot.hardware ro.product.board vendor.gpu.available_frequencies; do
  line "$p" "$(prop $p)"
done
save cpuinfo cat /proc/cpuinfo
save soc_id sh -c 'cat /sys/devices/soc0/soc_id /sys/devices/soc0/machine /sys/devices/soc0/family 2>/dev/null'

# --- 3. CPU ----------------------------------------------------------------------
echo "" >> "$SUMMARY"; echo "== CPU ==" >> "$SUMMARY"
line "ro.product.cpu.abilist" "$(prop ro.product.cpu.abilist)"
line "online cores" "$(sh_ cat /sys/devices/system/cpu/online)"
line "nproc" "$(sh_ nproc)"
save cpu_freq sh -c 'for c in /sys/devices/system/cpu/cpu[0-9]*; do echo "$c $(cat $c/cpufreq/cpuinfo_max_freq 2>/dev/null)"; done'
line "kernel" "$(sh_ uname -a)"

# --- 4. GPU / OpenGL ES / Vulkan ---------------------------------------------------
echo "" >> "$SUMMARY"; echo "== GPU ==" >> "$SUMMARY"
line "ro.opengles.version" "$(prop ro.opengles.version)"
line "ro.hardware.egl" "$(prop ro.hardware.egl)"
line "ro.hardware.vulkan" "$(prop ro.hardware.vulkan)"
line "GLES (SurfaceFlinger)" "$(sh_ dumpsys SurfaceFlinger | grep -m1 -i 'GLES')"
save surfaceflinger dumpsys SurfaceFlinger
save gpu_features sh -c 'pm list features | grep -i -E "opengl|vulkan|gles"'

# --- 5. Display ---------------------------------------------------------------------
echo "" >> "$SUMMARY"; echo "== DISPLAY ==" >> "$SUMMARY"
line "wm size" "$(sh_ wm size | tr '\n' ' ')"
line "wm density" "$(sh_ wm density | tr '\n' ' ')"
line "refresh rate" "$(sh_ dumpsys display | grep -m3 -o -E 'refreshRate=[0-9.]+|fps=[0-9.]+' | tr '\n' ' ')"
line "user_rotation" "$(sh_ settings get system user_rotation)"
line "accelerometer_rotation" "$(sh_ settings get system accelerometer_rotation)"
save display dumpsys display
save window_displays dumpsys window displays

# --- 6. Memory / storage -----------------------------------------------------------------
echo "" >> "$SUMMARY"; echo "== MEMORY / STORAGE ==" >> "$SUMMARY"
line "MemTotal" "$(sh_ grep MemTotal /proc/meminfo)"
line "MemAvailable" "$(sh_ grep MemAvailable /proc/meminfo)"
save meminfo cat /proc/meminfo
save df df -h
line "/data" "$(sh_ df -h /data | tail -1)"

# --- 7. Packages / launchable activities ------------------------------------------------
echo "" >> "$SUMMARY"; echo "== PACKAGES ==" >> "$SUMMARY"
save packages_all pm list packages -f
save packages_system pm list packages -s
save packages_3rdparty pm list packages -3
save packages_disabled pm list packages -d
save launcher_activities cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER
save home_activities cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME
line "3rd-party packages" "$(wc -l < "$OUT/packages_3rdparty.txt")"
line "HOME candidates" "$(grep -c '/' "$OUT/home_activities.txt" 2>/dev/null)"
line "current HOME" "$(sh_ cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | tail -1)"
line "role holder HOME" "$(sh_ cmd role get-role-holders android.app.role.HOME 2>/dev/null)"
for pkg in com.google.android.apps.maps com.waze com.google.android.youtube com.spotify.music \
           com.netflix.mediaclient com.google.android.apps.youtube.music com.android.settings \
           com.google.android.dialer com.android.dialer com.carlinkit.autokit; do
  if grep -q "package:.*=$pkg\$\|package:$pkg\$" "$OUT/packages_all.txt"; then line "installed: $pkg" "yes"; else line "installed: $pkg" "no"; fi
done

# --- 8. Permissions / restrictions -------------------------------------------------------
echo "" >> "$SUMMARY"; echo "== RESTRICTIONS ==" >> "$SUMMARY"
save device_policy dumpsys device_policy
save user_restrictions dumpsys user
save notification_listeners settings get secure enabled_notification_listeners
save hidden_api settings get global hidden_api_policy
line "install_non_market_apps" "$(sh_ settings get secure install_non_market_apps)"
line "package_verifier_enable" "$(sh_ settings get global package_verifier_enable)"
line "verifier_verify_adb_installs" "$(sh_ settings get global verifier_verify_adb_installs)"
line "location_mode" "$(sh_ settings get secure location_mode)"
line "features: car / leanback" "$(sh_ pm list features | grep -E 'automotive|leanback|touchscreen' | tr '\n' ' ')"

# --- 9. ADB / debugging ---------------------------------------------------------------------
echo "" >> "$SUMMARY"; echo "== ADB ==" >> "$SUMMARY"
line "adb_enabled" "$(sh_ settings get global adb_enabled)"
line "adb_wifi_enabled" "$(sh_ settings get global adb_wifi_enabled)"
line "development_settings_enabled" "$(sh_ settings get global development_settings_enabled)"
line "service.adb.tcp.port" "$(prop service.adb.tcp.port)"

# --- 10. Location / sensors (for motion-state decisions) ------------------------------------
echo "" >> "$SUMMARY"; echo "== SENSORS / LOCATION ==" >> "$SUMMARY"
save sensors dumpsys sensorservice
save location dumpsys location
line "GPS provider" "$(sh_ dumpsys location | grep -m1 -i 'gps provider')"

# --- 11. Media sessions (current) --------------------------------------------------------------
save media_sessions dumpsys media_session

echo "" >> "$SUMMARY"
echo "Generated $(date -u +%Y-%m-%dT%H:%M:%SZ) by scripts/device_audit.sh" >> "$SUMMARY"

tar czf "$OUT.tar.gz" "$OUT" 2>/dev/null && echo "Archive: $OUT.tar.gz"
echo "Summary:"; cat "$SUMMARY"
