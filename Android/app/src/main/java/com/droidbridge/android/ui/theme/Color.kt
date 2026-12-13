package com.droidbridge.android.ui.theme

import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

@Immutable
data class DroidBridgeSemanticColors(
    val background: Color,
    val surface: Color,
    val navigationSurface: Color,
    val elevatedSurface: Color,
    val primaryAccent: Color,
    val onPrimary: Color,
    val primaryText: Color,
    val secondaryText: Color,
    val tertiaryText: Color,
    val border: Color,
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
    background = Color(0xFF191B18),
    surface = Color(0xFF282B24),
    navigationSurface = Color(0xFF131512),
    elevatedSurface = Color(0xFF30342B),
    primaryAccent = Color(0xFFC2CB9C),
    onPrimary = Color(0xFF191B18),
    primaryText = Color(0xFFEEEBDD),
    secondaryText = Color(0xFFB0B2A6),
    tertiaryText = Color(0xFF858A7E),
    border = Color(0xFF393D34),
    selectedSurface = Color(0xFF363D2E),
    disabledSurface = Color(0xFF292C26),
    disabledText = Color(0xFF777B71),
    progressTrack = Color(0xFF34392F),
    mutedGold = Color(0xFFC8A675),
    success = Color(0xFF8DBB87),
    warning = Color(0xFFD4B078),
    error = Color(0xFFD98680),
)

val LightDroidBridgeColors = DroidBridgeSemanticColors(
    background = Color(0xFFF4F3EB),
    surface = Color(0xFFE9EBE1),
    navigationSurface = Color(0xFFE2E5DA),
    elevatedSurface = Color(0xFFF7F7EF),
    primaryAccent = Color(0xFF505E38),
    onPrimary = Color(0xFFF7F7EF),
    primaryText = Color(0xFF24271F),
    secondaryText = Color(0xFF606557),
    tertiaryText = Color(0xFF74796B),
    border = Color(0xFFCDD1C3),
    selectedSurface = Color(0xFFDDE2D2),
    disabledSurface = Color(0xFFE4E6DC),
    disabledText = Color(0xFF8B9082),
    progressTrack = Color(0xFFD6DACB),
    mutedGold = Color(0xFF9A7542),
    success = Color(0xFF3D6E3A),
    warning = Color(0xFF946B2D),
    error = Color(0xFFB4433E),
)

val LocalDroidBridgeColors = staticCompositionLocalOf { DarkDroidBridgeColors }
