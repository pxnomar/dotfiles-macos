#!/usr/bin/env bash
set -euo pipefail

log() {
  printf '[macos] %s\n' "$*"
}

die() {
  printf '[macos] ERROR: %s\n' "$*" >&2
  exit 1
}

if [[ "$(uname -s)" != "Darwin" ]]; then
  die "This script supports macOS only."
fi

if ! command -v swift >/dev/null 2>&1; then
  die "swift not found. Install Xcode Command Line Tools ('xcode-select --install') first."
fi

# Quit System Settings first so its UI cache does not overwrite written preferences.
osascript -e 'tell application "System Settings" to quit' 2>/dev/null || true

log "Configuring Displays (Auto-Brightness OFF, Night Shift 24/7 max warmth) and default browser check..."
swift -suppress-warnings -e '
import Foundation
import AppKit
import CoreGraphics
import CoreServices

func fail(_ msg: String) -> Never {
  fputs("[macos] ERROR: \(msg)\n", stderr)
  exit(1)
}

// ---------- 1. Auto-Brightness OFF (DisplayServices) ----------
guard let ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY) else {
  fail("Failed to load DisplayServices.framework")
}
guard let setAutoSym = dlsym(ds, "DisplayServicesEnableAmbientLightCompensation") else {
  fail("DisplayServicesEnableAmbientLightCompensation symbol not found")
}
guard let getAutoSym = dlsym(ds, "DisplayServicesAmbientLightCompensationEnabled") else {
  fail("DisplayServicesAmbientLightCompensationEnabled symbol not found")
}
typealias SetAutoFn = @convention(c) (UInt32, Bool) -> Int32
typealias GetAutoFn = @convention(c) (UInt32, UnsafeMutablePointer<Bool>) -> Int32
let setAuto = unsafeBitCast(setAutoSym, to: SetAutoFn.self)
let getAuto = unsafeBitCast(getAutoSym, to: GetAutoFn.self)

var displayCount: UInt32 = 0
CGGetOnlineDisplayList(0, nil, &displayCount)
var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
if displayCount > 0 {
  CGGetOnlineDisplayList(displayCount, &displays, &displayCount)
}
let builtinDisplays = displays.prefix(Int(displayCount)).filter { CGDisplayIsBuiltin($0) != 0 }
if builtinDisplays.isEmpty {
  print("[macos] No built-in display detected (skipping Auto-Brightness).")
} else {
  for id in builtinDisplays {
    let rc = setAuto(id, false)
    if rc != 0 {
      fail("DisplayServicesEnableAmbientLightCompensation(\(id), false) failed with code \(rc)")
    }
    var enabled = true
    let getRc = getAuto(id, &enabled)
    if getRc != 0 || enabled {
      fail("Auto-Brightness verification failed for display \(id) (rc=\(getRc), enabled=\(enabled))")
    }
    print("[macos] Auto-Brightness disabled and verified for built-in display \(id) (enabled=\(enabled)).")
  }
}

// ---------- 2. Night Shift 24/7 (00:00-23:59, max warmth 1.0) ----------
guard let cb = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) else {
  fail("Failed to load CoreBrightness.framework")
}
_ = cb
guard let cls = NSClassFromString("CBBlueLightClient") as? NSObject.Type else {
  fail("CBBlueLightClient class not found")
}

struct Time { var hour: Int32; var minute: Int32 }
struct Schedule { var fromTime: Time; var toTime: Time }
struct StatusData {
  var active: Bool
  var enabled: Bool
  var sunSchedulePermitted: Bool
  var mode: Int32
  var schedule: Schedule
  var disableFlags: UInt64
  var available: Bool
}

let client = cls.init()
typealias SetScheduleIMP = @convention(c) (AnyObject, Selector, UnsafeRawPointer) -> Bool
typealias SetModeIMP = @convention(c) (AnyObject, Selector, Int32) -> Bool
typealias SetStrengthIMP = @convention(c) (AnyObject, Selector, Float, Bool) -> Bool
typealias SetEnabledIMP = @convention(c) (AnyObject, Selector, Bool) -> Bool
typealias GetStatusIMP = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool
typealias GetStrengthIMP = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<Float>) -> Bool

