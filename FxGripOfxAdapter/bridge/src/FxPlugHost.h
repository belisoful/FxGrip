// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FxPlugHost.h
	@brief The host interfaces of `bridge/Host.hpp`, answered by FxPlug through an FxGrip effect.
*/
#pragma once

#import <FxGrip/FxGrip.h>

#include "AnalysisSession.h"

#include <ofxgrip/bridge/NativeSlot.hpp>

#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN
namespace bridge {

/*! Where an image lies. Canonical coordinates start at the lower left of the effect's main image, as
    an OpenFX project does. FxPlug's image space starts where the host puts it. */
struct FrameGeometry {
	Point2D origin;           /*!< The main image's lower left, in FxPlug's image space. */
	Point2D size;             /*!< The main image's size, in canonical units. */
	Point2D renderScale{1, 1};
	double pixelAspect{1};

	/*! The geometry the main image states. */
	static FrameGeometry of(FxImageTile *mainImage);

	RectD canonical(CGRect imageRect) const noexcept;
	/*! The pixel in the render's window whose place is the lower left of an image. */
	RectI bounds(FxImageTile *tile, FxRect pixels) const;
	/*! A tile's pixel rectangle that covers a canonical one. */
	FxRect pixels(FxImageTile *tile, const RectD& canonical) const;
	RectD canonical(const RectI& window) const noexcept;
};

class FxPlugHost;

/*! What the calling thread's callback states. */
class CallScope {
public:
	/*! The host object of the instance whose callback runs, where there is one. */
	FxPlugHost* host{nullptr};
	/*! The time of the callback, and the frame it stands for. */
	CMTime time{kCMTimeInvalid};
	double frame{0};
	CMTime frameDuration{kCMTimeInvalid};
	/*! Whether FxPlug takes parameter writes inside the callback. */
	bool writes{false};
	/*! Set in the callbacks that see the plug-in state and not the parameters. */
	const RenderSnapshot* snapshot{nullptr};
	const FrameGeometry* geometry{nullptr};
	/*! The change the effect gets, and the frames of an analysis it asked for in it. */
	const InstanceChangedArgs* change{nullptr};
	AnalysisFrames* analysis{nullptr};
	/*! The clip rectangles the images state, in canonical coordinates. */
	std::map<std::string, RectD> clips;

	CallScope();
	~CallScope();
	CallScope(const CallScope&) = delete;
	CallScope& operator=(const CallScope&) = delete;

	static CallScope* current() noexcept;

private:
	CallScope* previous_;
};

/*! The frame a time stands for. A host can round a frame's time to its timescale, and the time is then that
    frame. A time between frames keeps its fraction, as does one at a timescale below 600, which is exact. */
double frameOfTime(CMTime time, CMTime frameDuration) noexcept;

class FxPlugParameter final : public Parameter {
public:
	FxPlugParameter(FxPlugHost& host, const HostParameter& plan);

	Error readNumbers(std::optional<Time> time, double* out, int count) const override;
	Error writeNumbers(std::optional<Time> time, const double* values, int count) override;
	Error readText(std::optional<Time> time, std::string& out) const override;
	Error writeText(std::optional<Time> time, const std::string& text) override;
	Error keyTimes(std::vector<Time>& out) const override;
	Error deleteKey(Time time) override;
	Error deleteAllKeys() override;
	std::vector<double> numbers(std::string_view name) const override;
	std::vector<std::string> strings(std::string_view name) const override;
	Error setNumbers(std::string_view name, const std::vector<double>& values) override;
	Error setStrings(std::string_view name, const std::vector<std::string>& values) override;

	const HostParameter& plan() const noexcept { return plan_; }

private:
	Error failed(const char* what) const;
	Error store(CMTime time, const std::vector<double>& values, Point2D projectSize) const;
	void dropPending(std::uint64_t write);
	Error addKey(CMTime time) const;
	Error storeText(const std::string& text) const;
	std::vector<ChoiceEntry> options() const;

