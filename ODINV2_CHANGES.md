# odinv2 - Changes Summary

## Project Renamed from boring.notch to odinv2

### ✅ Completed Changes

#### 1. **API Key Management** ✓
- ✅ API key is **NOT hardcoded**
- ✅ Users must input their own Replicate API key through the UI
- ✅ API key stored securely in UserDefaults
- ✅ Setup screen shows on first launch if no key is set

#### 2. **Product Name & Bundle Identifier** ✓
- ✅ Product name changed to: `odinv2`
- ✅ Bundle identifier changed to: `com.paarth.odinv2`
- ✅ Process name will show as "odinv2" in Activity Monitor

#### 3. **Removed Features** ✓
- ✅ **Version info removed** from About tab
- ✅ **Software update functionality removed** (UpdaterSettingsView, CheckForUpdatesView)
- ✅ **"Support Us" button removed** from About tab
- ✅ **Donate/sponsor references removed** from BoringExtrasMenu

#### 4. **GitHub Link Updated** ✓
- ✅ Changed from: `https://github.com/TheBoredTeam/boring.notch`
- ✅ Changed to: `https://github.com/paarth-r/odin`
- ✅ Updated in:
  - `strings/constants.swift`
  - `Info.plist` (SUFeedURL)
  - README.md

#### 5. **About Tab Simplified** ✓
Now shows only:
- GitHub link button
- "odinv2" branding text
- No version numbers
- No update checks
- No support/donate buttons

#### 6. **README Updated** ✓
- New clean README focused on odinv2
- Removed all TheBoredTeam references
- Added AI Chat setup instructions
- Simplified installation guide
- Updated GitHub links

### Files Modified

1. **Project Configuration**
   - `boringNotch.xcodeproj/project.pbxproj` - Product name and bundle ID

2. **Settings & About**
   - `components/Settings/SettingsView.swift` - Simplified About tab
   - `strings/constants.swift` - Updated GitHub link
   - `Info.plist` - Updated feed URL

3. **UI Components**
   - `components/Notch/BoringExtrasMenu.swift` - Removed donate button

4. **Documentation**
   - `README.md` - Complete rewrite for odinv2
   - `ODINV2_CHANGES.md` - This file

### What Users See

**Before:**
- App name: "boringNotch"
- Bundle ID: "theboringteam.boringnotch"
- About tab: Version info, update checker, support button
- Links to TheBoredTeam GitHub

**After:**
- App name: "odinv2"
- Bundle ID: "com.paarth.odinv2"
- About tab: Just GitHub link
- Links to paarth-r/odin GitHub
- Clean, minimal branding

### API Key Security

The Replicate API key is:
- ✅ **Never hardcoded** in source
- ✅ **User-provided** through UI
- ✅ **Stored locally** in UserDefaults
- ✅ **Required for chat** - shows setup screen if missing
- ✅ **Editable** via settings popover in chat

### Build Instructions

1. Clean build folder: `Cmd+Shift+K`
2. Build: `Cmd+B`
3. Run: `Cmd+R`
4. App will be named `odinv2.app`

### Next Steps for User

1. Build and run the project
2. On first launch of chat, enter Replicate API key
3. Get API key from: https://replicate.com/account/api-tokens
4. Enjoy your personalized odinv2!

---

All changes completed successfully! 🎉

