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

pmset_get() {
  local section="$1"
  local key="$2"
  pmset -g custom 2>/dev/null | awk -v sec="${section}:" -v k="$key" '
    $0 == sec { in_sec = 1; next }
    /^[^[:space:]]/ && in_sec { in_sec = 0 }
    in_sec && $1 == k { print $2; exit }
  '
}

# Quit System Settings first so its UI cache does not overwrite written preferences.
osascript -e 'tell application "System Settings" to quit' 2>/dev/null || true

log "Configuring Displays (Auto-Brightness OFF, Night Shift 24/7 max warmth), Battery charging, Menu Bar background, Keyboard backlight/layouts, and default browser..."
swift -suppress-warnings -e '
import Foundation
import AppKit
import Carbon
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

// ---------- 3. Battery Charge Limit 90% + Optimized Battery Charging ON (PowerUI) ----------
if let pui = dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_LAZY),
   let puiCls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type {
  _ = pui
  typealias InitClientIMP = @convention(c) (AnyObject, Selector, NSString) -> AnyObject
  typealias GetUInt8ErrIMP = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt8
  typealias SetUInt8ErrIMP = @convention(c) (AnyObject, Selector, UInt8, UnsafeMutablePointer<NSError?>?) -> Bool
  typealias GetUInt64ErrIMP = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt64
  typealias ActionErrIMP = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool

  let raw = puiCls.perform(NSSelectorFromString("alloc"))!.takeUnretainedValue()
  let selInit = NSSelectorFromString("initWithClientName:")
  let puiClient = unsafeBitCast(raw.method(for: selInit), to: InitClientIMP.self)(raw, selInit, "dotfiles-macos")

  let selGetMCL = NSSelectorFromString("getMCLLimitWithError:")
  let selSetMCL = NSSelectorFromString("setMCLLimit:error:")
  let selIsMCL = NSSelectorFromString("isMCLCurrentlyEnabled:")
  let selEnableMCL = NSSelectorFromString("enableMCL:")
  let selIsOBC = NSSelectorFromString("isSmartChargingCurrentlyEnabled:")
  let selEnableOBC = NSSelectorFromString("enableSmartCharging:")

  let impGetMCL = unsafeBitCast(puiClient.method(for: selGetMCL), to: GetUInt8ErrIMP.self)
  let impSetMCL = unsafeBitCast(puiClient.method(for: selSetMCL), to: SetUInt8ErrIMP.self)
  let impIsMCL = unsafeBitCast(puiClient.method(for: selIsMCL), to: GetUInt64ErrIMP.self)
  let impEnableMCL = unsafeBitCast(puiClient.method(for: selEnableMCL), to: ActionErrIMP.self)
  let impIsOBC = unsafeBitCast(puiClient.method(for: selIsOBC), to: GetUInt64ErrIMP.self)
  let impEnableOBC = unsafeBitCast(puiClient.method(for: selEnableOBC), to: ActionErrIMP.self)

  var err: NSError? = nil
  var isMCL = impIsMCL(puiClient, selIsMCL, &err)
  if let e = err {
    print("[macos] Battery Charge Limit unsupported on this Mac (skipping): \(e.localizedDescription)")
  } else {
    if isMCL != 1 {
      err = nil
      if !impEnableMCL(puiClient, selEnableMCL, &err) {
        fail("PowerUI enableMCL failed: \(err?.localizedDescription ?? "unknown error")")
      }
    }
    err = nil
    var mclLimit = impGetMCL(puiClient, selGetMCL, &err)
    if let e = err {
      fail("PowerUI getMCLLimitWithError failed: \(e.localizedDescription)")
    }
    if mclLimit != 90 {
      err = nil
      if !impSetMCL(puiClient, selSetMCL, 90, &err) {
        fail("PowerUI setMCLLimit(90) failed: \(err?.localizedDescription ?? "unknown error")")
      }
    }
    err = nil
    var isOBC = impIsOBC(puiClient, selIsOBC, &err)
    if let e = err {
      fail("PowerUI isSmartChargingCurrentlyEnabled failed: \(e.localizedDescription)")
    }
    if isOBC != 1 {
      err = nil
      if !impEnableOBC(puiClient, selEnableOBC, &err) {
        fail("PowerUI enableSmartCharging failed: \(err?.localizedDescription ?? "unknown error")")
      }
    }

    // Read-back verification
    err = nil
    isMCL = impIsMCL(puiClient, selIsMCL, &err)
    if let e = err { fail("PowerUI read-back isMCL failed: \(e.localizedDescription)") }
    err = nil
    mclLimit = impGetMCL(puiClient, selGetMCL, &err)
    if let e = err { fail("PowerUI read-back getMCLLimit failed: \(e.localizedDescription)") }
    err = nil
    isOBC = impIsOBC(puiClient, selIsOBC, &err)
    if let e = err { fail("PowerUI read-back isOBC failed: \(e.localizedDescription)") }
    if isMCL != 1 || mclLimit != 90 || isOBC != 1 {
      fail("Battery charging verification failed (chargeLimit=\(mclLimit)%, mclEnabled=\(isMCL), optimizedCharging=\(isOBC))")
    }
    print("[macos] Battery charging verified: chargeLimit=\(mclLimit)% mclEnabled=\(isMCL) optimizedCharging=\(isOBC)")
  }
} else {
  print("[macos] PowerUI.framework / PowerUISmartChargeClient unavailable (skipping Battery charging).")
}

