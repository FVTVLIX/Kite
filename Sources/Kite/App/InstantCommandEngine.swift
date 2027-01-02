import Foundation

// MARK: - Instant Local Command Results (0ms, Zero API Cost)

public enum BuiltInSlashAction: String, CaseIterable, Equatable, Sendable {
    case ocr
    case snap
    case voice
    case newChat
    case clearHighlights
}

public enum InstantCommandResult: Equatable, Sendable {
    case math(expression: String, formatted: String)
    case unitConversion(input: String, formatted: String)
    case timer(minutes: Int, label: String)
    case openApp(name: String)
    case builtInSlash(BuiltInSlashAction)
}

public struct SlashCommandSuggestion: Identifiable, Equatable, Sendable {
    public let id: String
    public let trigger: String
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let insertionText: String
    public let isImmediateAction: Bool

    public init(
        id: String,
        trigger: String,
        title: String,
        subtitle: String,
        systemImage: String,
        insertionText: String,
        isImmediateAction: Bool
    ) {
        self.id = id
        self.trigger = trigger
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.insertionText = insertionText
        self.isImmediateAction = isImmediateAction
    }
}

/// Pure-Swift local evaluator for instant math, unit conversions, percentage phrases,
/// and slash commands right inside the Kite notch composer.
public enum InstantCommandEngine {
    // MARK: - Built-In Slash Definitions

    private static let builtInCommands: [SlashCommandSuggestion] = [
        SlashCommandSuggestion(
            id: "builtin-timer",
            trigger: "/timer",
            title: "Focus Timer",
            subtitle: "Start countdown (e.g. /timer 15m Deep Work)",
            systemImage: "timer",
            insertionText: "/timer 15m ",
            isImmediateAction: false
        ),
        SlashCommandSuggestion(
            id: "builtin-open",
            trigger: "/open",
            title: "Open App",
            subtitle: "Launch any macOS app (e.g. /open Safari)",
            systemImage: "arrow.up.forward.app",
            insertionText: "/open ",
            isImmediateAction: false
        ),
        SlashCommandSuggestion(
            id: "builtin-snap",
            trigger: "/snap",
            title: "Snap to Shelf",
            subtitle: "Save selected screen area straight to Tray → Files",
            systemImage: "tray.and.arrow.down",
            insertionText: "/snap",
            isImmediateAction: true
        ),
        SlashCommandSuggestion(
            id: "builtin-ocr",
            trigger: "/ocr",
            title: "Extract Text (OCR)",
            subtitle: "Copy text from selected screen area offline",
            systemImage: "text.viewfinder",
            insertionText: "/ocr",
            isImmediateAction: true
        ),
        SlashCommandSuggestion(
            id: "builtin-voice",
            trigger: "/voice",
            title: "Live Voice",
            subtitle: "Toggle two-way Gemini Live Voice",
            systemImage: "waveform",
            insertionText: "/voice",
            isImmediateAction: true
        ),
        SlashCommandSuggestion(
            id: "builtin-new",
            trigger: "/new",
            title: "New Chat",
            subtitle: "Start a fresh conversation thread",
            systemImage: "square.and.pencil",
            insertionText: "/new",
            isImmediateAction: true
        ),
        SlashCommandSuggestion(
            id: "builtin-clear",
            trigger: "/clear",
            title: "Clear Highlights",
            subtitle: "Dismiss active bubble & on-screen highlights",
            systemImage: "eraser",
            insertionText: "/clear",
            isImmediateAction: true
        )
    ]

    public static func slashSuggestions(
        for input: String,
        workflows: [KiteWorkflow]
    ) -> [SlashCommandSuggestion] {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/") else { return [] }
        // Hide autocomplete once the user has started typing arguments after a space
        guard !trimmed.contains(" ") else { return [] }

        let query = String(trimmed.dropFirst()).lowercased()
        let workflowItems = workflows.map { wf in
            SlashCommandSuggestion(
                id: "wf-\(wf.id.uuidString)",
                trigger: "/\(wf.trigger)",
                title: wf.name,
                subtitle: wf.instructions,
                systemImage: "bolt",
                insertionText: "/\(wf.trigger)",
                isImmediateAction: true
            )
        }

        let all = builtInCommands + workflowItems
        if query.isEmpty {
            return Array(all.prefix(6))
        }
        let filtered = all.filter { item in
            let bare = item.trigger.dropFirst().lowercased()
            return bare.hasPrefix(query) || item.title.lowercased().contains(query)
        }
        return Array(filtered.prefix(6))
    }

