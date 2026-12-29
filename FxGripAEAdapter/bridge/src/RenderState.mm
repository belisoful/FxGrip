// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "RenderState.hpp"

#include "Module.hpp"
#include "Scene.hpp"

#include <algorithm>
#include <cmath>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

namespace {

constexpr std::uint16_t kStateVersion = 1;

/*! Writes and reads the parts of a state. A part that cannot be read makes the reader fail for good. */
class StateWriter {
public:
	explicit StateWriter(Bytes& out) : writer_(out) {}
	void put(bool v) { writer_.u8(v ? 1 : 0); }
	void put(std::uint32_t v) { writer_.u32(v); }
	void put(double v) { writer_.f64(v); }
	void put(std::int64_t v)
	{
		const auto bits = static_cast<std::uint64_t>(v);
		writer_.u32(static_cast<std::uint32_t>(bits & 0xFFFFFFFFu));
		writer_.u32(static_cast<std::uint32_t>(bits >> 32));
	}
	void put(const Bytes& v) { writer_.bytes(v); }
	void put(const HostTime& v)
	{
		put(v.value());
		put(v.scale());
	}
	void put(const CMTime& v)
	{
		put(v.value);
		put(static_cast<std::uint32_t>(v.timescale));
		put(static_cast<std::uint32_t>(v.flags));
	}
	void put(const Point2D& v)
	{
		put(v.x);
		put(v.y);
	}
	void put(const RGB& v)
	{
		put(v.r);
		put(v.g);
		put(v.b);
	}
	void put(const HostValue& v) { v.encode(writer_); }
	void put(const PathData& v)
	{
		put(v.closed());
		put(static_cast<std::uint32_t>(v.vertices().size()));
		for (const PathVertex& vertex : v.vertices()) {
			put(vertex.location);
			put(vertex.inTangent);
			put(vertex.outTangent);
			put(vertex.splineWeight);
			put(static_cast<std::uint32_t>(vertex.style));
		}
	}
	void put(const CompositionMatrix& v)
	{
		for (const auto& row : v) {
			for (const double cell : row) {
				put(cell);
			}
		}
	}
	void put(const CompositionCamera& v)
	{
		put(v.toWorld);
		put(v.distanceToImagePlane);
		put(v.imageWidth);
		put(v.imageHeight);
	}
	void put(const CompositionLight& v)
	{
		put(static_cast<std::uint32_t>(v.kind));
		put(v.toWorld);
		put(v.color);
		put(v.intensity);
		put(v.coneAngle);
		put(v.coneFeather);
	}
	void put(const FrameRequest& v)
	{
		put(v.layer);
		put(v.time);
	}
	template <typename T>
	void put(const std::optional<T>& v)
	{
		put(v.has_value());
		if (v) {
			put(*v);
		}
	}
	template <typename T>
	void put(const std::vector<T>& v)
	{
		put(static_cast<std::uint32_t>(v.size()));
		for (const T& item : v) {
			put(item);
		}
	}
	template <typename A, typename B>
	void put(const std::pair<A, B>& v)
	{
		put(v.first);
		put(v.second);
	}
	template <typename K, typename T>
	void put(const std::map<K, T>& v)
	{
		put(static_cast<std::uint32_t>(v.size()));
		for (const auto& [key, item] : v) {
			put(key);
			put(item);
		}
	}

private:
	ByteWriter writer_;
};

class StateReader {
public:
	explicit StateReader(const Bytes& in) : reader_(in) {}
	bool ok() const noexcept { return ok_; }
	void get(bool& v)
	{
		std::uint8_t byte = 0;
		check(reader_.u8(byte));
		v = byte != 0;
	}
	void get(std::uint32_t& v) { check(reader_.u32(v)); }
	void get(double& v) { check(reader_.f64(v)); }
	void get(std::int64_t& v)
	{
		std::uint32_t low = 0;
		std::uint32_t high = 0;
		check(reader_.u32(low) && reader_.u32(high));
		v = static_cast<std::int64_t>(static_cast<std::uint64_t>(low) | static_cast<std::uint64_t>(high) << 32);
	}
	void get(Bytes& v) { check(reader_.bytes(v)); }
	void get(HostTime& v)
	{
		std::int64_t value = 0;
		std::int64_t scale = 1;
		get(value);
		get(scale);
		v = HostTime(value, scale);
	}
	void get(CMTime& v)
	{
		std::int64_t value = 0;
		std::uint32_t scale = 0;
		std::uint32_t flags = 0;
		get(value);
		get(scale);
		get(flags);
		v = {value, static_cast<CMTimeScale>(scale), static_cast<CMTimeFlags>(flags), 0};
	}
	void get(Point2D& v)
	{
		get(v.x);
		get(v.y);
	}
	void get(RGB& v)
	{
		get(v.r);
		get(v.g);
		get(v.b);
	}
	void get(HostValue& v) { check(HostValue::decode(reader_, v)); }
	void get(PathData& v)
	{
		bool closed = false;
		get(closed);
		std::vector<PathVertex> vertices;
		each([&] {
			PathVertex vertex;
			std::uint32_t style = 0;
			get(vertex.location);
			get(vertex.inTangent);
			get(vertex.outTangent);
			get(vertex.splineWeight);
			get(style);
			vertex.style = static_cast<PathStyle>(style);
			vertices.push_back(vertex);
		});
		v = PathData(vertices, closed);
	}
	void get(CompositionMatrix& v)
	{
		for (auto& row : v) {
			for (double& cell : row) {
				get(cell);
			}
		}
	}
	void get(CompositionCamera& v)
	{
		get(v.toWorld);
		get(v.distanceToImagePlane);
		get(v.imageWidth);
		get(v.imageHeight);
	}
	void get(CompositionLight& v)
	{
		std::uint32_t kind = 0;
		get(kind);
		v.kind = static_cast<CompositionLightKind>(kind);
		get(v.toWorld);
		get(v.color);
		get(v.intensity);
		get(v.coneAngle);
		get(v.coneFeather);
	}
	void get(FrameRequest& v)
	{
		get(v.layer);
		get(v.time);
	}
	template <typename T>
	void get(std::optional<T>& v)
	{
		bool has = false;
		get(has);
		if (has && ok_) {
			get(v.emplace());
		}
	}
	template <typename T>
	void get(std::vector<T>& v)
	{
		each([&] { get(v.emplace_back()); });
	}
	template <typename A, typename B>
	void get(std::pair<A, B>& v)
	{
		get(v.first);
		get(v.second);
	}
	template <typename K, typename T>
	void get(std::map<K, T>& v)
	{
		each([&] {
			K key{};
			get(key);
			get(v[key]);
		});
	}

private:
	void check(bool read) { ok_ = ok_ && read; }
	template <typename Read>
	void each(const Read& read)
	{
		std::uint32_t count = 0;
		get(count);
		for (std::uint32_t i = 0; i < count && ok_; ++i) {
			read();
		}
	}

