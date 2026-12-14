#include "CMTPBridge.h"

#include <libmtp.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct db_mtp_session {
    LIBMTP_mtpdevice_t *device;
    uint32_t bus_location;
    uint8_t devnum;
};

struct db_mtp_cancel_flag {
    atomic_bool cancelled;
};

typedef struct {
    db_mtp_cancel_flag_t *cancel_flag;
    db_mtp_progress_cb progress_cb;
    void *progress_ctx;
} db_mtp_progress_bridge_t;

static pthread_once_t g_init_once = PTHREAD_ONCE_INIT;

static void init_libmtp_once(void) {
    LIBMTP_Init();
}

void db_mtp_init(void) {
    pthread_once(&g_init_once, init_libmtp_once);
}

static char *dup_cstr_or_null(const char *src) {
    if (src == NULL) {
        return NULL;
    }
    return strdup(src);
}

static char *dup_libmtp_str_and_free(char *src) {
    if (src == NULL) {
        return NULL;
    }
    char *copy = strdup(src);
    LIBMTP_FreeMemory(src);
    return copy;
}

static db_mtp_status_t map_libmtp_error(LIBMTP_error_number_t err) {
    switch (err) {
    case LIBMTP_ERROR_NONE:
        return DB_MTP_OK;
    case LIBMTP_ERROR_NO_DEVICE_ATTACHED:
        return DB_MTP_ERR_NO_DEVICE;
    case LIBMTP_ERROR_CONNECTING:
        return DB_MTP_ERR_CONNECTING;
    case LIBMTP_ERROR_USB_LAYER:
        return DB_MTP_ERR_USB_DISCONNECTED;
    case LIBMTP_ERROR_PTP_LAYER:
        return DB_MTP_ERR_PTP;
    case LIBMTP_ERROR_STORAGE_FULL:
        return DB_MTP_ERR_STORAGE_FULL;
    case LIBMTP_ERROR_CANCELLED:
        return DB_MTP_ERR_CANCELLED;
    case LIBMTP_ERROR_GENERAL:
    case LIBMTP_ERROR_MEMORY_ALLOCATION:
    default:
        return DB_MTP_ERR_GENERAL;
    }
}

static db_mtp_status_t extract_session_error(
    db_mtp_session_t *session,
    db_mtp_status_t fallback_status,
    const char *fallback_msg,
    char **out_error_msg
) {
    LIBMTP_mtpdevice_t *device = session != NULL ? session->device : NULL;
    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }
    if (device == NULL) {
        if (out_error_msg != NULL && fallback_msg != NULL) {
            *out_error_msg = strdup(fallback_msg);
        }
        return fallback_status;
    }

    LIBMTP_error_t *stack = LIBMTP_Get_Errorstack(device);
    db_mtp_status_t chosen = fallback_status;

    if (stack == NULL) {
        if (out_error_msg != NULL && fallback_msg != NULL) {
            *out_error_msg = strdup(fallback_msg);
        }
    } else {
        size_t total_len = 0;
        for (LIBMTP_error_t *cur = stack; cur != NULL; cur = cur->next) {
            db_mtp_status_t mapped = map_libmtp_error(cur->errornumber);
            if (mapped == DB_MTP_ERR_CANCELLED ||
                mapped == DB_MTP_ERR_USB_DISCONNECTED ||
                mapped == DB_MTP_ERR_NO_DEVICE ||
                mapped == DB_MTP_ERR_STORAGE_FULL) {
                chosen = mapped;
            } else if (chosen == DB_MTP_ERR_GENERAL && mapped != DB_MTP_OK) {
                chosen = mapped;
            }
            if (cur->error_text != NULL) {
                total_len += strlen(cur->error_text) + 3;
                if (strstr(cur->error_text, "PTP_ERROR_IO") != NULL ||
                    strstr(cur->error_text, "No such device") != NULL ||
                    strstr(cur->error_text, "LIBUSB_ERROR_NO_DEVICE") != NULL ||
                    strstr(cur->error_text, "LIBUSB_ERROR_IO") != NULL) {
                    chosen = DB_MTP_ERR_USB_DISCONNECTED;
                }
            }
        }

        if (out_error_msg != NULL) {
            if (total_len > 0) {
                char *buf = (char *)calloc(total_len + 1, 1);
                if (buf != NULL) {
                    for (LIBMTP_error_t *cur = stack; cur != NULL; cur = cur->next) {
                        if (cur->error_text != NULL) {
                            if (buf[0] != '\0') {
                                strcat(buf, "; ");
                            }
                            strcat(buf, cur->error_text);
                        }
                    }
                    *out_error_msg = buf;
                }
            } else if (fallback_msg != NULL) {
                *out_error_msg = strdup(fallback_msg);
            }
        }

        LIBMTP_Clear_Errorstack(device);
    }

    if (chosen != DB_MTP_ERR_CANCELLED &&
        chosen != DB_MTP_ERR_STORAGE_FULL &&
        chosen != DB_MTP_ERR_USB_DISCONNECTED &&
        session != NULL &&
        LIBMTP_Check_Specific_Device((int)session->bus_location, (int)session->devnum) == 0) {
        chosen = DB_MTP_ERR_USB_DISCONNECTED;
    }

    return chosen;
}