// ---------- 4. Menu Bar Background OFF (SkyLight) ----------
guard let sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else {
  fail("Failed to load SkyLight.framework")
}
guard let getBlurSym = dlsym(sl, "SLSGetMenuBarUseBlurredAppearance"),
      let setBlurSym = dlsym(sl, "SLSSetMenuBarUseBlurredAppearance") else {
  fail("SLS{Get,Set}MenuBarUseBlurredAppearance symbols not found")
}
typealias GetBlurFn = @convention(c) () -> Bool
typealias SetBlurFn = @convention(c) (Bool, Bool) -> Void
let getBlur = unsafeBitCast(getBlurSym, to: GetBlurFn.self)
let setBlur = unsafeBitCast(setBlurSym, to: SetBlurFn.self)
if getBlur() != false {
  setBlur(false, true)
}
let blurred = getBlur()
if blurred != false {
  fail("Menu Bar background verification failed (blurred=\(blurred))")
}
print("[macos] Menu Bar background disabled and verified (blurred=\(blurred)).")

// ---------- 5. Keyboard Backlight (auto-brightness ON, idle dim Never = 0.0) ----------
if let kbcCls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
  let kbc = kbcCls.init()
  typealias CopyIDsIMP = @convention(c) (AnyObject, Selector) -> AnyObject?
  typealias BoolForKbIMP = @convention(c) (AnyObject, Selector, UInt64) -> Bool
  typealias SetBoolForKbIMP = @convention(c) (AnyObject, Selector, Bool, UInt64) -> Bool
  typealias DoubleForKbIMP = @convention(c) (AnyObject, Selector, UInt64) -> Double
  typealias SetDoubleForKbIMP = @convention(c) (AnyObject, Selector, Double, UInt64) -> Bool

  let selIDs = NSSelectorFromString("copyKeyboardBacklightIDs")
  let selIsBuiltin = NSSelectorFromString("isKeyboardBuiltIn:")
  let selSetAuto = NSSelectorFromString("enableAutoBrightness:forKeyboard:")
  let selGetAuto = NSSelectorFromString("isAutoBrightnessEnabledForKeyboard:")
  let selSetIdle = NSSelectorFromString("setIdleDimTime:forKeyboard:")
  let selGetIdle = NSSelectorFromString("idleDimTimeForKeyboard:")

  if let ids = unsafeBitCast(kbc.method(for: selIDs), to: CopyIDsIMP.self)(kbc, selIDs) as? [NSNumber], !ids.isEmpty {
    let impIsBuiltin = unsafeBitCast(kbc.method(for: selIsBuiltin), to: BoolForKbIMP.self)
    let impSetAuto = unsafeBitCast(kbc.method(for: selSetAuto), to: SetBoolForKbIMP.self)
    let impGetAuto = unsafeBitCast(kbc.method(for: selGetAuto), to: BoolForKbIMP.self)
    let impSetIdle = unsafeBitCast(kbc.method(for: selSetIdle), to: SetDoubleForKbIMP.self)
    let impGetIdle = unsafeBitCast(kbc.method(for: selGetIdle), to: DoubleForKbIMP.self)

    let builtinIDs = ids.map { $0.uint64Value }.filter { impIsBuiltin(kbc, selIsBuiltin, $0) }
    let targetIDs = builtinIDs.isEmpty ? ids.map { $0.uint64Value } : builtinIDs
    for kbID in targetIDs {
      if !impSetAuto(kbc, selSetAuto, true, kbID) {
        fail("KeyboardBrightnessClient enableAutoBrightness(true) failed for id=\(kbID)")
      }
      if !impSetIdle(kbc, selSetIdle, 0.0, kbID) {
        fail("KeyboardBrightnessClient setIdleDimTime(0.0) failed for id=\(kbID)")
      }
      let autoB = impGetAuto(kbc, selGetAuto, kbID)
      let idleT = impGetIdle(kbc, selGetIdle, kbID)
      if !autoB || idleT != 0.0 {
        fail("Keyboard backlight verification failed for id=\(kbID) (autoBrightness=\(autoB), idleDimTime=\(idleT))")
      }
      print("[macos] Keyboard backlight verified for id=\(kbID) (autoBrightness=\(autoB), idleDimTime=\(idleT)s).")
    }
  } else {
    print("[macos] No backlit keyboard detected (skipping Keyboard backlight).")
  }
} else {
  print("[macos] KeyboardBrightnessClient unavailable (skipping Keyboard backlight).")
}

