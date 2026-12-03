import Foundation

public struct AutoEQHit: Equatable, Sendable, Identifiable {
    public var name: String
    public var path: String

    public var id: String { path }

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

public enum AutoEQError: Error, Equatable {
    case emptyQuery
    case requestFailed
    case noProfile
}

public actor AutoEQClient {
    private let session: URLSession
    private var cache: [String: ParsedParametricEQ] = [:]

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func search(query: String) async throws -> [AutoEQHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { throw AutoEQError.emptyQuery }
        var components = URLComponents(string: "https://api.github.com/search/code")!
        components.queryItems = [
            URLQueryItem(name: "q", value: "repo:jaakkopasanen/AutoEq filename:ParametricEQ.txt \(trimmed)"),
            URLQueryItem(name: "per_page", value: "20")
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Fader", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw AutoEQError.requestFailed
        }
        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        return decoded.items.map { item in
            let name = item.path.split(separator: "/").dropLast().last.map(String.init) ?? item.name
            return AutoEQHit(name: name, path: item.path)
        }
    }

    public func profile(for hit: AutoEQHit) async throws -> ParsedParametricEQ {
        if let cached = cache[hit.path] { return cached }
        let encoded = hit.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? hit.path
        guard let url = URL(string: "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/\(encoded)") else {
            throw AutoEQError.noProfile
        }
        var request = URLRequest(url: url)
        request.setValue("Fader", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, let text = String(data: data, encoding: .utf8) else {
            throw AutoEQError.noProfile
        }
        let parsed = ParametricEQFile.parse(text)
        guard !parsed.filters.isEmpty else { throw AutoEQError.noProfile }
        cache[hit.path] = parsed
        return parsed
    }

    private struct SearchResponse: Decodable {
        var items: [Item]
    }

    private struct Item: Decodable {
        var name: String
        var path: String
    }
}
