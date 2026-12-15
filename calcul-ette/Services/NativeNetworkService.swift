//
//  NativeNetworkService.swift
//  calcul'ette
//
//  V28: Native replacement for Alamofire - zero dependencies
//

import Foundation
import UIKit

// 4.6.1 — User-Agent UNIQUE, aligné sur l'iOS RÉEL de l'appareil. Avant : des UA en dur
// (« iPhone OS 16_0 », « 17_0 ») sur des appareils en iOS 15 — le décalage UA ↔ empreinte
// TLS est un signal de bot classique, et le POST /front/authenticate répondait alors
// « identifiants invalides ou inconnus » même avec des identifiants corrects (iPhone 7).
enum AppIdentity {
    static let userAgent: String = {
        let raw = UIDevice.current.systemVersion            // ex. « 15.8.4 »
        let os = raw.replacingOccurrences(of: ".", with: "_")
        let major = raw.split(separator: ".").first ?? "15"
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(os) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
    }()
}

enum NetworkError: Error, LocalizedError {
    case invalidURL
    case noData
    case httpStatus(Int)
    case decoding(Error)
    case encoding(Error)
    
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid URL"
        case .noData: return "No data received"
        case .httpStatus(let code): return "HTTP Error: \(code)"
        case .decoding(let e): return "Decoding error: \(e.localizedDescription)"
        case .encoding(let e): return "Encoding error: \(e.localizedDescription)"
        }
    }
}

final class NativeNetworkService {
    static let shared = NativeNetworkService()
    
    private var session: URLSession { URLSession.shared }
    private let defaultHeaders: [String: String]
    
    private init() {
        self.defaultHeaders = [
            "User-Agent": AppIdentity.userAgent,
            "Accept": "application/json, text/html;q=0.9, */*;q=0.8"
        ]
    }
    
    func request(_ url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.allHTTPHeaderFields = defaultHeaders.merging(headers) { _, new in new }
        request.httpBody = body
        
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.invalidURL
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw NetworkError.httpStatus(httpResponse.statusCode)
        }
        return (data, httpResponse)
    }
    
    func get(_ url: URL, headers: [String: String] = [:]) async throws -> Data {
        let (data, _) = try await request(url, method: "GET", headers: headers)
        return data
    }
    
    func post(_ url: URL, body: [String: String], headers: [String: String] = [:]) async throws -> Data {
        let formBody = body.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        let bodyData = formBody.data(using: .utf8)
        var combinedHeaders = headers
        combinedHeaders["Content-Type"] = "application/x-www-form-urlencoded; charset=UTF-8"
        let (data, _) = try await request(url, method: "POST", headers: combinedHeaders, body: bodyData)
        return data
    }
    
    func downloadImage(from url: URL) async throws -> UIImage? {
        let (data, response) = try await session.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode),
              let image = UIImage(data: data) else {
            return nil
        }
        return image
    }
}

extension String {
    func formEncoded() -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        return self.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
