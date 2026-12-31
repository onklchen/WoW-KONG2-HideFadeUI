# KONG 2 - Hide & Fade UI

Kong lets you hide, fade or show individual parts of your WoW UI. Keep your action bars out of sight until you enter combat, have a target or mouse over them. Let chat fade out between messages. Bring up your XP bar for a few seconds when you gain XP. You can fully hide or set a desired transparency percentage, for a less distracting look or precaution for OLED burn-in.

Works on **Retail, Forever** and **Classic Era**. Type **/kong** to get started.

Pick any UI element (frame) and choose when it should appear. You can use mouseover, react to what’s happening in game, or combine both. Frames can follow their own rules or share a set of rules as a group.

## Features

- **Presets, Frame Picker or Search:** Start with a preset or pick any frame directly on screen, browse overlapping elements, or search by its name.
- **Visibility rules:** Quick Conditions cover common triggers like combat, targeting and status. The editor offers many more conditions and lets you combine them with AND, OR and NOT.
- **Mouseover and Groups:** Extend the hover area beyond a frame’s edges or draw a shared area for a group of frames to show together.
- **Transparency and timings:** Set default opacity, delays and fade times globally. Override them for individual frames, conditions or groups.

## Changes from original Kong

Fully rewritten to accommodate API secret values and improve performance. Joint code base for Retail, Forever and Era.

The editor and frame picker have been rebuilt around easy editing. An apply/revert system protects you from unwanted changes. Copying of settings from frame to frame and grouping with combined visibility rules make management easier. New conditions like chat activity, changes in health and resources, open bags, quest progress and more. Range checks can pick a spell automatically based on your class, spec and form. Support for 3rd-party addons like Details!

Kong imports profiles from original Kong 1.6a automatically. Back up your account and character `SavedVariables` folders first, with the game closed.

## Getting started

For a manual install, copy both `Kong` and `KongConfig` into `Interface/AddOns`, replacing any older Kong folders.

1. Type `/kong`.
2. Choose **Add Preset**, **Search** or **Frame Picker** to add a frame.
3. Set when it appears under **Conditions** and how it looks under **Visibility**. **Behavior** holds mouseover options and groups.
4. Click **Apply** to save. **Revert** discards all pending changes.

Presets target Blizzard frames. With a UI replacement such as ElvUI, pick its frames directly and turn off its own fading for them. If another addon still changes a frame's opacity, try **Override Alpha Control** under **Behavior**.

## Profiles

New characters share the **Default** profile. Click the profile name in the title bar to create, copy, rename or switch profiles.

## Credits

Maintained by onkl. Based on the original Kong by Xentaros. Developed with AI assistance.