	FxPlugHost& host_;
	const HostParameter& plan_;
	mutable std::mutex mutex_;
	/*! The writes that wait for the host, which the effect already sees. A keyframe answers at its time. */
	struct PendingNumbers {
		std::uint64_t write;
		std::optional<double> frame;
		std::vector<double> values;
	};
	std::vector<PendingNumbers> pendingNumbers_;
	std::optional<std::pair<std::uint64_t, std::string>> pendingText_;
	std::uint64_t writes_{0};
	std::map<std::string, std::vector<double>, std::less<>> pendingProperties_;
	std::vector<ChoiceEntry> options_;
};

class FxPlugClip final : public Clip {
public:
	FxPlugClip(FxPlugHost& host, std::string name, std::uint32_t well, Components components) : host_(host), name_(std::move(name)), well_(well), components_(components) {}
	const std::string& name() const noexcept override { return name_; }
	bool connected() const override;
	ClipTiming timing() const override;
	double pixelAspect() const override;
	Components components() const override { return components_; }
	std::optional<RectD> regionOfDefinition(Time time) const override;

private:
	bool isOutput() const;
	FxPlugHost& host_;
	std::string name_;
	std::uint32_t well_;
	Components components_;
};

class FxPlugHost final : public EffectHost, public std::enable_shared_from_this<FxPlugHost> {
public:
	/*! `sync` runs the effect's sync hooks. The host calls it on the main thread while the parameters
	    are open for writes. An object of a render has no parameters: it reads the plug-in state and the
	    declared defaults, asks the host nothing, and `renderState` is its instance state. */
	FxPlugHost(id<FxGripEffectHost> effect, const HostPlan& plan, const std::deque<ClipDeclaration>& clips, bool hasParameters, std::string renderState, LogService& log, std::function<void()> sync);

	Parameter* parameter(const std::string& name) override;
	Clip* clip(const std::string& name) override;
	Time currentTime() const override;
	std::pair<Time, Time> timeBounds() const override;
	double frameRate() const override;
	Error movePlayhead(Time time) override;
	Point2D projectSize() const override;
	double pixelAspect() const override;
	std::string colourspace() const override;
	bool hasParameters() const override { return hasParameters_; }
	const std::string& renderState() const noexcept { return renderState_; }
	Error beginEdit(const std::string& name) override;
	void endEdit() override;
	void requestSync() override;
	Error message(MessageKind kind, const std::string& text) override;
	Error startAnalysis(const std::string& clip, Time first, Time last, bool backward) override;
	AnalysisFrames* analysisFrames() override;

	/*! The size of the image, outside the calls that state it. */
	std::function<Point2D()> imageSize;
	/*! Starts an analysis of FxPlug. Only an effect object can. */
	std::function<Error(AnalysisAsk ask)> analyze;

	/*! Drops the way to the effect object, before it goes away. */
	void close();

	id<FxGripEffectHost> effect() const { return effect_; }
	FxGripTileableEffect *timing() const;
	id<FxGripAPIAccessing> api() const;
	LogService& log() const noexcept { return log_; }
	CMTime frameDuration() const;
	CMTime timeOfFrame(Time frame) const;
	CMTime now() const;
	/*! Runs a write now, where the host takes it, or on the main thread soon. */
	Error write(std::function<Error()> work);

private:
	bool writable() const;
	void schedule();
	void runScheduled();

	__weak id<FxGripEffectHost> effect_;
	const bool hasParameters_;
	const std::string renderState_;
	LogService& log_;
	const std::function<void()> sync_;
	std::map<std::string, std::unique_ptr<FxPlugParameter>> parameters_;
	std::map<std::string, std::unique_ptr<FxPlugClip>> clips_;
	mutable std::recursive_mutex mutex_;
	std::vector<std::function<Error()>> waiting_;
	bool scheduled_{false};
	bool wantsSync_{false};
	int edits_{0};
	bool undoGroup_{false};
	FxGripOOBParameterAccess *access_;
};

/*! The FxGrip parameter configurations of a plan. */
NSArray<NSDictionary *> *parameterConfigurations(const HostPlan& plan);

}  // namespace bridge
OFXGRIP_NAMESPACE_END
