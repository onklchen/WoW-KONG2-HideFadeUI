-- Frames excluded from Kong's /kong visual frame picker.
-- Names must match frame:GetName() exactly (case-sensitive).
-- To make a frame selectable again, delete its entry or set it to false,
-- then type /reload. No saved profiles or actual frame fading are affected.
-- Children of excluded frames remain selectable.
KongConfig_FrameBlacklist = {
    ["ContainerFrameContainer"] = true,
    ["MotionSicknessFrame"] = true,
    ["TimerTracker"] = true,
    ["MoLibPixelPerfectFrame"] = true,
    ["GlobalFXBackgroundModelScene"] = true,
    ["GlobalFXMediumModelScene"] = true,
    ["GlobalFXDialogModelScene"] = true,
    ["WeakAurasFrame"] = true,
}