	ByteReader reader_;
	bool ok_{true};
};

/*! The fields of a state in their order. */
template <typename State, typename Visit>
void eachField(State& state, const Visit& visit)
{
	visit(state.time);
	visit(state.hostTime);
	visit(state.origin);
	visit(state.frameRate.num);
	visit(state.frameRate.den);
	visit(state.duration);
	visit(state.draft);
	visit(state.hasScene);
	visit(state.instance);
	visit(state.dependencies);
	visit(state.values);
	visit(state.paths);
	visit(state.cameras);
	visit(state.lights);
	visit(state.frames);
}

LayerExtent extentOf(const PixelRect& area, const PixelRect& layer)
{
	return {area.intersect(layer), layer, true};
}

/*! The size of the layer at full resolution, in square pixels. */
Point2D fullSizeOf(const RenderInfo& info) noexcept
{
	return {info.layerWidth / info.downsample.x * info.pixelAspect, info.layerHeight / info.downsample.y};
}

/*! Asks the host and writes the answers into the state. */
class CaptureHost final : public PreRenderHost {
public:
	CaptureHost(id<FxGripAPIAccessing> apis, RenderState& state, const RenderInfo& info, bool wellsAreConnected)
	: apis_(apis), state_(state), info_(info), wellsAreConnected_(wellsAreConnected), profile_(hostProfile(state.hasScene))
	{
	}
	const HostProfile& profile() const noexcept override { return profile_; }
	Error read(const ParamSpec& spec, int, HostTime time, ParamValue& out) override
	{
		const std::pair key{hostIdOf(spec), time};
		auto found = state_.values.find(key);
		if (found == state_.values.end()) {
			HostValue value;
			if (Error error = readHost(apis_.paramGetAPIv6, spec, state_.toHost(time), value)) {
				return error;
			}
			found = state_.values.emplace(key, std::move(value)).first;
		}
		out = toParamValue(spec, found->second, {static_cast<double>(info_.layerWidth), static_cast<double>(info_.layerHeight)});
		return Error::none();
	}
	Result<PathData> readPath(const ParamSpec& spec, int, HostTime time) override
	{
		const std::pair key{hostIdOf(spec), time};
		auto found = state_.paths.find(key);
		if (found == state_.paths.end()) {
			PathData path;
			if (Error error = readHostPath(apis_, spec, state_.toHost(time), path)) {
				return error;
			}
			found = state_.paths.emplace(key, std::move(path)).first;
		}
		return toLayerPath(found->second, {1, 1}, info_.layerHeight);
	}
	Result<LayerExtent> checkOut(const LayerCheckout& request, int) override
	{
		const FrameRequest frame{request.layer == kParameterIdRoot ? 0u : static_cast<std::uint32_t>(request.layer), request.time};
		want(frame);
		if (frame.layer != 0 && !wellsAreConnected_) {
			return LayerExtent{};
		}
		return extentOf(request.area, info_.layerRect());
	}
	std::optional<CompositionCamera> camera(HostTime time) override
	{
		const auto [place, isNew] = state_.cameras.try_emplace(time);
		if (isNew) {
			place->second = readCamera(apis_, state_.toHost(time));
		}
		return place->second ? std::optional(inImage(*place->second, fullSizeOf(info_))) : std::nullopt;
	}
	std::vector<CompositionLight> lights(HostTime time) override
	{
		const auto [place, isNew] = state_.lights.try_emplace(time);
		if (isNew) {
			place->second = readLights(apis_, state_.toHost(time));
		}
		return inImage(place->second, fullSizeOf(info_));
	}
	std::optional<RGB> background() override
	{
		logOnce("FxPlug does not tell the background color of a project, so an effect that asks gets none.");
		return std::nullopt;
	}
	Error mixDependency(std::span<const std::uint8_t> bytes) override
	{
		state_.dependencies.insert(state_.dependencies.end(), bytes.begin(), bytes.end());
		return Error::none();
	}

private:
	void want(const FrameRequest& frame)
	{
		if (std::find(state_.frames.begin(), state_.frames.end(), frame) == state_.frames.end()) {
			state_.frames.push_back(frame);
		}
	}

