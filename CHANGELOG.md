# Changelog

## 2.0.1 (2027-01-01)

### Chat
- Improved chat visibility conditions, simplified channel selection and presets: **Chat Activity** now supports public channels, Say and Yell. **Any Chat Line** also includes loot, system and addon messages.
- Chat side buttons and Quick Join now only appear on mouseover.
- Grouped chat-specific settings under **Chat Settings**.

### Minimap
- Improved synchronization and responsiveness of minimap buttons and control fades.
- Fixed linked elements losing their original opacity after repeated fades or visibility mode changes.
- Grouped minimap-specific settings under **Minimap Settings**. Tooltips now identify skipped elements and explain why.

### Editor
- Added visibility status of the selected frame next to **Enable Frame**.
- Improved preset menu layout and addon conflict warnings.

### Performance and reliability
- Reduced processing overhead during fades, mouseover transitions and combat state changes.
- Improved visibility rule handling, opacity restoration and switching between fading and hiding.


## 2.0.0 (2026-12-31)

Kong 2 is a rewrite of Kong Automatic UI Hider 1.6a by Xentaros for Retail, Forever and Classic Era. All changes below are relative to 1.6a.

### Upgrading from 1.6a

- Close WoW and back up your account and character `SavedVariables` folders before upgrading. Kong imports original 1.6a profiles automatically.
- New characters share the **Default** profile. Choose **Create character profile** to give a character a separate copy of the active profile and sidebar layout.
- Retail and Forever restrict access to some combat values. Check the profile menu for inactive rules after importing.
- A frame at 0% opacity can still intercept clicks. Kong no longer automatically hides all frames that reach zero opacity.
- Kong removes only unmodified, empty 1.6a profiles and keeps **Default**. If your selected profile is removed, your character uses Default.
- Settings Kong cannot use, such as conflicting duplicate frames or invalid values, stay inactive. Check **Review inactive settings** in the profile menu.

### Editor and profiles

- Manage all your frames in a resizable editor. Organize the sidebar with categories and drag and drop. Frames stay listed even when unavailable.
- Select several frames in the Frame Picker with single clicks. Ctrl/Shift is no longer needed.
- Search by name, category or frame path. The rebuilt Frame Picker lets you inspect overlapping frames and select hidden frames where supported.
- Preview changes across several frames before applying them. **Revert** discards all pending edits in the current profile.
- Start with presets for individual frames or groups, save custom templates and copy selected settings to multiple frames.
- Create, copy, rename and switch profiles in the editor. Forever character profiles account for first and last names.
- Check why a frame is visible, identify conflicting settings and review missing frames. Kong reports save failures at the next login.

### Visibility and groups

- Use **Quick Conditions** for common triggers or build more complex rules in the visual editor. Combine, reorder and invert conditions. Hide rules take priority over Show rules.
- Share visibility rules, opacity and fade timing across a group. Frames keep their individual settings when they follow group rules.
- Set profile defaults for opacity, delays and fade times. Override them for individual frames or groups.
- Turn mouseover off per frame, extend the hover area beyond the frame’s edges or draw a shared area for a group.
- Use **Always Hidden** to keep a frame out of sight, or pause Kong’s control of a frame without losing its settings.

### Conditions

- React to typing, chat activity and incoming messages with configurable filters and time windows.
- Track changes in player and pet health and resources, target and focus changes, group status, zone changes, open bags and damaged equipment.
- Show frames in response to quest activity, reputation gains, honor updates and changes to progress bars.
- Let Kong select range-check spells based on class, specialization and form. Configure friendly and hostile targets separately.

### Frame and addon support

- Action bar presets cover gaps between buttons and include decorative end caps. Chat windows can fade together with their tabs and controls.
- Link or separate the visibility of player and pet frames, target and target-of-target frames, and different party layouts.
- Control minimap buttons and Blizzard controls separately. Hide the map alone or the entire minimap cluster.
- Manage Details! meters embedded in chat and share mouseover across Blizzard Damage Meter windows.
- Improved frame lookup and compatibility hints for addons including ElvUI, Bartender4, Dominos and Questie.

### Performance

- Kong subscribes to events as needed, shares checks across frames and caches mouseover bounds. The editor loads only when opened.

### Removed

- Saved frame paths no longer accept arbitrary Lua expressions.
- Removed the public Lua functions `Kong_AddFrameToGroup`, `Kong_RemoveFrameFromGroup` and `Kong_Fade`.
