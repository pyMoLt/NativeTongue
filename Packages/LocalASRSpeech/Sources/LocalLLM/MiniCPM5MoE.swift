import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN

// MiniCPM5 MoE (`minicpm5_moe`, e.g. MiniCPM5 15B-A2.5B), ported from the transformers
// reference: gated attention (one projection yields query and gate per head), sigmoid
// routing with a correction bias, one shared expert and dense first layers.

public struct MiniCPM5MoEConfiguration: Codable, Sendable {
	var hiddenSize: Int
	var intermediateSize: Int
	var moeIntermediateSize: Int
	var hiddenLayers: Int
	var attentionHeads: Int
	var kvHeads: Int
	var headDim: Int?
	var vocabularySize: Int
	var rmsNormEps: Float
	var ropeTheta: Float
	var ropeScaling: [String: StringOrNumber]?
	var maxPositionEmbeddings: Int?
	var routedExperts: Int
	var sharedExperts: Int
	var expertsPerToken: Int
	var firstDenseLayers: Int
	var routedScalingFactor: Float
	var normTopkProb: Bool
	var groups: Int
	var topkGroups: Int
	var attentionBias: Bool
	var tieWordEmbeddings: Bool

	var resolvedHeadDim: Int { headDim ?? hiddenSize / attentionHeads }

	enum CodingKeys: String, CodingKey {
		case hiddenSize = "hidden_size"
		case intermediateSize = "intermediate_size"
		case moeIntermediateSize = "moe_intermediate_size"
		case hiddenLayers = "num_hidden_layers"
		case attentionHeads = "num_attention_heads"
		case kvHeads = "num_key_value_heads"
		case headDim = "head_dim"
		case vocabularySize = "vocab_size"
		case rmsNormEps = "rms_norm_eps"
		case ropeTheta = "rope_theta"
		case ropeScaling = "rope_scaling"
		case maxPositionEmbeddings = "max_position_embeddings"
		case routedExperts = "n_routed_experts"
		case sharedExperts = "n_shared_experts"
		case expertsPerToken = "num_experts_per_tok"
		case firstDenseLayers = "first_k_dense_replace"
		case routedScalingFactor = "routed_scaling_factor"
		case normTopkProb = "norm_topk_prob"
		case groups = "n_group"
		case topkGroups = "topk_group"
		case attentionBias = "attention_bias"
		case tieWordEmbeddings = "tie_word_embeddings"
	}

	public init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		hiddenSize = try c.decode(Int.self, forKey: .hiddenSize)
		intermediateSize = try c.decode(Int.self, forKey: .intermediateSize)
		moeIntermediateSize = try c.decode(Int.self, forKey: .moeIntermediateSize)
		hiddenLayers = try c.decode(Int.self, forKey: .hiddenLayers)
		attentionHeads = try c.decode(Int.self, forKey: .attentionHeads)
		kvHeads = try c.decodeIfPresent(Int.self, forKey: .kvHeads) ?? attentionHeads
		headDim = try c.decodeIfPresent(Int.self, forKey: .headDim)
		vocabularySize = try c.decode(Int.self, forKey: .vocabularySize)
		rmsNormEps = try c.decodeIfPresent(Float.self, forKey: .rmsNormEps) ?? 1e-6
		ropeTheta = try c.decodeIfPresent(Float.self, forKey: .ropeTheta) ?? 10_000
		ropeScaling = try c.decodeIfPresent([String: StringOrNumber].self, forKey: .ropeScaling)
		maxPositionEmbeddings = try c.decodeIfPresent(Int.self, forKey: .maxPositionEmbeddings)
		routedExperts = try c.decode(Int.self, forKey: .routedExperts)
		sharedExperts = try c.decodeIfPresent(Int.self, forKey: .sharedExperts) ?? 0
		expertsPerToken = try c.decode(Int.self, forKey: .expertsPerToken)
		firstDenseLayers = try c.decodeIfPresent(Int.self, forKey: .firstDenseLayers) ?? 1
		routedScalingFactor = try c.decodeIfPresent(Float.self, forKey: .routedScalingFactor) ?? 1
		normTopkProb = try c.decodeIfPresent(Bool.self, forKey: .normTopkProb) ?? true
		groups = try c.decodeIfPresent(Int.self, forKey: .groups) ?? 1
		topkGroups = try c.decodeIfPresent(Int.self, forKey: .topkGroups) ?? 1
		attentionBias = try c.decodeIfPresent(Bool.self, forKey: .attentionBias) ?? false
		tieWordEmbeddings = try c.decodeIfPresent(Bool.self, forKey: .tieWordEmbeddings) ?? false
	}
}

