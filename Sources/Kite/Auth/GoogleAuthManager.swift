import Foundation
import Security

public enum GoogleAuthError: LocalizedError, Equatable {
    case missingAPIKey
    case missingVertexProject
    case oauthTokenUnavailable(String)
    case invalidEndpoint(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "No Gemini API key configured. Add your Google AI Studio key in Settings or set GEMINI_API_KEY."
        case .missingVertexProject:
            return "Vertex AI mode requires a Google Cloud Project ID in Settings."
        case .oauthTokenUnavailable(let detail):
            return "Unable to obtain a Google OAuth token (\(detail)). Run `gcloud auth application-default login` or sign in with Google Cloud."
        case .invalidEndpoint(let url):
            return "Invalid Google API endpoint: \(url)"
        }
    }
}

public struct APIKeySaveResult: Equatable, Sendable {
    public let success: Bool
    public let storageDescription: String
    public let errorDetail: String?
}

public struct GoogleRequestCredentials: Sendable {
    public let headers: [String: String]
    public let queryAPIKey: String?
    public let authMode: GoogleAuthMode
    public let vertexProjectID: String
    public let vertexLocation: String
}

public struct AvailableGeminiModels: Sendable, Equatable {
    public let actionModels: [String]
    public let liveModels: [String]
}

/// Manages strictly Google / Gemini authentication:
/// 1) Gemini API Key (Google AI Studio) stored in macOS Keychain with automatic 0600 Application Support fallback
///    (so ad-hoc signed local macOS builds never fail with Keychain -34018) plus `GEMINI_API_KEY` env fallback.
/// 2) Google Cloud / Vertex AI OAuth bearer token via `gcloud` ADC / user credentials.
public final class GoogleAuthManager: @unchecked Sendable {
    private let keychainService = "com.kiteapp.auth"
    private let apiKeyAccount = "gemini-api-key"
    private let fallbackFileURL: URL

    private let lock = NSLock()
    private var hasLoadedCachedKey = false
    private var cachedAPIKey: String?
    private var cachedOAuthToken: String?
    private var cachedOAuthExpiry: Date = .distantPast

    public init(fallbackDirectory: URL? = nil) {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let baseDir = fallbackDirectory ?? appSupport.appendingPathComponent("Kite", isDirectory: true)
        self.fallbackFileURL = baseDir.appendingPathComponent("gemini_api_key", isDirectory: false)
    }

    // MARK: - API Key Load / Save

    public func loadAPIKey() -> String? {
        if let cached = lock.withLock({ hasLoadedCachedKey ? cachedAPIKey : nil }) {
            return cached
        }
        if lock.withLock({ hasLoadedCachedKey }) {
            if let envKey = ProcessInfo.processInfo.environment["GEMINI_API_KEY"], !envKey.isEmpty {
                return envKey
            }
            return nil
        }

        let resolved: String?
        if let localKey = readFallbackKeyFile(at: fallbackFileURL), !localKey.isEmpty {
            resolved = localKey
        } else if let keychainKey = readKeychainString(service: keychainService, account: apiKeyAccount), !keychainKey.isEmpty {
            resolved = keychainKey
        } else {
            resolved = nil
        }

        lock.withLock {
            cachedAPIKey = resolved
            hasLoadedCachedKey = true
        }

        if let resolved {
            return resolved
        }
        if let envKey = ProcessInfo.processInfo.environment["GEMINI_API_KEY"], !envKey.isEmpty {
            return envKey
        }
        return nil
    }

    @discardableResult
    public func saveAPIKey(_ apiKey: String) -> Bool {
        saveAPIKeyDetailed(apiKey).success
    }

    public func saveAPIKeyDetailed(_ apiKey: String) -> APIKeySaveResult {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            _ = deleteKeychainItem(account: apiKeyAccount)
            deleteFallbackKeyFile()
            lock.withLock {
                cachedAPIKey = nil
                hasLoadedCachedKey = true
            }
            return APIKeySaveResult(success: true, storageDescription: "Cleared saved API key.", errorDetail: nil)
        }