let selSetSchedule = NSSelectorFromString("setSchedule:")
let selSetMode = NSSelectorFromString("setMode:")
let selSetStrength = NSSelectorFromString("setStrength:commit:")
let selSetEnabled = NSSelectorFromString("setEnabled:")
let selGetStatus = NSSelectorFromString("getBlueLightStatus:")
let selGetStrength = NSSelectorFromString("getStrength:")

let impSetSchedule = unsafeBitCast(client.method(for: selSetSchedule), to: SetScheduleIMP.self)
let impSetMode = unsafeBitCast(client.method(for: selSetMode), to: SetModeIMP.self)
let impSetStrength = unsafeBitCast(client.method(for: selSetStrength), to: SetStrengthIMP.self)
let impSetEnabled = unsafeBitCast(client.method(for: selSetEnabled), to: SetEnabledIMP.self)
let impGetStatus = unsafeBitCast(client.method(for: selGetStatus), to: GetStatusIMP.self)
let impGetStrength = unsafeBitCast(client.method(for: selGetStrength), to: GetStrengthIMP.self)

var schedule = Schedule(fromTime: Time(hour: 0, minute: 0), toTime: Time(hour: 23, minute: 59))
let okSchedule = withUnsafeBytes(of: &schedule) { ptr in
  impSetSchedule(client, selSetSchedule, ptr.baseAddress!)
}
if !okSchedule { fail("CBBlueLightClient setSchedule: returned false") }

if !impSetMode(client, selSetMode, 2) {
  fail("CBBlueLightClient setMode:2 returned false")
}
if !impSetStrength(client, selSetStrength, 1.0, true) {
  fail("CBBlueLightClient setStrength:1.0 commit:true returned false")
}
if !impSetEnabled(client, selSetEnabled, true) {
  fail("CBBlueLightClient setEnabled:true returned false")
}

var st = StatusData(
  active: false, enabled: false, sunSchedulePermitted: false, mode: 0,
  schedule: Schedule(fromTime: Time(hour: 0, minute: 0), toTime: Time(hour: 0, minute: 0)),
  disableFlags: 0, available: false
)
let okStatus = withUnsafeMutableBytes(of: &st) { ptr in
  impGetStatus(client, selGetStatus, ptr.baseAddress!)
}
var strength: Float = -1
let okStrength = impGetStrength(client, selGetStrength, &strength)
if !okStatus || !okStrength {
  fail("Failed to read back Night Shift status (okStatus=\(okStatus), okStrength=\(okStrength))")
}
let fromStr = String(format: "%02d:%02d", st.schedule.fromTime.hour, st.schedule.fromTime.minute)
let toStr = String(format: "%02d:%02d", st.schedule.toTime.hour, st.schedule.toTime.minute)
print("[macos] Night Shift set: active=\(st.active) enabled=\(st.enabled) mode=\(st.mode) schedule=\(fromStr)-\(toStr) strength=\(strength)")

// ---------- 3. Default Web Browser (Google Chrome) ----------
let currentURL = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
let currentBundleID = currentURL.flatMap { Bundle(url: $0)?.bundleIdentifier }?.lowercased()
if currentBundleID == "com.google.chrome" {
  print("[macos] Default browser is already Google Chrome (skipping).")
} else if let chromeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") {
  let bid = Bundle(url: chromeURL)?.bundleIdentifier ?? "com.google.Chrome"
  let r1 = LSSetDefaultHandlerForURLScheme("http" as CFString, bid as CFString)
  let r2 = LSSetDefaultHandlerForURLScheme("https" as CFString, bid as CFString)
  print("[macos] Requested Google Chrome as default browser (http=\(r1), https=\(r2); confirm in the macOS prompt).")
} else {
  print("[macos] Google Chrome is not installed (skipping default browser).")
}
'

