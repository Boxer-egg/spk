import Foundation

/// GOV.UK Error Message style user-friendly API error mapper.
///
/// Principles applied from GOV.UK:
/// - Say what happened in plain language and give the user a concrete next step;
///   don't lead with HTTP codes or technical terms.
/// - Distinguish user-input mistakes (wrong key / bad URL) from service-side
///   problems (5xx outage, rate limits) so users aren't told to fix fields that
///   aren't broken.
/// - Never clear form inputs; keep raw technical reason available as a small
///   secondary detail for troubleshooting.
enum APIErrorPresenter {
    enum Kind: Equatable {
        case missingKey
        case invalidURL
        case invalidAuth
        case notFound
        case rateLimited
        case serviceUnavailable
        case timeout
        case network
        case tls
        case emptyModels
        case generic
    }

    struct Message: Equatable {
        let kind: Kind
        let summary: String
        let hint: String
        let detail: String
    }

    static func classify(_ error: Error) -> Kind {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return .timeout
            case .secureConnectionFailed, .serverCertificateHasBadDate,
                .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
                .serverCertificateNotYetValid, .clientCertificateRejected,
                .clientCertificateRequired:
                return .tls
            case .notConnectedToInternet, .cannotConnectToHost, .networkConnectionLost,
                .cannotFindHost, .dnsLookupFailed, .cannotLoadFromNetwork:
                return .network
            default:
                break
            }
        }

        if let llmError = error as? LLMManagerError {
            switch llmError {
            case .missingAPIKey: return .missingKey
            case .invalidBaseURL: return .invalidURL
            case .httpError(let statusCode, _):
                switch statusCode {
                case 401, 403: return .invalidAuth
                case 404: return .notFound
                case 429: return .rateLimited
                case 500...599: return .serviceUnavailable
                default: return .generic
                }
            case .invalidResponse, .serverMessage:
                return .generic
            }
        }

        // Fallback string match for plain NSError messages carrying HTTP codes.
        let text = (error as NSError).localizedDescription
        if text.contains("401") || text.contains("403") { return .invalidAuth }
        if text.contains("404") { return .notFound }
        if text.contains("429") { return .rateLimited }
        return .generic
    }

    static func message(forKind kind: Kind, rawDetail: String) -> Message {
        let summaryKey: String
        let hintKey: String
        switch kind {
        case .missingKey:
            summaryKey = "api.err.missingKey.summary"; hintKey = "api.err.missingKey.hint"
        case .invalidURL:
            summaryKey = "api.err.invalidURL.summary"; hintKey = "api.err.invalidURL.hint"
        case .invalidAuth:
            summaryKey = "api.err.auth.summary"; hintKey = "api.err.auth.hint"
        case .notFound:
            summaryKey = "api.err.notFound.summary"; hintKey = "api.err.notFound.hint"
        case .rateLimited:
            summaryKey = "api.err.rate.summary"; hintKey = "api.err.rate.hint"
        case .serviceUnavailable:
            summaryKey = "api.err.server.summary"; hintKey = "api.err.server.hint"
        case .timeout:
            summaryKey = "api.err.timeout.summary"; hintKey = "api.err.timeout.hint"
        case .network:
            summaryKey = "api.err.network.summary"; hintKey = "api.err.network.hint"
        case .tls:
            summaryKey = "api.err.tls.summary"; hintKey = "api.err.tls.hint"
        case .emptyModels:
            summaryKey = "api.err.emptyModels.summary"; hintKey = "api.err.emptyModels.hint"
        case .generic:
            summaryKey = "api.err.generic.summary"; hintKey = "api.err.generic.hint"
        }
        return Message(
            kind: kind,
            summary: localized(summaryKey),
            hint: localized(hintKey),
            detail: rawDetail)
    }

    static func message(for error: Error) -> Message {
        let kind = classify(error)
        return message(forKind: kind, rawDetail: cleanDetail(for: error, kind: kind))
    }

    static func emptyModelsMessage() -> Message {
        message(forKind: .emptyModels, rawDetail: "GET /models → 0 chat models")
    }

    /// Short, non-alarming technical reason shown as the secondary detail line.
    private static func cleanDetail(for error: Error, kind: Kind) -> String {
        if let llmError = error as? LLMManagerError {
            switch llmError {
            case .httpError(let statusCode, let detail):
                return "HTTP \(statusCode) · \(detail)"
            case .invalidResponse:
                return "Invalid / non-JSON response from endpoint"
            default:
                break
            }
        }
        return (error as NSError).localizedDescription
    }
}
