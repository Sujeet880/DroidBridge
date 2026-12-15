package com.droidbridge.android.ui.theme

import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

@Immutable
data class DroidBridgeSemanticColors(
    val isDark: Boolean,
    val background: Color,
    val surface: Color,
    val navigationSurface: Color,
    val elevatedSurface: Color,
    val glassSurface: Color,
    val primaryAccent: Color,
    val strongAccent: Color,
    val onPrimary: Color,
    val primaryText: Color,
    val secondaryText: Color,
    val tertiaryText: Color,
    val border: Color,
    val glassHighlight: Color,
    val selectedSurface: Color,
    val disabledSurface: Color,
    val disabledText: Color,
    val progressTrack: Color,
    val mutedGold: Color,
    val success: Color,
    val warning: Color,
    val error: Color,
)

val DarkDroidBridgeColors = DroidBridgeSemanticColors(
    isDark = true,
    background = Color(0xFF101115),
    surface = Color(0xFF1C1E23),
    navigationSurface = Color(0xFF181A1F),
    elevatedSurface = Color(0xFF292D33),
    glassSurface = Color(0xFF353B43),
    primaryAccent = Color(0xFFD0DDBA),
    strongAccent = Color(0xFFB8CD97),
    onPrimary = Color(0xFF101115),
    primaryText = Color(0xFFF5F5F7),
    secondaryText = Color(0xFFB9BDC7),
    tertiaryText = Color(0xFF858C98),
    border = Color(0xFF393E46),
    glassHighlight = Color(0x26FFFFFF),
    selectedSurface = Color(0xFF2C3328),
    disabledSurface = Color(0xFF24272D),
    disabledText = Color(0xFF6E7480),
    progressTrack = Color(0xFF2D323A),
    mutedGold = Color(0xFFD8B66E),
    success = Color(0xFF91C988),
    warning = Color(0xFFD8B66E),
    error = Color(0xFFEF8989),
)

val LightDroidBridgeColors = DroidBridgeSemanticColors(
    isDark = false,
    background = Color(0xFFF3F4F7),
    surface = Color(0xFFFFFFFF),
    navigationSurface = Color(0xFFEBECEF),
    elevatedSurface = Color(0xFFE6E8EE),
    glassSurface = Color(0xFFDCDFE7),
    primaryAccent = Color(0xFF4F6337),
    strongAccent = Color(0xFF3D4E28),
    onPrimary = Color(0xFFFFFFFF),
    primaryText = Color(0xFF121418),
    secondaryText = Color(0xFF525866),
    tertiaryText = Color(0xFF7A8190),
    border = Color(0xFFD3D7DF),
    glassHighlight = Color(0x99FFFFFF),
    selectedSurface = Color(0xFFE1E8D6),
    disabledSurface = Color(0xFFE4E6EB),
    disabledText = Color(0xFF8E95A2),
    progressTrack = Color(0xFFD7DBE2),
    mutedGold = Color(0xFF9F792D),
    success = Color(0xFF2F7D34),
    warning = Color(0xFF9F792D),
    error = Color(0xFFC94444),
)

val LocalDroidBridgeColors = staticCompositionLocalOf { DarkDroidBridgeColors }