log "Configuring Appearance (Dark Mode, Liquid Glass max, Orange accent, Large sidebar icons, wallpaper tinting)..."
defaults write -g AppleInterfaceStyle -string "Dark"
defaults delete -g AppleInterfaceStyleSwitchesAutomatically 2>/dev/null || true
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true' 2>/dev/null || true
defaults write -g NSGlassTintAmount -int 1
defaults write -g NSGlassBuddyTintAmount -int 1
defaults write -g NSGlassEverEditedInBuddy -int 1
defaults write -g AppleAccentColor -int 1
defaults write -g AppleAquaColorVariant -int 1
defaults delete -g AppleHighlightColor 2>/dev/null || true
defaults write -g NSTableViewDefaultSizeMode -int 3
defaults write -g AppleReduceDesktopTinting -bool false

log "Configuring Desktop & Dock..."
# Dock
defaults write com.apple.dock tilesize -int 55
defaults write com.apple.dock magnification -bool false
defaults write com.apple.dock largesize -int 16
defaults write com.apple.dock orientation -string "bottom"
defaults write com.apple.dock mineffect -string "scale"
defaults write -g AppleActionOnDoubleClick -string "Maximize"
defaults write -g AppleMiniaturizeOnDoubleClick -bool false
defaults write com.apple.dock minimize-to-application -bool true
defaults write com.apple.dock autohide -bool false
defaults write com.apple.dock launchanim -bool true
defaults write com.apple.dock show-process-indicators -bool true
defaults write com.apple.dock show-recents -bool false

# Desktop & Stage Manager
defaults write com.apple.WindowManager StandardHideDesktopIcons -bool false
defaults write com.apple.WindowManager HideDesktop -bool true
defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool true
defaults write com.apple.WindowManager GloballyEnabled -bool true
defaults write com.apple.WindowManager GloballyEnabledEver -bool true
defaults write com.apple.WindowManager AutoHide -bool false
defaults write com.apple.WindowManager AppWindowGroupingBehavior -int 1

# Widgets
defaults write com.apple.WindowManager StandardHideWidgets -bool false
defaults write com.apple.WindowManager StageManagerHideWidgets -bool false
defaults write com.apple.widgets widgetAppearance -int 0

# Windows
defaults write -g AppleWindowTabbingMode -string "fullscreen"
defaults write -g NSCloseAlwaysConfirmsChanges -bool true
defaults write -g NSQuitAlwaysKeepsWindows -bool true
defaults write com.apple.WindowManager EnableTilingByEdgeDrag -bool true
defaults write com.apple.WindowManager EnableTopTilingByEdgeDrag -bool true
defaults write com.apple.WindowManager EnableTilingOptionAccelerator -bool true
defaults write com.apple.WindowManager EnableTiledWindowMargins -bool false

# Mission Control
defaults write com.apple.dock mru-spaces -bool true
defaults write -g AppleSpacesSwitchOnActivate -bool true
defaults write com.apple.dock expose-group-apps -bool true
defaults write com.apple.spaces spans-displays -bool false
defaults write com.apple.dock enterMissionControlByTopWindowDrag -bool true

# Hot Corners (all 4 disabled = 1, modifier = 0; avoids fallback to Quick Note = 14)
defaults write com.apple.dock wvous-tl-corner -int 1
defaults write com.apple.dock wvous-tl-modifier -int 0
defaults write com.apple.dock wvous-tr-corner -int 1
defaults write com.apple.dock wvous-tr-modifier -int 0
defaults write com.apple.dock wvous-bl-corner -int 1
defaults write com.apple.dock wvous-bl-modifier -int 0
defaults write com.apple.dock wvous-br-corner -int 1
defaults write com.apple.dock wvous-br-modifier -int 0

log "Restarting Dock, Finder, and SystemUIServer..."
killall Dock Finder SystemUIServer 2>/dev/null || true
sleep 1

log "Verifying all applied defaults settings..."
CHECK_COUNT=0
FAILED_CHECKS=()

verify_default() {
  local domain="$1"
  local key="$2"
  local expected="$3"
  local actual
  CHECK_COUNT=$((CHECK_COUNT + 1))
  actual="$(defaults read "$domain" "$key" 2>/dev/null || printf '<missing>')"
  if [[ "$actual" != "$expected" ]]; then
    FAILED_CHECKS+=("${domain} ${key} (expected=${expected}, actual=${actual})")
  fi
}

