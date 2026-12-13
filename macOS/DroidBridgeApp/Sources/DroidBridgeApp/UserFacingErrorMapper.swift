import DroidBridgeTransfer
import Foundation

public enum UserFacingErrorMapper {
    public static func message(for error: Error) -> String {
        if let transferError = error as? TransferError {
            switch transferError {
            case .deviceUnavailable, .deviceDisconnected:
                return "Couldn't connect to your phone. Reconnect the USB cable and try again."
            case .deviceBusy:
                return "Your phone is currently busy with another operation. Wait a moment and try again."
            case .sessionClosed:
                return "Your phone connection closed. Reconnect or refresh to continue."
            case .sessionOpenFailed:
                return "Couldn't connect to your phone. Unlock it, select File Transfer, and try again."
            case .sessionRecoveryRequired:
                return "The connection needs a quick reset after cancelling. Click Recover Connection to continue."
            case .storageNotFound:
                return "Phone storage isn't available yet. Unlock your phone and select File Transfer."
            case .itemNotFound:
                return "That file or folder could not be found on your phone."
            case .destinationAlreadyExists(let name):
                return "\"\(name)\" already exists in the destination folder."
            case .invalidItemName:
                return "That file or folder name contains unsupported characters."
            case .nonEmptyDirectory:
                return "Only empty folders can be removed directly."
            case .unsupportedOperation:
                return "This action isn't supported for the selected item."
            case .cancelled:
                return "Transfer cancelled."
            case .ioFailure:
                return "Couldn't complete the transfer. Check the USB cable and try again."
            case .invalidLocalFile:
                return "The selected file on your Mac couldn't be read."
            case .storageFull:
                return "There isn't enough free space on your phone for this transfer."
            }
        }

        if let cocoa = error as? CocoaError {
            switch cocoa.code {
            case .fileReadNoPermission, .fileWriteNoPermission:
                return "macOS denied permission for this folder. Choose an accessible folder and try again."
            case .fileNoSuchFile, .fileReadNoSuchFile:
                return "That folder or file no longer exists on your Mac."
            default:
                break
            }
        }

        return "Something went wrong. Check your USB connection and try again."
    }
}
