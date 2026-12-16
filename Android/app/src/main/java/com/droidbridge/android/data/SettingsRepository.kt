package com.droidbridge.android.data

import android.content.Context
import android.os.Build
import com.droidbridge.android.model.ThemeMode
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Lightweight persistent preferences backed by SharedPreferences.
 */
class SettingsRepository(context: Context) {

    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private val defaultDeviceName: String =
        Build.MODEL?.takeIf { it.isNotBlank() } ?: "Android Phone"

    private val _localDeviceName = MutableStateFlow(
        prefs.getString(KEY_DEVICE_NAME, defaultDeviceName) ?: defaultDeviceName,
    )
    val localDeviceName: StateFlow<String> = _localDeviceName.asStateFlow()

    private val _themeMode = MutableStateFlow(readThemeMode())
    val themeMode: StateFlow<ThemeMode> = _themeMode.asStateFlow()

    private val _safDestinationTreeUri = MutableStateFlow(
        prefs.getString(KEY_SAF_TREE_URI, null),
    )
    val safDestinationTreeUri: StateFlow<String?> = _safDestinationTreeUri.asStateFlow()

    private val _selectedMacId = MutableStateFlow(
        prefs.getString(KEY_SELECTED_MAC_ID, null),
    )
    val selectedMacId: StateFlow<String?> = _selectedMacId.asStateFlow()

    private val _browseViewMode = MutableStateFlow(
        prefs.getString(KEY_BROWSE_VIEW_MODE, "list") ?: "list",
    )
    val browseViewMode: StateFlow<String> = _browseViewMode.asStateFlow()

    private val _browseSortBy = MutableStateFlow(
        prefs.getString(KEY_BROWSE_SORT_BY, "name") ?: "name",
    )
    val browseSortBy: StateFlow<String> = _browseSortBy.asStateFlow()

    private val _backgroundAvailabilityEnabled = MutableStateFlow(
        prefs.getBoolean(KEY_BACKGROUND_AVAILABILITY, false),
    )
    val backgroundAvailabilityEnabled: StateFlow<Boolean> = _backgroundAvailabilityEnabled.asStateFlow()

    fun updateBackgroundAvailabilityEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_BACKGROUND_AVAILABILITY, enabled).apply()
        _backgroundAvailabilityEnabled.value = enabled
    }

    fun updateBrowseViewMode(mode: String) {
        val normalized = if (mode == "grid") "grid" else "list"
        prefs.edit().putString(KEY_BROWSE_VIEW_MODE, normalized).apply()
        _browseViewMode.value = normalized
    }

    fun updateBrowseSortBy(sortBy: String) {
        val normalized = if (sortBy in setOf("name", "size", "date")) sortBy else "name"
        prefs.edit().putString(KEY_BROWSE_SORT_BY, normalized).apply()
        _browseSortBy.value = normalized
    }

    fun updateSelectedMacId(macId: String?) {
        if (macId.isNullOrBlank()) {
            prefs.edit().remove(KEY_SELECTED_MAC_ID).apply()
        } else {
            prefs.edit().putString(KEY_SELECTED_MAC_ID, macId).apply()
        }
        _selectedMacId.value = macId
    }

    fun updateSafDestinationTreeUri(uriString: String?) {
        if (uriString == null) {
            prefs.edit().remove(KEY_SAF_TREE_URI).apply()
        } else {
            prefs.edit().putString(KEY_SAF_TREE_URI, uriString).apply()
        }
        _safDestinationTreeUri.value = uriString
    }

    fun updateLocalDeviceName(name: String) {
        val sanitized = name.trim().ifEmpty { defaultDeviceName }
        prefs.edit().putString(KEY_DEVICE_NAME, sanitized).apply()
        _localDeviceName.value = sanitized
    }

    fun updateThemeMode(mode: ThemeMode) {
        prefs.edit().putString(KEY_THEME_MODE, mode.name).apply()
        _themeMode.value = mode
    }

    private fun readThemeMode(): ThemeMode {
        val saved = prefs.getString(KEY_THEME_MODE, null) ?: return ThemeMode.DARK
        return ThemeMode.entries.firstOrNull { it.name == saved } ?: ThemeMode.DARK
    }

    private companion object {
        const val PREFS_NAME = "droidbridge_settings"
        const val KEY_DEVICE_NAME = "local_device_name"
        const val KEY_THEME_MODE = "theme_mode"
        const val KEY_SAF_TREE_URI = "saf_destination_tree_uri"
        const val KEY_SELECTED_MAC_ID = "selected_mac_id"
        const val KEY_BROWSE_VIEW_MODE = "browse_view_mode"
        const val KEY_BROWSE_SORT_BY = "browse_sort_by"
        const val KEY_BACKGROUND_AVAILABILITY = "background_availability_enabled"
    }
}
