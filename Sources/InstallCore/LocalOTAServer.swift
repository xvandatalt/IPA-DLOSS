import Foundation
import Network
import Security

/// Lightweight on-device HTTP/HTTPS server using `Network.framework` for local CA profile delivery and OTA IPA installation.
public final class LocalOTAServer {
    public enum Mode {
        case profileHTTP(caProfileData: Data, setupHTMLData: Data)
        case otaHTTPS(identity: SecIdentity, manifestData: Data, ipaFileURL: URL)
    }

    private let queue = DispatchQueue(label: "com.ipadloss.localotaserver", qos: .userInitiated)
    private var listener: NWListener?
    private var currentMode: Mode?

    public init() {}

    deinit {
        stop()
    }

    public func start(mode: Mode) async throws -> UInt16 {
        stop()
        currentMode = mode

        let parameters: NWParameters
        switch mode {
        case .profileHTTP:
            parameters = NWParameters.tcp
        case .otaHTTPS(let identity, _, _):
            guard let secIdentity = sec_identity_create(identity) else {
                throw StoreError.otaError("Failed to create TLS sec_identity from Keychain.")
            }
            let tlsOptions = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, secIdentity)
            sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)
            parameters = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        }

        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters)
        } catch {
            throw StoreError.otaError("Failed to initialize local server: \(error.localizedDescription)")
        }

        self.listener = newListener

        newListener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            newListener.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    if let port = newListener.port?.rawValue {
                        resumed = true
                        continuation.resume(returning: port)
                    } else {
                        resumed = true
                        continuation.resume(throwing: StoreError.otaError("Local server bound to an unknown port."))
                    }
                case .failed(let error):
                    resumed = true
                    continuation.resume(throwing: StoreError.otaError("Local server failed: \(error.localizedDescription)"))
                case .cancelled:
                    resumed = true
                    continuation.resume(throwing: StoreError.otaError("Local server cancelled."))
                default:
                    break
                }
            }
            newListener.start(queue: queue)
        }
    }

    public func updateOTAManifest(_ manifestData: Data) {
        queue.sync {
            if case .otaHTTPS(let identity, _, let ipaFileURL) = currentMode {
                currentMode = .otaHTTPS(identity: identity, manifestData: manifestData, ipaFileURL: ipaFileURL)
            }
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        currentMode = nil
    }

    // MARK: - HTTP Connection Handling

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }

            var updated = buffer
            if let data {
                updated.append(data)
            }

            let headerDelimiter = Data("\r\n\r\n".utf8)
            if let range = updated.range(of: headerDelimiter) {
                let headerData = updated.subdata(in: 0..<range.lowerBound)
                self.dispatchRequest(headerData: headerData, on: connection)
                return
            }

            if isComplete || updated.count > 65536 {
                connection.cancel()
                return
            }

            self.receiveHTTPRequest(on: connection, buffer: updated)
        }
    }

    private func dispatchRequest(headerData: Data, on connection: NWConnection) {
        guard let headerString = String(data: headerData, encoding: .utf8),
              let firstLine = headerString.components(separatedBy: "\r\n").first else {
            sendSimpleResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8), on: connection)
            return
        }

        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendSimpleResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8), on: connection)
            return
        }

        let method = String(parts[0]).uppercased()
        let rawPath = String(parts[1])
        let path = rawPath.split(separator: "?").first.map(String.init) ?? rawPath

        let rangeHeader = parseRangeHeader(from: headerString)

        guard let mode = currentMode else {
            sendSimpleResponse(status: "503 Service Unavailable", contentType: "text/plain", body: Data(), on: connection)
            return
        }

        switch mode {
        case .profileHTTP(let caProfileData, let setupHTMLData):
            switch path {
            case "/", "/setup":
                sendSimpleResponse(
                    status: "200 OK",
                    contentType: "text/html; charset=utf-8",
                    body: method == "HEAD" ? Data() : setupHTMLData,
                    contentLengthOverride: setupHTMLData.count,
                    on: connection
                )
            case "/ca.mobileconfig":
                sendSimpleResponse(
                    status: "200 OK",
                    contentType: "application/x-apple-aspen-config",
                    extraHeaders: ["Content-Disposition": "attachment; filename=\"ipadloss-ca.mobileconfig\""],
                    body: method == "HEAD" ? Data() : caProfileData,
                    contentLengthOverride: caProfileData.count,
                    on: connection
                )
            default:
                sendSimpleResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8), on: connection)
            }

        case .otaHTTPS(_, let manifestData, let ipaFileURL):
            switch path {
            case "/manifest.plist":
                sendSimpleResponse(
                    status: "200 OK",
                    contentType: "application/xml",
                    body: method == "HEAD" ? Data() : manifestData,
                    contentLengthOverride: manifestData.count,
                    on: connection
                )
            case "/app.ipa":
                streamFile(at: ipaFileURL, method: method, range: rangeHeader, on: connection)
            default:
                sendSimpleResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8), on: connection)
            }
        }
    }

    private func sendSimpleResponse(
        status: String,
        contentType: String,
        extraHeaders: [String: String] = [:],
        body: Data,
        contentLengthOverride: Int? = nil,
        on connection: NWConnection
    ) {
        let length = contentLengthOverride ?? body.count
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(length)\r\n"
        header += "Connection: close\r\n"
        for (k, v) in extraHeaders {
            header += "\(k): \(v)\r\n"
        }
        header += "\r\n"

        var responseData = Data(header.utf8)
        responseData.append(body)

        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    /// Streams potentially multi-GB `.ipa` files in 256 KB chunks with HTTP byte-range support.
    private func streamFile(
        at url: URL,
        method: String,
        range: (start: UInt64, end: UInt64?)?,
        on connection: NWConnection
    ) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let totalSize = (attrs[.size] as? NSNumber)?.uint64Value,
              let handle = try? FileHandle(forReadingFrom: url) else {
            sendSimpleResponse(status: "404 Not Found", contentType: "text/plain", body: Data("IPA not found".utf8), on: connection)
            return
        }

        let startOffset = min(range?.start ?? 0, totalSize)
        let endOffset: UInt64
        if let requestedEnd = range?.end {
            endOffset = min(requestedEnd, totalSize > 0 ? totalSize - 1 : 0)
        } else {
            endOffset = totalSize > 0 ? totalSize - 1 : 0
        }

        let isPartial = (range != nil && totalSize > 0)
        let lengthToSend: UInt64 = (totalSize == 0 || startOffset > endOffset) ? 0 : (endOffset - startOffset + 1)

        var header = isPartial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
        header += "Content-Type: application/octet-stream\r\n"
        header += "Accept-Ranges: bytes\r\n"
        header += "Content-Length: \(lengthToSend)\r\n"
        if isPartial {
            header += "Content-Range: bytes \(startOffset)-\(endOffset)/\(totalSize)\r\n"
        }
        header += "Connection: close\r\n\r\n"

        if method == "HEAD" || lengthToSend == 0 {
            try? handle.close()
            connection.send(content: Data(header.utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })
            return
        }

        do {
            try handle.seek(toOffset: startOffset)
        } catch {
            try? handle.close()
            connection.cancel()
            return
        }

        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            if error != nil {
                try? handle.close()
                connection.cancel()
                return
            }
            self?.sendNextChunk(handle: handle, remaining: lengthToSend, on: connection)
        })
    }

    private func sendNextChunk(handle: FileHandle, remaining: UInt64, on connection: NWConnection) {
        guard remaining > 0 else {
            try? handle.close()
            connection.cancel()
            return
        }

        let chunkSize = Int(min(remaining, 256 * 1024))
        let chunkData: Data
        do {
            chunkData = try handle.read(upToCount: chunkSize) ?? Data()
        } catch {
            try? handle.close()
            connection.cancel()
            return
        }

        guard !chunkData.isEmpty else {
            try? handle.close()
            connection.cancel()
            return
        }

        let nextRemaining = remaining - UInt64(chunkData.count)
        connection.send(content: chunkData, completion: .contentProcessed { [weak self] error in
            if error != nil {
                try? handle.close()
                connection.cancel()
                return
            }
            self?.sendNextChunk(handle: handle, remaining: nextRemaining, on: connection)
        })
    }

    private func parseRangeHeader(from rawHeaders: String) -> (start: UInt64, end: UInt64?)? {
        for line in rawHeaders.components(separatedBy: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("range:") {
                let value = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                guard value.lowercased().hasPrefix("bytes=") else { return nil }
                let spec = value.dropFirst(6)
                let bounds = spec.split(separator: "-", omittingEmptySubsequences: false)
                guard bounds.count == 2, let start = UInt64(bounds[0]) else { return nil }
                let end = bounds[1].isEmpty ? nil : UInt64(bounds[1])
                return (start, end)
            }
        }
        return nil
    }
}
