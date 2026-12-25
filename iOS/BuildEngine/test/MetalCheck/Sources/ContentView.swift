import Metal
import SwiftUI

struct ContentView: View {
    @State private var result: Result<Int, any Error>?
    private let start = Date()

    var body: some View {
        TimelineView(.animation) { timeline in
            let time = Float(timeline.date.timeIntervalSince(start))
            List {
                Section("A shader that calculates") {
                    switch result {
                    case .success(let count): CheckRow(title: "\(count) results are right", isRight: true)
                    case .failure(let error): CheckRow(title: "\(error)", isRight: false)
                    case nil: CheckRow(title: "Calculating…")
                    }
                }
                Section("Right if blue rings move here") {
                    GeometryReader { geometry in
                        Rectangle().colorEffect(ShaderLibrary.waves(.float2(geometry.size), .float(time)))
                    }
                    .frame(height: 180)
                    .listRowInsets(EdgeInsets())
                }
                Section("Right if this text wobbles") {
                    Text("Compiled on this iPhone")
                        .font(.title2.bold())
                        .padding(.vertical, 8)
                        .layerEffect(ShaderLibrary.wobble(.float(time)), maxSampleOffset: CGSize(width: 0, height: 4))
                }
            }
        }
        .task { result = Result { try Calculation.run() } }
    }
}

enum Calculation {
    struct Failure: Error, CustomStringConvertible { var description: String }

    /// Compares the shader's results with the processor's.
    static func run() throws -> Int {
        guard let device = MTLCreateSystemDefaultDevice() else { throw Failure(description: "No Metal device") }
        guard let library = device.makeDefaultLibrary() else { throw Failure(description: "No default.metallib") }
        let constants = MTLFunctionConstantValues()
        var offset: Int32 = 3
        constants.setConstantValue(&offset, type: .int, index: 0)
        let function = try library.makeFunction(name: "multiply", constantValues: constants)
        let pipeline = try device.makeComputePipelineState(function: function)

        let first = (0..<1024).map { Float($0) * 0.5 }
        let second = (0..<1024).map { Float(1024 - $0) * 0.25 }
        let size = first.count * MemoryLayout<Float>.stride
        guard let firstBuffer = device.makeBuffer(bytes: first, length: size),
              let secondBuffer = device.makeBuffer(bytes: second, length: size),
              let resultBuffer = device.makeBuffer(length: size),
              let commands = device.makeCommandQueue()?.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder() else { throw Failure(description: "No buffers") }
        encoder.setComputePipelineState(pipeline)
        for (index, buffer) in [firstBuffer, secondBuffer, resultBuffer].enumerated() {
            encoder.setBuffer(buffer, offset: 0, index: index)
        }
        encoder.dispatchThreads(
            MTLSize(width: first.count, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1)
        )
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()

        let results = resultBuffer.contents().bindMemory(to: Float.self, capacity: first.count)
        let wrong = first.indices.filter { abs(results[$0] - (first[$0] * second[$0] + 3)) > 0.01 }
        guard wrong.isEmpty else { throw Failure(description: "\(wrong.count) results are wrong") }
        return first.count
    }
}

struct CheckRow: View {
    var title: String
    /// Not known yet if nil
    var isRight: Bool?

    var body: some View {
        Label(title, systemImage: isRight.map { $0 ? "checkmark.circle.fill" : "xmark.circle.fill" } ?? "clock")
            .foregroundStyle(isRight.map { $0 ? .green : .red } ?? .secondary)
    }
}

#Preview { ContentView() }