static int libmtp_progress_trampoline(
    uint64_t const sent,
    uint64_t const total,
    void const * const data
) {
    if (data == NULL) {
        return 0;
    }
    const db_mtp_progress_bridge_t *bridge = (const db_mtp_progress_bridge_t *)data;
    if (bridge->progress_cb != NULL) {
        bridge->progress_cb(sent, total, bridge->progress_ctx);
    }
    if (bridge->cancel_flag != NULL &&
        atomic_load_explicit(&bridge->cancel_flag->cancelled, memory_order_acquire)) {
        return 1;
    }
    return 0;
}

db_mtp_cancel_flag_t *db_mtp_cancel_flag_create(void) {
    db_mtp_cancel_flag_t *flag = (db_mtp_cancel_flag_t *)calloc(1, sizeof(db_mtp_cancel_flag_t));
    if (flag != NULL) {
        atomic_init(&flag->cancelled, false);
    }
    return flag;
}

void db_mtp_cancel_flag_cancel(db_mtp_cancel_flag_t *flag) {
    if (flag != NULL) {
        atomic_store_explicit(&flag->cancelled, true, memory_order_release);
    }
}

bool db_mtp_cancel_flag_is_cancelled(const db_mtp_cancel_flag_t *flag) {
    if (flag == NULL) {
        return false;
    }
    return atomic_load_explicit(&flag->cancelled, memory_order_acquire);
}

void db_mtp_cancel_flag_destroy(db_mtp_cancel_flag_t *flag) {
    free(flag);
}

db_mtp_status_t db_mtp_detect_devices(
    db_mtp_raw_device_info_t **out_devices,
    int *out_count,
    char **out_error_msg
) {
    db_mtp_init();
    if (out_devices == NULL || out_count == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid output pointers for detect_devices");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    *out_devices = NULL;
    *out_count = 0;
    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    LIBMTP_raw_device_t *raw = NULL;
    int raw_count = 0;
    LIBMTP_error_number_t err = LIBMTP_Detect_Raw_Devices(&raw, &raw_count);

    if (err == LIBMTP_ERROR_NO_DEVICE_ATTACHED || raw_count <= 0) {
        if (raw != NULL) {
            LIBMTP_FreeMemory(raw);
        }
        return DB_MTP_OK;
    }

    if (err != LIBMTP_ERROR_NONE) {
        if (raw != NULL) {
            LIBMTP_FreeMemory(raw);
        }
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("LIBMTP_Detect_Raw_Devices failed");
        }
        return map_libmtp_error(err);
    }

    db_mtp_raw_device_info_t *list = (db_mtp_raw_device_info_t *)calloc(
        (size_t)raw_count, sizeof(db_mtp_raw_device_info_t));
    if (list == NULL) {
        LIBMTP_FreeMemory(raw);
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Memory allocation failed while copying raw devices");
        }
        return DB_MTP_ERR_GENERAL;
    }

    for (int i = 0; i < raw_count; i++) {
        list[i].vendor_id = raw[i].device_entry.vendor_id;
        list[i].product_id = raw[i].device_entry.product_id;
        list[i].bus_location = raw[i].bus_location;
        list[i].devnum = raw[i].devnum;
        list[i].vendor = dup_cstr_or_null(raw[i].device_entry.vendor);
        list[i].product = dup_cstr_or_null(raw[i].device_entry.product);
    }

    LIBMTP_FreeMemory(raw);
    *out_devices = list;
    *out_count = raw_count;
    return DB_MTP_OK;
}