/// The checkpoint stores float32 quantization scales, so quantized layers return float32;
/// casting back keeps the residual stream, KV cache and LM head in the activation type.
@inline(__always) private func activationTyped(_ y: MLXArray, like x: MLXArray) -> MLXArray { y.asType(x.dtype) }

final class MiniCPM5MoEAttention: Module {
	let heads: Int
	let kvHeads: Int
	let headDim: Int
	let scale: Float
	/// Query and output gate of every head, interleaved per head ([query | gate]).
	@ModuleInfo(key: "q_proj") var queryGate: Linear
	@ModuleInfo(key: "k_proj") var key: Linear
	@ModuleInfo(key: "v_proj") var value: Linear
	@ModuleInfo(key: "o_proj") var output: Linear
	let rope: RoPELayer

	init(_ config: MiniCPM5MoEConfiguration) {
		heads = config.attentionHeads
		kvHeads = config.kvHeads
		headDim = config.resolvedHeadDim
		scale = pow(Float(headDim), -0.5)
		_queryGate.wrappedValue = Linear(config.hiddenSize, 2 * heads * headDim, bias: config.attentionBias)
		_key.wrappedValue = Linear(config.hiddenSize, kvHeads * headDim, bias: config.attentionBias)
		_value.wrappedValue = Linear(config.hiddenSize, kvHeads * headDim, bias: config.attentionBias)
		_output.wrappedValue = Linear(heads * headDim, config.hiddenSize, bias: config.attentionBias)
		rope = initializeRope(
			dims: headDim, base: config.ropeTheta, traditional: false,
			scalingConfig: config.ropeScaling, maxPositionEmbeddings: config.maxPositionEmbeddings
		)
	}

	func callAsFunction(_ x: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?) -> MLXArray {
		let (batch, length) = (x.dim(0), x.dim(1))
		let parts = split(activationTyped(queryGate(x), like: x).reshaped(batch, length, heads, 2 * headDim), parts: 2, axis: -1)
		var queries = parts[0].transposed(0, 2, 1, 3)
		let gate = parts[1].reshaped(batch, length, heads * headDim)
		var keys = activationTyped(key(x), like: x).reshaped(batch, length, kvHeads, headDim).transposed(0, 2, 1, 3)
		let values = activationTyped(value(x), like: x).reshaped(batch, length, kvHeads, headDim).transposed(0, 2, 1, 3)
		let offset = cache?.ropeOffset
		queries = applyRotaryPosition(rope, to: queries, offset: offset)
		keys = applyRotaryPosition(rope, to: keys, offset: offset)
		let attended = attentionWithCacheUpdate(
			queries: queries, keys: keys, values: values, cache: cache, scale: scale, mask: mask
		)
		.transposed(0, 2, 1, 3)
		.reshaped(batch, length, -1)
		return activationTyped(output(attended * sigmoid(gate)), like: x)
	}
}

final class MiniCPM5MoEMLP: Module, UnaryLayer {
	@ModuleInfo(key: "gate_proj") var gate: Linear
	@ModuleInfo(key: "up_proj") var up: Linear
	@ModuleInfo(key: "down_proj") var down: Linear

