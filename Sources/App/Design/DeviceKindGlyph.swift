extension DeviceKind {
    /// Which member of the frosted-glass device glyph family draws this kind.
    /// `DeviceTransport` names the glyphs; the mapping follows what the object
    /// *is*, not how it's connected (a Bluetooth speaker gets the speaker glyph).
    var glyphFamily: DeviceTransport {
        switch category {
        case .headphones: .bluetooth      // device-headphones
        case .speaker: .unknown           // device-speaker
        case .airPlay: .airPlay           // device-wireless
        case .display: .display           // device-display
        case .builtIn: .builtIn           // device-builtin
        case .interface: .usb             // device-desk
        case .virtual: .virtual           // device-combined
        }
    }

    var icon: Icon { glyphFamily.icon }
}