// ---------- 6. Keyboard Input Sources (Russian + ABC enabled, US disabled) ----------
let tisFilter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String] as CFDictionary
guard let allSources = TISCreateInputSourceList(tisFilter, true)?.takeRetainedValue() as? [TISInputSource] else {
  fail("TISCreateInputSourceList failed")
}
func tisID(_ src: TISInputSource) -> String? {
  guard let ptr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return nil }
  return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
}
func tisEnabled(_ src: TISInputSource) -> Bool {
  guard let ptr = TISGetInputSourceProperty(src, kTISPropertyInputSourceIsEnabled) else { return false }
  return Unmanaged<CFBoolean>.fromOpaque(ptr).takeUnretainedValue() == kCFBooleanTrue
}
var srcRussian: TISInputSource? = nil
var srcABC: TISInputSource? = nil
var srcUS: TISInputSource? = nil
for src in allSources {
  guard let id = tisID(src) else { continue }
  if id == "com.apple.keylayout.Russian" { srcRussian = src }
  if id == "com.apple.keylayout.ABC" { srcABC = src }
  if id == "com.apple.keylayout.US" { srcUS = src }
}
guard let ru = srcRussian, let abc = srcABC else {
  fail("Required input sources (Russian / ABC) not found")
}
// Enable Russian and ABC FIRST so macOS never blocks disabling US.
if !tisEnabled(ru) {
  let rc = TISEnableInputSource(ru)
  if rc != noErr { fail("TISEnableInputSource(Russian) failed with OSStatus \(rc)") }
}
if !tisEnabled(abc) {
  let rc = TISEnableInputSource(abc)
  if rc != noErr { fail("TISEnableInputSource(ABC) failed with OSStatus \(rc)") }
}
if let us = srcUS, tisEnabled(us) {
  let rc = TISDisableInputSource(us)
  if rc != noErr { fail("TISDisableInputSource(US) failed with OSStatus \(rc)") }
}
guard let enabledSources = TISCreateInputSourceList(tisFilter, false)?.takeRetainedValue() as? [TISInputSource] else {
  fail("TISCreateInputSourceList (enabled) failed")
}
let enabledIDs = Set(enabledSources.compactMap { tisID($0) })
if !enabledIDs.contains("com.apple.keylayout.Russian") || !enabledIDs.contains("com.apple.keylayout.ABC") || enabledIDs.contains("com.apple.keylayout.US") {
  fail("Input source verification failed: enabledIDs=\(enabledIDs.sorted())")
}
print("[macos] Keyboard input sources verified: Russian + ABC enabled, US disabled.")

// ---------- 7. Default Web Browser (Google Chrome) ----------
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

log "Checking system Battery (pmset/video), Lock Screen (displaysleep/loginwindow), & Software Update settings..."
NEEDS_SUDO=0
[[ "$(pmset_get "Battery Power" lowpowermode)" == "0" ]] || NEEDS_SUDO=1
[[ "$(pmset_get "Battery Power" lessbright)"   == "0" ]] || NEEDS_SUDO=1
[[ "$(pmset_get "Battery Power" womp)"         == "0" ]] || NEEDS_SUDO=1
[[ "$(pmset_get "Battery Power" displaysleep)" == "10" ]] || NEEDS_SUDO=1
[[ "$(pmset_get "AC Power"      lowpowermode)" == "0" ]] || NEEDS_SUDO=1
[[ "$(pmset_get "AC Power"      sleep)"        == "0" ]] || NEEDS_SUDO=1
[[ "$(pmset_get "AC Power"      womp)"         == "1" ]] || NEEDS_SUDO=1
[[ "$(pmset_get "AC Power"      displaysleep)" == "10" ]] || NEEDS_SUDO=1
[[ "$(defaults read /Library/Preferences/.GlobalPreferences com.apple.coremedia.optimizeVideoStreamingOnBattery 2>/dev/null || printf '')" == "1" ]] || NEEDS_SUDO=1
[[ "$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload 2>/dev/null || printf '')" == "0" ]] || NEEDS_SUDO=1
[[ "$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates 2>/dev/null || printf '')" == "0" ]] || NEEDS_SUDO=1
[[ "$(defaults read /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall 2>/dev/null || printf '')" == "1" ]] || NEEDS_SUDO=1
[[ "$(defaults read /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall 2>/dev/null || printf '')" == "1" ]] || NEEDS_SUDO=1
[[ "$(defaults read /Library/Preferences/com.apple.loginwindow HideUserAvatarAndName 2>/dev/null || printf '0')" == "0" ]] || NEEDS_SUDO=1
[[ "$(defaults read /Library/Preferences/com.apple.loginwindow RetriesUntilHint 2>/dev/null || printf '0')" == "0" ]] || NEEDS_SUDO=1
if defaults read /Library/Preferences/com.apple.loginwindow LoginwindowText >/dev/null 2>&1; then NEEDS_SUDO=1; fi
[[ "$(defaults read /Library/Preferences/com.apple.loginwindow SHOWFULLNAME 2>/dev/null || printf '0')" == "0" ]] || NEEDS_SUDO=1
[[ "$(defaults read /Library/Preferences/com.apple.loginwindow PowerOffDisabled 2>/dev/null || printf '0')" == "0" ]] || NEEDS_SUDO=1

if [[ "$NEEDS_SUDO" -eq 0 ]]; then
  log "System Battery, Lock Screen, & Software Update settings already match (no sudo needed)."
