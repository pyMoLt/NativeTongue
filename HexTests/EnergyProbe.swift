import Darwin
import Foundation
import IOKit

/// Energy and GPU readings for benchmarks, without root rights.
///
/// CPU energy comes from the kernel's per-process energy model (`ri_energy_nj`),
/// GPU busy time from the GPU driver's per-client accounting (`accumulatedGPUTime`),
/// and GPU power from the driver's filtered power reading, sampled while a block runs.
/// The GPU power reading covers the whole GPU, so the estimate assumes the benchmark
/// is the main GPU user while it runs.
///
/// Active only with `LOCAL_ASR_ENERGY_PROBE=1`; otherwise `measure` only times the block.
struct EnergyProbe {
	struct Reading {
		var seconds: Double
		var cpuJoules: Double?
		var gpuBusySeconds: Double?
		var gpuAverageWatts: Double?

		/// GPU energy estimate: average GPU power over the block times its duration.
		var gpuJoules: Double? { gpuAverageWatts.map { $0 * seconds } }

		/// CPU plus estimated GPU energy, formatted for a table cell ("–" when not measured).
		var totalJoulesText: String {
			guard let cpuJoules else { return "–" }
			return String(format: "%.1f", cpuJoules + (gpuJoules ?? 0))
		}

		/// Columns appended to benchmark tables: CPU J, GPU J, GPU busy s, average GPU W.
		var columns: String {
			func format(_ value: Double?, _ pattern: String) -> String { value.map { String(format: pattern, $0) } ?? "–" }
			return "\(format(cpuJoules, "%.1f")) | \(format(gpuJoules, "%.1f")) | \(format(gpuBusySeconds, "%.2f")) | \(format(gpuAverageWatts, "%.1f"))"
		}

		static let columnHeader = "CPU J | GPU J | GPU busy s | GPU W"
		static let columnSeparator = "---|---|---|---"
	}

	static var isEnabled: Bool { ProcessInfo.processInfo.environment["LOCAL_ASR_ENERGY_PROBE"] == "1" }

	/// Runs `block` and returns its result with timing and, when enabled, energy readings.
	static func measure<T>(_ block: () throws -> T) rethrows -> (T, Reading) {
		let enabled = isEnabled
		let start = enabled ? counters() : nil
		let sampler = enabled ? GPUPowerSampler() : nil
		sampler?.start()
		let began = DispatchTime.now().uptimeNanoseconds
		let value = try block()
		let elapsed = Double(DispatchTime.now().uptimeNanoseconds - began) / 1e9
		let watts = sampler?.stop()
		return (value, reading(seconds: elapsed, start: start, end: enabled ? counters() : nil, watts: watts))
	}

	/// Async variant of `measure`.
	static func measure<T>(_ block: () async throws -> T) async rethrows -> (T, Reading) {
		let enabled = isEnabled
		let start = enabled ? counters() : nil
		let sampler = enabled ? GPUPowerSampler() : nil
		sampler?.start()
		let began = DispatchTime.now().uptimeNanoseconds
		let value = try await block()
		let elapsed = Double(DispatchTime.now().uptimeNanoseconds - began) / 1e9
		let watts = sampler?.stop()
		return (value, reading(seconds: elapsed, start: start, end: enabled ? counters() : nil, watts: watts))
	}

	// MARK: Counters

	private struct Counters {
		var cpuNanojoules: UInt64
		var gpuNanoseconds: UInt64?
	}

	private static func reading(seconds: Double, start: Counters?, end: Counters?, watts: Double?) -> Reading {
		guard let start, let end else { return Reading(seconds: seconds) }
		let cpu = Double(end.cpuNanojoules &- start.cpuNanojoules) / 1e9
		var gpu: Double?
		if let a = start.gpuNanoseconds, let b = end.gpuNanoseconds { gpu = Double(b &- a) / 1e9 }
		return Reading(seconds: seconds, cpuJoules: cpu, gpuBusySeconds: gpu, gpuAverageWatts: watts)
	}

	private static func counters() -> Counters {
		Counters(cpuNanojoules: cpuEnergyNanojoules(), gpuNanoseconds: gpuBusyNanoseconds(pid: getpid()))
	}

	/// CPU energy of this process from the kernel's energy model.
	static func cpuEnergyNanojoules() -> UInt64 {
		var info = rusage_info_v6()
		let status = withUnsafeMutablePointer(to: &info) { pointer in
			pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
				proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
			}
		}
		return status == 0 ? info.ri_energy_nj : 0
	}

	/// GPU busy time of `pid`, summed over its GPU driver clients.
	static func gpuBusyNanoseconds(pid: Int32) -> UInt64? {
		let accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
		guard accelerator != 0 else { return nil }
		defer { IOObjectRelease(accelerator) }
		var iterator: io_iterator_t = 0
		guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
		defer { IOObjectRelease(iterator) }
		let prefix = "pid \(pid),"
		var total: UInt64 = 0
		var child = IOIteratorNext(iterator)
		while child != 0 {
			defer {
				IOObjectRelease(child)
				child = IOIteratorNext(iterator)
			}
			guard let creator = IORegistryEntryCreateCFProperty(child, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?
				.takeRetainedValue() as? String, creator.hasPrefix(prefix),
				let usage = IORegistryEntryCreateCFProperty(child, "AppUsage" as CFString, kCFAllocatorDefault, 0)?
				.takeRetainedValue() as? [[String: Any]]
			else { continue }
			for entry in usage {
				if let time = entry["accumulatedGPUTime"] as? NSNumber { total &+= time.uint64Value }
			}
		}
		return total
	}

	/// Filtered whole-GPU power reported by the GPU driver, in watts (driver reports milliwatts).
	static func gpuPowerWatts() -> Double? {
		let accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
		guard accelerator != 0 else { return nil }
		defer { IOObjectRelease(accelerator) }
		guard let value = IORegistryEntryCreateCFProperty(accelerator, "FilteredGPUPower" as CFString, kCFAllocatorDefault, 0)?
			.takeRetainedValue() as? NSNumber else { return nil }
		return value.doubleValue / 1000
	}
}

/// Samples the GPU power reading every 100 ms on its own thread while a block runs.
private final class GPUPowerSampler: @unchecked Sendable {
	private let lock = NSLock()
	private var running = false
	private var sum = 0.0
	private var count = 0
	private var thread: Thread?

	func start() {
		lock.withLock { running = true }
		let thread = Thread { [weak self] in
			while let self, self.lock.withLock({ self.running }) {
				if let watts = EnergyProbe.gpuPowerWatts() {
					self.lock.withLock {
						self.sum += watts
						self.count += 1
					}
				}
				Thread.sleep(forTimeInterval: 0.1)
			}
		}
		thread.qualityOfService = .utility
		self.thread = thread
		thread.start()
	}

	/// Stops sampling and returns the average power, or nil without samples.
	func stop() -> Double? {
		lock.withLock {
			running = false
			return count > 0 ? sum / Double(count) : nil
		}
	}
}
