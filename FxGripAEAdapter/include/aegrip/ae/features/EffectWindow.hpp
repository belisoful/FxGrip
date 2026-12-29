// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  EffectWindow.hpp
	@brief A window of its own for each applied effect.

	Introduced in AEGrip 0.1.0. Adobe's hosts draw no view of a plug-in in the Effect Controls panel. A web
	page, a video, or a live image goes into a window (`InstanceWindow`) that floats over the host's. An effect
	presents it from a button:

		void setup(EffectDescriptor& d) override
		{
			window_ = &d.add<EffectWindow>([](InstanceWindow& window, const std::string&) {
				window.setContentView(makeMediaView(...));
			});
		}
		Error paramChanged(ParamChange& change) const override
		{
			return change.is(open_) ? window_->of(change.instance().id())->present({480, 270}) : Error::none();
		}

	The window closes with the last copy of the effect. A host can keep a deleted effect for its undo, and
	the window then stays open.

	@warning An event in the window runs outside every command. Adobe takes a change of a parameter in a
	command only, so such an event cannot write one. A control that edits a value belongs in the
	parameter's row (`ContentControl`).
*/
#pragma once

#include <aegrip/ae/effect/EffectFeature.hpp>
#include <aegrip/ae/features/PerInstance.hpp>
#include <aegrip/core/InstanceWindow.hpp>

#include <functional>
#include <memory>
#include <string>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

/*! The feature. Its functions run on the main thread. */
class EffectWindow final : public EffectFeature {
public:
	/*! Gives a new window its title and its content. The window is not open yet. */
	using Prepare = std::function<void(InstanceWindow& window, const std::string& instanceId)>;

	explicit EffectWindow(Prepare prepare = {}) : prepare_(std::move(prepare)) {}

	/*! A window without a title takes the effect's name. */
	void setup(EffectDescriptor& descriptor) override { effectName_ = descriptor.name; }
	void teardown() override;
	Error sequenceCreated(Instance& instance) const override { return started(instance); }
	Error sequenceRestored(Instance& instance) const override { return started(instance); }
	void sequenceDestroyed(const Instance& instance) const override { windows_.ended(instance.id()); }
	void sequenceRenamed(const std::string& from, const Instance& instance) const override { windows_.renamed(from, instance.id()); }

	/*! An effect's window. The first use makes it. */
	std::shared_ptr<InstanceWindow> of(const std::string& instanceId) const;
	/*! An effect's window, or null when nothing used it yet. */
	std::shared_ptr<InstanceWindow> find(const std::string& instanceId) const;

private:
	class Window;
	Error started(const Instance& instance) const;
	Prepare prepare_;
	std::string effectName_;
	mutable PerInstance<Window> windows_;
};

AEGRIP_NAMESPACE_END
