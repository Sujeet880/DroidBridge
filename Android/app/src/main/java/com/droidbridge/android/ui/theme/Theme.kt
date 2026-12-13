package com.droidbridge.android.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import com.droidbridge.android.model.ThemeMode

private fun buildDarkColorScheme(c: DroidBridgeSemanticColors) = darkColorScheme(
    primary = c.primaryAccent,
    onPrimary = c.onPrimary,
    primaryContainer = c.selectedSurface,
    onPrimaryContainer = c.primaryText,
    secondary = c.mutedGold,
    onSecondary = c.onPrimary,
    secondaryContainer = c.elevatedSurface,
    onSecondaryContainer = c.primaryText,
    tertiary = c.success,
    onTertiary = c.onPrimary,
    tertiaryContainer = c.selectedSurface,
    onTertiaryContainer = c.success,
    background = c.background,
    onBackground = c.primaryText,
    surface = c.surface,
    onSurface = c.primaryText,
    surfaceVariant = c.elevatedSurface,
    onSurfaceVariant = c.secondaryText,
    surfaceContainerLowest = c.navigationSurface,
    surfaceContainerLow = c.navigationSurface,
    surfaceContainer = c.surface,
    surfaceContainerHigh = c.elevatedSurface,
    surfaceContainerHighest = c.selectedSurface,
    outline = c.border,
    outlineVariant = c.border,
    error = c.error,
    onError = c.onPrimary,
    errorContainer = c.elevatedSurface,
    onErrorContainer = c.error,
)

private fun buildLightColorScheme(c: DroidBridgeSemanticColors) = lightColorScheme(
    primary = c.primaryAccent,
    onPrimary = c.onPrimary,
    primaryContainer = c.selectedSurface,
    onPrimaryContainer = c.primaryText,
    secondary = c.mutedGold,
    onSecondary = c.onPrimary,
    secondaryContainer = c.elevatedSurface,
    onSecondaryContainer = c.primaryText,
    tertiary = c.success,
    onTertiary = c.onPrimary,
    tertiaryContainer = c.selectedSurface,
    onTertiaryContainer = c.success,
    background = c.background,
    onBackground = c.primaryText,
    surface = c.surface,
    onSurface = c.primaryText,
    surfaceVariant = c.elevatedSurface,
    onSurfaceVariant = c.secondaryText,
    surfaceContainerLowest = c.navigationSurface,
    surfaceContainerLow = c.navigationSurface,
    surfaceContainer = c.surface,
    surfaceContainerHigh = c.elevatedSurface,
    surfaceContainerHighest = c.selectedSurface,
    outline = c.border,
    outlineVariant = c.border,
    error = c.error,
    onError = c.onPrimary,
    errorContainer = c.elevatedSurface,
    onErrorContainer = c.error,
)

object DroidBridgeTheme {
    val colors: DroidBridgeSemanticColors
        @Composable
        @ReadOnlyComposable
        get() = LocalDroidBridgeColors.current
}

@Composable
fun DroidBridgeTheme(
    themeMode: ThemeMode,
    content: @Composable () -> Unit,
) {
    val useDarkTheme = when (themeMode) {
        ThemeMode.SYSTEM -> isSystemInDarkTheme()
        ThemeMode.LIGHT -> false
        ThemeMode.DARK -> true
    }

    val semanticColors = if (useDarkTheme) DarkDroidBridgeColors else LightDroidBridgeColors
    val colorScheme = if (useDarkTheme) {
        buildDarkColorScheme(semanticColors)
    } else {
        buildLightColorScheme(semanticColors)
    }

    CompositionLocalProvider(LocalDroidBridgeColors provides semanticColors) {
        MaterialTheme(
            colorScheme = colorScheme,
            typography = DroidBridgeTypography,
            shapes = DroidBridgeShapes,
            content = content,
        )
    }
}
