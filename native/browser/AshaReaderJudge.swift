import Foundation

// Asks the quiet model which pieces of a page are the article. The list goes in, numbers
// come back. AshaReaderCheck writes the list and reads the answer.
final class AshaReaderJudge {
    enum Outcome {
        case keep([Int])
        case notAnArticle
        case failure(String)
    }

    private var model: AshaQuietModel?

    static func backend(_ done: @escaping (AshaChatBackend?) -> Void) { AshaQuietModel.backend(done) }
    static func isLocal(_ backend: AshaChatBackend) -> Bool { AshaQuietModel.isLocal(backend) }

    init(pieces: [AshaReaderPiece], title: String, host: String, backend: AshaChatBackend, completion: @escaping (Outcome) -> Void) {
        // Ollama cuts what doesn't fit its context without a word, so its share is small.
        guard let listing = AshaReaderCheck.listing(pieces, title: title, host: host, budget: backend == .ollama ? 24_000 : 240_000) else {
            DispatchQueue.main.async { completion(.failure(ashaText("This page is too long to check."))) }
            return
        }
        model = AshaQuietModel(listing, instructions: AshaReaderCheck.instructions, backend: backend) { result in
            switch result {
            case let .failure(problem): completion(.failure(problem.text))
            case let .success(text):
                switch AshaReaderCheck.parse(text, pieces: pieces) {
                case let .keep(indices)?: completion(.keep(indices))
                case .notAnArticle?: completion(.notAnArticle)
                case nil: completion(.failure(ashaText("The answer couldn't be read, so the page stays as it was.")))
                }
            }
        }
    }

    func stop() { model?.stop() }
}
