import CoreGraphics
import Dispatch
import TriaKit

/// Un OCR que se porta como Vision en los macOS recientes: para reconocer, encarga trabajo a Swift Concurrency y espera
/// sin soltar el hilo a que acabe. Si quien lo llama ocupa con él un hilo de Swift Concurrency y no queda ninguno libre,
/// ese trabajo no llega a correr: Vision se quedaría esperando para siempre, y este se rinde a los 10 segundos.
public struct PoolDependentRecognizer: TextRecognizer {
    public struct Starved: Error {}

    public let text: String
    public init(text: String = String(repeating: "texto reconocido ", count: 20)) { self.text = text }

    public func recognizeText(in image: CGImage) throws -> String {
        let done = DispatchSemaphore(value: 0)
        Task { done.signal() }
        guard done.wait(timeout: .now() + 10) == .success else { throw Starved() }
        return text
    }
}