	id<FxGripAPIAccessing> apis_;
	RenderState& state_;
	const RenderInfo& info_;
	bool wellsAreConnected_;
	HostProfile profile_;
};

/*! Answers from the state and the images of the render. */
class ReplayHost final : public PreRenderHost {
public:
	ReplayHost(const RenderState& state, const RenderImages& images, const RenderInfo& info) : state_(state), images_(images), info_(info), profile_(hostProfile(state.hasScene)) {}
	const HostProfile& profile() const noexcept override { return profile_; }
	Error read(const ParamSpec& spec, int, HostTime time, ParamValue& out) override
	{
		const auto found = state_.values.find({hostIdOf(spec), time});
		if (found == state_.values.end()) {
			return missing("a value", time);
		}
		out = toParamValue(spec, found->second, {static_cast<double>(info_.layerWidth), static_cast<double>(info_.layerHeight)});
		return Error::none();
	}
	Result<PathData> readPath(const ParamSpec& spec, int, HostTime time) override
	{
		const auto found = state_.paths.find({hostIdOf(spec), time});
		if (found == state_.paths.end()) {
			return missing("a path", time);
		}
		return toLayerPath(found->second, info_.downsample, info_.layerHeight);
	}
	Result<LayerExtent> checkOut(const LayerCheckout& request, int) override
	{
		const std::uint32_t layer = request.layer == kParameterIdRoot ? 0u : static_cast<std::uint32_t>(request.layer);
		const RenderImages::Source* source = images_.source(layer, request.time);
		if (source == nullptr) {
			return missing("a frame", request.time);
		}
		if (source->rect.empty() && layer != 0) {
			return LayerExtent{};
		}
		return extentOf(request.area, source->rect);
	}
	std::optional<CompositionCamera> camera(HostTime time) override
	{
		const auto found = state_.cameras.find(time);
		return found == state_.cameras.end() || !found->second ? std::nullopt : std::optional(inImage(*found->second, fullSizeOf(info_)));
	}
	std::vector<CompositionLight> lights(HostTime time) override
	{
		const auto found = state_.lights.find(time);
		return found == state_.lights.end() ? std::vector<CompositionLight>{} : inImage(found->second, fullSizeOf(info_));
	}
	Error mixDependency(std::span<const std::uint8_t>) override { return Error::none(); }

private:
	static Error missing(const char* what, HostTime time)
	{
		return Error::make(ErrorCode::Render, "The effect asked for something else than before.", std::string("the pre-render of the render's state did not ask for ") + what + " that the render needs")
			.with("seconds", std::to_string(time.seconds()));
	}