else
  log "Requesting sudo to apply Battery, Lock Screen, & Software Update settings..."
  sudo -v
  sudo pmset -a lowpowermode 0
  sudo pmset -b lessbright 0
  sudo pmset -c sleep 0
  sudo pmset -b womp 0
  sudo pmset -c womp 1
  sudo pmset -b displaysleep 10
  sudo pmset -c displaysleep 10
  sudo defaults write /Library/Preferences/.GlobalPreferences com.apple.coremedia.optimizeVideoStreamingOnBattery -bool true
  sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload -bool false
  sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates -bool false
  sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall -bool true
  sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall -bool true
  sudo defaults write /Library/Preferences/com.apple.loginwindow HideUserAvatarAndName -bool false
  sudo defaults write /Library/Preferences/com.apple.loginwindow RetriesUntilHint -int 0
  sudo defaults delete /Library/Preferences/com.apple.loginwindow LoginwindowText 2>/dev/null || true
  sudo defaults write /Library/Preferences/com.apple.loginwindow SHOWFULLNAME -bool false
  sudo defaults write /Library/Preferences/com.apple.loginwindow PowerOffDisabled -bool false
fi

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

log "Configuring Menu Bar & Control Center..."
# Top Menu Bar options
defaults write com.apple.controlcenter AutoHideMenuBarOption -int 2
defaults write -g _HIHideMenuBar -bool false
defaults write -g AppleMenuBarVisibleInFullscreen -bool false
defaults write com.apple.controlcenter NumberOfRecents -int 0
defaults -currentHost write com.apple.controlcenter ShowSuggestions -bool true

# Menu Bar items (2 = Show / Show When Active, 8 = Don't Show)
defaults -currentHost write com.apple.controlcenter Spotlight -int 8
defaults -currentHost write com.apple.Spotlight MenuItemHidden -bool true
defaults -currentHost write com.apple.controlcenter WiFi -int 2
defaults write com.apple.controlcenter "NSStatusItem VisibleCC WiFi" -bool true
defaults -currentHost write com.apple.controlcenter Bluetooth -int 8
defaults write com.apple.controlcenter "NSStatusItem VisibleCC Bluetooth" -bool false
defaults -currentHost write com.apple.controlcenter Battery -int 2
defaults write com.apple.controlcenter "NSStatusItem VisibleCC Battery" -bool true
defaults -currentHost write com.apple.controlcenter AirDrop -int 8
defaults -currentHost write com.apple.controlcenter FocusModes -int 8
defaults -currentHost write com.apple.controlcenter ScreenMirroring -int 8
defaults -currentHost write com.apple.controlcenter Display -int 2
defaults -currentHost write com.apple.controlcenter Sound -int 2
defaults -currentHost write com.apple.controlcenter UserSwitcher -int 8
defaults write -g userMenuExtraStyle -int 2
defaults write com.apple.TextInputMenu visible -bool true
defaults write com.apple.TextInputMenuAgent "NSStatusItem VisibleCC Item-0" -bool true
defaults -currentHost write com.apple.controlcenter TimeMachine -int 8
defaults -currentHost write com.apple.controlcenter KeyboardBrightness -int 8
defaults -currentHost write com.apple.controlcenter Weather -int 8

# Live Activities (Now Playing ON)
defaults write com.apple.controlcenter RemoteLiveActivitiesEnabled -bool true

log "Configuring Spotlight..."
# Help Apple Improve Search: OFF (2 = opted out)
defaults write com.apple.assistant.support "Search Queries Data Sharing Status" -int 2

# Exclusion rules (Related Content ON; Folders/Apps/Menu Items/Files ON; iPhone Apps OFF;
# Documents/Images/Presentations/Developer/Spreadsheets/PDF ON; Other/Music/Movies OFF;
# Hidden extensions: .tmp, .dmg, .pkg, .log)
defaults write com.apple.Spotlight EnabledPreferenceRules -array \
  "FileExtension.dyn.ah62d4rv4ge81k5pu" \
  "FileExtension.com.apple.disk-image-udif" \
  "FileExtension.com.apple.installer-package-archive" \
  "FileExtension.com.apple.log" \
  "System.iphoneApps" \
  "Domain.MENU_OTHER" \
  "Domain.MUSIC" \
  "Domain.MOVIES"

defaults write com.apple.Spotlight DisabledUTTypes -array \
  "com.apple.disk-image-udif" \
  "com.apple.installer-package-archive" \
  "com.apple.log" \
  "com.apple.protected-mpeg-4-audio" \
  "com.apple.quicktime-movie" \
  "dyn.ah62d4rv4ge81k5pu" \
  "public.3gpp" \
  "public.3gpp2" \
  "public.audio" \
  "public.movie" \
  "public.mpeg" \
  "public.mpeg-4" \
  "public.mpeg-4-audio" \
  "public.mpeg-video"

# Clipboard History: ON (default retention = 8 hours)
defaults write com.apple.Spotlight PasteboardHistoryEnabled -bool true
defaults write com.apple.Spotlight SPPasteboardFTEEngaged -bool true

log "Configuring Lock Screen..."
defaults write com.apple.screensaver askForPassword -int 1
defaults write com.apple.screensaver askForPasswordDelay -int 0
defaults write com.apple.controlcenter ShowLiveActivitiesAtLockScreen -bool true

