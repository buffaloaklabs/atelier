import Foundation

/// What a sentence shared by the Mac app, the phone app and the headset calls the machine it is read on (decision 1781).
public enum ThisDevice {
    #if os(macOS)
        /// "this Mac" on a Mac, "this device" anywhere else, an iPhone and an iPad being one app.
        public static let name = "this Mac"
    #else
        /// "this Mac" on a Mac, "this device" anywhere else, an iPhone and an iPad being one app.
        public static let name = "this device"
    #endif
}
