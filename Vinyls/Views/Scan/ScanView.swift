import SwiftUI

/// What to look up on MusicBrainz.
nonisolated enum ReleaseLookup: Identifiable, Hashable, Sendable {
    case barcode(String)
    case text(String)

    var id: String {
        switch self {
        case .barcode(let code): "barcode:\(code)"
        case .text(let text): "text:\(text)"
        }
    }

    init(input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        self = Self.isBarcode(trimmed) ? .barcode(trimmed) : .text(trimmed)
    }

    /// A complete EAN-13, or a UPC-A / EAN-8 with a valid check digit. Shorter numbers ("1989",
    /// "1984") are album titles; a valid check digit tells a finished 12 / 8 digit code from the
    /// start of a longer one being typed.
    static func isBarcode(_ text: String) -> Bool {
        guard text.allSatisfy(\.isASCII), text.allSatisfy(\.isNumber) else { return false }
        switch text.count {
        case 13: return true
        case 12: return hasValidCheckDigit(text)
        case 8: return hasValidCheckDigit(text) || upcA(fromUPCE: text) != nil
        default: return false
        }
    }

    /// The 12-digit UPC-A a UPC-E stands for (UPC-E drops zeros from it to fit small packages),
    /// or `nil` when `code` isn't a valid UPC-E.
    static func upcA(fromUPCE code: String) -> String? {
        let digits = Array(code)
        guard digits.count == 8, code.allSatisfy(\.isASCII), code.allSatisfy(\.isNumber),
              digits[0] == "0" || digits[0] == "1"
        else { return nil }
        let d = digits[1...6].map(String.init)
        let body = switch d[5] {
        case "0", "1", "2": d[0] + d[1] + d[5] + "0000" + d[2] + d[3] + d[4]
        case "3": d[0] + d[1] + d[2] + "00000" + d[3] + d[4]
        case "4": d[0] + d[1] + d[2] + d[3] + "00000" + d[4]
        default: d[0] + d[1] + d[2] + d[3] + d[4] + "0000" + d[5]
        }
        let upcA = String(digits[0]) + body + String(digits[7])
        return hasValidCheckDigit(upcA) ? upcA : nil
    }

    /// Digits only, long enough to be a barcode being typed, but not a complete one yet:
    /// searching it would only waste a MusicBrainz request.
    static func isPartialBarcode(_ text: String) -> Bool {
        text.count >= 6 && text.allSatisfy(\.isASCII) && text.allSatisfy(\.isNumber) && !isBarcode(text)
    }

    /// GTIN check digit: weights 3 and 1 alternate from the right, the total must end in 0.
    static func hasValidCheckDigit(_ code: String) -> Bool {
        let digits = code.compactMap(\.wholeNumberValue)
        guard digits.count == code.count, digits.count >= 2 else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { sum, item in
            sum + item.element * (item.offset.isMultiple(of: 2) ? 1 : 3)
        }
        return sum.isMultiple(of: 10)
    }
}

/// Camera scanner, opened over the app from the search. Records without a readable barcode are found
/// by the search itself, which also looks online.
struct ScanView: View {
    var onSearch: () -> Void
    var onImported: (Album) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var lookup: ReleaseLookup?
    /// Number of scans, for the success haptic (rescanning the same code gives it again).
    @State private var scanCount = 0
    /// Code whose results were just closed, and when: the camera restarts with the record
    /// often still in front of it, which must not reopen the same results straight away.
    @State private var closedCode: String?
    @State private var closedAt = Date.distantPast

    /// How long a code whose results were just closed is ignored.
    private static let rescanDelay: TimeInterval = 4

    var body: some View {
        NavigationStack {
            Group {
                if BarcodeScanner.isAvailable {
                    BarcodeScanner(isActive: lookup == nil) { code in
                        guard lookup == nil,
                              code != closedCode || Date.now.timeIntervalSince(closedAt) > Self.rescanDelay
                        else { return }
                        scanCount += 1
                        closedCode = code
                        lookup = .barcode(code)
                    }
                    .ignoresSafeArea()
                    // The title sits on the live camera image: keep it white whatever the system
                    // appearance (black in light mode), over a shade that holds on a bright scene.
                    .overlay(alignment: .top) {
                        LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 160)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    }
                    .toolbarColorScheme(.dark, for: .navigationBar)
                } else {
                    ContentUnavailableView {
                        Label("Camera Unavailable", systemImage: "barcode.viewfinder")
                    } description: {
                        Text("Search for the record by title, artist or the barcode printed on its back.")
                    } actions: {
                        Button("Search", systemImage: "magnifyingglass", action: onSearch)
                            .glassButton(prominent: true)
                    }
                }
            }
            .containerBackground(Color.appBackground, for: .navigation)
            .navigationTitle("Scan Barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .sensoryFeedback(.success, trigger: scanCount)
            #if DEBUG
            // Simulator has no camera: launch with `-lookup <barcode or text>` to open the results directly.
            .task {
                let args = ProcessInfo.processInfo.arguments
                if let index = args.firstIndex(of: "-lookup"), args.indices.contains(index + 1) {
                    lookup = ReleaseLookup(input: args[index + 1])
                }
            }
            #endif
            .sheet(item: $lookup, onDismiss: {
                closedAt = .now
            }) { lookup in
                ReleasePicker(lookup: lookup, onSearch: onSearch, onImported: onImported)
            }
        }
    }
}