void db_mtp_free_detected_devices(db_mtp_raw_device_info_t *devices, int count) {
    if (devices == NULL) {
        return;
    }
    for (int i = 0; i < count; i++) {
        free(devices[i].vendor);
        free(devices[i].product);
    }
    free(devices);
}

db_mtp_status_t db_mtp_open_session(
    uint32_t bus_location,
    uint8_t devnum,
    uint16_t vendor_id,
    uint16_t product_id,
    bool allow_vid_pid_fallback,
    db_mtp_session_t **out_session,
    db_mtp_device_details_t *out_details,
    char **out_error_msg
) {
    db_mtp_init();
    if (out_session == NULL || out_details == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid output pointers for open_session");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    *out_session = NULL;
    memset(out_details, 0, sizeof(*out_details));
    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    LIBMTP_raw_device_t *raw = NULL;
    int raw_count = 0;
    LIBMTP_error_number_t detect_err = LIBMTP_Detect_Raw_Devices(&raw, &raw_count);
    if (detect_err == LIBMTP_ERROR_NO_DEVICE_ATTACHED || raw_count <= 0) {
        if (raw != NULL) {
            LIBMTP_FreeMemory(raw);
        }
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("No MTP device attached");
        }
        return DB_MTP_ERR_NO_DEVICE;
    }
    if (detect_err != LIBMTP_ERROR_NONE) {
        if (raw != NULL) {
            LIBMTP_FreeMemory(raw);
        }
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Failed to detect raw MTP devices before open");
        }
        return map_libmtp_error(detect_err);
    }

    int target_index = -1;
    for (int i = 0; i < raw_count; i++) {
        if (raw[i].bus_location == bus_location &&
            raw[i].devnum == devnum &&
            raw[i].device_entry.vendor_id == vendor_id &&
            raw[i].device_entry.product_id == product_id) {
            target_index = i;
            break;
        }
    }

    if (target_index < 0 && allow_vid_pid_fallback) {
        for (int i = 0; i < raw_count; i++) {
            if (raw[i].device_entry.vendor_id == vendor_id &&
                raw[i].device_entry.product_id == product_id) {
                target_index = i;
                break;
            }
        }
    }

    if (target_index < 0) {
        LIBMTP_FreeMemory(raw);
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Target MTP device is no longer attached");
        }
        return DB_MTP_ERR_NO_DEVICE;
    }

    uint32_t actual_bus = raw[target_index].bus_location;
    uint8_t actual_dev = raw[target_index].devnum;
    LIBMTP_mtpdevice_t *mtp_dev = LIBMTP_Open_Raw_Device_Uncached(&raw[target_index]);
    LIBMTP_FreeMemory(raw);
    raw = NULL;

    if (mtp_dev == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("LIBMTP_Open_Raw_Device_Uncached returned NULL");
        }
        return DB_MTP_ERR_CONNECTING;
    }

    db_mtp_session_t *session = (db_mtp_session_t *)calloc(1, sizeof(db_mtp_session_t));
    if (session == NULL) {
        LIBMTP_Release_Device(mtp_dev);
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Memory allocation failed for session handle");
        }
        return DB_MTP_ERR_GENERAL;
    }
    session->device = mtp_dev;
    session->bus_location = actual_bus;
    session->devnum = actual_dev;

    out_details->manufacturer = dup_libmtp_str_and_free(LIBMTP_Get_Manufacturername(mtp_dev));
    out_details->model = dup_libmtp_str_and_free(LIBMTP_Get_Modelname(mtp_dev));
    out_details->friendly_name = dup_libmtp_str_and_free(LIBMTP_Get_Friendlyname(mtp_dev));
    out_details->device_version = dup_libmtp_str_and_free(LIBMTP_Get_Deviceversion(mtp_dev));
    out_details->supports_partial_read = LIBMTP_Check_Capability(mtp_dev, LIBMTP_DEVICECAP_GetPartialObject) != 0;
    out_details->supports_partial_write = LIBMTP_Check_Capability(mtp_dev, LIBMTP_DEVICECAP_SendPartialObject) != 0;
    out_details->supports_edit_objects = LIBMTP_Check_Capability(mtp_dev, LIBMTP_DEVICECAP_EditObjects) != 0;
    out_details->supports_move_object = LIBMTP_Check_Capability(mtp_dev, LIBMTP_DEVICECAP_MoveObject) != 0;
    out_details->supports_copy_object = LIBMTP_Check_Capability(mtp_dev, LIBMTP_DEVICECAP_CopyObject) != 0;
    LIBMTP_Clear_Errorstack(mtp_dev);

    *out_session = session;
    return DB_MTP_OK;
}

