#include <inttypes.h>
#include <libmtp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static void print_and_clear_errors(LIBMTP_mtpdevice_t *device) {
    if (device == NULL) {
        return;
    }
    LIBMTP_error_t *err = LIBMTP_Get_Errorstack(device);
    while (err != NULL) {
        fprintf(stderr, "  [libmtp error %d] %s\n",
                (int)err->errornumber,
                err->error_text != NULL ? err->error_text : "(no message)");
        err = err->next;
    }
    LIBMTP_Clear_Errorstack(device);
}

static void print_safe_string(const char *label, char *value) {
    if (value != NULL) {
        printf("%s: %s\n", label, value);
        LIBMTP_FreeMemory(value);
    } else {
        printf("%s: (unavailable)\n", label);
    }
}

static const char *raw_error_name(LIBMTP_error_number_t err) {
    switch (err) {
    case LIBMTP_ERROR_NONE:
        return "LIBMTP_ERROR_NONE";
    case LIBMTP_ERROR_GENERAL:
        return "LIBMTP_ERROR_GENERAL";
    case LIBMTP_ERROR_PTP_LAYER:
        return "LIBMTP_ERROR_PTP_LAYER";
    case LIBMTP_ERROR_USB_LAYER:
        return "LIBMTP_ERROR_USB_LAYER";
    case LIBMTP_ERROR_MEMORY_ALLOCATION:
        return "LIBMTP_ERROR_MEMORY_ALLOCATION";
    case LIBMTP_ERROR_NO_DEVICE_ATTACHED:
        return "LIBMTP_ERROR_NO_DEVICE_ATTACHED";
    case LIBMTP_ERROR_STORAGE_FULL:
        return "LIBMTP_ERROR_STORAGE_FULL";
    case LIBMTP_ERROR_CONNECTING:
        return "LIBMTP_ERROR_CONNECTING";
    case LIBMTP_ERROR_CANCELLED:
        return "LIBMTP_ERROR_CANCELLED";
    default:
        return "UNKNOWN";
    }
}

int main(void) {
    printf("DroidBridge M1-A MTP Diagnostic Probe (libmtp %s)\n", LIBMTP_VERSION_STRING);

    LIBMTP_Init();

    LIBMTP_raw_device_t *raw_devices = NULL;
    int num_devices = 0;
    LIBMTP_error_number_t detect_err = LIBMTP_Detect_Raw_Devices(&raw_devices, &num_devices);

    if (detect_err == LIBMTP_ERROR_NO_DEVICE_ATTACHED || num_devices <= 0) {
        printf("Raw MTP detection: no MTP devices attached (%s, count=%d)\n",
               raw_error_name(detect_err), num_devices);
        if (raw_devices != NULL) {
            LIBMTP_FreeMemory(raw_devices);
        }
        return 2;
    }

    if (detect_err != LIBMTP_ERROR_NONE) {
        fprintf(stderr, "Raw MTP detection failed: %s (%d)\n",
                raw_error_name(detect_err), (int)detect_err);
        if (raw_devices != NULL) {
            LIBMTP_FreeMemory(raw_devices);
        }
        return 1;
    }

    printf("Detected %d raw MTP device(s):\n", num_devices);
    for (int i = 0; i < num_devices; i++) {
        printf("  [%d] VID=0x%04x PID=0x%04x bus=%u dev=%u vendor=\"%s\" product=\"%s\"\n",
               i,
               raw_devices[i].device_entry.vendor_id,
               raw_devices[i].device_entry.product_id,
               raw_devices[i].bus_location,
               raw_devices[i].devnum,
               raw_devices[i].device_entry.vendor != NULL ? raw_devices[i].device_entry.vendor : "Unknown",
               raw_devices[i].device_entry.product != NULL ? raw_devices[i].device_entry.product : "Unknown");
    }

    printf("\nOpening uncached MTP session on device [0]...\n");
    LIBMTP_mtpdevice_t *device = LIBMTP_Open_Raw_Device_Uncached(&raw_devices[0]);
    LIBMTP_FreeMemory(raw_devices);
    raw_devices = NULL;

    if (device == NULL) {
        fprintf(stderr, "ERROR: Failed to open MTP session on device [0].\n");
        return 1;
    }
    printf("MTP session opened successfully.\n");

    print_safe_string("Manufacturer", LIBMTP_Get_Manufacturername(device));
    print_safe_string("Model", LIBMTP_Get_Modelname(device));
    print_safe_string("Friendly Name", LIBMTP_Get_Friendlyname(device));
    print_safe_string("Device Version", LIBMTP_Get_Deviceversion(device));
    print_and_clear_errors(device);

    printf("\nEnumerating storage volumes...\n");
    if (LIBMTP_Get_Storage(device, LIBMTP_STORAGE_SORTBY_NOTSORTED) != 0) {
        fprintf(stderr, "ERROR: LIBMTP_Get_Storage failed.\n");
        print_and_clear_errors(device);
        LIBMTP_Release_Device(device);
        return 1;
    }

    if (device->storage == NULL) {
        fprintf(stderr, "WARNING: Device reported 0 storage volumes (phone may be locked or in Charging-only mode).\n");
        print_and_clear_errors(device);
        LIBMTP_Release_Device(device);
        return 3;
    }

    int storage_count = 0;
    for (LIBMTP_devicestorage_t *st = device->storage; st != NULL; st = st->next) {
        storage_count++;
        double max_gib = (double)st->MaxCapacity / (1024.0 * 1024.0 * 1024.0);
        double free_gib = (double)st->FreeSpaceInBytes / (1024.0 * 1024.0 * 1024.0);
        printf("  Storage #%d: id=0x%08x desc=\"%s\" max=%" PRIu64 " B (%.2f GiB) free=%" PRIu64 " B (%.2f GiB)\n",
               storage_count,
               st->id,
               st->StorageDescription != NULL ? st->StorageDescription : "(unnamed)",
               st->MaxCapacity,
               max_gib,
               st->FreeSpaceInBytes,
               free_gib);

        printf("  Root directory listing for storage 0x%08x:\n", st->id);
        LIBMTP_file_t *entries = LIBMTP_Get_Files_And_Folders(
            device, st->id, LIBMTP_FILES_AND_FOLDERS_ROOT);

        if (entries == NULL) {
            printf("    (empty or unreadable)\n");
            print_and_clear_errors(device);
            continue;
        }

        int dir_count = 0;
        int file_count = 0;
        LIBMTP_file_t *cur = entries;
        while (cur != NULL) {
            LIBMTP_file_t *next = cur->next;
            if (cur->filetype == LIBMTP_FILETYPE_FOLDER) {
                dir_count++;
                printf("    [DIR ] id=0x%08x name=\"%s\"\n",
                       cur->item_id,
                       cur->filename != NULL ? cur->filename : "(unnamed)");
            } else {
                file_count++;
                printf("    [FILE] id=0x%08x size=%" PRIu64 " B name=\"%s\"\n",
                       cur->item_id,
                       cur->filesize,
                       cur->filename != NULL ? cur->filename : "(unnamed)");
            }
            LIBMTP_destroy_file_t(cur);
            cur = next;
        }
        printf("  Summary for storage 0x%08x: %d folder(s), %d file(s)\n",
               st->id, dir_count, file_count);
    }

    print_and_clear_errors(device);
    printf("\nClosing MTP session...\n");
    LIBMTP_Release_Device(device);
    printf("MTP session closed cleanly.\n");
    return 0;
}