	init(hiddenSize: Int, intermediateSize: Int) {
		_gate.wrappedValue = Linear(hiddenSize, intermediateSize, bias: false)
		_up.wrappedValue = Linear(hiddenSize, intermediateSize, bias: false)
		_down.wrappedValue = Linear(intermediateSize, hiddenSize, bias: false)
	}

	func callAsFunction(_ x: MLXArray) -> MLXArray {
		activationTyped(down(silu(activationTyped(gate(x), like: x)) * activationTyped(up(x), like: x)), like: x)
	}
}

/// Sigmoid scores; experts are chosen with the correction bias, weighted without it.
final class MiniCPM5MoERouter: Module {
	let topK: Int
	let groups: Int
	let topkGroups: Int
	let normTopkProb: Bool
	let scalingFactor: Float
	@ParameterInfo(key: "weight") var weight: MLXArray
	@ParameterInfo(key: "e_score_correction_bias") var correctionBias: MLXArray

	init(_ config: MiniCPM5MoEConfiguration) {
		topK = config.expertsPerToken
		groups = config.groups
		topkGroups = config.topkGroups
		normTopkProb = config.normTopkProb
		scalingFactor = config.routedScalingFactor
		_weight.wrappedValue = zeros([config.routedExperts, config.hiddenSize])
		_correctionBias.wrappedValue = zeros([config.routedExperts])
	}

	func callAsFunction(_ x: MLXArray) -> (indices: MLXArray, weights: MLXArray) {
		let scores = sigmoid(x.asType(.float32).matmul(weight.asType(.float32).T))
		var choice = scores + correctionBias.asType(.float32)
		if groups > 1 {
			choice = unflatten(choice, axis: -1, shape: [groups, -1])
			let groupScores = top(choice, k: 2, axis: -1).sum(axis: -1, keepDims: true)
			let dropped = groups - topkGroups
			let droppedGroups = argPartition(groupScores, kth: dropped - 1, axis: -2)[.ellipsis, ..<dropped, 0...]
			choice = putAlong(choice, stopGradient(droppedGroups), values: MLXArray(-Float.infinity), axis: -2)
			choice = flattened(choice, start: -2, end: -1)
		}
		let indices = argPartition(-choice, kth: topK - 1, axis: -1)[.ellipsis, ..<topK]
		var weights = takeAlong(scores, indices, axis: -1)
		if normTopkProb {
			weights = weights / (weights.sum(axis: -1, keepDims: true) + 1e-20)
		}
		return (indices, weights * scalingFactor)
	}
}

final class MiniCPM5MoEExperts: Module, UnaryLayer {
	let gate: MiniCPM5MoERouter
	@ModuleInfo(key: "switch_mlp") var experts: SwitchGLU
	@ModuleInfo(key: "shared_experts") var shared: MiniCPM5MoEMLP?

	init(_ config: MiniCPM5MoEConfiguration) {
		gate = MiniCPM5MoERouter(config)
		_experts.wrappedValue = SwitchGLU(
			inputDims: config.hiddenSize, hiddenDims: config.moeIntermediateSize, numExperts: config.routedExperts
		)
		if config.sharedExperts > 0 {
			_shared.wrappedValue = MiniCPM5MoEMLP(
				hiddenSize: config.hiddenSize, intermediateSize: config.moeIntermediateSize * config.sharedExperts
			)
		}
	}

	func callAsFunction(_ x: MLXArray) -> MLXArray {
		let (indices, weights) = gate(x)
		let routed = experts(x, indices)
		var y = weightedExpertSum(routed, weights).asType(x.dtype)
		if let shared { y = y + shared(x) }
		return y
	}
}

final class MiniCPM5MoEDecoderLayer: Module {
	@ModuleInfo(key: "self_attn") var attention: MiniCPM5MoEAttention
	let mlp: UnaryLayer
	@ModuleInfo(key: "input_layernorm") var inputNorm: RMSNorm
	@ModuleInfo(key: "post_attention_layernorm") var postAttentionNorm: RMSNorm