verify_absent() {
  local domain="$1"
  local key="$2"
  local actual
  CHECK_COUNT=$((CHECK_COUNT + 1))
  if actual="$(defaults read "$domain" "$key" 2>/dev/null)"; then
    FAILED_CHECKS+=("${domain} ${key} (expected=<absent>, actual=${actual})")
  fi
}

# Appearance
verify_default -g AppleInterfaceStyle Dark
verify_absent  -g AppleInterfaceStyleSwitchesAutomatically
verify_default -g NSGlassTintAmount 1
verify_default -g NSGlassBuddyTintAmount 1
verify_default -g NSGlassEverEditedInBuddy 1
verify_default -g AppleAccentColor 1
verify_default -g AppleAquaColorVariant 1
verify_absent  -g AppleHighlightColor
verify_default -g NSTableViewDefaultSizeMode 3
verify_default -g AppleReduceDesktopTinting 0

# Dock
verify_default com.apple.dock tilesize 55
verify_default com.apple.dock magnification 0
verify_default com.apple.dock largesize 16
verify_default com.apple.dock orientation bottom
verify_default com.apple.dock mineffect scale
verify_default -g AppleActionOnDoubleClick Maximize
verify_default -g AppleMiniaturizeOnDoubleClick 0
verify_default com.apple.dock minimize-to-application 1
verify_default com.apple.dock autohide 0
verify_default com.apple.dock launchanim 1
verify_default com.apple.dock show-process-indicators 1
verify_default com.apple.dock show-recents 0

# Desktop & Stage Manager
verify_default com.apple.WindowManager StandardHideDesktopIcons 0
verify_default com.apple.WindowManager HideDesktop 1
verify_default com.apple.WindowManager EnableStandardClickToShowDesktop 1
verify_default com.apple.WindowManager GloballyEnabled 1
verify_default com.apple.WindowManager GloballyEnabledEver 1
verify_default com.apple.WindowManager AutoHide 0
verify_default com.apple.WindowManager AppWindowGroupingBehavior 1

# Widgets
verify_default com.apple.WindowManager StandardHideWidgets 0
verify_default com.apple.WindowManager StageManagerHideWidgets 0
verify_default com.apple.widgets widgetAppearance 0

# Windows
verify_default -g AppleWindowTabbingMode fullscreen
verify_default -g NSCloseAlwaysConfirmsChanges 1
verify_default -g NSQuitAlwaysKeepsWindows 1
verify_default com.apple.WindowManager EnableTilingByEdgeDrag 1
verify_default com.apple.WindowManager EnableTopTilingByEdgeDrag 1
verify_default com.apple.WindowManager EnableTilingOptionAccelerator 1
verify_default com.apple.WindowManager EnableTiledWindowMargins 0

# Mission Control
verify_default com.apple.dock mru-spaces 1
verify_default -g AppleSpacesSwitchOnActivate 1
verify_default com.apple.dock expose-group-apps 1
verify_default com.apple.spaces spans-displays 0
verify_default com.apple.dock enterMissionControlByTopWindowDrag 1

# Hot Corners
verify_default com.apple.dock wvous-tl-corner 1
verify_default com.apple.dock wvous-tl-modifier 0
verify_default com.apple.dock wvous-tr-corner 1
verify_default com.apple.dock wvous-tr-modifier 0
verify_default com.apple.dock wvous-bl-corner 1
verify_default com.apple.dock wvous-bl-modifier 0
verify_default com.apple.dock wvous-br-corner 1
verify_default com.apple.dock wvous-br-modifier 0

if [[ ${#FAILED_CHECKS[@]} -gt 0 ]]; then
  printf '[macos] ERROR: The following defaults checks failed:\n' >&2
  for mismatch in "${FAILED_CHECKS[@]}"; do
    printf '  - %s\n' "$mismatch" >&2
  done
  exit 1
fi

log "Verified all ${CHECK_COUNT} defaults settings (OK)."
log "Done. Note: global appearance settings (accent color, sidebar icon size, Liquid Glass, separate Spaces) take full effect in all apps after logout or restart."