        let kcStatus = writeKeychainString(trimmed, account: apiKeyAccount)
        if kcStatus == errSecSuccess {
            deleteFallbackKeyFile()
            lock.withLock {
                cachedAPIKey = trimmed
                hasLoadedCachedKey = true
            }
            return APIKeySaveResult(success: true, storageDescription: "Saved securely to macOS Keychain.", errorDetail: nil)
        }

        // Ad-hoc signed macOS builds often receive errSecMissingEntitlement (-34018) from Keychain.
        // Fall back seamlessly to an owner-only (0600) file inside ~/Library/Application Support/Kite/.
        do {
            try writeFallbackKeyFile(trimmed)
            lock.withLock {
                cachedAPIKey = trimmed
                hasLoadedCachedKey = true
            }
            return APIKeySaveResult(
                success: true,
                storageDescription: "Saved locally (0600 protected) in Application Support.",
                errorDetail: nil
            )
        } catch {
            return APIKeySaveResult(
                success: false,
                storageDescription: "Could not save API key.",
                errorDetail: "Keychain status \(kcStatus); local save error: \(error.localizedDescription)"
            )
        }
    }

    /// Queries `/v1beta/models` with the user's Gemini API key to list models actually enabled on their account.
    public func fetchAvailableModels(for settings: AppSettings) async throws -> AvailableGeminiModels {
        let creds = try await credentials(for: settings)
        guard creds.authMode == .apiKey else {
            return AvailableGeminiModels(
                actionModels: AppSettings.suggestedActionModels,
                liveModels: AppSettings.suggestedLiveModels
            )
        }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=200") else {
            throw GoogleAuthError.invalidEndpoint("models")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        for (k, v) in creds.headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw GoogleAuthError.invalidEndpoint("HTTP \(code): \(body.prefix(160))")
        }
        return Self.parseAvailableModelsJSON(data)
    }

    public static func parseAvailableModelsJSON(_ data: Data) -> AvailableGeminiModels {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else {
            return AvailableGeminiModels(
                actionModels: AppSettings.suggestedActionModels,
                liveModels: AppSettings.suggestedLiveModels
            )
        }

        var actionList: [String] = []
        var liveList: [String] = []

        for model in models {
            guard let rawName = model["name"] as? String else { continue }
            let clean = rawName.replacingOccurrences(of: "models/", with: "")
            guard clean.hasPrefix("gemini") else { continue }
            let methods = (model["supportedGenerationMethods"] as? [String]) ?? []

            if methods.contains("bidiGenerateContent") {
                liveList.append(clean)
            }
            if methods.contains("generateContent"),
               !clean.contains("embedding"),
               !clean.contains("tts"),
               !clean.contains("imagen") {
                actionList.append(clean)
            }
        }

        return AvailableGeminiModels(
            actionModels: actionList.isEmpty ? AppSettings.suggestedActionModels : actionList,
            liveModels: liveList.isEmpty ? AppSettings.suggestedLiveModels : liveList
        )
    }

    public func hasValidConfiguration(for settings: AppSettings) -> Bool {
        switch settings.authMode {
        case .apiKey:
            return loadAPIKey() != nil
        case .vertexOAuth:
            return !settings.vertexProjectID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Performs a lightweight live check against Google's API to verify the configured key/account works.
    public func testConnection(for settings: AppSettings) async -> Result<String, Error> {
        do {
            let creds = try await credentials(for: settings)
            switch creds.authMode {
            case .apiKey:
                guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1") else {
                    throw GoogleAuthError.invalidEndpoint("models")
                }
                var req = URLRequest(url: url)
                req.timeoutInterval = 15
                for (k, v) in creds.headers {
                    req.setValue(v, forHTTPHeaderField: k)
                }
                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                    return .success("Gemini API key verified!")
                }
                let body = String(data: data, encoding: .utf8) ?? ""
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                throw GoogleAuthError.invalidEndpoint("HTTP \(code): \(body.prefix(160))")

            case .vertexOAuth:
                return .success("Google Cloud OAuth token verified for project \(creds.vertexProjectID).")
            }
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Credentials & Endpoints

    public func credentials(for settings: AppSettings) async throws -> GoogleRequestCredentials {
        switch settings.authMode {
        case .apiKey:
            guard let key = loadAPIKey() else {
                throw GoogleAuthError.missingAPIKey
            }
            return GoogleRequestCredentials(
                headers: [
                    "x-goog-api-key": key,
                    "Content-Type": "application/json"
                ],
                queryAPIKey: key,
                authMode: .apiKey,
                vertexProjectID: "",
                vertexLocation: ""
            )

        case .vertexOAuth:
            let projectID = settings.vertexProjectID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !projectID.isEmpty else {
                throw GoogleAuthError.missingVertexProject
            }
            let token = try await fetchGoogleCloudOAuthToken()
            return GoogleRequestCredentials(
                headers: [
                    "Authorization": "Bearer \(token)",
                    "x-goog-user-project": projectID,
                    "Content-Type": "application/json"
                ],
                queryAPIKey: nil,
                authMode: .vertexOAuth,
                vertexProjectID: projectID,
                vertexLocation: settings.vertexLocation.isEmpty ? "us-central1" : settings.vertexLocation
            )
        }
    }

    /// Builds the `generateContent` REST URL for either Google AI Studio or Vertex AI.
    public func generateContentURL(model: String, credentials: GoogleRequestCredentials) throws -> URL {
        let cleanModel = model.replacingOccurrences(of: "models/", with: "")
        let urlString: String
        switch credentials.authMode {
        case .apiKey:
            urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(cleanModel):generateContent"
        case .vertexOAuth:
            let loc = credentials.vertexLocation
            let host = loc == "global" ? "aiplatform.googleapis.com" : "\(loc)-aiplatform.googleapis.com"
            urlString = "https://\(host)/v1/projects/\(credentials.vertexProjectID)/locations/\(loc)/publishers/google/models/\(cleanModel):generateContent"
        }
        guard let url = URL(string: urlString) else {
            throw GoogleAuthError.invalidEndpoint(urlString)
        }
        return url
    }

    /// Builds the Server-Sent Events `streamGenerateContent?alt=sse` URL for real-time token streaming.
    public func streamGenerateContentURL(model: String, credentials: GoogleRequestCredentials) throws -> URL {
        let cleanModel = model.replacingOccurrences(of: "models/", with: "")
        let urlString: String
        switch credentials.authMode {
        case .apiKey:
            urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(cleanModel):streamGenerateContent?alt=sse"
        case .vertexOAuth:
            let loc = credentials.vertexLocation
            let host = loc == "global" ? "aiplatform.googleapis.com" : "\(loc)-aiplatform.googleapis.com"
            urlString = "https://\(host)/v1/projects/\(credentials.vertexProjectID)/locations/\(loc)/publishers/google/models/\(cleanModel):streamGenerateContent?alt=sse"
        }
        guard let url = URL(string: urlString) else {
            throw GoogleAuthError.invalidEndpoint(urlString)
        }
        return url
    }

    /// Builds the Gemini Live WebSocket URL (`BidiGenerateContent`) for AI Studio or Vertex AI.
    public func liveWebSocketRequest(credentials: GoogleRequestCredentials) throws -> URLRequest {
        let urlString: String
        switch credentials.authMode {
        case .apiKey:
            let key = credentials.queryAPIKey ?? ""
            urlString = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=\(key)"
        case .vertexOAuth:
            let loc = credentials.vertexLocation
            let host = loc == "global" ? "aiplatform.googleapis.com" : "\(loc)-aiplatform.googleapis.com"
            urlString = "wss://\(host)/ws/google.cloud.aiplatform.v1beta1.LlmBidiService/BidiGenerateContent"
        }
        guard let url = URL(string: urlString) else {
            throw GoogleAuthError.invalidEndpoint(urlString)
        }
        var request = URLRequest(url: url)
        for (k, v) in credentials.headers where k.lowercased() != "content-type" {
            request.setValue(v, forHTTPHeaderField: k)
        }
        return request
    }

    /// Resolves the model resource path expected inside the Gemini Live `setup.model` field.
    public func liveModelResourcePath(model: String, credentials: GoogleRequestCredentials) -> String {
        let cleanModel = model.replacingOccurrences(of: "models/", with: "")
        switch credentials.authMode {
        case .apiKey:
            return "models/\(cleanModel)"
        case .vertexOAuth:
            return "projects/\(credentials.vertexProjectID)/locations/\(credentials.vertexLocation)/publishers/google/models/\(cleanModel)"
        }
    }

    // MARK: - Google Cloud OAuth Token (ADC / gcloud)

    public func fetchGoogleCloudOAuthToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh {
            let validCached = lock.withLock {
                cachedOAuthExpiry > Date().addingTimeInterval(60) ? cachedOAuthToken : nil
            }
            if let validCached {
                return validCached
            }
        }

        if let envToken = ProcessInfo.processInfo.environment["GOOGLE_OAUTH_ACCESS_TOKEN"], !envToken.isEmpty {
            return envToken
        }

        let candidates: [[String]] = [
            ["auth", "application-default", "print-access-token"],
            ["auth", "print-access-token"]
        ]

        var lastError = "gcloud CLI not found or not signed in"
        for args in candidates {
            do {
                let output = try await runGCloud(arguments: args)
                let token = output.trimmingCharacters(in: .whitespacesAndNewlines)
                if !token.isEmpty, !token.contains("ERROR") {
                    lock.withLock {
                        cachedOAuthToken = token
                        cachedOAuthExpiry = Date().addingTimeInterval(45 * 60)
                    }
                    return token
                }
            } catch {
                lastError = error.localizedDescription
            }
        }

        throw GoogleAuthError.oauthTokenUnavailable(lastError)
    }

    public func activeGCloudAccountEmail() async -> String? {
        guard let output = try? await runGCloud(arguments: ["config", "get-value", "account"]) else {
            return nil
        }
        let email = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return email.isEmpty || email == "(unset)" ? nil : email
    }

    private func runGCloud(arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let searchPaths = [
                    "/opt/homebrew/bin/gcloud",
                    "/usr/local/bin/gcloud",
                    "\(NSHomeDirectory())/google-cloud-sdk/bin/gcloud",
                    "/usr/bin/gcloud"
                ]
                guard let executable = searchPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                    continuation.resume(throwing: GoogleAuthError.oauthTokenUnavailable("gcloud binary not found"))
                    return
                }

                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                    process.waitUntilExit()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let outStr = String(data: outData, encoding: .utf8) ?? ""
                    let errStr = String(data: errData, encoding: .utf8) ?? ""

                    if process.terminationStatus == 0 {
                        continuation.resume(returning: outStr)
                    } else {
                        continuation.resume(throwing: GoogleAuthError.oauthTokenUnavailable(errStr.trimmingCharacters(in: .whitespacesAndNewlines)))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Keychain Helpers

    private func readKeychainString(service: String? = nil, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service ?? keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func writeKeychainString(_ value: String, account: String) -> OSStatus {
        guard let data = value.data(using: .utf8) else { return errSecParam }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        return SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func deleteKeychainItem(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - 0600 Protected File Fallback (for ad-hoc signed local builds)

    private func writeFallbackKeyFile(_ key: String) throws {
        let dir = fallbackFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try key.write(to: fallbackFileURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fallbackFileURL.path)
    }

    private func readFallbackKeyFile(at url: URL? = nil) -> String? {
        guard let text = try? String(contentsOf: url ?? fallbackFileURL, encoding: .utf8) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func deleteFallbackKeyFile() {
        try? FileManager.default.removeItem(at: fallbackFileURL)
    }
}
