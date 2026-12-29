// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  NativeSlot.hpp
	@brief One major version of a registered effect: its description, and the objects made from it.
	@discussion The FxPlug counterpart of OfxGrip's plug-in slot. An Objective-C class stands in front
	of each slot (`bridge/src/FxGripOfxEffect.mm`).
*/
#pragma once

#include <ofxgrip/bridge/Host.hpp>
#include <ofxgrip/ofx/effect/FileLogger.hpp>
#include <ofxgrip/ofx/effect/Lowering.hpp>
#include <ofxgrip/ofx/effect/Registration.hpp>

#include <deque>
#include <memory>
#include <mutex>
#include <string>

OFXGRIP_NAMESPACE_BEGIN

class NativeSlot {
public:
	/*! What an effect says of itself, and its FxPlug form. */
	struct Description {
		EffectDescriptor effect;
		/*! The context the FxPlug plug-in runs in. */
		EffectKind context{EffectKind::Filter};
		std::deque<ClipDeclaration> clips;
		std::shared_ptr<const std::deque<ParamDeclaration>> params;
		bridge::HostPlan plan;
		bool generator{false};
		/*! Whether the effect keeps an analysis, so FxPlug may send it frames for one. */
		bool analyzes{false};
		/*! Set when the effect cannot run. The plug-in is then not registered. */
		Error error;
	};

	/*! An instance of the effect. It ends with its destroy hooks. */
	class Live {
	public:
		explicit Live(std::unique_ptr<ImageEffect> effect) : effect_(std::move(effect)) {}
		~Live();
		Live(const Live&) = delete;
		Live& operator=(const Live&) = delete;
		ImageEffect& effect() noexcept { return *effect_; }

	private:
		std::unique_ptr<ImageEffect> effect_;
	};

	/*! The versions of an effect share its code, so they share `renderLock`. */
	NativeSlot(EffectVersion version, std::string bundlePath, std::shared_ptr<std::recursive_mutex> renderLock);
	~NativeSlot();
	NativeSlot(const NativeSlot&) = delete;
	NativeSlot& operator=(const NativeSlot&) = delete;

	const EffectRegistration& registration() const noexcept { return registration_; }
	const std::string& bundlePath() const noexcept { return bundlePath_; }
	/*! Whether the effect has a newer major version in this bundle. */
	bool deprecated() const noexcept { return deprecated_; }
	void setDeprecated(bool on) noexcept { deprecated_ = on; }
	LogService& log();

	/*! Describes the effect at the first call. */
	const Description& description();
	/*! Makes an instance and runs its creation hooks. */
	Error create(std::shared_ptr<bridge::EffectHost> host, std::unique_ptr<Live>& out);

private:
	void describe();
	void withdrawUnserved(const std::vector<std::unique_ptr<Component>>& components);
	std::unique_ptr<ImageEffect> made(const EffectMaker& maker) const;
	Error bind(ImageEffect& effect, const std::shared_ptr<bridge::EffectHost>& host);

	const EffectRegistration registration_;
	const EffectMaker make_;
	const std::string bundlePath_;
	const std::shared_ptr<std::recursive_mutex> renderLock_;
	bool deprecated_{false};
	std::once_flag logged_;
	std::unique_ptr<FileLogger> logger_;
	const HostProfile profile_{bridge::fxPlugProfile()};
	ParameterIds ids_;
	std::once_flag describedOnce_;
	Description description_;
};

namespace bridge {

/*! Runs an exception boundary around calls into an effect. */
template <typename Work>
Error guarded(LogService& log, const char* what, const Work& work) noexcept
{
	try {
		try {
			Error e = work();
			if (e && !e.isCancellation()) {
				log.error(std::string(what) + " failed: " + e.describe());
			}
			return e;
		} catch (const OfxGripException& e) {
			log.error(std::string(what) + " failed: " + e.error().describe());
			return e.error();
		} catch (const std::exception& e) {
			log.error(std::string(what) + " threw: " + e.what());
			return Error::make(ErrorCode::Failed, e.what());
		} catch (...) {
			log.error(std::string(what) + " threw an unknown exception");
		}
	} catch (...) {
		// The log line itself failed. The error still reports the failure.
	}
	return Error(ErrorCode::Failed, {});
}

}  // namespace bridge
OFXGRIP_NAMESPACE_END
