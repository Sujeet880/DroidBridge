package com.droidbridge.android.ui

import android.net.Uri
import android.os.Build
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.droidbridge.android.data.DeviceRepository
import com.droidbridge.android.data.SettingsRepository
import com.droidbridge.android.data.remotefs.RemoteBrowseRepository
import com.droidbridge.android.data.remotefs.RemoteFsResult
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.network.protocol.RemoteEntryDto
import com.droidbridge.android.network.protocol.RemoteGrantDto
import com.droidbridge.android.ui.screens.ReceivingDestinationMode
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

import java.io.File

enum class BrowseViewMode { LIST, GRID }
enum class BrowseSortBy { NAME, SIZE, DATE }

data class BrowseMacUiState(
    val selectedDevice: MacDevice? = null,
    val connectedMacs: List<MacDevice> = emptyList(),
    val grants: List<RemoteGrantDto> = emptyList(),
    val selectedGrant: RemoteGrantDto? = null,
    val currentPath: List<String> = emptyList(),
    val searchQuery: String = "",
    val viewMode: BrowseViewMode = BrowseViewMode.LIST,
    val sortBy: BrowseSortBy = BrowseSortBy.NAME,
    val selectedEntryNames: Set<String> = emptySet(),
    val entries: List<RemoteEntryDto> = emptyList(),
    val nextCursor: String? = null,
    val isLoading: Boolean = false,
    val isLoadingMore: Boolean = false,
    val errorMessage: String? = null,
    val isUnsupported: Boolean = false,
    val statusMessage: String? = null,
    val thumbnails: Map<String, ByteArray> = emptyMap(),
    val isPreviewLoading: Boolean = false,
    val previewEntry: RemoteEntryDto? = null,
    val previewFile: File? = null,
)

