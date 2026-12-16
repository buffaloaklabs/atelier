#if os(macOS)
    import Foundation

    /// Splits a program's standard output into lines of at most `maximumLine` bytes (decision 961). A line longer than
    /// that is reported once as `.lineTooLong` and the rest of it, up to its line feed, is thrown away; so a program
    /// cannot make the host hold more than one line's worth of bytes.
    struct LineBuffer {
        enum Item: Equatable {
            case line(Data)
            case tooLong
        }

        let maximumLine: Int
        private var pending = Data()
        private var discarding = false

        init(maximumLine: Int) { self.maximumLine = maximumLine }

        /// What `bytes` completes: each line without its line feed (a carriage return before it is kept: JSON tolerates it).
        mutating func append(_ bytes: Data) -> [Item] {
            var items: [Item] = []
            var rest = bytes[...]
            while !rest.isEmpty {
                if let feed = rest.firstIndex(of: 0x0A) {
                    let piece = rest[rest.startIndex..<feed]
                    rest = rest[rest.index(after: feed)...]
                    if discarding {
                        discarding = false
                        pending = Data()
                    } else if pending.count + piece.count > maximumLine {
                        pending = Data()
                        items.append(.tooLong)
                    } else {
                        items.append(.line(pending + piece))
                        pending = Data()
                    }
                } else {
                    if !discarding {
                        if pending.count + rest.count > maximumLine {
                            pending = Data()
                            discarding = true
                            items.append(.tooLong)
                        } else {
                            pending.append(contentsOf: rest)
                        }
                    }
                    rest = rest[rest.endIndex...]
                }
            }
            return items
        }
    }
#endif