	init(_ config: MiniCPM5MoEConfiguration, index: Int) {
		_attention.wrappedValue = MiniCPM5MoEAttention(config)
		mlp = index < config.firstDenseLayers
			? MiniCPM5MoEMLP(hiddenSize: config.hiddenSize, intermediateSize: config.intermediateSize)
			: MiniCPM5MoEExperts(config)
		_inputNorm.wrappedValue = RMSNorm(dimensions: config.hiddenSize, eps: config.rmsNormEps)
		_postAttentionNorm.wrappedValue = RMSNorm(dimensions: config.hiddenSize, eps: config.rmsNormEps)
	}

	func callAsFunction(_ x: MLXArray, mask: MLXFast.ScaledDotProductAttentionMaskMode, cache: KVCache?) -> MLXArray {
		let h = x + attention(inputNorm(x), mask: mask, cache: cache)
		return h + mlp(postAttentionNorm(h))
	}
}

public final class MiniCPM5MoEInner: Module {
	@ModuleInfo(key: "embed_tokens") var embedTokens: Embedding
	let layers: [MiniCPM5MoEDecoderLayer]
	let norm: RMSNorm

	init(_ config: MiniCPM5MoEConfiguration) {
		_embedTokens.wrappedValue = Embedding(embeddingCount: config.vocabularySize, dimensions: config.hiddenSize)
		layers = (0 ..< config.hiddenLayers).map { MiniCPM5MoEDecoderLayer(config, index: $0) }
		norm = RMSNorm(dimensions: config.hiddenSize, eps: config.rmsNormEps)
	}

	func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
		var h = embedTokens(inputs)
		let mask = createAttentionMask(h: h, cache: cache?.first)
		for (index, layer) in layers.enumerated() {
			h = layer(h, mask: mask, cache: cache?[index])
		}
		return norm(h)
	}
}

public final class MiniCPM5MoEModel: Module, LLMModel, KVCacheDimensionProvider {
	public let vocabularySize: Int
	public let kvHeads: [Int]
	public let model: MiniCPM5MoEInner
	let configuration: MiniCPM5MoEConfiguration
	@ModuleInfo(key: "lm_head") var lmHead: Linear?

	public init(_ config: MiniCPM5MoEConfiguration) {
		configuration = config
		vocabularySize = config.vocabularySize
		kvHeads = Array(repeating: config.kvHeads, count: config.hiddenLayers)
		model = MiniCPM5MoEInner(config)
		if !config.tieWordEmbeddings {
			_lmHead.wrappedValue = Linear(config.hiddenSize, config.vocabularySize, bias: false)
		}
	}

	public func callAsFunction(_ inputs: MLXArray, cache: [KVCache]?) -> MLXArray {
		let out = model(inputs, cache: cache)
		if let lmHead { return lmHead(out).asType(.float32) }
		return model.embedTokens.asLinear(out)
	}

	public func sanitize(weights: [String: MLXArray]) -> [String: MLXArray] {
		var sanitized = weights
		if configuration.tieWordEmbeddings { sanitized["lm_head.weight"] = nil }
		// float32 scales and offsets take a slow quantized-matmul path in MLX; bfloat16 keeps
		// the result unchanged for this checkpoint and runs the fast kernels.
		for (key, value) in sanitized where (key.hasSuffix(".scales") || key.hasSuffix(".biases")) && value.dtype == .float32 {
			sanitized[key] = value.asType(.bfloat16)
		}
		return sanitized
	}

	public var loraLayers: [Module] { model.layers }
}

/// Registers `minicpm5_moe` with the text model factory (before loading; repeating is harmless).
public enum MiniCPM5MoERegistration {
	public static func register() async {
		await LLMTypeRegistry.shared.registerModelType("minicpm5_moe") { data in
			MiniCPM5MoEModel(try JSONDecoder().decode(MiniCPM5MoEConfiguration.self, from: data))
		}
	}
}