log "Configuring Keyboard..."
defaults write -g KeyRepeat -int 2
defaults write -g InitialKeyRepeat -int 15
defaults write -g AppleKeyboardUIMode -int 2
defaults write com.apple.HIToolbox AppleFnUsageType -int 1
defaults write com.apple.HIToolbox AppleDictationAutoEnable -int 0
defaults write com.apple.speech.recognition.AppleSpeechRecognition.prefs DictationIMMasterDictationEnabled -bool false

log "Configuring Trackpad..."
# Global trackpad & scroll behavior
defaults write -g com.apple.trackpad.scaling -float 0.875
defaults write -g com.apple.trackpad.forceClick -bool true
defaults write -g com.apple.swipescrolldirection -bool false
defaults write -g AppleEnableSwipeNavigateWithScrolls -bool true

# Built-in Force Touch Trackpad
defaults write com.apple.AppleMultitouchTrackpad FirstClickThreshold -int 0
defaults write com.apple.AppleMultitouchTrackpad SecondClickThreshold -int 0
defaults write com.apple.AppleMultitouchTrackpad ForceSuppressed -bool false
defaults write com.apple.AppleMultitouchTrackpad ActuateDetents -int 1
defaults write com.apple.AppleMultitouchTrackpad Clicking -int 0
defaults write com.apple.AppleMultitouchTrackpad Dragging -int 0
defaults write com.apple.AppleMultitouchTrackpad DragLock -int 0
defaults write com.apple.AppleMultitouchTrackpad TrackpadCornerSecondaryClick -int 0
defaults write com.apple.AppleMultitouchTrackpad TrackpadRightClick -bool true
defaults write com.apple.AppleMultitouchTrackpad TrackpadPinch -int 1
defaults write com.apple.AppleMultitouchTrackpad TrackpadRotate -int 1
defaults write com.apple.AppleMultitouchTrackpad TrackpadTwoFingerDoubleTapGesture -int 1
defaults write com.apple.AppleMultitouchTrackpad TrackpadThreeFingerTapGesture -int 0
defaults write com.apple.AppleMultitouchTrackpad TrackpadThreeFingerDrag -bool false
defaults write com.apple.AppleMultitouchTrackpad TrackpadThreeFingerHorizSwipeGesture -int 2
defaults write com.apple.AppleMultitouchTrackpad TrackpadFourFingerHorizSwipeGesture -int 2
defaults write com.apple.AppleMultitouchTrackpad TrackpadThreeFingerVertSwipeGesture -int 2
defaults write com.apple.AppleMultitouchTrackpad TrackpadFourFingerVertSwipeGesture -int 2
defaults write com.apple.AppleMultitouchTrackpad TrackpadFourFingerPinchGesture -int 2
defaults write com.apple.AppleMultitouchTrackpad TrackpadFiveFingerPinchGesture -int 2
defaults write com.apple.AppleMultitouchTrackpad TrackpadTwoFingerFromRightEdgeSwipeGesture -int 0
defaults write com.apple.AppleMultitouchTrackpad TrackpadScroll -bool true
defaults write com.apple.AppleMultitouchTrackpad TrackpadHorizScroll -int 1
defaults write com.apple.AppleMultitouchTrackpad TrackpadMomentumScroll -bool true

# External Bluetooth Trackpad (mirror shared keys)
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -int 0
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad Dragging -int 0
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad DragLock -int 0
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadCornerSecondaryClick -int 0
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadRightClick -bool true
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadPinch -int 1
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadRotate -int 1
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadTwoFingerDoubleTapGesture -int 1
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerTapGesture -int 0
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerDrag -bool false
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerHorizSwipeGesture -int 2
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFourFingerHorizSwipeGesture -int 2
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerVertSwipeGesture -int 2
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFourFingerVertSwipeGesture -int 2
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFourFingerPinchGesture -int 2
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFiveFingerPinchGesture -int 2
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadTwoFingerFromRightEdgeSwipeGesture -int 0
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadScroll -bool true
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadHorizScroll -int 1
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadMomentumScroll -bool true

# ByHost global trackpad mirror
defaults -currentHost write -g com.apple.trackpad.enableSecondaryClick -bool true
defaults -currentHost write -g com.apple.trackpad.pinchGesture -bool true
defaults -currentHost write -g com.apple.trackpad.rotateGesture -bool true
defaults -currentHost write -g com.apple.trackpad.momentumScroll -bool true
defaults -currentHost write -g com.apple.trackpad.twoFingerDoubleTapGesture -int 1
defaults -currentHost write -g com.apple.trackpad.threeFingerTapGesture -int 0
defaults -currentHost write -g com.apple.trackpad.threeFingerDragGesture -bool false
defaults -currentHost write -g com.apple.trackpad.threeFingerHorizSwipeGesture -int 2
defaults -currentHost write -g com.apple.trackpad.fourFingerHorizSwipeGesture -int 2
defaults -currentHost write -g com.apple.trackpad.threeFingerVertSwipeGesture -int 2
defaults -currentHost write -g com.apple.trackpad.fourFingerVertSwipeGesture -int 2
defaults -currentHost write -g com.apple.trackpad.fourFingerPinchSwipeGesture -int 2
defaults -currentHost write -g com.apple.trackpad.fiveFingerPinchSwipeGesture -int 2
defaults -currentHost write -g com.apple.trackpad.twoFingerFromRightEdgeSwipeGesture -int 0

