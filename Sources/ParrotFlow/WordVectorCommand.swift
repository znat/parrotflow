import Foundation

/// `--word-vector "<sentence>" <word> [--around]` — the vector, as numbers.
///
///     ParrotFlow --word-vector "I deploy my app on Vercel." Vercel
///     tokens 3   norm 1.0000
///     +0.0212 -0.0147 +0.0331 ...
///
/// Exists so the Swift path can be checked against the Python one,
/// scripts/word-vector-reference.py. The two must agree to about four decimals.
///
/// `--around` gives the other vector — every token except the word's — which is
/// what a term's stored portrait is made of. `--all` prints every component
/// instead of the first eight.
@available(macOS 14, *)
enum WordVectorCommand {

    static func run(sentence: String, word: String, around: Bool, all: Bool = false) -> Int32 {
        let side: WordVectors.Side = around ? .around : .word
        let result = Blocking.run { () async -> Result<SentenceReadings.Pooled, Error> in
            do {
                return .success(try await SentenceReadings.shared.pooled(
                    side, of: word, in: sentence, language: WordVectors.language(of: sentence)
                ))
            } catch {
                return .failure(error)
            }
        }
        switch result {
        case .failure(let error):
            print("✗ \(error.localizedDescription)")
            return 1
        case .success(let pooled):
            let vector = pooled.vector
            let norm = (vector.reduce(0.0) { $0 + Double($1) * Double($1) }).squareRoot()
            print("tokens \(pooled.tokens)   taken \(pooled.picked)")
            print("dimensions \(vector.count)   norm \(String(format: "%.4f", norm))")
            print((all ? vector[...] : vector.prefix(8)).map { String(format: "%+.4f", $0) }.joined(separator: " "))
            return 0
        }
    }

    /// `--vector-centre <sentences.txt> <out.f32>`: the mean state of each
    /// line, averaged, as float32. How `WordVectors.centre(for:)` is made.
    static func centre(from path: String, to out: String) -> Int32 {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("✗ cannot read \(path)")
            return 2
        }
        let lines = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        let result = Blocking.run { () async -> Result<[Float], Error> in
            do { return .success(try await SentenceReadings.shared.meanState(of: lines)) } catch {
                return .failure(error)
            }
        }
        switch result {
        case .failure(let error):
            print("✗ \(error.localizedDescription)")
            return 1
        case .success(let mean):
            do {
                try mean.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: URL(fileURLWithPath: out))
            } catch {
                print("✗ \(error.localizedDescription)")
                return 1
            }
            print("sentences \(lines.count)   dimensions \(mean.count)   wrote \(out)")
            return 0
        }
    }
}

/// Runs one async call from a synchronous command and waits for it.
///
/// The commands in this file are `main.swift` top level, which is synchronous.
enum Blocking {
    static func run<T>(_ body: @escaping @Sendable () async -> T) -> T {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        Task { box.value = await body(); done.signal() }
        done.wait()
        guard let value = box.value else {
            // `done` is only signalled after `value` is set, so this cannot
            // happen; a crash here would be better than a wrong answer.
            fatalError("the async call signalled without a result")
        }
        return value
    }

    private final class Box<T>: @unchecked Sendable {
        var value: T?
    }
}