void db_mtp_free_device_details(db_mtp_device_details_t *details) {
    if (details == NULL) {
        return;
    }
    free(details->manufacturer);
    free(details->model);
    free(details->friendly_name);
    free(details->device_version);
    memset(details, 0, sizeof(*details));
}

void db_mtp_close_session(db_mtp_session_t *session) {
    if (session == NULL) {
        return;
    }
    if (session->device != NULL) {
        LIBMTP_Clear_Errorstack(session->device);
        LIBMTP_Release_Device(session->device);
        session->device = NULL;
    }
    free(session);
}

db_mtp_status_t db_mtp_list_storages(
    db_mtp_session_t *session,
    db_mtp_storage_info_t **out_storages,
    int *out_count,
    char **out_error_msg
) {
    if (session == NULL || session->device == NULL || out_storages == NULL || out_count == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid session or arguments for list_storages");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    *out_storages = NULL;
    *out_count = 0;
    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    if (LIBMTP_Get_Storage(session->device, LIBMTP_STORAGE_SORTBY_NOTSORTED) != 0) {
        return extract_session_error(
            session,
            DB_MTP_ERR_PTP,
            "LIBMTP_Get_Storage failed",
            out_error_msg);
    }

    int count = 0;
    for (LIBMTP_devicestorage_t *st = session->device->storage; st != NULL; st = st->next) {
        count++;
    }

    if (count == 0) {
        return DB_MTP_OK;
    }

    db_mtp_storage_info_t *list = (db_mtp_storage_info_t *)calloc(
        (size_t)count, sizeof(db_mtp_storage_info_t));
    if (list == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Memory allocation failed for storage list");
        }
        return DB_MTP_ERR_GENERAL;
    }

    int idx = 0;
    for (LIBMTP_devicestorage_t *st = session->device->storage; st != NULL; st = st->next) {
        list[idx].storage_id = st->id;
        list[idx].access_capability = st->AccessCapability;
        list[idx].max_capacity = st->MaxCapacity;
        list[idx].free_space_bytes = st->FreeSpaceInBytes;
        list[idx].description = dup_cstr_or_null(st->StorageDescription);
        list[idx].volume_identifier = dup_cstr_or_null(st->VolumeIdentifier);
        idx++;
    }

    *out_storages = list;
    *out_count = count;
    return DB_MTP_OK;
}

void db_mtp_free_storages(db_mtp_storage_info_t *storages, int count) {
    if (storages == NULL) {
        return;
    }
    for (int i = 0; i < count; i++) {
        free(storages[i].description);
        free(storages[i].volume_identifier);
    }
    free(storages);
}

