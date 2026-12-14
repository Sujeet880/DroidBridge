#ifndef CMTPBRIDGE_H
#define CMTPBRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    DB_MTP_OK = 0,
    DB_MTP_ERR_NO_DEVICE = 1,
    DB_MTP_ERR_CONNECTING = 2,
    DB_MTP_ERR_USB_DISCONNECTED = 3,
    DB_MTP_ERR_PTP = 4,
    DB_MTP_ERR_STORAGE_FULL = 5,
    DB_MTP_ERR_CANCELLED = 6,
    DB_MTP_ERR_INVALID_ARG = 7,
    DB_MTP_ERR_NOT_FOUND = 8,
    DB_MTP_ERR_GENERAL = 9
} db_mtp_status_t;

typedef struct db_mtp_session db_mtp_session_t;
typedef struct db_mtp_cancel_flag db_mtp_cancel_flag_t;

typedef struct {
    uint16_t vendor_id;
    uint16_t product_id;
    uint32_t bus_location;
    uint8_t devnum;
    char *vendor;
    char *product;
} db_mtp_raw_device_info_t;

typedef struct {
    char *manufacturer;
    char *model;
    char *friendly_name;
    char *device_version;
    bool supports_partial_read;
    bool supports_partial_write;
    bool supports_edit_objects;
    bool supports_move_object;
    bool supports_copy_object;
} db_mtp_device_details_t;

typedef struct {
    uint32_t storage_id;
    uint16_t access_capability;
    uint64_t max_capacity;
    uint64_t free_space_bytes;
    char *description;
    char *volume_identifier;
} db_mtp_storage_info_t;

typedef enum {
    DB_MTP_KIND_UNKNOWN = 0,
    DB_MTP_KIND_FOLDER = 1,
    DB_MTP_KIND_IMAGE = 2,
    DB_MTP_KIND_VIDEO = 3,
    DB_MTP_KIND_AUDIO = 4,
    DB_MTP_KIND_DOCUMENT = 5
} db_mtp_item_kind_t;

typedef struct {
    uint32_t item_id;
    uint32_t parent_id;
    uint32_t storage_id;
    char *filename;
    uint64_t filesize;
    int64_t modification_date;
    bool is_directory;
    db_mtp_item_kind_t kind;
} db_mtp_item_info_t;

typedef void (*db_mtp_progress_cb)(uint64_t sent, uint64_t total, void *context);

void db_mtp_init(void);

db_mtp_cancel_flag_t *db_mtp_cancel_flag_create(void);
void db_mtp_cancel_flag_cancel(db_mtp_cancel_flag_t *flag);
bool db_mtp_cancel_flag_is_cancelled(const db_mtp_cancel_flag_t *flag);
void db_mtp_cancel_flag_destroy(db_mtp_cancel_flag_t *flag);

db_mtp_status_t db_mtp_detect_devices(
    db_mtp_raw_device_info_t **out_devices,
    int *out_count,
    char **out_error_msg
);
void db_mtp_free_detected_devices(db_mtp_raw_device_info_t *devices, int count);

db_mtp_status_t db_mtp_open_session(
    uint32_t bus_location,
    uint8_t devnum,
    uint16_t vendor_id,
    uint16_t product_id,
    bool allow_vid_pid_fallback,
    db_mtp_session_t **out_session,
    db_mtp_device_details_t *out_details,
    char **out_error_msg
);
void db_mtp_free_device_details(db_mtp_device_details_t *details);
void db_mtp_close_session(db_mtp_session_t *session);

db_mtp_status_t db_mtp_list_storages(
    db_mtp_session_t *session,
    db_mtp_storage_info_t **out_storages,
    int *out_count,
    char **out_error_msg
);
void db_mtp_free_storages(db_mtp_storage_info_t *storages, int count);

db_mtp_status_t db_mtp_list_items(
    db_mtp_session_t *session,
    uint32_t storage_id,
    uint32_t parent_id,
    bool is_root,
    db_mtp_item_info_t **out_items,
    int *out_count,
    char **out_error_msg
);
db_mtp_status_t db_mtp_get_item_metadata(
    db_mtp_session_t *session,
    uint32_t item_id,
    db_mtp_item_info_t *out_item,
    char **out_error_msg
);
void db_mtp_free_items(db_mtp_item_info_t *items, int count);
void db_mtp_free_item_fields(db_mtp_item_info_t *item);

db_mtp_status_t db_mtp_create_folder(
    db_mtp_session_t *session,
    const char *name,
    uint32_t storage_id,
    uint32_t parent_id,
    bool parent_is_root,
    uint32_t *out_folder_id,
    char **out_error_msg
);

db_mtp_status_t db_mtp_rename_object(
    db_mtp_session_t *session,
    uint32_t item_id,
    const char *new_name,
    char **out_error_msg
);

db_mtp_status_t db_mtp_delete_object(
    db_mtp_session_t *session,
    uint32_t item_id,
    char **out_error_msg
);

db_mtp_status_t db_mtp_download_file(
    db_mtp_session_t *session,
    uint32_t item_id,
    const char *local_path,
    db_mtp_cancel_flag_t *cancel_flag,
    db_mtp_progress_cb progress_cb,
    void *progress_ctx,
    char **out_error_msg
);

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
);

db_mtp_status_t db_mtp_get_thumbnail(
    db_mtp_session_t *session,
    uint32_t item_id,
    uint8_t **out_data,
    size_t *out_size,
    bool *out_used_representative_sample,
    char **out_error_msg
);

void db_mtp_free_bytes(uint8_t *bytes);
void db_mtp_free_string(char *str);

#ifdef __cplusplus
}
#endif

#endif /* CMTPBRIDGE_H */
