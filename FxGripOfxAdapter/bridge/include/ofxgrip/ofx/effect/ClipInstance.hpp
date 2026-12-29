// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  ClipInstance.hpp
	@brief One clip of an effect instance: what FxPlug states about it.
	@discussion The FxPlug form of OfxGrip's header. FxPlug delivers every image as premultiplied
	RGBA. The adapter gives a clip the components its declaration asks for.
*/
#pragma once

#include <ofxgrip/core/Types.hpp>
#include <ofxgrip/ofx/api/Properties.hpp>
#include <ofxgrip/ofx/effect/HostInstance.hpp>

#include <optional>
#include <string>
#include <utility>

OFXGRIP_NAMESPACE_BEGIN

/*! A view, made where it is used. */
class ClipInstance {
public:
	ClipInstance(HostInstance& host, std::string name) : host_(host), name_(std::move(name)) {}

	const std::string& name() const noexcept { return name_; }
	/*! Whether the context has the clip. Every other call answers its default when it does not. */
	bool exists() const noexcept { return raw() != nullptr; }
	OfxImageClipHandle raw() const noexcept { return host_.clipHandle(name_); }

	/*! FxPlug gives a clip no named values. */
	Properties<ClipOwner> properties() const noexcept { return {}; }

	/*! Whether the clip has an image. An image well without a clip has none. */
	bool connected() const { return exists() && raw()->connected(); }
	Components components() const { return exists() ? raw()->components() : Components::None; }
	BitDepth depth() const { return exists() ? BitDepth::Float : BitDepth::None; }
	Components unmappedComponents() const { return exists() ? Components::RGBA : Components::None; }
	BitDepth unmappedDepth() const { return depth(); }
	double pixelAspect() const { return exists() ? raw()->pixelAspect() : 1.0; }
	Premultiplication premultiplication() const { return Premultiplication::Premultiplied; }
	ClipTiming timing() const { return host_.time().clipTiming(name_); }
	/*! In the effect's canonical coordinates. Empty where FxPlug has not told the image's size. */
	std::optional<RectD> regionOfDefinition(Time time) const { return exists() ? raw()->regionOfDefinition(time) : std::nullopt; }

private:
	HostInstance& host_;
	std::string name_;
};

OFXGRIP_NAMESPACE_END