	const RenderState& state_;
	const RenderImages& images_;
	const RenderInfo& info_;
	HostProfile profile_;
};

Field fieldOf(FxField field) noexcept
{
	switch (field) {
	case kFxField_UPPER:
		return Field::Upper;
	case kFxField_LOWER:
		return Field::Lower;
	default:
		return Field::None;
	}
}

}  // namespace

CMTime RenderState::toHost(HostTime layerTime) const noexcept
{
	return CMTIME_IS_NUMERIC(hostTime) && layerTime == time ? hostTime : toCMTime(layerTime, origin);
}

Bytes RenderState::encode() const
{
	Bytes out;
	StateWriter writer(out);
	writer.put(static_cast<std::uint32_t>(kStateVersion));
	eachField(*this, [&writer](const auto& field) { writer.put(field); });
	return out;
}

Result<RenderState> RenderState::decode(NSData* bytes)
{
	const Bytes in = toBytes(bytes);
	StateReader reader(in);
	std::uint32_t version = 0;
	RenderState state;
	reader.get(version);
	if (reader.ok() && version == kStateVersion) {
		eachField(state, [&reader](auto& field) { reader.get(field); });
		if (reader.ok() && !state.frames.empty()) {
			return state;
		}
	}
	return Error::make(ErrorCode::Codec, "The application handed over a state that cannot be read.");
}

Error captureState(const EffectDeclaration& declaration, const Instance& instance, id<FxGripAPIAccessing> apis, Point2D fullSize, double pixelAspect, RenderState& state)
{
	RenderInfo info;
	info.time = state.time;
	info.frameRate = state.frameRate;
	info.duration = state.duration;
	info.layerWidth = static_cast<int>(std::lround(fullSize.x / pixelAspect));
	info.layerHeight = static_cast<int>(std::lround(fullSize.y));
	info.pixelAspect = pixelAspect;
	info.requested = info.layerRect();
	info.depth = BitDepth::Float;
	info.draft = state.draft;
	info.gpu = declaration.descriptor().rendersOnGpu;
	state.hasScene = hasScene(apis);
	state.frames = {{0, state.time}};
	const auto& specs = declaration.params().specs();
	const bool hasWell = std::any_of(specs.begin(), specs.end(), [](const ParamSpec& spec) { return spec.type == ParamType::Layer; });
	for (const bool isConnected : {true, false}) {
		if (!isConnected && !hasWell) {
			break;
		}
		CaptureHost host(apis, state, info, isConnected);
		const auto snapshot = PreRender::run(declaration, instance, info, host);
		if (!snapshot.ok()) {
			return snapshot.error();
		}
	}
	// The layer stands in for an empty well that has it as its default, so its frame comes along.
	const std::vector<FrameRequest> asked = state.frames;
	for (const FrameRequest& frame : asked) {
		const ParamSpec* spec = frame.layer == 0 ? nullptr : declaration.params().find(static_cast<ParameterId>(frame.layer));
		const FrameRequest own{0, frame.time};
		if (spec != nullptr && spec->layer == LayerDefault::Self && std::find(state.frames.begin(), state.frames.end(), own) == state.frames.end()) {
			state.frames.push_back(own);
		}
	}
	return Error::none();
}

