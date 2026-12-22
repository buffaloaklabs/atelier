#if os(macOS)
    import SwiftUI

    extension View {
        /// Crops a filled image to a rounded `width` by `height` thumbnail, its clicks and focus ring included.
        /// Clipping crops only the drawing: without the content shape, a wide photo's hidden sides still take the clicks
        /// meant for the thumbnails beside it.
        func croppedThumbnail(width: CGFloat, height: CGFloat, cornerRadius: CGFloat) -> some View {
            let shape = RoundedRectangle(cornerRadius: cornerRadius)
            return frame(width: width, height: height)
                .clipShape(shape)
                .contentShape([.interaction, .focusEffect], shape)
        }
    }
#endif
