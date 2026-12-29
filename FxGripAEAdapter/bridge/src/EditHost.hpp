// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  EditHost.hpp
	@brief The parameters of an applied effect while the user works with it, through FxPlug's interfaces.

	FxPlug allows this in a parameter callback, in an on-screen control, and between `startAction` and
	`endAction`. No lock is held during a call of the host, because Final Cut Pro asks for a render's state on
	another thread before it answers.
*/
#pragma once

#include "HostValue.hpp"
#include "Tiles.hpp"

#include <aegrip/ae/effect/ParamEdit.hpp>

#include <functional>
#include <memory>
#include <string>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

/*! What the adapter shows to the user. A test puts its own functions here. */
struct UserInterface {
	std::function<void(const std::string& effect, const std::string& text)> showMessage;
	std::function<std::optional<RGB>(const std::string& title, const RGB& start)> pickColor;
	/*! The alert and the color panel of the system. */
	static UserInterface& shared();
};

/*! The frame of an effect's own layer that a render read last, for `readInput`. FxPlug gives out frames in a
    render only. */
class LastInput {
public:
	static void keep(const std::string& instanceId, HostTime time, const SharedFrame& frame, double pixelAspect);
	static void forget(const std::string& instanceId);
	/*! Nothing for another time. */
	static bool find(const std::string& instanceId, HostTime time, SharedFrame& frame, double& pixelAspect);
};

/*! The times of the layer an effect is on. */
struct LayerTiming {
	CMTime origin{kCMTimeInvalid};
	Rational frameRate{24, 1};
	HostTime duration;
	static LayerTiming read(id<FxGripAPIAccessing> _Nonnull apis);
	HostTime toLayer(CMTime time) const noexcept { return toHostTime(time, origin, frameRate); }
};

class EditHost final : public ParamHost {
public:
	struct Context {
		id<FxGripAPIAccessing> _Nullable apis{nil};
		std::shared_ptr<const EffectDeclaration> declaration;
		/*! The host's time of the edit. */
		CMTime now{kCMTimeInvalid};
		/*! The layer's full size in the pixels of the image, and the shape of a pixel. */
		Point2D imageSize;
		double pixelAspect{1};
		std::string instanceId;
		/*! Runs before a value goes to the host. */
		std::function<void(const ParamSpec& spec, const HostValue& value)> writes;
	};
	explicit EditHost(Context context);

	/*! The text a hook left for the user. */
	const std::string& message() const noexcept { return message_; }
	/*! Whether the host refused a name or a menu because it has no interface for them yet. */
	bool wantsDynamicParameters() const noexcept { return wantsDynamicParameters_; }

	const HostProfile& profile() const noexcept override { return profile_; }
	Point2D layerSize() const override { return size_; }
	Error readCurrent(const ParamSpec& spec, int index, ParamValue& out) override;
	Error write(const ParamSpec& spec, int index, const ParamValue& value) override;
	Error setHidden(const ParamSpec& spec, int index, bool hidden) override;
	Error setEnabled(const ParamSpec& spec, int index, bool enabled) override;
	Error setName(const ParamSpec& spec, int index, const std::string& name) override;
	Error setEntries(const ParamSpec& spec, int index, const std::vector<PopupEntry>& entries) override;
	Error readAt(const ParamSpec& spec, int index, HostTime time, ParamValue& out) override;
	Result<std::vector<HostTime>> keyTimes(const ParamSpec& spec, int index) override;
	Error editKeys(const ParamSpec& spec, int index, const ParamKeyEdit& edit) override;
	HostTime currentTime() const override { return timing_.toLayer(context_.now); }
	Rational frameRate() const override { return timing_.frameRate; }
	HostTime duration() const override { return timing_.duration; }
	double pixelAspect() const override { return context_.pixelAspect; }
	void showMessage(std::string text) override { message_ = std::move(text); }
	Error readInput(HostTime time, const InputUse& use) override;
	std::unique_ptr<ProgressDialog> startProgress(const std::string& title) override;
	Error movePlayhead(HostTime time) override;
	Result<std::vector<HostTime>> effectStarts() override;
	Result<std::optional<RGB>> pickColor(const std::string& title, const RGB& start) override;

private:
	Error setFlag(const ParamSpec& spec, FxParameterFlags flag, bool on);
	id<FxDynamicParameterAPI_v3> _Nullable dynamicParameters();
	/*! The host's time for a time of the layer. The time of the edit is as the host states it. */
	CMTime toHost(HostTime time) const;

	Context context_;
	LayerTiming timing_;
	HostProfile profile_;
	Point2D size_;
	std::string message_;
	bool wantsDynamicParameters_{false};
	/*! The hook works through many frames. */
	bool isPass_{false};
};

}  // namespace fxplug

AEGRIP_NAMESPACE_END
