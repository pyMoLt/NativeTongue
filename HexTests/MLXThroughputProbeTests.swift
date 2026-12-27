import Foundation
import MLX
import XCTest

/// Matrix-multiply throughput of the bundled MLX build (FP16 and 4-bit weights), to see
/// whether the GPU's matrix accelerators are in use. Runs only with `LOCAL_ASR_MLX_PROBE=1`.
final class MLXThroughputProbeTests: XCTestCase {
	func testMatmulThroughput() throws {
		guard ProcessInfo.processInfo.environment["LOCAL_ASR_MLX_PROBE"] == "1" else {
			throw XCTSkip("probe only on request")
		}
		let n = 8192
		let a = MLXRandom.normal([n, n]).asType(.float16)
		let b = MLXRandom.normal([n, n]).asType(.float16)
		eval(a, b)
		for _ in 0 ..< 2 { eval(matmul(a, b)) }
		var started = Date()
		for _ in 0 ..< 10 { eval(matmul(a, b)) }
		let dense = Date().timeIntervalSince(started) / 10
		var lines = ["fp16 8192^3: \(String(format: "%.1f", 2 * pow(Double(n), 3) / dense / 1e12)) TFLOPS"]

		let weights = MLXRandom.normal([4096, 4096]).asType(.float16)
		let (wq, scales, biases) = quantized(weights, groupSize: 64, bits: 4)
		let x = MLXRandom.normal([2048, 4096]).asType(.float16)
		eval(wq, scales, x)
		if let biases { eval(biases) }
		for _ in 0 ..< 3 { eval(quantizedMatmul(x, wq, scales: scales, biases: biases, transpose: true, groupSize: 64, bits: 4)) }
		started = Date()
		for _ in 0 ..< 20 { eval(quantizedMatmul(x, wq, scales: scales, biases: biases, transpose: true, groupSize: 64, bits: 4)) }
		let quant = Date().timeIntervalSince(started) / 20
		lines.append("q4 2048x4096x4096: \(String(format: "%.1f", 2.0 * 2048 * 4096 * 4096 / quant / 1e12)) TFLOPS")
		try (lines.joined(separator: "\n") + "\n").write(toFile: "/private/tmp/LocalASR-MLX-probe.txt", atomically: true, encoding: .utf8)
	}
}