Result<RenderImages> RenderImages::make(const RenderState& state, const ParamTable& params, NSArray<FxImageTile*>* sources, FxImageTile* destination)
{
	const auto unknown = [](const char* what) {
		return Error::make(ErrorCode::HostCall, "The application handed over a frame that cannot be used.", std::string("the ") + what + " is turned, skewed or mirrored");
	};
	RenderImages images;
	const std::optional<Placement> place = Placement::of(destination);
	if (!place) {
		return unknown("destination");
	}
	images.destination_ = *place;
	images.field_ = fieldOf(destination.field);
	images.frames_ = state.frames;
	for (const ParamSpec& spec : params.specs()) {
		if (spec.type == ParamType::Layer) {
			images.defaults_[static_cast<std::uint32_t>(spec.id)] = spec.layer;
		}
	}
	if (sources.count != state.frames.size()) {
		logOnce("The application handed over " + std::to_string(sources.count) + " images for " + std::to_string(state.frames.size()) + " requests. A missing one counts as empty.");
	}
	for (std::size_t i = 0; i < state.frames.size(); ++i) {
		Source source;
		source.tile = i < sources.count ? sources[i] : nil;
		if (source.tile != nil && !FxGripRectIsEmpty(source.tile.imagePixelBounds)) {
			const std::optional<Placement> sourcePlace = Placement::of(source.tile);
			if (!sourcePlace) {
				return unknown("source");
			}
			source.place = *sourcePlace;
			source.grid = state.frames[i].layer == 0 ? gridOfInput(source.tile, *sourcePlace, *place) : gridOfWell(source.tile, *sourcePlace, *place);
			source.rect = source.grid.rect();
		} else {
			source.tile = nil;
		}
		images.sources_.push_back(source);
	}
	// Without a picture at this time the layer is the destination's image.
	Source& own = images.sources_.front();
	images.grid_ = own.tile != nil ? own.grid : gridOfInput(destination, *place, *place);
	for (std::size_t i = 0; i < state.frames.size(); ++i) {
		Source& source = images.sources_[i];
		if (state.frames[i].layer != 0 || source.tile == nil) {
			continue;
		}
		// The layer at another time can have another size. Its pixels keep the corner of this frame.
		const auto left = static_cast<int>(std::lround((source.grid.left - images.grid_.left) * images.grid_.scaleX));
		const auto top = static_cast<int>(std::lround((images.grid_.top - source.grid.top) * images.grid_.scaleY));
		source.rect = {left, top, left + source.grid.width, top + source.grid.height};
		source.grid = images.grid_;
	}
	return images;
}

const RenderImages::Source* RenderImages::source(std::uint32_t layer, HostTime time) const
{
	const auto found = std::find(frames_.begin(), frames_.end(), FrameRequest{layer, time});
	if (found == frames_.end()) {
		return nullptr;
	}
	const Source& source = sources_[static_cast<std::size_t>(found - frames_.begin())];
	if (layer != 0 && source.tile == nil) {
		const auto stated = defaults_.find(layer);
		if (stated != defaults_.end() && stated->second == LayerDefault::Self) {
			return this->source(0, time);
		}
	}
	return &source;
}

RenderInfo RenderImages::info(const RenderState& state, const PixelRect& requested) const
{
	RenderInfo info;
	info.time = state.time;
	info.frameRate = state.frameRate;
	info.duration = state.duration;
	info.requested = requested;
	info.layerWidth = grid_.width;
	info.layerHeight = grid_.height;
	info.downsample = {grid_.scaleY, grid_.scaleY};
	info.pixelAspect = grid_.scaleY / grid_.scaleX;
	info.field = field_;
	info.depth = BitDepth::Float;
	info.draft = state.draft;
	return info;
}

Result<std::shared_ptr<const RenderSnapshot>> replay(const EffectDeclaration& declaration, const RenderState& state, const RenderImages& images, const RenderInfo& info)
{
	Error problem;
	const Instance instance = Instance::restore(state.instance, declaration.descriptor().sequenceType, &problem);
	if (problem) {
		logOnce(declaration.descriptor().name + ": " + problem.describe());
	}
	ReplayHost host(state, images, info);
	return PreRender::run(declaration, instance, info, host);
}

}  // namespace fxplug

AEGRIP_NAMESPACE_END
