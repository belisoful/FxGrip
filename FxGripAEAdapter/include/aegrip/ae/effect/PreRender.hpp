// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  PreRender.hpp
	@brief The step before a render: the effect names the layers it reads and the output it yields.

	Introduced in AEGrip 0.1.0. A layer that is not requested here is not available to the render. That
	is Adobe's own rule.
*/
#pragma once

#include <aegrip/ae/effect/ClipInfo.hpp>
#include <aegrip/ae/effect/Composition.hpp>
#include <aegrip/ae/effect/EffectDescriptor.hpp>
#include <aegrip/ae/effect/RenderSnapshot.hpp>
#include <aegrip/ae/host/HostProfile.hpp>
#include <aegrip/core/Codec.hpp>

#include <memory>
#include <optional>
#include <span>
#include <utility>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

class EffectDeclaration;

/*! What a pre-render needs from the host. The bridge implements it for each render path. */
class PreRenderHost {
public:
	virtual ~PreRenderHost() = default;
	virtual const HostProfile& profile() const noexcept = 0;
	/*! Reads a parameter's value at a time. */
	virtual Error read(const ParamSpec& spec, int index, HostTime time, ParamValue& out) = 0;
	/*! Requests a layer. `index` is 0 for the layer the effect is on. */
	virtual Result<LayerExtent> checkOut(const LayerCheckout& request, int index) = 0;
	/*! The mask a path parameter names at a time, in the render's pixels. The default has none. */
	virtual Result<PathData> readPath(const ParamSpec& spec, int index, HostTime time)
	{
		(void)spec;
		(void)index;
		(void)time;
		return PathData{};
	}
	/*! The composition's camera and lights. Asked for where the host has `Capability::CompositionScene`. */
	virtual std::optional<CompositionCamera> camera(HostTime time)
	{
		(void)time;
		return std::nullopt;
	}
	virtual std::vector<CompositionLight> lights(HostTime time)
	{
		(void)time;
		return {};
	}
	/*! The background color of the composition. Asked for as the camera is. */
	virtual std::optional<RGB> background() { return std::nullopt; }
	/*! The clip the effect is on. */
	virtual std::optional<ClipInfo> clip() { return std::nullopt; }
	/*! Adds bytes to the host's cache key of the frame. */
	virtual Error mixDependency(std::span<const std::uint8_t> bytes) = 0;
};

/*! The object `Effect::preRender` works with. */
class PreRender {
public:
	const RenderInfo& info() const noexcept { return snapshot_->info_; }
	/*! The part of the output the host wants. */
	const PixelRect& requested() const noexcept { return snapshot_->info_.requested; }
	const HostProfile& profile() const noexcept { return host_.profile(); }

	/*! A parameter's value at the frame's time. */
	template <typename Handle>
	decltype(auto) value(Handle handle) const
	{
		return std::as_const(*snapshot_).value(handle);
	}
	/*! A plain parameter's value at another time. The descriptor states `readsOtherTimes`. */
	template <typename Handle>
	typename Handle::ValueType valueAt(Handle handle, HostTime time)
	{
		using V = typename Handle::ValueType;
		const ParamValue found = read(handle.id, time);
		if constexpr (Handle::kType == ParamType::Arbitrary) {
			return *static_cast<const V*>(found.arbitrary.get());
		} else {
			return found.value.template as<V>();
		}
	}
	/*! The value by a disk ID, at the frame's time and at another one. */
	const ParamValue& valueOf(ParameterId id) const { return std::as_const(*snapshot_).valueOf(id); }
	ParamValue valueAt(ParameterId id, HostTime time) { return read(id, time); }
	/*! Gives the render another value than the host's. A feature that brings an old project forward uses
	    it in `EffectFeature::prepare`. */
	Error replaceValue(ParameterId id, ParamValue value);
	/*! The mask a path parameter names, as `RenderSnapshot::path` gives it. */
	const PathData& path(PathParam path) const { return snapshot_->path(path); }
	/*! The snapshot so far. */
	const RenderSnapshot& snapshot() const noexcept { return *snapshot_; }
	/*! The key of the chosen popup entry. */
	const std::string& entry(PopupParam popup) const { return snapshot_->entry(popup); }
	/*! The author's sequence data. */
	template <FlatValue T>
	const T& instanceData() const
	{
		return snapshot_->template instanceData<T>();
	}

	/*! The camera layer that shows the composition at a time. Nothing in a composition without one and in a
	    host without compositions. The descriptor states `readsCamera`. */
	std::optional<CompositionCamera> camera(HostTime time);
	/*! The lights that are on in the composition at a time. The descriptor states `readsLights`. */
	std::vector<CompositionLight> lights(HostTime time);
	/*! The background color of the composition, which joins the host's cache key. Nothing in a host without
	    compositions. The descriptor states `mixesDependencies`. */
	std::optional<RGB> background();
	/*! The clip of the sequence the effect is on, at the frame's time. Nothing in a host without clips. The
	    descriptor states `readsClip`. */
	std::optional<ClipInfo> clip();

	/*! Requests the layer the effect is on, at the frame's time or another one. */
	LayerExtent request(LayerRequest name, const PixelRect& area) { return checkOut(name, kParameterIdRoot, area, info().time); }
	LayerExtent request(LayerRequest name, const PixelRect& area, HostTime time) { return checkOut(name, kParameterIdRoot, area, time); }
	/*! Requests the layer a parameter names. A parameter set to None gives an extent that is not
	    connected, and the render gets no pixels for it. */
	LayerExtent request(LayerRequest name, LayerParam layer, const PixelRect& area) { return checkOut(name, layer.id, area, info().time); }
	LayerExtent request(LayerRequest name, LayerParam layer, const PixelRect& area, HostTime time) { return checkOut(name, layer.id, area, time); }

	/*! States the output as what a requested layer yields, grown by some pixels. */
	void resultFrom(LayerRequest name, double grownBy = 0);
	/*! States the output. `result` is cut to the requested part. `largest` must not depend on what the
	    host requested, because After Effects keeps it for other requests. */
	void setResult(const PixelRect& result, const PixelRect& largest);

	/*! Keeps a value for the render: what `preRender` worked out and the render needs again. One value
	    per type. */
	template <typename T>
	void keep(T value)
	{
		snapshot_->kept_[typeKey<T>()] = std::make_shared<const T>(std::move(value));
	}
	/*! Makes the host's cached frame depend on something that is not a parameter. The descriptor states
	    `mixesDependencies`. */
	template <typename Write>
	void dependsOn(Write write)
	{
		Bytes bytes;
		ByteWriter writer(bytes);
		write(writer);
		mix(bytes);
	}

	/*! Reads the parameters, calls the effect's `preRender`, and checks its answers. The framework calls
	    this once per render request, on any thread. */
	static Result<std::shared_ptr<const RenderSnapshot>> run(const EffectDeclaration& declaration, const Instance& instance, const RenderInfo& info, PreRenderHost& host);

private:
	PreRender(const EffectDeclaration& declaration, const Instance& instance, const RenderInfo& info, PreRenderHost& host);
	friend class EffectDeclaration;
	Error readAll();
	void requireResult() const;
	ParamValue read(ParameterId id, HostTime time);
	LayerExtent checkOut(LayerRequest name, ParameterId layer, const PixelRect& area, HostTime time);
	void requireOtherTimes(HostTime time) const;
	void mix(const Bytes& bytes);

	const EffectDeclaration& declaration_;
	PreRenderHost& host_;
	std::shared_ptr<RenderSnapshot> snapshot_;
	bool hasResult_{false};
};

AEGRIP_NAMESPACE_END