static db_mtp_item_kind_t map_libmtp_kind(LIBMTP_filetype_t filetype) {
    if (filetype == LIBMTP_FILETYPE_FOLDER) {
        return DB_MTP_KIND_FOLDER;
    }
    if (LIBMTP_FILETYPE_IS_IMAGE(filetype)) {
        return DB_MTP_KIND_IMAGE;
    }
    if (LIBMTP_FILETYPE_IS_VIDEO(filetype) || LIBMTP_FILETYPE_IS_AUDIOVIDEO(filetype)) {
        return DB_MTP_KIND_VIDEO;
    }
    if (LIBMTP_FILETYPE_IS_AUDIO(filetype)) {
        return DB_MTP_KIND_AUDIO;
    }
    if (filetype == LIBMTP_FILETYPE_TEXT ||
        filetype == LIBMTP_FILETYPE_HTML ||
        filetype == LIBMTP_FILETYPE_XML ||
        filetype == LIBMTP_FILETYPE_DOC ||
        filetype == LIBMTP_FILETYPE_XLS ||
        filetype == LIBMTP_FILETYPE_PPT ||
        filetype == LIBMTP_FILETYPE_MHT) {
        return DB_MTP_KIND_DOCUMENT;
    }
    return DB_MTP_KIND_UNKNOWN;
}

static void copy_file_struct(const LIBMTP_file_t *src, db_mtp_item_info_t *dst) {
    dst->item_id = src->item_id;
    dst->parent_id = src->parent_id;
    dst->storage_id = src->storage_id;
    dst->filename = dup_cstr_or_null(src->filename);
    dst->filesize = src->filesize;
    dst->modification_date = (int64_t)src->modificationdate;
    dst->is_directory = (src->filetype == LIBMTP_FILETYPE_FOLDER);
    dst->kind = map_libmtp_kind(src->filetype);
}

db_mtp_status_t db_mtp_list_items(
    db_mtp_session_t *session,
    uint32_t storage_id,
    uint32_t parent_id,
    bool is_root,
    db_mtp_item_info_t **out_items,
    int *out_count,
    char **out_error_msg
) {
    if (session == NULL || session->device == NULL || out_items == NULL || out_count == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid session or arguments for list_items");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    *out_items = NULL;
    *out_count = 0;
    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    LIBMTP_Clear_Errorstack(session->device);
    uint32_t target_parent = is_root ? LIBMTP_FILES_AND_FOLDERS_ROOT : parent_id;
    LIBMTP_file_t *files = LIBMTP_Get_Files_And_Folders(session->device, storage_id, target_parent);

    if (files == NULL) {
        LIBMTP_error_t *stack = LIBMTP_Get_Errorstack(session->device);
        if (stack != NULL) {
            return extract_session_error(
                session,
                DB_MTP_ERR_PTP,
                "LIBMTP_Get_Files_And_Folders failed",
                out_error_msg);
        }
        return DB_MTP_OK;
    }

    int count = 0;
    for (LIBMTP_file_t *cur = files; cur != NULL; cur = cur->next) {
        count++;
    }

    db_mtp_item_info_t *list = (db_mtp_item_info_t *)calloc(
        (size_t)count, sizeof(db_mtp_item_info_t));
    if (list == NULL) {
        LIBMTP_file_t *cur = files;
        while (cur != NULL) {
            LIBMTP_file_t *next = cur->next;
            LIBMTP_destroy_file_t(cur);
            cur = next;
        }
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Memory allocation failed for item list");
        }
        return DB_MTP_ERR_GENERAL;
    }

    int idx = 0;
    LIBMTP_file_t *cur = files;
    while (cur != NULL) {
        LIBMTP_file_t *next = cur->next;
        copy_file_struct(cur, &list[idx]);
        LIBMTP_destroy_file_t(cur);
        idx++;
        cur = next;
    }

    *out_items = list;
    *out_count = count;
    return DB_MTP_OK;
}