    // MARK: - Top-Level Evaluator

    public static func evaluate(_ raw: String) -> InstantCommandResult? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let slash = evaluateSlashCommand(trimmed) {
            return slash
        }
        if let conversion = evaluateUnitConversion(trimmed) {
            return conversion
        }
        if let math = evaluateMathExpression(trimmed) {
            return math
        }
        return nil
    }

    // MARK: - Slash Command Parsing

    private static func evaluateSlashCommand(_ trimmed: String) -> InstantCommandResult? {
        guard trimmed.hasPrefix("/") else { return nil }
        let parts = trimmed.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard let head = parts.first?.lowercased() else { return nil }

        switch head {
        case "/ocr":
            return .builtInSlash(.ocr)
        case "/snap":
            return .builtInSlash(.snap)
        case "/voice":
            return .builtInSlash(.voice)
        case "/new":
            return .builtInSlash(.newChat)
        case "/clear":
            return .builtInSlash(.clearHighlights)
        case "/open":
            guard parts.count >= 2 else { return nil }
            let appName = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !appName.isEmpty else { return nil }
            return .openApp(name: appName)
        case "/timer":
            guard parts.count >= 2 else {
                return .timer(minutes: 25, label: "Focus")
            }
            let durationRaw = String(parts[1]).lowercased().replacingOccurrences(of: "min", with: "").replacingOccurrences(of: "m", with: "")
            guard let mins = Int(durationRaw), mins >= 1, mins <= 240 else { return nil }
            let customLabel = parts.count >= 3
                ? String(parts[2]).trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            return .timer(minutes: mins, label: customLabel.isEmpty ? "Focus" : customLabel)
        default:
            return nil
        }
    }

    // MARK: - Unit Conversions

    private static func evaluateUnitConversion(_ trimmed: String) -> InstantCommandResult? {
        let pattern = #"^\s*(-?\d+(?:,\d{3})*(?:\.\d+)?)\s*([a-zA-Z°]+)\s+(?:to|in)\s+([a-zA-Z°]+)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, options: [], range: range),
              let valRange = Range(match.range(at: 1), in: trimmed),
              let fromRange = Range(match.range(at: 2), in: trimmed),
              let toRange = Range(match.range(at: 3), in: trimmed),
              let value = Double(trimmed[valRange].replacingOccurrences(of: ",", with: "")) else {
            return nil
        }

        let fromUnit = String(trimmed[fromRange]).lowercased().replacingOccurrences(of: "°", with: "")
        let toUnit = String(trimmed[toRange]).lowercased().replacingOccurrences(of: "°", with: "")

        if let (converted, displayUnit) = convertTemperature(value, from: fromUnit, to: toUnit) {
            return .unitConversion(input: trimmed, formatted: "\(formatNumber(converted, maxDecimals: 2)) \(displayUnit)")
        }
        if let (converted, displayUnit) = convertLinear(value, from: fromUnit, to: toUnit, table: lengthToMeters, labels: lengthLabels) {
            return .unitConversion(input: trimmed, formatted: "\(formatNumber(converted)) \(displayUnit)")
        }
        if let (converted, displayUnit) = convertLinear(value, from: fromUnit, to: toUnit, table: massToGrams, labels: massLabels) {
            return .unitConversion(input: trimmed, formatted: "\(formatNumber(converted)) \(displayUnit)")
        }
        if let (converted, displayUnit) = convertLinear(value, from: fromUnit, to: toUnit, table: dataToBytes, labels: dataLabels) {
            return .unitConversion(input: trimmed, formatted: "\(formatNumber(converted)) \(displayUnit)")
        }
        if let (converted, displayUnit) = convertLinear(value, from: fromUnit, to: toUnit, table: timeToSeconds, labels: timeLabels) {
            return .unitConversion(input: trimmed, formatted: "\(formatNumber(converted)) \(displayUnit)")
        }
        return nil
    }

    private static let lengthToMeters: [String: Double] = [
        "mm": 0.001, "cm": 0.01, "m": 1.0, "km": 1000.0,
        "in": 0.0254, "inch": 0.0254, "inches": 0.0254,
        "ft": 0.3048, "foot": 0.3048, "feet": 0.3048,
        "yd": 0.9144, "yard": 0.9144, "yards": 0.9144,
        "mi": 1609.344, "mile": 1609.344, "miles": 1609.344
    ]
    private static let lengthLabels: [String: String] = [
        "mm": "mm", "cm": "cm", "m": "m", "km": "km",
        "in": "in", "inch": "in", "inches": "in",
        "ft": "ft", "foot": "ft", "feet": "ft",
        "yd": "yd", "yard": "yd", "yards": "yd",
        "mi": "mi", "mile": "mi", "miles": "mi"
    ]

    private static let massToGrams: [String: Double] = [
        "mg": 0.001, "g": 1.0, "kg": 1000.0,
        "oz": 28.349523125, "lb": 453.59237, "lbs": 453.59237
    ]
    private static let massLabels: [String: String] = [
        "mg": "mg", "g": "g", "kg": "kg", "oz": "oz", "lb": "lb", "lbs": "lbs"
    ]

    private static let dataToBytes: [String: Double] = [
        "b": 1.0, "kb": 1024.0, "mb": 1_048_576.0,
        "gb": 1_073_741_824.0, "tb": 1_099_511_627_776.0
    ]
    private static let dataLabels: [String: String] = [
        "b": "B", "kb": "KB", "mb": "MB", "gb": "GB", "tb": "TB"
    ]

    private static let timeToSeconds: [String: Double] = [
        "s": 1.0, "sec": 1.0, "secs": 1.0,
        "m": 60.0, "min": 60.0, "mins": 60.0,
        "h": 3600.0, "hr": 3600.0, "hrs": 3600.0,
        "d": 86_400.0, "day": 86_400.0, "days": 86_400.0
    ]
    private static let timeLabels: [String: String] = [
        "s": "s", "sec": "s", "secs": "s",
        "m": "min", "min": "min", "mins": "min",
        "h": "hr", "hr": "hr", "hrs": "hr",
        "d": "d", "day": "d", "days": "d"
    ]

    private static func convertLinear(
        _ value: Double,
        from: String,
        to: String,
        table: [String: Double],
        labels: [String: String]
    ) -> (Double, String)? {
        guard let fromFactor = table[from], let toFactor = table[to], let label = labels[to] else {
            return nil
        }
        let base = value * fromFactor
        return (base / toFactor, label)
    }

    private static func convertTemperature(_ value: Double, from: String, to: String) -> (Double, String)? {
        func normalize(_ u: String) -> String? {
            switch u {
            case "c", "celsius": return "c"
            case "f", "fahrenheit": return "f"
            case "k", "kelvin": return "k"
            default: return nil
            }
        }
        guard let f = normalize(from), let t = normalize(to), f != t else { return nil }
        let celsius: Double
        switch f {
        case "c": celsius = value
        case "f": celsius = (value - 32.0) * 5.0 / 9.0
        default: celsius = value - 273.15
        }
        switch t {
        case "c": return (celsius, "°C")
        case "f": return (celsius * 9.0 / 5.0 + 32.0, "°F")
        default: return (celsius + 273.15, "K")
        }
    }

    // MARK: - Arithmetic Evaluator (Pure Recursive Descent)

    private static func evaluateMathExpression(_ trimmed: String) -> InstantCommandResult? {
        // Handle "15% of 240"
        let percentPattern = #"^\s*(-?\d+(?:,\d{3})*(?:\.\d+)?)\s*%\s+of\s+(-?\d+(?:,\d{3})*(?:\.\d+)?)\s*$"#
        if let regex = try? NSRegularExpression(pattern: percentPattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
           let pRange = Range(match.range(at: 1), in: trimmed),
           let vRange = Range(match.range(at: 2), in: trimmed),
           let pct = Double(trimmed[pRange].replacingOccurrences(of: ",", with: "")),
           let total = Double(trimmed[vRange].replacingOccurrences(of: ",", with: "")) {
            let result = (pct / 100.0) * total
            return .math(expression: trimmed, formatted: formatNumber(result))
        }

        // Guard against ISO dates like "2027-01-01"
        if trimmed.range(of: #"^\d{4}-\d{1,2}-\d{1,2}$"#, options: .regularExpression) != nil {
            return nil
        }

        let allowed = CharacterSet(charactersIn: "0123456789.,+-*/^() ")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        let operators = CharacterSet(charactersIn: "+-*/^")
        guard trimmed.unicodeScalars.contains(where: { operators.contains($0) }) else {
            return nil
        }

        let cleaned = trimmed.replacingOccurrences(of: ",", with: "")
        var parser = MathParser(cleaned)
        guard let value = parser.parseExpression(), parser.isAtEnd, value.isFinite else {
            return nil
        }
        return .math(expression: trimmed, formatted: formatNumber(value))
    }

    private static func formatNumber(_ value: Double, maxDecimals: Int = 6) -> String {
        if value.isNaN || !value.isFinite { return "" }
        let factor = pow(10.0, Double(maxDecimals))
        let rounded = (value * factor).rounded() / factor
        if abs(rounded - rounded.rounded()) < 1e-9, abs(rounded) < 1e15 {
            return String(Int64(rounded.rounded()))
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = maxDecimals
        return formatter.string(from: NSNumber(value: rounded)) ?? String(rounded)
    }

    private struct MathParser {
        let chars: [Character]
        var index: Int = 0

        init(_ input: String) {
            self.chars = Array(input)
        }

        var isAtEnd: Bool {
            mutating get {
                skipWhitespace()
                return index >= chars.count
            }
        }

        mutating func skipWhitespace() {
            while index < chars.count && chars[index] == " " {
                index += 1
            }
        }

        mutating func parseExpression() -> Double? {
            guard var left = parseTerm() else { return nil }
            while true {
                skipWhitespace()
                guard index < chars.count else { break }
                let op = chars[index]
                guard op == "+" || op == "-" else { break }
                index += 1
                guard let right = parseTerm() else { return nil }
                left = (op == "+") ? (left + right) : (left - right)
            }
            return left
        }

        mutating func parseTerm() -> Double? {
            guard var left = parsePower() else { return nil }
            while true {
                skipWhitespace()
                guard index < chars.count else { break }
                let op = chars[index]
                guard op == "*" || op == "/" else { break }
                index += 1
                guard let right = parsePower() else { return nil }
                if op == "/" {
                    guard right != 0 else { return nil }
                    left /= right
                } else {
                    left *= right
                }
            }
            return left
        }

        mutating func parsePower() -> Double? {
            guard var base = parseUnary() else { return nil }
            skipWhitespace()
            if index < chars.count && chars[index] == "^" {
                index += 1
                guard let exp = parsePower() else { return nil }
                base = pow(base, exp)
            }
            return base
        }

        mutating func parseUnary() -> Double? {
            skipWhitespace()
            guard index < chars.count else { return nil }
            if chars[index] == "-" {
                index += 1
                guard let val = parseUnary() else { return nil }
                return -val
            }
            if chars[index] == "+" {
                index += 1
                return parseUnary()
            }
            return parsePrimary()
        }

        mutating func parsePrimary() -> Double? {
            skipWhitespace()
            guard index < chars.count else { return nil }
            if chars[index] == "(" {
                index += 1
                guard let inner = parseExpression() else { return nil }
                skipWhitespace()
                guard index < chars.count && chars[index] == ")" else { return nil }
                index += 1
                return inner
            }
            let start = index
            var seenDot = false
            while index < chars.count {
                let c = chars[index]
                if c.isNumber {
                    index += 1
                } else if c == "." && !seenDot {
                    seenDot = true
                    index += 1
                } else {
                    break
                }
            }
            guard index > start else { return nil }
            return Double(String(chars[start..<index]))
        }
    }
}