# Dock trackpad gestures (App Expose, Launchpad/Apps, Show Desktop)
defaults write com.apple.dock showAppExposeGestureEnabled -bool true
defaults write com.apple.dock showLaunchpadGestureEnabled -bool true
defaults write com.apple.dock showDesktopGestureEnabled -bool true

# Always LAST: configure pinned Dock apps (Finder is permanently on left, Trash on right).
log "Configuring Dock pinned apps (Finder + Clash Verge, Antigravity, DeepSeek Harness, Antigravity IDE, Google Chrome)..."
DOCK_APPS=(
  "/Applications/Clash Verge.app"
  "/Applications/Antigravity.app"
  "/Applications/DeepSeek Harness.app"
  "/Applications/Antigravity IDE.app"
  "/Applications/Google Chrome.app"
)
DOCK_TILES=()
EXPECTED_DOCK_URLS=()
for app in "${DOCK_APPS[@]}"; do
  if [[ -d "$app" ]]; then
    url="$(python3 -c 'import sys, urllib.parse; print("file://" + urllib.parse.quote(sys.argv[1]) + "/")' "$app")"
    EXPECTED_DOCK_URLS+=("$url")
    DOCK_TILES+=("<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>${url}</string><key>_CFURLStringType</key><integer>15</integer></dict></dict><key>tile-type</key><string>file-tile</string></dict>")
  else
    log "WARN: Dock app not installed yet (skipping): $app"
  fi