db_mtp_status_t db_mtp_get_item_metadata(
    db_mtp_session_t *session,
    uint32_t item_id,
    db_mtp_item_info_t *out_item,
    char **out_error_msg
) {
    if (session == NULL || session->device == NULL || out_item == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid session or arguments for get_item_metadata");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    memset(out_item, 0, sizeof(*out_item));
    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    LIBMTP_Clear_Errorstack(session->device);
    LIBMTP_file_t *meta = LIBMTP_Get_Filemetadata(session->device, item_id);
    if (meta == NULL) {
        return extract_session_error(
            session,
            DB_MTP_ERR_NOT_FOUND,
            "MTP object not found",
            out_error_msg);
    }

    copy_file_struct(meta, out_item);
    LIBMTP_destroy_file_t(meta);
    return DB_MTP_OK;
}

void db_mtp_free_items(db_mtp_item_info_t *items, int count) {
    if (items == NULL) {
        return;
    }
    for (int i = 0; i < count; i++) {
        free(items[i].filename);
    }
    free(items);
}

void db_mtp_free_item_fields(db_mtp_item_info_t *item) {
    if (item == NULL) {
        return;
    }
    free(item->filename);
    memset(item, 0, sizeof(*item));
}

db_mtp_status_t db_mtp_create_folder(
    db_mtp_session_t *session,
    const char *name,
    uint32_t storage_id,
    uint32_t parent_id,
    bool parent_is_root,
    uint32_t *out_folder_id,
    char **out_error_msg
) {
    if (session == NULL || session->device == NULL || name == NULL || name[0] == '\0' || out_folder_id == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid session or arguments for create_folder");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    *out_folder_id = 0;
    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    char *mutable_name = strdup(name);
    if (mutable_name == NULL) {
        return DB_MTP_ERR_GENERAL;
    }

    LIBMTP_Clear_Errorstack(session->device);
    uint32_t target_parent = parent_is_root ? LIBMTP_FILES_AND_FOLDERS_ROOT : parent_id;
    uint32_t folder_id = LIBMTP_Create_Folder(session->device, mutable_name, target_parent, storage_id);
    free(mutable_name);

    if (folder_id == 0) {
        return extract_session_error(
            session,
            DB_MTP_ERR_PTP,
            "LIBMTP_Create_Folder failed",
            out_error_msg);
    }

    *out_folder_id = folder_id;
    return DB_MTP_OK;
}

db_mtp_status_t db_mtp_rename_object(
    db_mtp_session_t *session,
    uint32_t item_id,
    const char *new_name,
    char **out_error_msg
) {
    if (session == NULL || session->device == NULL || new_name == NULL || new_name[0] == '\0') {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid session or arguments for rename_object");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    char *mutable_name = strdup(new_name);
    if (mutable_name == NULL) {
        return DB_MTP_ERR_GENERAL;
    }

    LIBMTP_Clear_Errorstack(session->device);
    int rc = LIBMTP_Set_Object_Filename(session->device, item_id, mutable_name);
    free(mutable_name);

    if (rc != 0) {
        return extract_session_error(
            session,
            DB_MTP_ERR_PTP,
            "LIBMTP_Set_Object_Filename failed",
            out_error_msg);
    }

    return DB_MTP_OK;
}

db_mtp_status_t db_mtp_delete_object(
    db_mtp_session_t *session,
    uint32_t item_id,
    char **out_error_msg
) {
    if (session == NULL || session->device == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid session for delete_object");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    LIBMTP_Clear_Errorstack(session->device);
    int rc = LIBMTP_Delete_Object(session->device, item_id);
    if (rc != 0) {
        return extract_session_error(
            session,
            DB_MTP_ERR_PTP,
            "LIBMTP_Delete_Object failed",
            out_error_msg);
    }

    return DB_MTP_OK;
}

db_mtp_status_t db_mtp_download_file(
    db_mtp_session_t *session,
    uint32_t item_id,
    const char *local_path,
    db_mtp_cancel_flag_t *cancel_flag,
    db_mtp_progress_cb progress_cb,
    void *progress_ctx,
    char **out_error_msg
) {
    if (session == NULL || session->device == NULL || local_path == NULL || local_path[0] == '\0') {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid session or path for download_file");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    if (cancel_flag != NULL && db_mtp_cancel_flag_is_cancelled(cancel_flag)) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Transfer cancelled before start");
        }
        return DB_MTP_ERR_CANCELLED;
    }

    db_mtp_progress_bridge_t bridge = {
        .cancel_flag = cancel_flag,
        .progress_cb = progress_cb,
        .progress_ctx = progress_ctx
    };

    LIBMTP_Clear_Errorstack(session->device);
    int rc = LIBMTP_Get_File_To_File(
        session->device,
        item_id,
        local_path,
        libmtp_progress_trampoline,
        &bridge);

    if (rc != 0) {
        if (cancel_flag != NULL && db_mtp_cancel_flag_is_cancelled(cancel_flag)) {
            LIBMTP_Clear_Errorstack(session->device);
            if (out_error_msg != NULL) {
                *out_error_msg = strdup("Download cancelled");
            }
            return DB_MTP_ERR_CANCELLED;
        }
        return extract_session_error(
            session,
            DB_MTP_ERR_PTP,
            "LIBMTP_Get_File_To_File failed",
            out_error_msg);
    }

    return DB_MTP_OK;
}

db_mtp_status_t db_mtp_upload_file(
    db_mtp_session_t *session,
    const char *local_path,
    const char *remote_name,
    uint64_t file_size,
    uint32_t storage_id,
    uint32_t parent_id,
    bool parent_is_root,
    db_mtp_cancel_flag_t *cancel_flag,
    db_mtp_progress_cb progress_cb,
    void *progress_ctx,
    uint32_t *out_item_id,
    char **out_error_msg
) {
    if (session == NULL || session->device == NULL ||
        local_path == NULL || local_path[0] == '\0' ||
        remote_name == NULL || remote_name[0] == '\0' ||
        out_item_id == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid session or arguments for upload_file");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    *out_item_id = 0;
    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    if (cancel_flag != NULL && db_mtp_cancel_flag_is_cancelled(cancel_flag)) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Transfer cancelled before start");
        }
        return DB_MTP_ERR_CANCELLED;
    }

    LIBMTP_file_t *meta = LIBMTP_new_file_t();
    if (meta == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("LIBMTP_new_file_t returned NULL");
        }
        return DB_MTP_ERR_GENERAL;
    }

    meta->filename = strdup(remote_name);
    if (meta->filename == NULL) {
        LIBMTP_destroy_file_t(meta);
        return DB_MTP_ERR_GENERAL;
    }
    meta->filesize = file_size;
    meta->filetype = LIBMTP_FILETYPE_UNKNOWN;
    meta->storage_id = storage_id;
    meta->parent_id = parent_is_root ? LIBMTP_FILES_AND_FOLDERS_ROOT : parent_id;

    db_mtp_progress_bridge_t bridge = {
        .cancel_flag = cancel_flag,
        .progress_cb = progress_cb,
        .progress_ctx = progress_ctx
    };

    LIBMTP_Clear_Errorstack(session->device);
    int rc = LIBMTP_Send_File_From_File(
        session->device,
        local_path,
        meta,
        libmtp_progress_trampoline,
        &bridge);

    uint32_t created_id = meta->item_id;
    LIBMTP_destroy_file_t(meta);

    if (rc != 0) {
        *out_item_id = created_id;
        if (cancel_flag != NULL && db_mtp_cancel_flag_is_cancelled(cancel_flag)) {
            LIBMTP_Clear_Errorstack(session->device);
            if (out_error_msg != NULL) {
                *out_error_msg = strdup("Upload cancelled");
            }
            return DB_MTP_ERR_CANCELLED;
        }
        return extract_session_error(
            session,
            DB_MTP_ERR_PTP,
            "LIBMTP_Send_File_From_File failed",
            out_error_msg);
    }

    *out_item_id = created_id;
    return DB_MTP_OK;
}