class BrowseMacViewModel(
    private val deviceRepository: DeviceRepository,
    private val remoteBrowseRepository: RemoteBrowseRepository,
    private val settingsRepository: SettingsRepository,
) : ViewModel() {

    private val _uiState = MutableStateFlow(
        BrowseMacUiState(
            selectedDevice = deviceRepository.selectedDevice.value,
            viewMode = if (settingsRepository.browseViewMode.value == "grid") BrowseViewMode.GRID else BrowseViewMode.LIST,
            sortBy = parseSortBy(settingsRepository.browseSortBy.value),
        ),
    )
    val uiState: StateFlow<BrowseMacUiState> = _uiState.asStateFlow()

    init {
        viewModelScope.launch {
            deviceRepository.devices.collect { allDevices ->
                val connected = allDevices.filter { it.connectionState == DeviceConnectionState.CONNECTED }
                _uiState.update { it.copy(connectedMacs = connected) }
            }
        }
        viewModelScope.launch {
            deviceRepository.selectedDevice.collect { device ->
                val previousId = _uiState.value.selectedDevice?.id
                val changedDevice = previousId != device?.id
                _uiState.update { state ->
                    if (changedDevice || device?.connectionState != DeviceConnectionState.CONNECTED) {
                        state.copy(
                            selectedDevice = device,
                            grants = if (changedDevice) emptyList() else state.grants,
                            selectedGrant = if (changedDevice) null else state.selectedGrant,
                            currentPath = if (changedDevice) emptyList() else state.currentPath,
                            selectedEntryNames = emptySet(),
                            entries = if (changedDevice) emptyList() else state.entries,
                            nextCursor = if (changedDevice) null else state.nextCursor,
                            errorMessage = null,
                            isUnsupported = false,
                        )
                    } else {
                        state.copy(selectedDevice = device)
                    }
                }
                if (device?.connectionState == DeviceConnectionState.CONNECTED &&
                    (changedDevice || _uiState.value.grants.isEmpty())
                ) {
                    loadGrants()
                }
            }
        }
    }

    fun switchDevice(macId: String) {
        deviceRepository.selectDevice(macId)
    }

    fun setViewMode(mode: BrowseViewMode) {
        settingsRepository.updateBrowseViewMode(if (mode == BrowseViewMode.GRID) "grid" else "list")
        _uiState.update { it.copy(viewMode = mode) }
    }

    fun setSortBy(sortBy: BrowseSortBy) {
        val raw = when (sortBy) {
            BrowseSortBy.NAME -> "name"
            BrowseSortBy.SIZE -> "size"
            BrowseSortBy.DATE -> "date"
        }
        settingsRepository.updateBrowseSortBy(raw)
        _uiState.update { state ->
            state.copy(
                sortBy = sortBy,
                entries = sortEntries(state.entries, sortBy),
            )
        }
    }

    fun toggleSelection(entryName: String) {
        _uiState.update { state ->
            val next = if (entryName in state.selectedEntryNames) {
                state.selectedEntryNames - entryName
            } else {
                state.selectedEntryNames + entryName
            }
            state.copy(selectedEntryNames = next)
        }
    }

    fun selectAllFiles() {
        _uiState.update { state ->
            state.copy(
                selectedEntryNames = state.entries
                    .filter { it.kind == "file" && it.canRead }
                    .map { it.name }
                    .toSet(),
            )
        }
    }

    fun clearSelection() {
        _uiState.update { it.copy(selectedEntryNames = emptySet()) }
    }

    fun downloadSelected() {
        val state = _uiState.value
        val selected = state.entries.filter { it.name in state.selectedEntryNames && it.kind == "file" && it.canRead }
        if (selected.isEmpty()) return
        selected.forEach { downloadFile(it) }
        _uiState.update {
            it.copy(
                selectedEntryNames = emptySet(),
                statusMessage = "Queued ${selected.size} file(s) for download…",
            )
        }
    }

    fun loadGrants() {
        val device = _uiState.value.selectedDevice ?: return
        if (device.connectionState != DeviceConnectionState.CONNECTED) return
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true, errorMessage = null, isUnsupported = false) }
            when (val res = remoteBrowseRepository.listGrants(device.id)) {
                is RemoteFsResult.Success -> {
                    _uiState.update {
                        it.copy(
                            grants = res.data,
                            selectedGrant = null,
                            currentPath = emptyList(),
                            entries = emptyList(),
                            nextCursor = null,
                            isLoading = false,
                            errorMessage = null,
                            isUnsupported = false,
                        )
                    }
                }
                is RemoteFsResult.Error -> {
                    _uiState.update {
                        it.copy(
                            isLoading = false,
                            errorMessage = res.message,
                            isUnsupported = res.isUnsupported,
                        )
                    }
                }
            }
        }
    }

    fun openGrant(grant: RemoteGrantDto) {
        _uiState.update {
            it.copy(
                selectedGrant = grant,
                currentPath = emptyList(),
                searchQuery = "",
                entries = emptyList(),
                nextCursor = null,
                thumbnails = emptyMap(),
                errorMessage = null,
            )
        }
        loadDirectory(grant.grantId, emptyList(), query = "", cursor = null, append = false)
    }

    fun openDirectory(name: String) {
        val grant = _uiState.value.selectedGrant ?: return
        val nextPath = _uiState.value.currentPath + name
        _uiState.update { it.copy(searchQuery = "") }
        loadDirectory(grant.grantId, nextPath, query = "", cursor = null, append = false)
    }

    fun updateSearchQuery(query: String) {
        val grant = _uiState.value.selectedGrant ?: return
        val trimmed = query.take(128)
        _uiState.update { it.copy(searchQuery = trimmed) }
        loadDirectory(grant.grantId, _uiState.value.currentPath, query = trimmed, cursor = null, append = false)
    }

    fun navigateToBreadcrumb(index: Int) {
        val grant = _uiState.value.selectedGrant ?: return
        if (index < 0) {
            _uiState.update {
                it.copy(
                    selectedGrant = null,
                    currentPath = emptyList(),
                    searchQuery = "",
                    entries = emptyList(),
                    nextCursor = null,
                    errorMessage = null,
                )
            }
            return
        }
        val nextPath = _uiState.value.currentPath.take(index)
        _uiState.update { it.copy(searchQuery = "") }
        loadDirectory(grant.grantId, nextPath, query = "", cursor = null, append = false)
    }

    fun navigateUp(): Boolean {
        val state = _uiState.value
        val grant = state.selectedGrant ?: return false
        return if (state.currentPath.isNotEmpty()) {
            _uiState.update { it.copy(searchQuery = "") }
            loadDirectory(grant.grantId, state.currentPath.dropLast(1), query = "", cursor = null, append = false)
            true
        } else {
            _uiState.update {
                it.copy(
                    selectedGrant = null,
                    searchQuery = "",
                    entries = emptyList(),
                    nextCursor = null,
                    errorMessage = null,
                )
            }
            true
        }
    }

    fun loadMore() {
        val state = _uiState.value
        val grant = state.selectedGrant ?: return
        val cursor = state.nextCursor ?: return
        if (state.isLoadingMore || state.isLoading) return
        loadDirectory(grant.grantId, state.currentPath, query = state.searchQuery, cursor = cursor, append = true)
    }

    fun refreshCurrent() {
        val state = _uiState.value
        val grant = state.selectedGrant
        if (grant == null) {
            loadGrants()
        } else {
            loadDirectory(grant.grantId, state.currentPath, query = state.searchQuery, cursor = null, append = false)
        }
    }

    fun downloadFile(entry: RemoteEntryDto) {
        val state = _uiState.value
        val device = state.selectedDevice ?: return
        val grant = state.selectedGrant ?: return
        val safUri = settingsRepository.safDestinationTreeUri.value
        val mode = when {
            !safUri.isNullOrBlank() -> ReceivingDestinationMode.SAF_TREE
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> ReceivingDestinationMode.MEDIA_STORE_DOWNLOADS
            else -> {
                _uiState.update {
                    it.copy(errorMessage = "Select a receiving folder in Settings first.")
                }
                return
            }
        }
        val sessionId = remoteBrowseRepository.startDownload(
            macId = device.id,
            grantId = grant.grantId,
            path = state.currentPath + entry.name,
            entry = entry,
            destinationMode = mode,
            safTreeUri = safUri,
        )
        if (sessionId != null) {
            _uiState.update { it.copy(statusMessage = "Downloading ${entry.name}…") }
        } else {
            _uiState.update { it.copy(errorMessage = "Could not start download.") }
        }
    }

    fun uploadFile(uri: Uri, displayName: String, sizeBytes: Long?) {
        val state = _uiState.value
        val device = state.selectedDevice ?: return
        val grant = state.selectedGrant ?: return
        if (grant.access != "read_write") {
            _uiState.update { it.copy(errorMessage = "This Mac folder is read-only.") }
            return
        }
        val sessionId = remoteBrowseRepository.startUpload(
            macId = device.id,
            grantId = grant.grantId,
            parentPath = state.currentPath,
            localUri = uri,
            displayName = displayName,
            sizeBytes = sizeBytes,
        )
        if (sessionId != null) {
            _uiState.update { it.copy(statusMessage = "Uploading $displayName…") }
        } else {
            _uiState.update { it.copy(errorMessage = "Could not start upload.") }
        }
    }

    fun createFolder(name: String) {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return
        val state = _uiState.value
        val device = state.selectedDevice ?: return
        val grant = state.selectedGrant ?: return
        viewModelScope.launch {
            when (val res = remoteBrowseRepository.createDirectory(device.id, grant.grantId, state.currentPath + trimmed)) {
                is RemoteFsResult.Success -> {
                    _uiState.update { it.copy(statusMessage = "Created folder \"$trimmed\"") }
                    loadDirectory(grant.grantId, state.currentPath, query = state.searchQuery, cursor = null, append = false)
                }
                is RemoteFsResult.Error -> _uiState.update { it.copy(errorMessage = res.message) }
            }
        }
    }

    fun renameEntry(entry: RemoteEntryDto, newName: String) {
        val trimmed = newName.trim()
        if (trimmed.isEmpty() || trimmed == entry.name) return
        val state = _uiState.value
        val device = state.selectedDevice ?: return
        val grant = state.selectedGrant ?: return
        viewModelScope.launch {
            when (
                val res = remoteBrowseRepository.renameEntry(
                    macId = device.id,
                    grantId = grant.grantId,
                    path = state.currentPath + entry.name,
                    newName = trimmed,
                    expectedModifiedAtEpochMs = entry.modifiedAtEpochMs,
                )
            ) {
                is RemoteFsResult.Success -> {
                    _uiState.update { it.copy(statusMessage = "Renamed to \"$trimmed\"") }
                    loadDirectory(grant.grantId, state.currentPath, query = state.searchQuery, cursor = null, append = false)
                }
                is RemoteFsResult.Error -> _uiState.update { it.copy(errorMessage = res.message) }
            }
        }
    }

    fun deleteEntry(entry: RemoteEntryDto) {
        val state = _uiState.value
        val device = state.selectedDevice ?: return
        val grant = state.selectedGrant ?: return
        viewModelScope.launch {
            when (
                val res = remoteBrowseRepository.deleteEntry(
                    macId = device.id,
                    grantId = grant.grantId,
                    path = state.currentPath + entry.name,
                    expectedModifiedAtEpochMs = entry.modifiedAtEpochMs,
                )
            ) {
                is RemoteFsResult.Success -> {
                    _uiState.update { it.copy(statusMessage = "Deleted \"${entry.name}\"") }
                    loadDirectory(grant.grantId, state.currentPath, query = state.searchQuery, cursor = null, append = false)
                }
                is RemoteFsResult.Error -> _uiState.update { it.copy(errorMessage = res.message) }
            }
        }
    }

    fun openPreview(entry: RemoteEntryDto) {
        val state = _uiState.value
        val device = state.selectedDevice ?: return
        val grant = state.selectedGrant ?: return
        viewModelScope.launch {
            _uiState.update { it.copy(isPreviewLoading = true, errorMessage = null) }
            when (
                val res = remoteBrowseRepository.preparePreviewFile(
                    macId = device.id,
                    grantId = grant.grantId,
                    path = state.currentPath + entry.name,
                    entry = entry,
                )
            ) {
                is RemoteFsResult.Success -> {
                    _uiState.update {
                        it.copy(
                            isPreviewLoading = false,
                            previewEntry = entry,
                            previewFile = res.data,
                        )
                    }
                }
                is RemoteFsResult.Error -> {
                    _uiState.update {
                        it.copy(
                            isPreviewLoading = false,
                            errorMessage = res.message,
                        )
                    }
                }
            }
        }
    }

    fun dismissPreview() {
        val file = _uiState.value.previewFile
        _uiState.update { it.copy(previewEntry = null, previewFile = null) }
        file?.delete()
    }

    fun clearStatusMessage() {
        _uiState.update { it.copy(statusMessage = null) }
    }

    private fun loadDirectory(
        grantId: String,
        path: List<String>,
        query: String,
        cursor: String?,
        append: Boolean,
    ) {
        val device = _uiState.value.selectedDevice ?: return
        viewModelScope.launch {
            _uiState.update {
                if (append) {
                    it.copy(isLoadingMore = true, errorMessage = null)
                } else {
                    it.copy(isLoading = true, currentPath = path, errorMessage = null)
                }
            }
            when (
                val res = remoteBrowseRepository.listDirectory(
                    macId = device.id,
                    grantId = grantId,
                    path = path,
                    query = query,
                    cursor = cursor,
                )
            ) {
                is RemoteFsResult.Success -> {
                    val newEntries = res.data.entries
                    _uiState.update { state ->
                        val merged = if (append) state.entries + newEntries else newEntries
                        state.copy(
                            currentPath = path,
                            selectedEntryNames = emptySet(),
                            entries = sortEntries(merged, state.sortBy),
                            nextCursor = res.data.nextCursor,
                            isLoading = false,
                            isLoadingMore = false,
                            errorMessage = null,
                        )
                    }
                    prefetchThumbnails(device.id, grantId, path, newEntries)
                }
                is RemoteFsResult.Error -> {
                    if (res.isCursorExpired && append) {
                        loadDirectory(grantId, path, query = query, cursor = null, append = false)
                    } else {
                        _uiState.update {
                            it.copy(
                                isLoading = false,
                                isLoadingMore = false,
                                errorMessage = res.message,
                            )
                        }
                    }
                }
            }
        }
    }

    private fun prefetchThumbnails(
        macId: String,
        grantId: String,
        path: List<String>,
        entries: List<RemoteEntryDto>,
    ) {
        entries.filter { it.hasThumbnail && it.kind == "file" }.take(24).forEach { entry ->
            val key = entryKey(grantId, path, entry.name)
            if (_uiState.value.thumbnails.containsKey(key)) return@forEach
            viewModelScope.launch {
                val bytes = remoteBrowseRepository.loadThumbnail(macId, grantId, path + entry.name) ?: return@launch
                _uiState.update { state ->
                    state.copy(thumbnails = state.thumbnails + (key to bytes))
                }
            }
        }
    }

    fun entryKey(grantId: String, path: List<String>, name: String): String =
        "$grantId|${(path + name).joinToString("/")}"

    private fun parseSortBy(raw: String): BrowseSortBy = when (raw) {
        "size" -> BrowseSortBy.SIZE
        "date" -> BrowseSortBy.DATE
        else -> BrowseSortBy.NAME
    }

    private fun sortEntries(entries: List<RemoteEntryDto>, sortBy: BrowseSortBy): List<RemoteEntryDto> {
        val comparator = when (sortBy) {
            BrowseSortBy.NAME -> compareBy<RemoteEntryDto>({ it.kind != "directory" }, { it.name.lowercase() })
            BrowseSortBy.SIZE -> compareBy<RemoteEntryDto>({ it.kind != "directory" }, { -it.sizeBytes }, { it.name.lowercase() })
            BrowseSortBy.DATE -> compareBy<RemoteEntryDto>({ it.kind != "directory" }, { -it.modifiedAtEpochMs }, { it.name.lowercase() })
        }
        return entries.sortedWith(comparator)
    }
}
