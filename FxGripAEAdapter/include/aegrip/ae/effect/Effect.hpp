// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Effect.hpp
	@brief The class an author derives an effect from.

	Introduced in AEGrip 0.1.0. One `Effect` exists for the whole process. The two functions that declare
	it may write its members, and they run before anything else. Every other function is `const`, so an
	effect cannot keep one instance's state where several renders would share it. The data of an applied
	effect arrives as an `Instance`.
*/
#pragma once

#include <aegrip/ae/effect/Command.hpp>
#include <aegrip/ae/effect/EffectDescriptor.hpp>
#include <aegrip/ae/effect/Instance.hpp>
#include <aegrip/ae/effect/ParamEdit.hpp>
#include <aegrip/ae/effect/Parameters.hpp>
#include <aegrip/ae/effect/PreRender.hpp>
#include <aegrip/ae/effect/RenderFrame.hpp>
#include <aegrip/ae/effect/RenderSnapshot.hpp>
#include <aegrip/ae/ui/EffectControl.hpp>
#include <aegrip/core/Error.hpp>

#include <memory>
#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The declared answers that `Effect::dynamicFlags` can change for the current parameters. Each starts
    as the descriptor states it. */
struct DynamicFlags {
	bool readsOtherTimes{false};
	bool variesOverTime{false};
	bool everyPixelIndependent{false};
	bool readsTransparentPixels{false};
	bool operator==(const DynamicFlags&) const = default;
};

/*! An effect. */
class Effect {
public:
	/*! The layer the default `preRender` requests: the one the effect is on. */
	static constexpr LayerRequest kInput{1};

	Effect() = default;
	virtual ~Effect() = default;
	Effect(const Effect&) = delete;
	Effect& operator=(const Effect&) = delete;

	/*! States what the effect is. Main thread, once. */
	virtual void setup(EffectDescriptor& descriptor) = 0;
	/*! Declares the parameters and keeps their handles. Main thread, once. */
	virtual void declareParams(ParamDeclarations& params) { (void)params; }
	/*! The host is about to unload the effect. Main thread, once. */
	virtual void teardown() {}

	/*! Sees each command before the framework answers it. It cannot change the answer. The
	    arguments are Adobe's, and `aegrip/raw/EntryArguments.hpp` gives access to them. The thread is
	    the command's own. */
	virtual void command(const CommandCall& call) const { (void)call; }

	/*! The effect was applied to a layer. Any thread. */
	virtual Error sequenceCreated(Instance& instance) const
	{
		(void)instance;
		return Error::none();
	}
	/*! The effect came back from a project, a copy, or a render thread's bytes. Any thread. */
	virtual Error sequenceRestored(Instance& instance) const
	{
		(void)instance;
		return Error::none();
	}
	/*! The host is about to free an effect's data: the effect was removed, a project closes, or a
	    render thread drops its copy. Shared state outlives it. Any thread. */
	virtual void sequenceDestroyed(const Instance& instance) const { (void)instance; }
	/*! The applied effect has an identifier of its own from now on: a duplicate, or an effect from a
	    project, at the user's first change. `from` is the identifier its copies had until then. Another
	    applied effect can still use `from`. Main thread. */
	virtual void sequenceRenamed(const std::string& from, const Instance& instance) const
	{
		(void)from;
		(void)instance;
	}
	/*! The user changed a parameter that notifies, or clicked a button. Main thread. */
	virtual Error paramChanged(ParamChange& change) const
	{
		(void)change;
		return Error::none();
	}
	/*! The host is about to show the parameters. The descriptor states `updatesParameterUI`. Main
	    thread. */
	virtual Error updateParamsUI(ParamAppearance& params, const Instance& instance) const
	{
		(void)params;
		(void)instance;
		return Error::none();
	}
	/*! The user clicked Options in the Effect Controls panel. The descriptor states `optionsDialog`. A text
	    in `message` shows to the user afterwards. Main thread. */
	virtual Error options(Instance& instance, std::string& message) const
	{
		(void)instance;
		(void)message;
		return Error::none();
	}
	/*! Makes the control over the layer in the Composition and Layer panels, once for each panel. The
	    descriptor states `drawsOverlay`. `params` outlives the control. Main thread. */
	virtual std::unique_ptr<EffectControl> createOverlay(UiParameters& params) const
	{
		(void)params;
		return nullptr;
	}
	/*! Makes the control in the row of a parameter that was declared with `control`, once for each panel.
	    `params` outlives the control. Main thread. */
	virtual std::unique_ptr<EffectControl> createControl(ParameterId parameter, UiParameters& params) const
	{
		(void)parameter;
		(void)params;
		return nullptr;
	}
	/*! Names what the project needs beside its footage, such as a font or a file, one name a line. An
	    empty text names nothing. With `missingOnly` it names only what this machine lacks. The
	    descriptor states `externalDependencies`. Main thread. */
	virtual std::string externalDependencies(const Instance& instance, bool missingOnly) const
	{
		(void)instance;
		(void)missingOnly;
		return {};
	}
	/*! Narrows the declared flags by the parameters at the current time, so the host caches more. The
	    descriptor states `dynamicFlags` and every flag this can turn on. */
	virtual Error dynamicFlags(const ParamReader& params, DynamicFlags& flags) const
	{
		(void)params;
		(void)flags;
		return Error::none();
	}
	/*! A message from another plug-in, sent through After Effects. Both sides agree on what `message`
	    points at. Main thread. */
	virtual Error messageReceived(Instance& instance, void* message) const
	{
		(void)instance;
		(void)message;
		return Error::none();
	}
	/*! Names the layers and the output of a render. Any thread, beside other renders. The default
	    requests the requested part of the input as `kInput`. */
	virtual Error preRender(PreRender& pre) const;
	/*! Writes the output. Any thread, beside other renders. The default copies `kInput`. */
	virtual Error render(const RenderFrame& frame) const;
};

/*! A checked effect: the object, its descriptor, and its parameters. Constant after it is made. */
class EffectDeclaration {
public:
	/*! Runs the two declaring functions and checks what they state. Null when `problems` is not empty
	    at the end. */
	static std::shared_ptr<const EffectDeclaration> make(std::unique_ptr<Effect> effect, std::vector<Error>& problems);

	const Effect& effect() const noexcept { return *effect_; }
	const EffectDescriptor& descriptor() const noexcept { return descriptor_; }
	const ParamTable& params() const noexcept { return params_; }
	/*! The flags the resource and the running effect both state. */
	EffectFlags flags() const noexcept;

	/*! The hooks of the effect and of its features, in the order `EffectFeature.hpp` states. The framework
	    calls these in place of the effect's own ones. */
	Error sequenceCreated(Instance& instance) const;
	Error sequenceRestored(Instance& instance) const;
	void sequenceDestroyed(const Instance& instance) const;
	void sequenceRenamed(const std::string& from, const Instance& instance) const;
	Error paramChanged(ParamChange& change) const;
	/*! Before a control's write. Only the features see it. */
	Error controlWrites(ParameterId id, ParamWriter& params) const;
	Error updateParamsUI(ParamAppearance& params, const Instance& instance) const;
	Error preRender(PreRender& pre) const;
	Error render(const RenderFrame& frame) const;
	/*! Calls `teardown`. The framework calls this once, when no other command runs. */
	void tearDown() const;

private:
	EffectDeclaration() = default;
	/*! Runs a hook of every feature until one fails. */
	template <typename Hook>
	Error eachFeature(const Hook& hook) const;
	std::unique_ptr<Effect> effect_;
	EffectDescriptor descriptor_;
	ParamTable params_;
};

AEGRIP_NAMESPACE_END
