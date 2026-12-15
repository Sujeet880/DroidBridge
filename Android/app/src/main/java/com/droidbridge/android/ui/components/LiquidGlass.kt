package com.droidbridge.android.ui.components

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.droidbridge.android.ui.theme.DroidBridgeTheme

@Composable
fun LiquidGlassSurface(
    modifier: Modifier = Modifier,
    cornerRadius: Dp = 20.dp,
    accentGlow: Boolean = false,
    selected: Boolean = false,
    onClick: (() -> Unit)? = null,
    content: @Composable BoxScope.() -> Unit,
) {
    val colors = DroidBridgeTheme.colors
    val shape = RoundedCornerShape(cornerRadius)
    val bgBrush = remember(colors, accentGlow, selected) {
        when {
            selected -> Brush.linearGradient(
                colors = listOf(
                    colors.selectedSurface.copy(alpha = 0.95f),
                    colors.surface.copy(alpha = 0.92f),
                ),
            )
            accentGlow -> Brush.linearGradient(
                colors = listOf(
                    colors.elevatedSurface.copy(alpha = 0.92f),
                    colors.surface.copy(alpha = 0.96f),
                    colors.strongAccent.copy(alpha = if (colors.isDark) 0.14f else 0.10f),
                ),
            )
            else -> Brush.verticalGradient(
                colors = listOf(
                    colors.elevatedSurface.copy(alpha = if (colors.isDark) 0.72f else 0.95f),
                    colors.surface.copy(alpha = if (colors.isDark) 0.88f else 0.98f),
                ),
            )
        }
    }
    val borderBrush = remember(colors, selected) {
        if (selected) {
            Brush.verticalGradient(
                colors = listOf(
                    colors.primaryAccent.copy(alpha = 0.85f),
                    colors.strongAccent.copy(alpha = 0.45f),
                ),
            )
        } else {
            Brush.verticalGradient(
                colors = listOf(
                    colors.glassHighlight,
                    colors.border.copy(alpha = 0.85f),
                ),
            )
        }
    }

    val baseModifier = modifier
        .clip(shape)
        .background(bgBrush, shape)
        .border(BorderStroke(1.dp, borderBrush), shape)
        .let { if (onClick != null) it.clickable(onClick = onClick) else it }

    Box(modifier = baseModifier, content = content)
}

@Composable
fun LiquidGlassDestructiveButton(
    label: String,
    icon: ImageVector? = null,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    val shape = RoundedCornerShape(50)
    Surface(
        onClick = onClick,
        modifier = modifier.heightIn(min = 50.dp),
        shape = shape,
        color = colors.error.copy(alpha = if (colors.isDark) 0.12f else 0.08f),
        border = BorderStroke(1.dp, colors.error.copy(alpha = 0.42f)),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (icon != null) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = colors.error,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(modifier = Modifier.width(8.dp))
            }
            Text(
                text = label,
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                color = colors.error,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
fun DroidBridgeBrandMark(
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    Canvas(modifier = modifier.size(26.dp)) {
        val w = size.width
        val h = size.height
        val stroke = Stroke(width = w * 0.13f, cap = StrokeCap.Round, join = StrokeJoin.Round)
        val topPath = Path().apply {
            moveTo(w * 0.16f, h * 0.42f)
            lineTo(w * 0.48f, h * 0.14f)
            lineTo(w * 0.84f, h * 0.42f)
        }
        val bottomPath = Path().apply {
            moveTo(w * 0.16f, h * 0.58f)
            lineTo(w * 0.52f, h * 0.86f)
            lineTo(w * 0.84f, h * 0.58f)
        }
        drawPath(topPath, color = colors.primaryAccent, style = stroke)
        drawPath(bottomPath, color = colors.strongAccent, style = stroke)
        drawLine(
            color = colors.primaryAccent,
            start = Offset(w * 0.34f, h * 0.50f),
            end = Offset(w * 0.66f, h * 0.50f),
            strokeWidth = w * 0.11f,
            cap = StrokeCap.Round,
        )
    }
}

@Composable
fun SageCapsuleButton(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    icon: ImageVector? = null,
) {
    val colors = DroidBridgeTheme.colors
    val shape = RoundedCornerShape(50)
    val brush = remember(colors, enabled) {
        if (enabled) {
            Brush.horizontalGradient(
                colors = listOf(colors.primaryAccent, colors.strongAccent),
            )
        } else {
            Brush.horizontalGradient(
                colors = listOf(colors.disabledSurface, colors.disabledSurface),
            )
        }
    }
    Button(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier
            .heightIn(min = 50.dp)
            .clip(shape)
            .background(brush, shape),
        shape = shape,
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp),
        colors = ButtonDefaults.buttonColors(
            containerColor = Color.Transparent,
            contentColor = colors.onPrimary,
            disabledContainerColor = Color.Transparent,
            disabledContentColor = colors.disabledText,
        ),
        elevation = ButtonDefaults.buttonElevation(0.dp, 0.dp, 0.dp, 0.dp, 0.dp),
    ) {
        if (icon != null) {
            Icon(imageVector = icon, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(modifier = Modifier.width(8.dp))
        }
        Text(
            text = label,
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