db_mtp_status_t db_mtp_get_thumbnail(
    db_mtp_session_t *session,
    uint32_t item_id,
    uint8_t **out_data,
    size_t *out_size,
    bool *out_used_representative_sample,
    char **out_error_msg
) {
    if (session == NULL || session->device == NULL || out_data == NULL || out_size == NULL) {
        if (out_error_msg != NULL) {
            *out_error_msg = strdup("Invalid session or arguments for get_thumbnail");
        }
        return DB_MTP_ERR_INVALID_ARG;
    }

    *out_data = NULL;
    *out_size = 0;
    if (out_used_representative_sample != NULL) {
        *out_used_representative_sample = false;
    }
    if (out_error_msg != NULL) {
        *out_error_msg = NULL;
    }

    LIBMTP_Clear_Errorstack(session->device);
    unsigned char *thumb_data = NULL;
    unsigned int thumb_size = 0;
    int rc = LIBMTP_Get_Thumbnail(session->device, item_id, &thumb_data, &thumb_size);
    if (rc == 0 && thumb_data != NULL && thumb_size > 0) {
        uint8_t *copy = (uint8_t *)malloc((size_t)thumb_size);
        if (copy == NULL) {
            free(thumb_data);
            return DB_MTP_ERR_GENERAL;
        }
        memcpy(copy, thumb_data, (size_t)thumb_size);
        free(thumb_data);
        *out_data = copy;
        *out_size = (size_t)thumb_size;
        return DB_MTP_OK;
    }
    if (thumb_data != NULL) {
        free(thumb_data);
        thumb_data = NULL;
    }

    // Check if Get_Thumbnail failed due to physical disconnect before trying fallback
    char *tmp_err = NULL;
    db_mtp_status_t err_status = extract_session_error(session, DB_MTP_ERR_PTP, "LIBMTP_Get_Thumbnail failed", &tmp_err);
    if (err_status == DB_MTP_ERR_USB_DISCONNECTED || err_status == DB_MTP_ERR_NO_DEVICE) {
        if (out_error_msg != NULL) {
            *out_error_msg = tmp_err;
        } else {
            free(tmp_err);
        }
        return err_status;
    }
    free(tmp_err);
    tmp_err = NULL;

    // Fallback to LIBMTP_Get_Representative_Sample
    LIBMTP_Clear_Errorstack(session->device);
    LIBMTP_filesampledata_t *sample = LIBMTP_new_filesampledata_t();
    if (sample != NULL) {
        int sample_rc = LIBMTP_Get_Representative_Sample(session->device, item_id, sample);
        if (sample_rc == 0 && sample->data != NULL && sample->size > 0) {
            uint8_t *copy = (uint8_t *)malloc((size_t)sample->size);
            if (copy == NULL) {
                LIBMTP_destroy_filesampledata_t(sample);
                return DB_MTP_ERR_GENERAL;
            }
            memcpy(copy, sample->data, (size_t)sample->size);
            *out_data = copy;
            *out_size = (size_t)sample->size;
            if (out_used_representative_sample != NULL) {
                *out_used_representative_sample = true;
            }
            LIBMTP_destroy_filesampledata_t(sample);
            return DB_MTP_OK;
        }
        LIBMTP_destroy_filesampledata_t(sample);

        err_status = extract_session_error(session, DB_MTP_ERR_PTP, "LIBMTP_Get_Representative_Sample failed", &tmp_err);
        if (err_status == DB_MTP_ERR_USB_DISCONNECTED || err_status == DB_MTP_ERR_NO_DEVICE) {
            if (out_error_msg != NULL) {
                *out_error_msg = tmp_err;
            } else {
                free(tmp_err);
            }
            return err_status;
        }
        free(tmp_err);
    }

    LIBMTP_Clear_Errorstack(session->device);
    return DB_MTP_OK;
}

void db_mtp_free_bytes(uint8_t *bytes) {
    free(bytes);
}

void db_mtp_free_string(char *str) {
    free(str);
}