done
if [[ ${#DOCK_TILES[@]} -gt 0 ]]; then
  defaults write com.apple.dock persistent-apps -array "${DOCK_TILES[@]}"
else
  defaults write com.apple.dock persistent-apps -array
fi
defaults write com.apple.dock persistent-others -array

if [[ -x /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings ]]; then
  /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u 2>/dev/null || true
fi

log "Restarting Dock, Finder, SystemUIServer, ControlCenter, and Spotlight..."
killall Dock Finder SystemUIServer ControlCenter Spotlight 2>/dev/null || true
sleep 1

log "Verifying all applied defaults and system settings..."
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

verify_host_default() {
  local domain="$1"
  local key="$2"
  local expected="$3"
  local actual
  CHECK_COUNT=$((CHECK_COUNT + 1))
  actual="$(defaults -currentHost read "$domain" "$key" 2>/dev/null || printf '<missing>')"
  if [[ "$actual" != "$expected" ]]; then
    FAILED_CHECKS+=("ByHost:${domain} ${key} (expected=${expected}, actual=${actual})")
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

verify_default_or_absent() {
  local domain="$1"
  local key="$2"
  local expected="$3"
  local actual
  CHECK_COUNT=$((CHECK_COUNT + 1))
  if actual="$(defaults read "$domain" "$key" 2>/dev/null)"; then
    if [[ "$actual" != "$expected" ]]; then
      FAILED_CHECKS+=("${domain} ${key} (expected=${expected} or <absent>, actual=${actual})")
    fi
  fi
}

verify_pmset() {
  local section="$1"
  local key="$2"
  local expected="$3"
  local actual
  CHECK_COUNT=$((CHECK_COUNT + 1))
  actual="$(pmset_get "$section" "$key" || printf '<missing>')"
  [[ -n "$actual" ]] || actual="<missing>"
  if [[ "$actual" != "$expected" ]]; then
    FAILED_CHECKS+=("pmset[${section}] ${key} (expected=${expected}, actual=${actual})")
  fi
}

verify_array_exact() {
  local domain="$1"
  local key="$2"
  shift 2
  CHECK_COUNT=$((CHECK_COUNT + 1))
  local out
  if ! out="$(defaults export "$domain" - | python3 -c '
import plistlib, sys
key = sys.argv[1]
expected = sys.argv[2:]
data = plistlib.loads(sys.stdin.buffer.read())
actual = data.get(key)
if actual != expected:
    print(f"expected={expected}, actual={actual}")
    sys.exit(1)
' "$key" "$@")"; then
    FAILED_CHECKS+=("${domain} ${key} (${out:-mismatch})")
  fi
}

# Battery (pmset + video streaming)
verify_pmset "Battery Power" lowpowermode 0
verify_pmset "Battery Power" lessbright 0
verify_pmset "Battery Power" womp 0
verify_pmset "AC Power" lowpowermode 0
verify_pmset "AC Power" sleep 0
verify_pmset "AC Power" womp 1
verify_default /Library/Preferences/.GlobalPreferences com.apple.coremedia.optimizeVideoStreamingOnBattery 1

# General -> Software Update
verify_default /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload 0
verify_default /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates 0
verify_default /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall 1
verify_default /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall 1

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

# Menu Bar & Control Center
verify_default com.apple.controlcenter AutoHideMenuBarOption 2
verify_default -g _HIHideMenuBar 0
verify_default -g AppleMenuBarVisibleInFullscreen 0
verify_default com.apple.controlcenter NumberOfRecents 0
verify_host_default com.apple.controlcenter ShowSuggestions 1
verify_host_default com.apple.controlcenter Spotlight 8
verify_host_default com.apple.Spotlight MenuItemHidden 1
verify_host_default com.apple.controlcenter WiFi 2
verify_default com.apple.controlcenter "NSStatusItem VisibleCC WiFi" 1
verify_host_default com.apple.controlcenter Bluetooth 8
verify_default com.apple.controlcenter "NSStatusItem VisibleCC Bluetooth" 0
verify_host_default com.apple.controlcenter Battery 2
verify_default com.apple.controlcenter "NSStatusItem VisibleCC Battery" 1
verify_host_default com.apple.controlcenter AirDrop 8
verify_host_default com.apple.controlcenter FocusModes 8
verify_host_default com.apple.controlcenter ScreenMirroring 8
verify_host_default com.apple.controlcenter Display 2
verify_host_default com.apple.controlcenter Sound 2
verify_host_default com.apple.controlcenter UserSwitcher 8
verify_default -g userMenuExtraStyle 2
verify_default com.apple.TextInputMenu visible 1
verify_default com.apple.TextInputMenuAgent "NSStatusItem VisibleCC Item-0" 1
verify_host_default com.apple.controlcenter TimeMachine 8
verify_host_default com.apple.controlcenter KeyboardBrightness 8
verify_host_default com.apple.controlcenter Weather 8
verify_default com.apple.controlcenter RemoteLiveActivitiesEnabled 1

# Spotlight
verify_default com.apple.assistant.support "Search Queries Data Sharing Status" 2
verify_default com.apple.Spotlight PasteboardHistoryEnabled 1
verify_default com.apple.Spotlight SPPasteboardFTEEngaged 1
verify_array_exact com.apple.Spotlight EnabledPreferenceRules \
  "FileExtension.dyn.ah62d4rv4ge81k5pu" \
  "FileExtension.com.apple.disk-image-udif" \
  "FileExtension.com.apple.installer-package-archive" \
  "FileExtension.com.apple.log" \
  "System.iphoneApps" \
  "Domain.MENU_OTHER" \
  "Domain.MUSIC" \
  "Domain.MOVIES"
verify_array_exact com.apple.Spotlight DisabledUTTypes \
  "com.apple.disk-image-udif" \
  "com.apple.installer-package-archive" \
  "com.apple.log" \
  "com.apple.protected-mpeg-4-audio" \
  "com.apple.quicktime-movie" \
  "dyn.ah62d4rv4ge81k5pu" \
  "public.3gpp" \
  "public.3gpp2" \
  "public.audio" \
  "public.movie" \
  "public.mpeg" \
  "public.mpeg-4" \
  "public.mpeg-4-audio" \
  "public.mpeg-video"

# Lock Screen
verify_pmset "Battery Power" displaysleep 10
verify_pmset "AC Power" displaysleep 10
verify_default com.apple.screensaver askForPassword 1
verify_default com.apple.screensaver askForPasswordDelay 0
verify_default com.apple.controlcenter ShowLiveActivitiesAtLockScreen 1
CHECK_COUNT=$((CHECK_COUNT + 1))
lock_status="$(sysadminctl -screenLock status 2>&1 || true)"
if [[ "$lock_status" != *"screenLock delay is immediate"* ]]; then
  FAILED_CHECKS+=("sysadminctl -screenLock status (expected='immediate', actual='${lock_status}')")
fi
verify_default_or_absent /Library/Preferences/com.apple.loginwindow HideUserAvatarAndName 0
verify_default_or_absent /Library/Preferences/com.apple.loginwindow RetriesUntilHint 0
verify_absent            /Library/Preferences/com.apple.loginwindow LoginwindowText
verify_default_or_absent /Library/Preferences/com.apple.loginwindow SHOWFULLNAME 0
verify_default_or_absent /Library/Preferences/com.apple.loginwindow PowerOffDisabled 0

# Keyboard
verify_default -g KeyRepeat 2
verify_default -g InitialKeyRepeat 15
verify_default -g AppleKeyboardUIMode 2
verify_default com.apple.HIToolbox AppleFnUsageType 1
verify_default com.apple.HIToolbox AppleDictationAutoEnable 0
verify_default com.apple.speech.recognition.AppleSpeechRecognition.prefs DictationIMMasterDictationEnabled 0

# Trackpad (global)
verify_default -g com.apple.trackpad.scaling 0.875
verify_default -g com.apple.trackpad.forceClick 1
verify_default -g com.apple.swipescrolldirection 0
verify_default -g AppleEnableSwipeNavigateWithScrolls 1

# Trackpad (built-in)
verify_default com.apple.AppleMultitouchTrackpad FirstClickThreshold 0
verify_default com.apple.AppleMultitouchTrackpad SecondClickThreshold 0
verify_default com.apple.AppleMultitouchTrackpad ForceSuppressed 0
verify_default com.apple.AppleMultitouchTrackpad ActuateDetents 1
verify_default com.apple.AppleMultitouchTrackpad Clicking 0
verify_default com.apple.AppleMultitouchTrackpad Dragging 0
verify_default com.apple.AppleMultitouchTrackpad DragLock 0
verify_default com.apple.AppleMultitouchTrackpad TrackpadCornerSecondaryClick 0
verify_default com.apple.AppleMultitouchTrackpad TrackpadRightClick 1
verify_default com.apple.AppleMultitouchTrackpad TrackpadPinch 1
verify_default com.apple.AppleMultitouchTrackpad TrackpadRotate 1
verify_default com.apple.AppleMultitouchTrackpad TrackpadTwoFingerDoubleTapGesture 1
verify_default com.apple.AppleMultitouchTrackpad TrackpadThreeFingerTapGesture 0
verify_default com.apple.AppleMultitouchTrackpad TrackpadThreeFingerDrag 0
verify_default com.apple.AppleMultitouchTrackpad TrackpadThreeFingerHorizSwipeGesture 2
verify_default com.apple.AppleMultitouchTrackpad TrackpadFourFingerHorizSwipeGesture 2
verify_default com.apple.AppleMultitouchTrackpad TrackpadThreeFingerVertSwipeGesture 2
verify_default com.apple.AppleMultitouchTrackpad TrackpadFourFingerVertSwipeGesture 2
verify_default com.apple.AppleMultitouchTrackpad TrackpadFourFingerPinchGesture 2
verify_default com.apple.AppleMultitouchTrackpad TrackpadFiveFingerPinchGesture 2
verify_default com.apple.AppleMultitouchTrackpad TrackpadTwoFingerFromRightEdgeSwipeGesture 0
verify_default com.apple.AppleMultitouchTrackpad TrackpadScroll 1
verify_default com.apple.AppleMultitouchTrackpad TrackpadHorizScroll 1
verify_default com.apple.AppleMultitouchTrackpad TrackpadMomentumScroll 1

# Trackpad (Bluetooth mirror)
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking 0
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad Dragging 0
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad DragLock 0
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadCornerSecondaryClick 0
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadRightClick 1
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadPinch 1
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadRotate 1
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadTwoFingerDoubleTapGesture 1
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerTapGesture 0
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerDrag 0
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerHorizSwipeGesture 2
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFourFingerHorizSwipeGesture 2
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerVertSwipeGesture 2
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFourFingerVertSwipeGesture 2
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFourFingerPinchGesture 2
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFiveFingerPinchGesture 2
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadTwoFingerFromRightEdgeSwipeGesture 0
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadScroll 1
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadHorizScroll 1
verify_default com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadMomentumScroll 1

# Trackpad (ByHost global mirror)
verify_host_default -g com.apple.trackpad.enableSecondaryClick 1
verify_host_default -g com.apple.trackpad.pinchGesture 1
verify_host_default -g com.apple.trackpad.rotateGesture 1
verify_host_default -g com.apple.trackpad.momentumScroll 1
verify_host_default -g com.apple.trackpad.twoFingerDoubleTapGesture 1
verify_host_default -g com.apple.trackpad.threeFingerTapGesture 0
verify_host_default -g com.apple.trackpad.threeFingerDragGesture 0
verify_host_default -g com.apple.trackpad.threeFingerHorizSwipeGesture 2
verify_host_default -g com.apple.trackpad.fourFingerHorizSwipeGesture 2
verify_host_default -g com.apple.trackpad.threeFingerVertSwipeGesture 2
verify_host_default -g com.apple.trackpad.fourFingerVertSwipeGesture 2
verify_host_default -g com.apple.trackpad.fourFingerPinchSwipeGesture 2
verify_host_default -g com.apple.trackpad.fiveFingerPinchSwipeGesture 2
verify_host_default -g com.apple.trackpad.twoFingerFromRightEdgeSwipeGesture 0

# Dock trackpad gestures
verify_default com.apple.dock showAppExposeGestureEnabled 1
verify_default com.apple.dock showLaunchpadGestureEnabled 1
verify_default com.apple.dock showDesktopGestureEnabled 1

# Dock pinned apps & empty persistent-others
CHECK_COUNT=$((CHECK_COUNT + 1))
if ! dock_out="$(defaults export com.apple.dock - | python3 -c '
import plistlib, sys
expected = [u.rstrip("/") for u in sys.argv[1:]]
data = plistlib.loads(sys.stdin.buffer.read())
apps = []
for item in data.get("persistent-apps", []):
    url = item.get("tile-data", {}).get("file-data", {}).get("_CFURLString", "")
    apps.append(url.rstrip("/"))
others = data.get("persistent-others", [])
errors = []
if apps != expected:
    errors.append(f"persistent-apps expected={expected}, actual={apps}")
if others != []:
    errors.append(f"persistent-others expected=[], actual={len(others)} items")
if errors:
    print("; ".join(errors))
    sys.exit(1)
' "${EXPECTED_DOCK_URLS[@]}")"; then
  FAILED_CHECKS+=("com.apple.dock pinned-apps (${dock_out:-mismatch})")
fi

if [[ ${#FAILED_CHECKS[@]} -gt 0 ]]; then
  printf '[macos] ERROR: The following defaults/system checks failed:\n' >&2
  for mismatch in "${FAILED_CHECKS[@]}"; do
    printf '  - %s\n' "$mismatch" >&2
  done
  exit 1
fi

log "Verified all ${CHECK_COUNT} defaults/system settings (OK)."
log "Done. Note: global appearance settings (accent color, sidebar icon size, Liquid Glass, separate Spaces) take full effect in all apps after logout or restart."
